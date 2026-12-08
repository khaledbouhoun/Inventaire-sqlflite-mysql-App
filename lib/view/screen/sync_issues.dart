import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

/// Records the server refused ("needs attention"). They are never deleted
/// automatically: the employee retries them or resolves the conflict.
class SyncIssuesPage extends StatefulWidget {
  const SyncIssuesPage({super.key});

  @override
  State<SyncIssuesPage> createState() => _SyncIssuesPageState();
}

class _SyncIssuesPageState extends State<SyncIssuesPage> {
  final AppController app = Get.find<AppController>();
  List<Invontaie> _inventory = [];
  List<ConflictHistoryEntry> _history = [];
  List<GestQr> _qr = [];
  List<Product> _products = [];
  Map<String, String> _names = {};
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Only the logged-in employee's records are shown and resolvable.
  int? get _usrNo => SessionManager.instance.currentUserNo;

  Future<void> _load() async {
    final db = app.dbHelper;
    final usrNo = _usrNo;
    final failedInv = usrNo == null ? <Invontaie>[] : await db.getFailedInvontaies(usrNo: usrNo);
    final history = usrNo == null ? <ConflictHistoryEntry>[] : await db.getConflictHistory(usrNo: usrNo, limit: 30);
    final allQr = await db.getallgestqr();
    final products = await db.getAllProducts();
    if (!mounted) return;
    setState(() {
      _inventory = failedInv;
      _history = history;
      _qr = allQr.where((q) => q.isUploaded == SyncState.failed && q.gqrUsrNo == usrNo).toList();
      _products = products.where((p) => p.uploaded == SyncState.failed).toList();
      _names = {for (final p in products) if (p.prdNo != null) p.prdNo!: cleanDesignation(p.prdNom)};
      _loading = false;
    });
    await app.refreshPendingCounts();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
      if (await app.verifyOnline()) await app.sync.requestSync(reason: 'issues_screen', force: true);
    } finally {
      await _load();
      if (mounted) setState(() => _busy = false);
    }
  }

  String _name(String? prdNo) => (_names[prdNo] ?? '').isEmpty ? (prdNo ?? 'Article') : _names[prdNo]!;

  @override
  Widget build(BuildContext context) {
    final empty = _inventory.isEmpty && _qr.isEmpty && _products.isEmpty;
    final retryable = _qr.length + _products.length + _inventory.where((i) => i.syncErrorCode != SyncErrorCode.conflict).length;
    return Scaffold(
      backgroundColor: AppColor.background,
      appBar: AppBar(
        toolbarHeight: 64,
        leading: AppBackButton(onPressed: () => Get.back()),
        leadingWidth: 60,
        title: const AppBarTitle(title: 'Éléments à vérifier', subtitle: 'Refusés par le serveur'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(strokeWidth: 2.5))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  if (_busy) const LinearProgressIndicator(minHeight: 2),
                  if (empty)
                    const AppCard(
                      child: EmptyState(
                        icon: Icons.cloud_done_outlined,
                        title: 'Aucun élément à vérifier',
                        subtitle: 'Toutes les données refusées ont été traitées.',
                      ),
                    ),
                  if (retryable > 0) ...[
                    AppCard(
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${formatFrNumber(retryable)} élément(s) peuvent être renvoyés '
                              '(par exemple après correction sur le serveur).',
                              style: AppText.muted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: _busy ? null : () => _run(() => app.dbHelper.retryFailed(usrNo: _usrNo)),
                            child: const Text('Réessayer'),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  for (final line in _inventory) _inventoryTile(line),
                  for (final q in _qr)
                    _issueTile(
                      title: 'QR — ${_name(q.gqrPrdNo)}',
                      code: q.gqrPrdNo,
                      reason: syncErrorLabel(q.syncErrorCode),
                      detail: q.syncError,
                    ),
                  for (final p in _products)
                    _issueTile(
                      title: 'QR article — ${_name(p.prdNo)}',
                      code: p.prdNo,
                      reason: syncErrorLabel(p.syncErrorCode),
                      detail: p.syncError,
                    ),
                  if (_history.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text('Historique des conflits résolus', style: AppText.heading),
                    const SizedBox(height: 8),
                    for (final h in _history) _historyTile(h),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _issueTile({required String title, String? code, required String reason, String? detail, Widget? actions}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        borderColor: AppColor.dangerSoft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if ((code ?? '').isNotEmpty) ...[CodeBadge(code!), const SizedBox(height: 6)],
            Text(title, style: AppText.heading, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 6),
            Text(reason, style: AppText.body.copyWith(color: AppColor.danger, fontWeight: FontWeight.w600)),
            if ((detail ?? '').isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(detail!, style: AppText.muted.copyWith(fontSize: 12)),
            ],
            if (actions != null) ...[const SizedBox(height: 10), actions],
          ],
        ),
      ),
    );
  }

  static String _value(String? exp, double? qte) {
    final q = qte == null ? '?' : formatFrNumber(qte);
    if ((exp ?? '').isEmpty || exp == q) return q;
    return '$exp = $q';
  }

  static String _date(DateTime? d) => d == null ? 'inconnue' : DateFormat('dd/MM/yyyy HH:mm').format(d.toLocal());

  Widget _inventoryTile(Invontaie line) {
    final conflict = line.syncErrorCode == SyncErrorCode.conflict;
    final deleted = conflict && line.invServerDeleted;
    final context = [line.invLempNom, line.invPntgNom].whereType<String>().where((s) => s.isNotEmpty).join(' / ');
    final mine = _value(line.invExp, line.invQte);
    final hasServer = line.invServerRev != null && (line.invServerQte != null || line.invServerExp != null);
    final theirs = hasServer ? _value(line.invServerExp, line.invServerQte) : null;
    return _issueTile(
      title: 'Inventaire — ${_name(line.invPrdNo)}',
      code: line.invPrdNo,
      reason: deleted ? 'Ligne supprimée sur le serveur : votre saisie n\'a pas été envoyée.' : syncErrorLabel(line.syncErrorCode),
      detail: [
        if (context.isNotEmpty) context,
        if (conflict) 'Votre saisie : $mine',
        if (conflict && deleted)
          'Ligne supprimée sur le serveur${line.invServerUpdatedAt == null ? '' : ' le ${_date(line.invServerUpdatedAt)}'}.',
        if (conflict && !deleted && theirs != null)
          'Serveur : $theirs  (révision ${line.invServerRev}, modifiée le ${_date(line.invServerUpdatedAt)})',
        if (conflict && line.invServerCorrected) 'Valeur corrigée par un administrateur.',
        if (!conflict && (line.syncError ?? '').isNotEmpty) line.syncError!,
      ].join('\n'),
      actions: conflict
          ? Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (deleted) ...[
                  OutlinedButton(
                    onPressed: _busy ? null : () => _confirmAcceptDeletion(line, mine),
                    child: const Text('Accepter la suppression'),
                  ),
                  ElevatedButton(
                    onPressed: _busy ? null : () => _confirmRestoreOnServer(line, mine),
                    child: const Text('Rétablir avec ma valeur'),
                  ),
                ] else ...[
                  OutlinedButton(
                    onPressed: _busy || theirs == null ? null : () => _confirmTakeServer(line, mine, theirs),
                    child: const Text('Garder la valeur du serveur'),
                  ),
                  ElevatedButton(
                    onPressed: _busy ? null : () => _confirmKeepMine(line, mine, theirs),
                    child: const Text('Envoyer ma valeur'),
                  ),
                ],
              ],
            )
          : null,
    );
  }

  Widget _historyTile(ConflictHistoryEntry h) {
    final took = h.action == ConflictHistoryEntry.tookServer;
    final context = [h.lempNom, h.pntgNom].whereType<String>().where((s) => s.isNotEmpty).join(' / ');
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if ((h.prdNo ?? '').isNotEmpty) ...[CodeBadge(h.prdNo!), const SizedBox(height: 6)],
            Text(_name(h.prdNo), style: AppText.heading, maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 4),
            Text(
              [
                if (context.isNotEmpty) context,
                took
                    ? (h.keptExp == null && h.keptQte == null
                          ? 'Suppression acceptée le ${_date(h.createdAt)}'
                          : 'Valeur du serveur gardée le ${_date(h.createdAt)}')
                    : 'Votre valeur envoyée le ${_date(h.createdAt)}',
                took ? 'Votre saisie mise de côté : ${_value(h.discardedExp, h.discardedQte)}' : 'Valeur serveur remplacée : ${_value(h.discardedExp, h.discardedQte)}',
                if (h.restoredAt != null) 'Restaurée le ${_date(h.restoredAt)}',
              ].join('\n'),
              style: AppText.muted.copyWith(fontSize: 12),
            ),
            if (h.restorable) ...[
              const SizedBox(height: 8),
              OutlinedButton(onPressed: _busy ? null : () => _confirmRestore(h), child: const Text('Restaurer ma saisie')),
            ],
          ],
        ),
      ),
    );
  }

  Future<bool> _confirm(String title, String body, String action) async {
    final ok = await Get.dialog<bool>(
      AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Get.back(result: true), child: Text(action)),
        ],
      ),
    );
    return ok == true;
  }

  /// Applies a guarded resolution: it only happens if the line is still
  /// exactly what this screen showed (local edit counter + server revision).
  Future<void> _resolve(Future<ConflictResolution> Function(int usrNo) action) async {
    final usrNo = _usrNo;
    if (usrNo == null) return;
    ConflictResolution? result;
    await _run(() async => result = await action(usrNo));
    if (result == ConflictResolution.stale) {
      Get.snackbar('Conflit modifié', 'Les valeurs ont changé depuis l\'affichage : vérifiez-les à nouveau.');
    } else if (result == ConflictResolution.forbidden || result == ConflictResolution.notFound) {
      Get.snackbar('Action impossible', 'Cette saisie n\'est plus disponible pour votre compte.');
    }
  }

  Future<void> _confirmTakeServer(Invontaie line, String mine, String theirs) async {
    final ok = await _confirm(
      'Garder la valeur du serveur ?',
      'Votre saisie ($mine) sera remplacée sur ce téléphone par la valeur du serveur ($theirs).\n\n'
          'Votre saisie est conservée dans l\'historique et pourra être restaurée.',
      'Garder le serveur',
    );
    if (!ok) return;
    await _resolve(
      (usrNo) => app.dbHelper.resolveConflictTakeServer(
        line.invNo!,
        expectedClientRev: line.invClientRev,
        expectedServerRev: line.invServerRev,
        usrNo: usrNo,
      ),
    );
  }

  Future<void> _confirmKeepMine(Invontaie line, String mine, String? theirs) async {
    final ok = await _confirm(
      'Remplacer la valeur du serveur ?',
      'La valeur du serveur${theirs == null ? '' : ' ($theirs)'} sera remplacée par votre saisie ($mine).'
          '${line.invServerCorrected ? '\n\nAttention : la valeur du serveur a été corrigée par un administrateur.' : ''}',
      'Remplacer',
    );
    if (!ok) return;
    await _resolve(
      (usrNo) => app.dbHelper.resolveConflictKeepLocal(
        line.invNo!,
        expectedClientRev: line.invClientRev,
        expectedServerRev: line.invServerRev,
        usrNo: usrNo,
      ),
    );
  }

  Future<void> _confirmAcceptDeletion(Invontaie line, String mine) async {
    final ok = await _confirm(
      'Accepter la suppression ?',
      'Cette ligne a été supprimée sur le serveur. Votre saisie ($mine) sera retirée de ce téléphone.\n\n'
          'Elle est conservée dans l\'historique et pourra être restaurée.',
      'Accepter',
    );
    if (!ok) return;
    await _resolve(
      (usrNo) => app.dbHelper.resolveConflictTakeServer(
        line.invNo!,
        expectedClientRev: line.invClientRev,
        expectedServerRev: line.invServerRev,
        usrNo: usrNo,
      ),
    );
  }

  Future<void> _confirmRestoreOnServer(Invontaie line, String mine) async {
    final ok = await _confirm(
      'Rétablir la ligne ?',
      'Cette ligne a été supprimée sur le serveur. Elle sera rétablie avec votre saisie ($mine).',
      'Rétablir',
    );
    if (!ok) return;
    await _resolve(
      (usrNo) => app.dbHelper.resolveConflictKeepLocal(
        line.invNo!,
        expectedClientRev: line.invClientRev,
        expectedServerRev: line.invServerRev,
        usrNo: usrNo,
      ),
    );
  }

  Future<void> _confirmRestore(ConflictHistoryEntry h) async {
    final ok = await _confirm(
      'Restaurer votre saisie ?',
      'Votre saisie ${_value(h.discardedExp, h.discardedQte)} redeviendra la valeur de ce téléphone et sera envoyée au serveur.',
      'Restaurer',
    );
    if (!ok) return;
    await _resolve((usrNo) => app.dbHelper.restoreFromHistory(h.id, usrNo: usrNo));
  }
}
