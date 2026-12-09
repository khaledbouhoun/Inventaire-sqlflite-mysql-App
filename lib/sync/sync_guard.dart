import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/fonctions/navigation.dart';
import 'package:invontaire_local/fonctions/dialog.dart';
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
    final proceed = await showAppDialog(
      title: 'Données non envoyées',
      message: pendingWarningMessage(counts, action),
      type: DialogType.warning,
      icon: Icons.cloud_upload_outlined,
      confirmLabel: action == LeaveAction.logout ? 'Se déconnecter' : 'Quitter',
      cancelLabel: 'Rester',
      destructive: true,
      dismissible: false,
    );
    return proceed == true ? LeaveDecision.confirmedWithPending : LeaveDecision.cancelled;
  }

  /// Returns true when the action may proceed.
  static Future<bool> confirmLeave(LeaveAction action) async => (await decideLeave(action)) != LeaveDecision.cancelled;

  static Future<T> _withProgress<T>(Future<T> work) async {
    showBusyDialog('Envoi en cours…');
    try {
      return await work;
    } finally {
      if (Get.isDialogOpen ?? false) closeRoute();
    }
  }
}

/// Text of the warning, also used by tests.
String pendingWarningMessage(SyncCounts c, LeaveAction action) {
  final n = c.unsynced;
  final what = n == 1 ? '1 élément n\'est pas encore envoyé.' : '${formatFrNumber(n)} éléments ne sont pas encore envoyés.';
  return '$what Ils restent sur ce téléphone et partiront à la prochaine connexion.';
}
