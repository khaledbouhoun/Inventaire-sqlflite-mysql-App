import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

/// Closes the top page, dialog or bottom sheet, with an optional [result].
///
/// Do not use `Get.back()` for this: in get 4.7, while a snackbar is shown
/// (or GetX still believes one is), `Get.back()` only closes the snackbar and
/// returns, so the page, the dialog or the bottom sheet stays open. That made
/// the back button, the search sheet, the scanner and the logout dialog look
/// dead right after any notification ("Article enregistré", ...).
void closeRoute<T>([T? result]) {
  final NavigatorState? nav = Get.key.currentState;
  if (nav != null && nav.canPop()) nav.pop<T>(result);
}
