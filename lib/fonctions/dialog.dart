import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/fonctions/navigation.dart';
import 'package:invontaire_local/constant/color.dart';

enum DialogType { success, error, warning, info }

enum SnackType { success, error, warning, info }

class _Tone {
  final Color fg;
  final Color bg;
  final IconData icon;
  const _Tone(this.fg, this.bg, this.icon);
}

_Tone _toneOf(DialogType type) {
  switch (type) {
    case DialogType.success:
      return const _Tone(AppColor.success, AppColor.successSoft, Icons.check_rounded);
    case DialogType.error:
      return const _Tone(AppColor.danger, AppColor.dangerSoft, Icons.close_rounded);
    case DialogType.warning:
      return const _Tone(AppColor.warning, AppColor.warningSoft, Icons.priority_high_rounded);
    case DialogType.info:
      return const _Tone(AppColor.primaryColor, AppColor.primarySoft, Icons.info_outline_rounded);
  }
}

/// The app's single dialog: icon, short title, one or two lines of text,
/// one main button (and an optional "cancel" text button).
///
/// Returns true when the main button is pressed, false for cancel, null
/// when dismissed.
Future<bool?> showAppDialog({
  required String title,
  String? message,
  DialogType type = DialogType.info,
  IconData? icon,
  String confirmLabel = 'OK',
  String? cancelLabel,
  bool destructive = false,
  bool dismissible = true,
}) {
  final tone = _toneOf(type);
  return Get.dialog<bool>(
    _AppDialog(
      title: title,
      message: message,
      fg: destructive ? AppColor.danger : tone.fg,
      bg: destructive ? AppColor.dangerSoft : tone.bg,
      icon: icon ?? tone.icon,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      dismissible: dismissible,
    ),
    barrierDismissible: dismissible,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    transitionDuration: const Duration(milliseconds: 180),
  );
}

/// Non-dismissible "working…" card; close it with [closeRoute].
void showBusyDialog(String text) {
  Get.dialog(
    PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: AppColor.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 48),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          child: Row(
            children: [
              const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
              const SizedBox(width: 16),
              Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColor.black))),
            ],
          ),
        ),
      ),
    ),
    barrierDismissible: false,
    barrierColor: Colors.black.withValues(alpha: 0.35),
  );
}

class _AppDialog extends StatelessWidget {
  final String title;
  final String? message;
  final Color fg;
  final Color bg;
  final IconData icon;
  final String confirmLabel;
  final String? cancelLabel;
  final bool dismissible;

  const _AppDialog({
    required this.title,
    required this.message,
    required this.fg,
    required this.bg,
    required this.icon,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.dismissible,
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: dismissible,
      child: Dialog(
        backgroundColor: AppColor.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 32),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 28, 24, 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                  child: Icon(icon, color: fg, size: 26),
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColor.black, fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2),
                ),
                if (message != null && message!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Text(
                        message!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColor.textMuted, fontSize: 14, height: 1.4),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 22),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => closeRoute(true),
                    style: FilledButton.styleFrom(
                      backgroundColor: fg,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: Text(confirmLabel, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                ),
                if (cancelLabel != null)
                  SizedBox(
                    width: double.infinity,
                    child: TextButton(
                      onPressed: () => closeRoute(false),
                      style: TextButton.styleFrom(
                        foregroundColor: AppColor.textMuted,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      child: Text(cancelLabel!, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                  )
                else
                  const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Dialogs and short notifications used across the app.
class Dialogfun {
  void showErrorDialog(String title, String message, Function()? onTap) => _dialog(title, message, DialogType.error, onTap);

  void showSuccessDialog(String title, String message, Function()? onTap) => _dialog(title, message, DialogType.success, onTap);

  void showWarningDialog(String title, String message, Function()? onTap) => _dialog(title, message, DialogType.warning, onTap);

  void showInfoDialog(String title, String message, Function()? onTap) => _dialog(title, message, DialogType.info, onTap);

  Future<void> _dialog(String title, String message, DialogType type, Function()? onTap) async {
    if (Get.context == null) return;
    await showAppDialog(title: title, message: message, type: type);
    onTap?.call();
  }

  void showSnackSuccess(String title, String message) => _snack(title, message, SnackType.success);

  void showSnackError(String title, String message) => _snack(title, message, SnackType.error);

  void showSnackWarning(String title, String message) => _snack(title, message, SnackType.warning);

  void showSnackInfo(String title, String message) => _snack(title, message, SnackType.info);

  void _snack(String title, String message, SnackType type) {
    try {
      final context = Get.context;
      if (context == null || !context.mounted || Overlay.maybeOf(context) == null) return;
      showAppSnack(title, message, type);
    } catch (e) {
      debugPrint('Snackbar not shown: $e');
    }
  }
}

/// Compact floating notification: icon, bold title, one line of text.
void showAppSnack(String title, String message, SnackType type) {
  final tone = _toneOf(DialogType.values[type.index]);
  if (Get.isSnackbarOpen) Get.closeCurrentSnackbar();
  Get.rawSnackbar(
    snackPosition: SnackPosition.BOTTOM,
    backgroundColor: AppColor.black,
    margin: const EdgeInsets.fromLTRB(16, 0, 16, 24),
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    borderRadius: 16,
    duration: const Duration(milliseconds: 2500),
    animationDuration: const Duration(milliseconds: 250),
    isDismissible: true,
    dismissDirection: DismissDirection.horizontal,
    icon: Padding(
      padding: const EdgeInsets.only(left: 12),
      child: CircleAvatar(radius: 14, backgroundColor: tone.fg, child: Icon(tone.icon, color: Colors.white, size: 16)),
    ),
    titleText: Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
    messageText: message.isEmpty
        ? const SizedBox.shrink()
        : Text(message, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 13)),
  );
}
