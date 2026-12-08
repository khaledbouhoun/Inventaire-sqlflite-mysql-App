import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/fonctions/dialog.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/sync/sync_guard.dart';

/// Shows a confirmation dialog before quitting the app.
/// "Non" just closes the dialog; "Oui" exits the app.
/// When unsynchronized data exists, the pending-data warning (with its own
/// cancel button) replaces the simple confirmation.
Future<bool> alertExitApp() async {
  if (Get.isDialogOpen ?? false) return false;

  bool? confirm;
  if (Get.isRegistered<AppController>() && (await Get.find<AppController>().sync.refreshCounts()).unsynced > 0) {
    final decision = await SyncGuard.decideLeave(LeaveAction.exit);
    if (decision == LeaveDecision.cancelled) return false;
    // The warning already asked; if everything was just sent, ask normally.
    if (decision == LeaveDecision.confirmedWithPending) confirm = true;
  }
  confirm ??= await showAppDialog(
    title: "Quitter l'application ?",
    type: DialogType.error,
    icon: Icons.logout_rounded,
    confirmLabel: 'Quitter',
    cancelLabel: 'Annuler',
    destructive: true,
  );

  if (confirm == true) {
    if (Platform.isAndroid || Platform.isIOS) {
      await SystemNavigator.pop();
    } else {
      exit(0);
    }
    return true;
  }
  return false;
}
