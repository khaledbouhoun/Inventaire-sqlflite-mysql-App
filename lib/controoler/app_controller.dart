import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/constant/app_config.dart';
import 'package:invontaire_local/constant/linkapi.dart';
import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/fonctions/dialog.dart';
import 'package:invontaire_local/main.dart';
import 'package:invontaire_local/sync/sync_api.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/sync/sync_service.dart';
import 'package:invontaire_local/view/screen/login.dart';

/// What the API answered to the last probe / request.
enum ServerStatus {
  /// Answered normally.
  ok,

  /// Reachable, but refuses the API key (HTTP 401/403) — NOT "offline".
  unauthorized,

  /// The APK was built without API_KEY.
  notConfigured,

  /// Reachable, but failing (HTTP 5xx).
  serverError,

  /// No answer (no network, DNS, timeout).
  unreachable,
}

/// Connectivity monitoring + app lifecycle. Synchronization itself is done
/// by [SyncService]; this controller tells it when to run.
class AppController extends GetxController with WidgetsBindingObserver {
  final Connectivity _connectivity = Connectivity();
  late DBHelper dbHelper;
  late SyncService sync;
  final Completer<void> _dbReady = Completer<void>();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  /// Re-probes the server while offline. The OS only emits a connectivity event
  /// when a network interface changes, so if the first probe fails transiently
  /// (e.g. right after a fresh install, before the system has finished granting
  /// the new app network access) nothing else would ever flip us back online.
  Timer? _retryTimer;
  int _retryAttempt = 0;
  static const List<int> _retryBackoffSeconds = [2, 4, 8, 10, 30, 60];

  /// Server probe timeout (generous for slow networks).
  static const Duration probeTimeout = Duration(seconds: 10);

  /// Consecutive failed probes needed before showing "Hors ligne".
  static const int _failThreshold = 2;
  int _failCount = 0;

  /// A successful probe is trusted for this long (avoids probing before every request).
  static const Duration _okCacheDuration = Duration(seconds: 15);
  DateTime? _lastOk;

  static const String _lastSyncKey = 'last_successful_sync';
  static const String _clientModeKey = 'client_mode';

  /// Client type set by the administrator (Windows app > Paramètres):
  /// "qr" = employees generate QR labels; "barcode" = products already carry
  /// a barcode, QR generation is hidden. Kept in SharedPreferences so the
  /// choice applies offline; "qr" until the server said otherwise.
  final RxString clientMode = 'qr'.obs;
  bool get qrGenerationEnabled => clientMode.value != 'barcode';
  bool get barcodeMode => clientMode.value == 'barcode';

  /// True when the server answered successfully in the last few seconds.
  bool get recentlyOnline => isOnline.value && _lastOk != null && DateTime.now().difference(_lastOk!) < _okCacheDuration;

  /// Server reachable (it may still refuse the API key: see [serverStatus]).
  RxBool isOnline = true.obs;

  /// Incremented each time the server becomes reachable again after being
  /// unreachable: open pages listen to it to upload and refresh by themselves.
  final RxInt backOnline = 0.obs;
  final Rx<ServerStatus> serverStatus = (AppConfig.isApiKeyConfigured ? ServerStatus.ok : ServerStatus.notConfigured).obs;

  // Kept for existing widgets; mirror SyncService state.
  RxBool get isUploading => sync.isSyncing;
  RxInt countGestQr = 0.obs;
  RxInt countInvontaies = 0.obs;
  RxInt countFailed = 0.obs;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    dbHelper = DBHelper();
    sync = Get.put(
      SyncService(
        db: dbHelper,
        api: HttpSyncApi(Get.find<Crud>()),
        canReachServer: verifyOnline,
        preflight: _syncPreflight,
        onLastSuccess: _saveLastSync,
        // Only the logged-in employee's records are sent with their token.
        currentUserNo: () => SessionManager.instance.currentUserNo,
        // No review screen: conflicts keep the phone's value, refusals are retried.
        autoResolveConflicts: true,
        qrGenerationEnabled: () => qrGenerationEnabled,
      ),
      permanent: true,
    );
    final prefs = Get.isRegistered<MyServices>() ? Get.find<MyServices>().sharedPreferences : null;
    final saved = prefs?.getString(_lastSyncKey);
    if (saved != null) sync.lastSuccess.value = DateTime.tryParse(saved);
    clientMode.value = prefs?.getString(_clientModeKey) == 'barcode' ? 'barcode' : 'qr';
    ever<SyncCounts>(sync.counts, (c) {
      countGestQr.value = c.pendingQr + c.pendingProducts;
      countInvontaies.value = c.pendingInventory;
      countFailed.value = c.failed;
    });
    ever<bool>(sync.sessionExpired, (expired) {
      if (expired) onSessionRejected();
    });
    _initDB();
    _initConnectivityListener();
  }

  bool _sessionDialogShown = false;

  /// The server refused the employee's token (expired / revoked). Local data
  /// is kept; the employee is asked to log in again.
  void onSessionRejected() {
    sync.sessionExpired.value = true;
    if (_sessionDialogShown || Get.context == null) return;
    _sessionDialogShown = true;
    showAppDialog(
      title: 'Session expirée',
      message: 'Vos saisies restent sur le téléphone.',
      type: DialogType.warning,
      icon: Icons.lock_clock_outlined,
      confirmLabel: 'Se reconnecter',
      cancelLabel: 'Plus tard',
      dismissible: false,
    ).then((relogin) async {
      _sessionDialogShown = false;
      if (relogin == true) {
        await SessionManager.instance.end();
        Get.offAll(() => const Login());
      }
    });
  }

  /// Logout: revokes the token on the server when reachable (best effort),
  /// then forgets it. Local data, pending records included, is kept.
  Future<void> endSession() async {
    if (SessionManager.instance.hasValidToken) {
      try {
        await Get.find<Crud>().post(AppLink.logout, const {}).timeout(const Duration(seconds: 5));
      } catch (_) {}
    }
    await SessionManager.instance.end();
  }

  /// Tells the sync queue whether it may send, and if not, why.
  Future<SyncAbort?> _syncPreflight() async {
    if (await verifyOnline()) return null;
    final s = serverStatus.value;
    return (s == ServerStatus.unauthorized || s == ServerStatus.notConfigured) ? SyncAbort.unauthorized : SyncAbort.offline;
  }

  void _saveLastSync(DateTime t) {
    if (Get.isRegistered<MyServices>()) {
      Get.find<MyServices>().sharedPreferences.setString(_lastSyncKey, t.toIso8601String());
    }
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySub?.cancel();
    _retryTimer?.cancel();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Back in the foreground: re-check the server and send pending work.
      refreshPendingCounts();
      verifyOnline().then((online) {
        if (online) sync.requestSync(reason: 'app_resumed');
      });
    }
  }

  /// ------------------- Initialize Database -------------------
  Future<void> _initDB() async {
    await dbHelper.database;
    if (!_dbReady.isCompleted) _dbReady.complete();
    debugPrint("Database opened");
    await refreshPendingCounts();
    // Pending work from a previous session is sent at startup.
    sync.requestSync(reason: 'startup');
  }

  Future<void> get ready => _dbReady.future;

  /// ------------------- Pending counters (always from SQLite, works offline) -------------------
  Future<void> refreshPendingCounts() async {
    await _dbReady.future;
    await sync.refreshCounts();
  }

  /// ------------------- Connectivity Listener -------------------
  Future<void> _initConnectivityListener() async {
    try {
      final status = await _connectivity.checkConnectivity();
      await _updateConnectivityStatus(status);
      _connectivitySub = _connectivity.onConnectivityChanged.listen(_updateConnectivityStatus);
    } catch (e) {
      debugPrint('Connectivity monitoring unavailable: $e');
    }
  }

  bool _hasNetwork(List<ConnectivityResult> status) {
    // Any interface other than `none` (wifi, ethernet, mobile, vpn, other...) counts as a network.
    return !(status.isEmpty || status.every((s) => s == ConnectivityResult.none));
  }

  Future<void> _updateConnectivityStatus(List<ConnectivityResult> status) async {
    if (!_hasNetwork(status)) {
      // No network at all: go offline immediately, no HTTP probe needed.
      _failCount = _failThreshold;
      _setOnline(false);
      return;
    }
    _applyProbe(await probeServer());
  }

  /// Applies a new online state; triggers a sync when coming back online.
  void _setOnline(bool nowOnline) {
    if (nowOnline) {
      _cancelRetry();
    } else {
      _scheduleRetry();
    }
    if (isOnline.value == nowOnline) return;
    isOnline.value = nowOnline;
    debugPrint('Connectivity changed: $nowOnline');
    if (nowOnline) {
      sync.onConnectivityRestored();
      backOnline.value++;
    } else {
      debugPrint('Offline mode: sync paused, data kept locally.');
    }
  }

  void _scheduleRetry() {
    if (_retryTimer?.isActive ?? false) return;
    final secs = _retryBackoffSeconds[_retryAttempt.clamp(0, _retryBackoffSeconds.length - 1)];
    _retryAttempt++;
    _retryTimer = Timer(Duration(seconds: secs), () {
      _retryTimer = null;
      verifyOnline(); // reschedules itself via _setOnline(false) if still offline
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
  }

  /// Re-checks real connectivity (network + HTTP). Returns true only when the
  /// server is reachable AND accepts the API key (requests can succeed).
  Future<bool> verifyOnline() async {
    if (!AppConfig.isApiKeyConfigured) {
      serverStatus.value = ServerStatus.notConfigured;
      return false;
    }
    try {
      final status = await _connectivity.checkConnectivity();
      if (!_hasNetwork(status)) {
        _failCount = _failThreshold;
        _setOnline(false);
        return false;
      }
    } catch (_) {
      // Plugin unavailable: rely on the HTTP probe.
    }
    if (recentlyOnline && serverStatus.value == ServerStatus.ok) return true;
    final result = await probeServer();
    _applyProbe(result);
    return result == ServerStatus.ok;
  }

  /// ------------------- Probe the API (GET /test) -------------------
  Future<ServerStatus> probeServer() async {
    if (!AppConfig.isApiKeyConfigured) return ServerStatus.notConfigured;
    try {
      final response = await http.get(Uri.parse(AppLink.test), headers: Crud.requestHeaders).timeout(probeTimeout);
      if (response.statusCode == 200) return ServerStatus.ok;
      if (response.statusCode == 401 || response.statusCode == 403) return ServerStatus.unauthorized;
      return ServerStatus.serverError;
    } catch (e) {
      debugPrint('Server unreachable: $e');
      return ServerStatus.unreachable;
    }
  }

  /// Kept for older call sites: true when the API answered the probe.
  Future<bool> hasInternet() async => (await probeServer()) == ServerStatus.ok;

  void _applyProbe(ServerStatus s) {
    switch (s) {
      case ServerStatus.ok:
        serverStatus.value = ServerStatus.ok;
        markOnline();
        sync.onApiKeyAccepted();
      case ServerStatus.unauthorized:
        // The server answered: we are online, the configuration is wrong.
        serverStatus.value = ServerStatus.unauthorized;
        _failCount = 0;
        _setOnline(true);
      case ServerStatus.notConfigured:
        serverStatus.value = ServerStatus.notConfigured;
      case ServerStatus.serverError:
        serverStatus.value = ServerStatus.serverError;
        markOffline();
      case ServerStatus.unreachable:
        serverStatus.value = ServerStatus.unreachable;
        markOffline();
    }
  }

  /// Every HTTP outcome from [Crud] updates the connection state.
  void reportResponse(ApiResponse r) {
    if (r.failure == ApiFailure.missingApiKey) {
      serverStatus.value = ServerStatus.notConfigured;
      return;
    }
    if (r.isConnectivityFailure) {
      markOffline();
      return;
    }
    if (r.isApiKeyRejected) {
      serverStatus.value = ServerStatus.unauthorized;
      _failCount = 0;
      _setOnline(true);
      return;
    }
    if (r.statusCode >= 200 && r.statusCode < 500) {
      if (serverStatus.value != ServerStatus.ok) serverStatus.value = ServerStatus.ok;
      markOnline();
    }
  }

  /// To be called when a server request succeeds (server proven reachable).
  void markOnline() {
    _failCount = 0;
    _lastOk = DateTime.now();
    _setOnline(true);
  }

  /// To be called when an HTTP request fails or times out.
  /// A single failure only schedules a quick re-check; the badge turns red
  /// after [_failThreshold] consecutive failures.
  void markOffline() {
    _lastOk = null;
    _failCount++;
    if (_failCount >= _failThreshold) {
      _setOnline(false);
    } else {
      _scheduleRetry();
    }
  }

  /// ------------------- Sync entry points (delegate to SyncService) -------------------
  Future<void> syncPendingData() async {
    await sync.requestSync(reason: 'manual');
  }

  /// Uploads pending rows. Returns how many were accepted.
  Future<int> syncPendingInvontaies() async => (await sync.requestSync(reason: 'inventory')).uploaded;

  /// Reads the client type from the server (GET /api/settings). An older
  /// server without this endpoint, or no answer, keeps the stored value.
  Future<void> refreshClientMode() async {
    try {
      final res = await Get.find<Crud>().get(AppLink.settings);
      if (!res.isSuccess || res.body is! Map) return;
      final mode = (res.body as Map)['client_mode'] == 'barcode' ? 'barcode' : 'qr';
      clientMode.value = mode;
      if (Get.isRegistered<MyServices>()) {
        await Get.find<MyServices>().sharedPreferences.setString(_clientModeKey, mode);
      }
    } catch (e) {
      debugPrint('Client mode refresh failed: $e');
    }
  }

  Map<String, String> removeQtyFromName(String name) {
    String qtyText = "";
    String cleanName = name;

    final qtyRegex = RegExp(r'/\s*Qte\s*[:=]?\s*(\d+)\s*$', caseSensitive: false);
    final match = qtyRegex.firstMatch(name);
    if (match != null) {
      qtyText = match.group(0) ?? "";
      // Extract clean name without modifying the original
      cleanName = name.replaceAll(qtyRegex, '').trim();
    }
    return {'qtyText': qtyText, 'cleanName': cleanName};
  }
}
