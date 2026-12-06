import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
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

  Future<void> _load() async {
    final db = app.dbHelper;
    final failedInv = await db.getFailedInvontaies();
    final allQr = await db.getallgestqr();
    final products = await db.getAllProducts();
    if (!mounted) return;
    setState(() {
      _inventory = failedInv;
      _qr = allQr.where((q) => q.isUploaded == SyncState.failed).toList();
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
                          ElevatedButton(onPressed: _busy ? null : () => _run(app.dbHelper.retryFailed), child: const Text('Réessayer')),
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

  Widget _inventoryTile(Invontaie line) {
    final conflict = line.syncErrorCode == SyncErrorCode.conflict;
    final context = [line.invLempNom, line.invPntgNom].whereType<String>().where((s) => s.isNotEmpty).join(' / ');
    final mine = line.invExp ?? formatFrNumber(line.invQte);
    final theirs = line.invServerExp ?? (line.invServerQte == null ? null : formatFrNumber(line.invServerQte));
    return _issueTile(
      title: 'Inventaire — ${_name(line.invPrdNo)}',
      code: line.invPrdNo,
      reason: syncErrorLabel(line.syncErrorCode),
      detail: [
        if (context.isNotEmpty) context,
        if (conflict) 'Votre saisie : $mine${theirs == null ? '' : '   •   Serveur : $theirs'}',
        if (!conflict && (line.syncError ?? '').isNotEmpty) line.syncError!,
      ].join('\n'),
      actions: conflict
          ? Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy || theirs == null ? null : () => _run(() => app.dbHelper.resolveConflictTakeServer(line)),
                  child: const Text('Garder la valeur du serveur'),
                ),
                ElevatedButton(
                  onPressed: _busy ? null : () => _confirmKeepMine(line, mine, theirs),
                  child: const Text('Envoyer ma valeur'),
                ),
              ],
            )
          : null,
    );
  }

  Future<void> _confirmKeepMine(Invontaie line, String mine, String? theirs) async {
    final ok = await Get.dialog<bool>(
      AlertDialog(
        title: const Text('Remplacer la valeur du serveur ?'),
        content: Text('La valeur du serveur${theirs == null ? '' : ' ($theirs)'} sera remplacée par votre saisie ($mine).'),
        actions: [
          TextButton(onPressed: () => Get.back(result: false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Get.back(result: true), child: const Text('Remplacer')),
        ],
      ),
    );
    if (ok == true) await _run(() => app.dbHelper.resolveConflictKeepLocal(line));
  }
}
