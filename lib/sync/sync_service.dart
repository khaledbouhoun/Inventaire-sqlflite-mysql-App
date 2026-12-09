import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/sync/sync_api.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/sync/sync_policy.dart';

/// Outcome of a download (refresh) from the server.
class RefreshResult {
  bool productsOk = false;
  bool gestQrOk = false;
  bool inventoryOk = false;
  ApiResponse? lastFailure;

  @override
  String toString() => 'RefreshResult(products: $productsOk, gestqr: $gestQrOk, inventory: $inventoryOk)';
}

/// Single owner of every upload and download between SQLite and the API.
///
///  * One pass at a time. A request arriving during a pass is never dropped:
///    it schedules another pass right after the current one (the old
///    `isUploading` flag silently ignored it).
///  * Uploads and refresh merges share one lock, so a refresh can never
///    interleave with an upload of the same rows.
///  * Transient failures (offline, timeout, 5xx) keep records pending and
///    retry with exponential backoff; permanent refusals flag the record
///    (state 2) with a reason; a refused API key stops everything until the
///    configuration is fixed instead of retrying in a loop.
class SyncService extends GetxService {
  SyncService({
    required this.db,
    required this.api,
    required Future<bool> Function() canReachServer,
    Future<SyncAbort?> Function()? preflight,
    this.onLastSuccess,
    this.enableTimers = true,
    int? Function()? currentUserNo,
    DateTime Function()? clock,
    this.feedPageSize = 500,
    this.autoResolveConflicts = false,
    bool Function()? qrGenerationEnabled,
  }) : _qrGenerationEnabled = qrGenerationEnabled ?? (() => true),
       _preflight = preflight ?? (() async => await canReachServer() ? null : SyncAbort.offline),
       _currentUserNo = currentUserNo,
       _clock = clock ?? DateTime.now;

  final DBHelper db;
  final SyncApi api;
  /// Null when the server can be used; otherwise why not (offline / key refused).
  final Future<SyncAbort?> Function() _preflight;
  final void Function(DateTime)? onLastSuccess;
  final bool enableTimers;

  /// The employee logged in on this phone. Their inventory and QR records
  /// are the only ones uploaded (the server refuses another employee's
  /// records). Null provider: every pending record is sent (tests, old
  /// behaviour). Provider returning null: nobody logged in, nothing is sent.
  final int? Function()? _currentUserNo;
  final DateTime Function() _clock;

  /// No "Éléments à vérifier" screen: a conflict is settled by keeping the
  /// phone's value (sent again on top of the server's), a deletion on the
  /// server meeting an unsent edit restores the line with that edit, and
  /// refused records are retried at each refresh.
  final bool autoResolveConflicts;

  /// False for barcode clients: QR records missing on the server are not
  /// sent again (the server refuses QR generation).
  final bool Function() _qrGenerationEnabled;

  /// Extra passes allowed per request after conflicts were settled.
  int _autoPasses = 0;

  /// No request is sent before this time (server Retry-After).
  DateTime? _notBefore;
  DateTime? get notBefore => _notBefore;

  // ---------------- Observable state (UI) ----------------
  final RxBool isSyncing = false.obs;
  final Rx<SyncCounts> counts = const SyncCounts().obs;
  final Rxn<DateTime> lastSuccess = Rxn<DateTime>();

  /// Simple French description of the last problem, null when none.
  final RxnString lastError = RxnString();

  /// The API key was refused: automatic sync is paused until it is fixed.
  final RxBool authBlocked = false.obs;

  /// The employee's token was refused: paused until they log in again.
  final RxBool sessionExpired = false.obs;

  // ---------------- Queue ----------------
  Future<SyncReport>? _running;
  bool _again = false;
  Future<void> _tail = Future.value();
  Timer? _retryTimer;
  int _retryAttempt = 0;
  Timer? _periodic;
  Timer? _waitTimer;

  /// While pending work exists, a pass is attempted at least this often.
  static const Duration periodicInterval = Duration(minutes: 2);

  /// Server changes (deletions included) are fetched at least this often
  /// while an employee is logged in, even with nothing to send.
  static const Duration pullInterval = Duration(minutes: 10);
  DateTime? _lastPull;

  /// The server answered 404 to the change feed (not deployed yet): the
  /// inventory screen refresh remains the only download until next start.
  bool _feedUnsupported = false;

  /// The server answered 404/405 to POST /gestqr/generate (a backend
  /// deployed before this endpoint): QR generations go out as the two
  /// former requests until the app restarts.
  bool _generateUnsupported = false;
  bool get generateSupported => !_generateUnsupported;

  /// Records retried later in this pass by the one-request QR upload: the
  /// two-request steps must not send them again in the same pass.
  final Set<String> _deferredProducts = {};
  final Set<String> _deferredQr = {};

  /// Product values waiting with another employee's pending QR record.
  final Set<String> _waitingProducts = {};

  static String _qrKey(GestQr g) => '${g.gqrLempNo}|${g.gqrUsrNo}|${g.gqrNo}';

  /// Page size and pages per pass of the change feed.
  final int feedPageSize;
  static const int feedMaxPagesPerPass = 40;

  @override
  void onInit() {
    super.onInit();
    if (enableTimers) {
      _periodic = Timer.periodic(periodicInterval, (_) {
        final pullDue = _lastPull == null || _clock().difference(_lastPull!) >= pullInterval;
        if (counts.value.pending > 0 || (_scopeUser != null && pullDue)) requestSync(reason: 'periodic');
      });
    }
  }

  @override
  void onClose() {
    _periodic?.cancel();
    _retryTimer?.cancel();
    _waitTimer?.cancel();
    super.onClose();
  }

  bool get isRunning => _running != null;

  /// Runs [action] while no upload/merge is in progress, and blocks them meanwhile.
  Future<T> runExclusive<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    final previous = _tail;
    _tail = completer.future.then<void>((_) {}, onError: (_) {});
    previous.whenComplete(() async {
      try {
        completer.complete(await action());
      } catch (e, s) {
        completer.completeError(e, s);
      }
    });
    return completer.future;
  }

  /// Asks for a synchronization pass. Never drops the request: if a pass is
  /// running, another one follows it, and the returned future completes when
  /// both are done. [force] bypasses the API-key pause (manual retry).
  Future<SyncReport> requestSync({String reason = 'manual', bool force = false}) {
    if (force) authBlocked.value = false;
    if (authBlocked.value) {
      return Future.value(SyncReport()..aborted = SyncAbort.unauthorized);
    }
    if (sessionExpired.value) {
      return Future.value(SyncReport()..aborted = SyncAbort.sessionExpired);
    }
    // The server asked us to wait: even a manual retry respects it.
    if (_notBefore != null && _clock().isBefore(_notBefore!)) {
      _scheduleAfterWait();
      return Future.value(SyncReport()..aborted = SyncAbort.rateLimited);
    }
    debugPrint('Sync requested ($reason)${_running != null ? ' — queued after current pass' : ''}');
    if (_running != null) {
      _again = true;
      return _running!;
    }
    final run = _loop();
    _running = run;
    run.whenComplete(() => _running = null);
    return run;
  }

  Future<SyncReport> _loop() async {
    final total = SyncReport();
    isSyncing.value = true;
    try {
      _autoPasses = 0;
      do {
        _again = false;
        final pass = await runExclusive(_runOnce);
        total.add(pass);
        if (pass.aborted != null) break;
        // Conflicts met in this pass were settled automatically: send the
        // settled values now (at most twice, so two phones can't ping-pong).
        if (autoResolveConflicts && pass.failed > 0 && _autoPasses < 2 && await _settleConflicts() > 0) {
          _autoPasses++;
          _again = true;
        }
      } while (_again);
    } catch (e, s) {
      debugPrint('Sync pass crashed: $e\n$s');
      total.retryLater++;
      lastError.value = 'Erreur inattendue pendant la synchronisation.';
    } finally {
      isSyncing.value = false;
      await refreshCounts();
      _afterPass(total);
    }
    return total;
  }

  void _afterPass(SyncReport r) {
    if (r.aborted == SyncAbort.unauthorized || r.aborted == SyncAbort.sessionExpired || r.aborted == SyncAbort.sessionRequired) {
      _cancelRetry();
      return;
    }
    if (r.aborted == SyncAbort.rateLimited) {
      _cancelRetry();
      _scheduleAfterWait();
      return;
    }
    if (r.aborted == SyncAbort.offline || r.retryLater > 0) {
      _scheduleRetry();
      return;
    }
    _retryAttempt = 0;
    _cancelRetry();
    if (counts.value.pending == 0) {
      final now = DateTime.now();
      lastSuccess.value = now;
      onLastSuccess?.call(now);
      if (r.failed == 0) lastError.value = null;
    }
  }

  void _scheduleRetry() {
    if (!enableTimers || (_retryTimer?.isActive ?? false)) return;
    final delay = retryDelay(_retryAttempt++);
    debugPrint('Sync retry scheduled in ${delay.inSeconds}s');
    _retryTimer = Timer(delay, () {
      _retryTimer = null;
      requestSync(reason: 'backoff');
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
  }

  /// One pass right after the server's Retry-After delay, not before.
  void _scheduleAfterWait() {
    if (!enableTimers || _notBefore == null || (_waitTimer?.isActive ?? false)) return;
    var delay = _notBefore!.difference(_clock());
    if (delay.isNegative) delay = Duration.zero;
    debugPrint('Sync paused by the server for ${delay.inSeconds}s');
    _waitTimer = Timer(delay + const Duration(milliseconds: 50), () {
      _waitTimer = null;
      requestSync(reason: 'retry_after');
    });
  }

  /// A new login (same or another employee): resume sending.
  void onSessionStarted() {
    sessionExpired.value = false;
    if (lastError.value != null && lastError.value!.startsWith('Session')) lastError.value = null;
    requestSync(reason: 'login');
  }

  /// Called when connectivity comes back: retry now, reset the backoff.
  void onConnectivityRestored() {
    _retryAttempt = 0;
    _cancelRetry();
    requestSync(reason: 'connectivity');
  }

  /// Called when a probe proved the API key valid again.
  void onApiKeyAccepted() {
    if (authBlocked.value) {
      authBlocked.value = false;
      lastError.value = null;
      requestSync(reason: 'api_key_ok');
    }
  }

  Future<SyncCounts> refreshCounts() async {
    try {
      counts.value = await db.getSyncCounts();
    } catch (e) {
      debugPrint('refreshCounts error: $e');
    }
    return counts.value;
  }

  // ================= One pass =================

  /// Employee whose records are uploaded (null: all, see [_currentUserNo]).
  int? get _scopeUser => _currentUserNo?.call();

  Future<SyncReport> _runOnce() async {
    final report = SyncReport();
    await refreshCounts();
    final user = _scopeUser;
    // Server changes are pulled for the logged-in employee even when there
    // is nothing to send: that is how remote deletions reach the phone.
    final pull = _currentUserNo != null && user != null && !_feedUnsupported;
    if (counts.value.pending == 0 && !pull) return report;
    if (_currentUserNo != null && user == null) {
      report.aborted = SyncAbort.sessionRequired;
      return report;
    }
    final blocked = await _preflight();
    if (blocked == SyncAbort.unauthorized) {
      report.aborted = SyncAbort.unauthorized;
      authBlocked.value = true;
      lastError.value = 'Clé API refusée ou absente : synchronisation suspendue.';
      return report;
    }
    if (blocked != null) {
      report.aborted = SyncAbort.offline;
      lastError.value = 'Hors ligne : les données restent sur le téléphone.';
      return report;
    }

    if (autoResolveConflicts) await _settleConflicts();

    _deferredProducts.clear();
    _deferredQr.clear();
    _waitingProducts.clear();
    // A QR generation (pending QR record + pending product QR value) goes
    // out as ONE request; whatever is left (a product value alone, a QR
    // record alone, or every generation on an older server) uses the former
    // requests. Rows queued by an older app version are handled the same
    // way: they are the same pending rows, nothing needs converting.
    for (final step in [_uploadQrGenerations, _uploadProducts, _uploadGestQr, _uploadInventory]) {
      await step(report);
      if (report.aborted != null) break;
    }
    // Uploads first (the server then judges them against its current state),
    // then the server's changes.
    if (pull && report.aborted == null) {
      await _pullInventoryChanges(report, user);
    }

    if (report.aborted == SyncAbort.unauthorized) {
      authBlocked.value = true;
      lastError.value = 'Clé API refusée par le serveur : synchronisation suspendue.';
    } else if (report.aborted == SyncAbort.sessionExpired) {
      sessionExpired.value = true;
      lastError.value = 'Session expirée : reconnectez-vous pour envoyer vos saisies (elles restent sur le téléphone).';
    } else if (report.aborted == SyncAbort.rateLimited) {
      lastError.value = 'Serveur occupé : nouvel essai automatique dans quelques instants.';
    } else if (report.aborted == SyncAbort.offline) {
      lastError.value = 'Connexion perdue pendant l\'envoi : nouvel essai automatique.';
    } else if (report.retryLater > 0) {
      lastError.value = 'Serveur momentanément indisponible : nouvel essai automatique.';
    } else if (report.deletedOnServer > 0) {
      lastError.value = '${report.deletedOnServer} saisie(s) annulée(s) : ligne(s) supprimée(s) par l\'administrateur.';
    } else if (report.failed > 0) {
      lastError.value = '${report.failed} élément(s) refusé(s) : nouvel essai automatique.';
    }
    debugPrint('Sync pass: $report');
    return report;
  }

  /// Keeps the phone's value for every inventory conflict of the current
  /// employee (see [autoResolveConflicts]). Returns how many were settled.
  Future<int> _settleConflicts() async {
    var settled = 0;
    for (final l in await db.getFailedInvontaies(usrNo: _scopeUser)) {
      if (l.syncErrorCode != SyncErrorCode.conflict || l.invNo == null || l.invUsrNo == null) continue;
      if (l.invServerRev == null && !l.invServerDeleted) continue; // nothing known to build on
      try {
        // Deleted by an administrator (tombstone with a revision): the
        // deletion wins, the line leaves the phone (its value is kept in the
        // conflict history). Only a line removed outside the API (no
        // revision) is sent again.
        final adminDeleted = l.invServerDeleted && l.invServerRev != null;
        final resolve = adminDeleted ? db.resolveConflictTakeServer : db.resolveConflictKeepLocal;
        final r = await resolve(
          l.invNo!,
          expectedClientRev: l.invClientRev,
          expectedServerRev: l.invServerRev,
          usrNo: l.invUsrNo!,
        );
        if (r == ConflictResolution.applied) settled++;
      } catch (e) {
        debugPrint('Conflict not settled: $e');
      }
    }
    return settled;
  }

  /// A 200/201 counts only if the body is the server's answer about this
  /// record. Anything else (a Wi-Fi login page, a proxy, a wrong address
  /// answering 200) never marks a record as sent: it is retried.
  static const SyncDecision _unconfirmed =
      SyncDecision(SyncDecisionKind.retry, errorCode: SyncErrorCode.server, message: 'Réponse du serveur non reconnue');

  bool _confirmsInventory(ApiResponse res, Invontaie line) {
    final data = res.body is Map ? (res.body as Map)['data'] : null;
    return data is Map && '${data['inv_prd_no']}' == '${line.invPrdNo}' && (data['inv_usr_no'] as num?)?.toInt() == line.invUsrNo;
  }

  bool _confirmsProduct(ApiResponse res, String prdNo) {
    final b = res.body;
    return b is Map && '${b['prd_no']}' == prdNo;
  }

  /// Applies a transient/abort decision. Returns true if the pass must stop.
  bool _abortOrRetry(SyncDecision d, SyncReport report) {
    switch (d.kind) {
      case SyncDecisionKind.unauthorized:
        report.aborted = SyncAbort.unauthorized;
        return true;
      case SyncDecisionKind.sessionExpired:
        report.aborted = SyncAbort.sessionExpired;
        report.retryLater++;
        return true;
      case SyncDecisionKind.rateLimited:
        // Stop at once: every further request would be refused too.
        _notBefore = _clock().add(d.retryAfter ?? defaultRateLimitWait);
        report.aborted = SyncAbort.rateLimited;
        report.retryLater++;
        return true;
      case SyncDecisionKind.offline:
        report.aborted = SyncAbort.offline;
        report.retryLater++;
        return true;
      case SyncDecisionKind.retry:
        report.retryLater++;
        return false;
      default:
        return false;
    }
  }

  /// One request per QR generation: POST /gestqr/generate writes the
  /// product's QR value and the QR record in one server transaction, so the
  /// two can no longer end up half sent. Counted as one upload.
  Future<void> _uploadQrGenerations(SyncReport report) async {
    if (_generateUnsupported) return;
    final products = <String, Product>{
      for (final p in await db.getPendingProducts())
        if ((p.prdNo ?? '').isNotEmpty && (p.prdQr ?? '').isNotEmpty) p.prdNo!: p,
    };
    if (products.isEmpty) return;
    // A value waiting with another employee's QR record goes with that
    // record when they log in, not alone now.
    for (final g in await db.getPendingGestQr()) {
      if (products.containsKey(g.gqrPrdNo)) _waitingProducts.add(g.gqrPrdNo!);
    }
    for (final g in await db.getPendingGestQr(usrNo: _scopeUser)) {
      final p = products.remove(g.gqrPrdNo);
      if (p == null) continue; // value already sent: the QR record goes alone
      final qr = p.prdQr!;
      final res = await api.generateQr(g, qr);
      if (res.answered && (res.statusCode == 404 || res.statusCode == 405)) {
        // Older server: this and every later generation use the two requests.
        debugPrint('POST /gestqr/generate not available (HTTP ${res.statusCode}): using the two-request upload');
        _generateUnsupported = true;
        _waitingProducts.clear();
        return;
      }
      var d = classifyUpload(res);
      int? serverNo = _serverGestQrNo(res, g);
      if (d.kind == SyncDecisionKind.synced && serverNo == null) d = _unconfirmed;
      if (d.kind == SyncDecisionKind.conflict) {
        // 409 duplicate: the record already existed and the server stored
        // the QR value anyway. Synchronized if it is the same record.
        final verified = await _verifyGestQrOnServer(g, res);
        if (verified.$1 != null) {
          d = verified.$1!;
          serverNo = verified.$2;
        }
      }

      switch (d.kind) {
        case SyncDecisionKind.synced:
          await db.markGestQrSynced(g, serverNo: serverNo);
          await db.markProductAsUploaded(p.prdNo!, sentQr: qr);
          report.uploaded++;
        case SyncDecisionKind.conflict:
        case SyncDecisionKind.failed:
          final code = d.errorCode ?? SyncErrorCode.rejected;
          await db.markGestQrFailed(g, code, d.message);
          await db.markProductFailed(p, code, d.message);
          report.failed++;
        default:
          final code = d.errorCode ?? SyncErrorCode.server;
          await db.markGestQrRetry(g, code, d.message);
          await db.markProductRetry(p, code, d.message);
          _deferredQr.add(_qrKey(g));
          _deferredProducts.add(p.prdNo!);
          if (_abortOrRetry(d, report)) return;
      }
      await refreshCounts();
    }
  }

  Future<void> _uploadProducts(SyncReport report) async {
    for (final p in await db.getPendingProducts()) {
      final no = p.prdNo;
      final qr = p.prdQr;
      if (no == null || no.isEmpty || qr == null || qr.isEmpty) continue;
      if (_deferredProducts.contains(no) || _waitingProducts.contains(no)) continue;
      final res = await api.uploadProductQr(no, qr);
      var d = classifyUpload(res);
      if (d.kind == SyncDecisionKind.synced && !_confirmsProduct(res, no)) d = _unconfirmed;
      switch (d.kind) {
        case SyncDecisionKind.synced:
          await db.markProductAsUploaded(no, sentQr: qr);
          report.uploaded++;
        case SyncDecisionKind.conflict:
        case SyncDecisionKind.failed:
          await db.markProductFailed(p, d.errorCode ?? SyncErrorCode.rejected, d.message);
          report.failed++;
        default:
          await db.markProductRetry(p, d.errorCode ?? SyncErrorCode.server, d.message);
          if (_abortOrRetry(d, report)) return;
      }
      await refreshCounts();
    }
  }

  Future<void> _uploadGestQr(SyncReport report) async {
    for (final g in await db.getPendingGestQr(usrNo: _scopeUser)) {
      if (_deferredQr.contains(_qrKey(g))) continue;
      final res = await api.uploadGestQr(g);
      var d = classifyUpload(res);
      int? serverNo = _serverGestQrNo(res, g);
      if (d.kind == SyncDecisionKind.synced && serverNo == null) d = _unconfirmed;

      if (d.kind == SyncDecisionKind.conflict) {
        // 409: only "already there" if the server holds the same
        // (emplacement, user, product) record.
        final verified = await _verifyGestQrOnServer(g, res);
        if (verified.$1 != null) {
          d = verified.$1!;
          serverNo = verified.$2;
        }
      }

      switch (d.kind) {
        case SyncDecisionKind.synced:
          await db.markGestQrSynced(g, serverNo: serverNo);
          report.uploaded++;
        case SyncDecisionKind.conflict:
        case SyncDecisionKind.failed:
          await db.markGestQrFailed(g, d.errorCode ?? SyncErrorCode.rejected, d.message);
          report.failed++;
        default:
          await db.markGestQrRetry(g, d.errorCode ?? SyncErrorCode.server, d.message);
          if (_abortOrRetry(d, report)) return;
      }
      await refreshCounts();
    }
  }

  int? _serverGestQrNo(ApiResponse res, GestQr g) {
    final body = res.body;
    if (body is Map && body['data'] is Map) {
      final data = body['data'] as Map;
      if (_sameQrIdentity(data, g)) return (data['gqr_no'] as num?)?.toInt();
    }
    return null;
  }

  bool _sameQrIdentity(Map data, GestQr g) =>
      '${data['gqr_prd_no']}' == '${g.gqrPrdNo}' &&
      (data['gqr_usr_no'] as num?)?.toInt() == g.gqrUsrNo &&
      (data['gqr_lemp_no'] as num?)?.toInt() == g.gqrLempNo;

  /// Returns (decision, serverNo); decision null = keep the original one.
  Future<(SyncDecision?, int?)> _verifyGestQrOnServer(GestQr g, ApiResponse conflict) async {
    final fromBody = _serverGestQrNo(conflict, g);
    if (fromBody != null) return (const SyncDecision(SyncDecisionKind.synced), fromBody);

    // Older servers return no record with the 409: look it up.
    final res = await api.findGestQr(g.gqrLempNo ?? 0, g.gqrUsrNo ?? 0, g.gqrPrdNo ?? '');
    if (res.isSuccess && res.body is List) {
      for (final e in res.body as List) {
        if (e is Map && _sameQrIdentity(e, g)) {
          return (const SyncDecision(SyncDecisionKind.synced), (e['gqr_no'] as num?)?.toInt());
        }
      }
    }
    if (res.isSuccess || (res.answered && res.statusCode == 404)) {
      return (
        const SyncDecision(
          SyncDecisionKind.failed,
          errorCode: SyncErrorCode.conflict,
          message: 'Le serveur signale un doublon introuvable pour ce QR.',
        ),
        null,
      );
    }
    final d = classifyUpload(res);
    return (d.kind == SyncDecisionKind.synced ? null : d, null);
  }

  Future<void> _uploadInventory(SyncReport report) async {
    for (final line in await db.getPendingInvontaies(usrNo: _scopeUser)) {
      if (line.invNo == null) continue;
      if ((line.invUuid ?? '').isEmpty) {
        line.invUuid = newUuid();
        await db.insertOrUpdateInvontaie(line);
      }
      final res = await api.uploadInventory(line);
      var d = classifyUpload(res);
      final server = _serverLine(res);
      if (d.kind == SyncDecisionKind.synced && !_confirmsInventory(res, line)) d = _unconfirmed;

      // A deleted server line is never "the same value", even if the
      // tombstone kept the number this phone is sending.
      if (d.kind == SyncDecisionKind.conflict && server != null && !server.invServerDeleted && _sameValue(line, server)) {
        // The server already holds exactly this value: nothing to resolve.
        d = const SyncDecision(SyncDecisionKind.synced);
      }

      switch (d.kind) {
        case SyncDecisionKind.synced:
          await db.markInvontaieSynced(
            line.invNo!,
            sentClientRev: line.invClientRev,
            serverRev: server?.invRev,
            serverNo: server?.invServerNo,
          );
          report.uploaded++;
        case SyncDecisionKind.conflict:
          await db.markInvontaieFailed(
            line,
            SyncErrorCode.conflict,
            server == null
                ? 'Conflit signalé par le serveur.'
                : server.invServerDeleted
                ? 'Ligne supprimée sur le serveur (votre valeur : ${line.invExp ?? line.invQte}).'
                : 'Valeur serveur : ${server.invExp ?? server.invQte} (révision ${server.invRev}).',
            server: server,
          );
          report.failed++;
          if (server?.invServerDeleted ?? false) report.deletedOnServer++;
        case SyncDecisionKind.failed:
          await db.markInvontaieFailed(line, d.errorCode ?? SyncErrorCode.rejected, d.message);
          report.failed++;
        default:
          await db.markInvontaieRetry(line, d.errorCode ?? SyncErrorCode.server, d.message);
          if (_abortOrRetry(d, report)) return;
      }
      await refreshCounts();
    }
  }

  Invontaie? _serverLine(ApiResponse res) {
    final body = res.body;
    if (body is Map && body['data'] is Map) {
      try {
        return Invontaie.fromServer(Map<String, dynamic>.from(body['data'] as Map));
      } catch (_) {}
    }
    return null;
  }

  bool _sameValue(Invontaie local, Invontaie server) =>
      (local.invQte ?? 0) == (server.invQte ?? 0) && (local.invExp ?? '') == (server.invExp ?? '');

  /// Applies the server change feed for [usrNo], page by page. Each page and
  /// its cursor are stored in one SQLite transaction (DBHelper
  /// .applyInventoryChanges), so the cursor never gets ahead of the data: an
  /// interruption only means the same page is fetched again.
  Future<void> _pullInventoryChanges(SyncReport report, int usrNo) async {
    for (var page = 0; page < feedMaxPagesPerPass; page++) {
      final since = await db.getInventoryCursor(usrNo);
      final res = await api.fetchInventoryChanges(since: since, limit: feedPageSize);
      if (res.answered && res.statusCode == 404) {
        _feedUnsupported = true; // older server: nothing to pull
        return;
      }
      if (!res.isSuccess) {
        final d = classifyUpload(res);
        if (_abortOrRetry(d, report)) return;
        if (d.kind != SyncDecisionKind.retry) report.retryLater++;
        return;
      }
      final body = res.body;
      final List<Invontaie> changes;
      final int next;
      final bool more;
      try {
        if (body is! Map || body['data'] is! List) throw const FormatException('no data');
        changes = (body['data'] as List).map((e) => Invontaie.fromServer(Map<String, dynamic>.from(e as Map))).toList();
        next = (body['next_since'] as num).toInt();
        more = body['has_more'] == true;
        if (next < since) throw const FormatException('cursor went backwards');
      } catch (e) {
        debugPrint('Change feed payload rejected: $e');
        report.retryLater++;
        return; // cursor untouched
      }
      final applied = await db.applyInventoryChanges(usrNo: usrNo, changes: changes, nextSince: next);
      report.downloaded += applied.updated + applied.removed;
      report.deletedOnServer += applied.deletedConflicts;
      if (!more || changes.isEmpty) break;
    }
    _lastPull = _clock();
  }

  // ================= Downloads (refresh) =================

  static const String productsEtagKey = 'products_etag';

  /// Home / QR refresh: uploads pending work first, then downloads QR
  /// records and products (both at the same time) and merges them. A failed
  /// download never touches local data. An unchanged product list is not
  /// downloaded again (ETag / 304).
  Future<RefreshResult> refreshCatalog({required int lempNo, required int usrNo}) async {
    if (autoResolveConflicts) await _retryRefused(usrNo);
    await requestSync(reason: 'before_refresh');
    final requeued = await runExclusive(() async {
      final result = RefreshResult();
      final etag = await db.countProducts() > 0 ? await db.getMeta(productsEtagKey) : null;
      final answers = await Future.wait([api.fetchGestQr(lempNo, usrNo), api.fetchProducts(etag: etag)]);
      final qr = answers[0];
      final prd = answers[1];

      var requeued = 0;
      final parsed = _parseQrList(qr);
      if (parsed != null) {
        requeued = await db.mergeServerGestQr(
          lempNo,
          usrNo,
          parsed.live,
          deletedOnServer: parsed.tombstones ? parsed.deleted : null,
          resendMissing: _qrGenerationEnabled(),
        );
        result.gestQrOk = true;
      } else {
        result.lastFailure = qr;
      }

      if (prd.answered && prd.statusCode == 304) {
        result.productsOk = true; // unchanged since the last download
      } else if (prd.isSuccess && prd.body is List) {
        try {
          final list = (prd.body as List).map((e) => Product.fromJson(Map<String, dynamic>.from(e as Map))).toList();
          await db.mergeServerProducts(list);
          await db.setMeta(productsEtagKey, prd.headers['etag']);
          result.productsOk = true;
        } catch (e) {
          debugPrint('Products payload rejected: $e');
        }
      } else {
        result.lastFailure = prd;
      }

      await refreshCounts();
      return (result, requeued);
    });
    // QR records that vanished from the server go out again now.
    if (requeued.$2 > 0) await requestSync(reason: 'resend_missing');
    return requeued.$1;
  }

  /// Refused records go back to the queue (the cause may be fixed now).
  Future<void> _retryRefused(int usrNo) async {
    if (counts.value.failed == 0) return;
    try {
      await db.retryFailed(usrNo: usrNo);
    } catch (e) {
      debugPrint('retryFailed error: $e');
    }
  }

  ({List<GestQr> live, Set<String> deleted, bool tombstones})? _parseQrList(ApiResponse r) {
    final tombstones = r.headers['x-sync-tombstones'] == '1';
    if (r.isSuccess && r.body is List) {
      try {
        final live = <GestQr>[];
        final deleted = <String>{};
        for (final e in r.body as List) {
          final m = Map<String, dynamic>.from(e as Map);
          if (m['gqr_deleted'] == true || m['gqr_deleted'] == 1) {
            deleted.add('${m['gqr_prd_no']}');
          } else {
            live.add(GestQr.fromJson(m));
          }
        }
        return (live: live, deleted: deleted, tombstones: tombstones);
      } catch (e) {
        debugPrint('GestQr payload rejected: $e');
        return null;
      }
    }
    // Older servers answer 404 "Record not found" for an employee without QR yet.
    final body = r.body;
    if (r.answered && r.statusCode == 404 && body is Map && '${body['message']}'.toLowerCase().contains('not found')) {
      return (live: const <GestQr>[], deleted: const <String>{}, tombstones: false);
    }
    return null;
  }

  /// Inventory screen refresh for one context (user + emplacement + round).
  Future<RefreshResult> refreshInventory({required int usrNo, required int lempNo, required int pntgNo}) async {
    if (autoResolveConflicts) await _retryRefused(usrNo);
    await requestSync(reason: 'before_inventory_refresh');
    final out = await runExclusive(() async {
      final result = RefreshResult();
      var requeued = 0;
      final res = await api.fetchInventory(usrNo: usrNo, lempNo: lempNo, pntgNo: pntgNo);
      if (res.isSuccess && res.body is List) {
        try {
          final lines = (res.body as List).map((e) => Invontaie.fromServer(Map<String, dynamic>.from(e as Map))).toList();
          requeued = await db.mergeServerInventory(
            usrNo: usrNo,
            lempNo: lempNo,
            pntgNo: pntgNo,
            server: lines,
            withTombstones: res.headers['x-sync-tombstones'] == '1',
          );
          result.inventoryOk = true;
        } catch (e) {
          debugPrint('Inventory payload rejected: $e');
        }
      } else {
        result.lastFailure = res;
      }
      await refreshCounts();
      return (result, requeued);
    });
    // Lines that vanished from the server are sent again now.
    if (out.$2 > 0) await requestSync(reason: 'resend_missing');
    return out.$1;
  }

  /// Sync as much as possible before logout / exit; returns what is still
  /// not on the server (pending + needs attention), device-wide.
  Future<SyncCounts> flushBeforeLeaving() async {
    if (await _preflight() == null) {
      await requestSync(reason: 'before_leave', force: true);
    }
    return refreshCounts();
  }
}
