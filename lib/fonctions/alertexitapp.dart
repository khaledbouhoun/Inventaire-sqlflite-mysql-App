import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/color.dart';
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
  confirm ??= await Get.dialog<bool>(
    const _ExitDialog(),
    barrierDismissible: true,
    barrierColor: Colors.black.withValues(alpha: 0.4),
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

class _ExitDialog extends StatelessWidget {
  const _ExitDialog();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColor.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 32),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: AppColor.border),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: const BoxDecoration(
                  color: AppColor.dangerSoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.logout_rounded, color: AppColor.danger, size: 30),
              ),
              const SizedBox(height: 18),
              const Text(
                "Quitter l'application",
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColor.black, fontSize: 19, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              const Text(
                "Voulez-vous vraiment quitter l'application ?",
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColor.textMuted, fontSize: 14.5, height: 1.4),
              ),
              const SizedBox(height: 24),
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
                      child: const Text("Non", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
                      child: const Text("Oui, quitter", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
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
