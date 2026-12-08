import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/constant/linkapi.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/controoler/invontaire_controller.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/settings_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/fonctions/dialog.dart';
import 'package:invontaire_local/sync/employee_context.dart';
import 'package:invontaire_local/sync/sync_guard.dart';
import 'package:invontaire_local/view/screen/invontaire.dart';
import 'package:invontaire_local/view/screen/login.dart';
import 'package:invontaire_local/view/screen/qrpage.dart';
import 'package:invontaire_local/view/screen/sync_issues.dart';

class HomeController extends GetxController with WidgetsBindingObserver {
  final Crud crud = Get.find<Crud>();
  final AppController appController = Get.find<AppController>();
  Dialogfun dialogfun = Dialogfun();
  RxBool isLoading = false.obs;
  RxBool isLoadingArticles = false.obs;
  RxBool loadingInventaireId = false.obs;

  User? user;

  List<Product> products = <Product>[];
  List<GestQr> gestQr = <GestQr>[];

  BuySettings buySettings = BuySettings();
  SellSettings sellSettings = SellSettings();

  Future<void>? _refreshing;

  @override
  void onInit() {
    super.onInit();
    final args = Get.arguments is Map ? Get.arguments as Map : const {};
    // Opened after login, or directly at startup from the stored session.
    user = args['user'] as User? ?? SessionManager.instance.current?.toUser();

    if (user == null) {
      debugPrint("Warning: Missing user (null). Returning to Login.");
      Future.microtask(() => Get.offAll(() => const Login()));
      return;
    }

    WidgetsBinding.instance.addObserver(this);
    // Local data first (works offline), then the server refresh.
    _loadLocal().then((_) => onRefresh());
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  /// Back in the foreground: the administrator may have changed the round.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && user != null) {
      appController.verifyOnline().then((online) {
        if (online) {
          refreshEmployeeContext();
          appController.refreshClientMode();
        }
      });
    }
  }

  /// Loads products and this employee's QR records from SQLite.
  Future<void> _loadLocal() async {
    await appController.ready;
    final u = user;
    if (u == null) return;
    final all = await appController.dbHelper.getAllProducts();
    gestQr = (u.usrLemp == null || u.usrNo == null) ? <GestQr>[] : await appController.dbHelper.getGestQrFor(u.usrLemp!, u.usrNo!);

    // A product shows a QR only if THIS employee generated one for it (or one
    // is still waiting for upload on this phone).
    final mine = gestQr.map((q) => q.gqrPrdNo).toSet();
    products = all.map((p) {
      if (mine.contains(p.prdNo) || (p.uploaded != 1 && p.hasQr)) return p;
      return p.hasQr ? p.copyWith(prdQr: '') : p;
    }).toList();
    update();
  }

  /// Uploads pending work, then downloads and merges server data. Pending
  /// local records are never deleted or overwritten; if a download fails
  /// the local data stays exactly as it was.
  Future<void> fetchArticles() async {
    final u = user;
    if (u?.usrLemp == null || u?.usrNo == null) {
      debugPrint("User context missing (usrLemp or usrNo is null).");
      await _loadLocal();
      return;
    }
    try {
      if (await appController.verifyOnline()) {
        final result = await appController.sync.refreshCatalog(lempNo: u!.usrLemp!, usrNo: u.usrNo!);
        debugPrint('Refresh: $result');
        if (!result.productsOk || !result.gestQrOk) {
          dialogfun.showSnackWarning('Actualisation partielle', 'Le serveur n\'a pas répondu : les données locales sont conservées.');
        }
      }
    } catch (e) {
      debugPrint('Error refreshing articles: $e');
    } finally {
      await _loadLocal();
    }
  }

  /// Pull-to-refresh / menu / screen open. Concurrent calls share one run.
  Future<void> onRefresh() {
    return _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);
  }

  Future<void> _doRefresh() async {
    isLoading.value = products.isEmpty;
    try {
      if (await appController.verifyOnline()) {
        await refreshEmployeeContext();
        await appController.refreshClientMode();
      }
      await fetchArticles();
    } finally {
      isLoading.value = false;
    }
  }

  /// Reloads this employee's emplacement / round from the server and tells
  /// the employee when they changed. Records already saved keep their own
  /// round and emplacement: nothing is reassigned.
  Future<void> refreshEmployeeContext() async {
    final current = user;
    if (current == null) return;
    final res = await crud.get(AppLink.me);
    if (res.isSessionRejected) {
      appController.onSessionRejected();
      return;
    }
    if (!res.isSuccess || res.body is! Map) return;
    final fresh = User.fromJson(Map<String, dynamic>.from(res.body as Map));
    if (fresh.usrNo != current.usrNo) return;
    final session = SessionManager.instance.current;
    if (session != null) await SessionManager.instance.update(session.withUser(fresh));
    final change = EmployeeContextChange.between(current, fresh);
    final namesChanged =
        fresh.usrNom != current.usrNom || fresh.usrLempNom != current.usrLempNom || fresh.usrPntgNom != current.usrPntgNom;
    if (!change.hasChanged && !namesChanged) return;

    user = fresh;
    update();
    if (change.hasChanged) {
      if (Get.isRegistered<InvontaireController>()) {
        await Get.find<InvontaireController>().onEmployeeContextChanged();
      }
      dialogfun.showWarningDialog('Affectation modifiée', change.describe(), null);
    }
  }

  void goToInventaireList() {
    final missing = EmployeeContextChange.missingContext(user);
    if (missing != null) {
      dialogfun.showWarningDialog('Saisie impossible', missing, null);
      return;
    }
    if (Get.isRegistered<InvontaireController>()) {
      Get.delete<InvontaireController>();
    }
    Get.put(InvontaireController());
    Get.to(() => const Invontaire())?.then((_) => appController.refreshPendingCounts());
  }

  void goToQrCodeSettings() {
    if (!appController.qrGenerationEnabled) {
      dialogfun.showWarningDialog('Génération désactivée', "Ce client utilise les codes-barres des produits : la génération de QR est désactivée.", null);
      return;
    }
    if (user?.usrLemp == null || user?.usrNo == null) {
      dialogfun.showWarningDialog('Génération impossible', "Aucun emplacement n'est affecté à votre compte. Contactez l'administrateur.", null);
      return;
    }
    Get.to(() => QrPage())?.then((_) => appController.refreshPendingCounts());
  }

  void goToSyncIssues() {
    Get.to(() => const SyncIssuesPage())?.then((_) => appController.refreshPendingCounts());
  }

  Future<void> exportDatabase() async {
    try {
      final path = await appController.dbHelper.exportDatabase();
      dialogfun.showSuccessDialog('Sauvegarde effectuée', 'Copie de la base locale (toutes les saisies, y compris en attente) :\n$path', null);
    } catch (e) {
      dialogfun.showErrorDialog('Sauvegarde impossible', '$e', null);
    }
  }

  /// Logout keeps every local record (pending ones are sent when the same
  /// employee logs in again on this phone); it revokes the token and warns
  /// when something has not reached the server.
  Future<void> onLogout() async {
    if (await SyncGuard.confirmLeave(LeaveAction.logout)) {
      await appController.endSession();
      Get.offAll(() => const Login());
    }
  }
}
