import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

enum LeaveAction { logout, exit }

enum LeaveDecision {
  /// Nothing unsynchronized (possibly after sending it now).
  allSynced,

  /// Unsynchronized data remains and the employee chose to continue.
  confirmedWithPending,

  /// The employee cancelled.
  cancelled,
}

/// Protects unsynchronized work before logout / exit:
///  1. count what is not on the server yet (whole device);
///  2. if online, try to send it;
///  3. count again; if anything remains, explain the risk and let the
///     employee cancel.
class SyncGuard {
  SyncGuard._();

  static Future<LeaveDecision> decideLeave(LeaveAction action) async {
    if (!Get.isRegistered<AppController>()) return LeaveDecision.allSynced;
    final app = Get.find<AppController>();
    var counts = await app.sync.refreshCounts();
    if (counts.unsynced > 0) {
      counts = await _withProgress(app.sync.flushBeforeLeaving());
    }
    if (counts.unsynced == 0) return LeaveDecision.allSynced;
    final proceed = await Get.dialog<bool>(_PendingWarningDialog(counts: counts, action: action), barrierDismissible: false);
    return proceed == true ? LeaveDecision.confirmedWithPending : LeaveDecision.cancelled;
  }

  /// Returns true when the action may proceed.
  static Future<bool> confirmLeave(LeaveAction action) async => (await decideLeave(action)) != LeaveDecision.cancelled;

  static Future<T> _withProgress<T>(Future<T> work) async {
    Get.dialog(const _SyncingDialog(), barrierDismissible: false);
    try {
      return await work;
    } finally {
      if (Get.isDialogOpen ?? false) Get.back();
    }
  }
}

class _SyncingDialog extends StatelessWidget {
  const _SyncingDialog();

  @override
  Widget build(BuildContext context) {
    return const PopScope(
      canPop: false,
      child: Dialog(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Row(
            children: [
              SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.5)),
              SizedBox(width: 16),
              Expanded(child: Text('Envoi des données en attente…', style: TextStyle(fontWeight: FontWeight.w600))),
            ],
          ),
        ),
      ),
    );
  }
}

/// Text of the warning, also used by tests.
String pendingWarningMessage(SyncCounts c, LeaveAction action) {
  final parts = <String>[
    if (c.pendingInventory > 0) '${formatFrNumber(c.pendingInventory)} saisie(s) d\'inventaire en attente',
    if (c.pendingQr > 0 || c.pendingProducts > 0) '${formatFrNumber(c.pendingQr + c.pendingProducts)} QR en attente',
    if (c.failed > 0) '${formatFrNumber(c.failed)} élément(s) refusé(s) à vérifier',
  ];
  final verb = action == LeaveAction.logout ? 'vous déconnecter' : 'quitter';
  return '${parts.join('\n')}\n\n'
      'Ces données ne sont pas encore sur le serveur. Elles restent enregistrées sur ce téléphone '
      '${action == LeaveAction.logout ? 'et seront envoyées automatiquement quand le même employé se reconnectera sur ce téléphone' : 'et seront envoyées automatiquement à la prochaine ouverture de l\'application'} '
      '(avec une connexion au serveur).\n\n'
      'Attention : elles seront définitivement perdues si les données de l\'application sont effacées '
      'ou si l\'application est désinstallée.\n\nVoulez-vous vraiment $verb ?';
}

class _PendingWarningDialog extends StatelessWidget {
  final SyncCounts counts;
  final LeaveAction action;
  const _PendingWarningDialog({required this.counts, required this.action});

  @override
  Widget build(BuildContext context) {
    final confirmLabel = action == LeaveAction.logout ? 'Se déconnecter' : 'Quitter';
    return Dialog(
      backgroundColor: AppColor.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColor.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: const BoxDecoration(color: AppColor.warningSoft, shape: BoxShape.circle),
                child: const Icon(Icons.cloud_upload_outlined, color: AppColor.warning, size: 30),
              ),
              const SizedBox(height: 16),
              const Text(
                'Données non synchronisées',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColor.black, fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Text(
                    pendingWarningMessage(counts, action),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppColor.textMuted, fontSize: 14, height: 1.4),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Get.back(result: false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppColor.black,
                        side: const BorderSide(color: AppColor.grey2),
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: const Text('Annuler', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Get.back(result: true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColor.danger,
                        foregroundColor: AppColor.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Text(confirmLabel, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
