import 'dart:convert';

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
    // Connection back: upload and refresh automatically.
    _onlineWorker = ever<int>(appController.backOnline, (_) => onRefresh());
  }

  Worker? _onlineWorker;

  @override
  void onClose() {
    _onlineWorker?.dispose();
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

    // "QR already generated" is per emplacement: a product can sit in
    // several emplacements. It shows a QR when a QR record exists for it at
    // THIS emplacement: this employee's (pending ones included) or another
    // employee's (list downloaded from the server, see _fetchGeneratedHere).
    // A QR generated at another emplacement does not count.
    final here = gestQr.map((q) => q.gqrPrdNo).toSet();
    if (u.usrLemp != null) here.addAll(await _generatedHere(u.usrLemp!));
    products = all.map((p) {
      if (here.contains(p.prdNo)) return p;
      return p.hasQr ? p.copyWith(prdQr: '') : p;
    }).toList();
    update();
  }

  static String _generatedKey(int lempNo) => 'qr_generated_lemp:$lempNo';

  /// Products generated at [lempNo] by any employee, as last downloaded.
  Future<Set<String>> _generatedHere(int lempNo) async {
    final raw = await appController.dbHelper.getMeta(_generatedKey(lempNo));
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      return (jsonDecode(raw) as List).map((e) => '$e').toSet();
    } catch (_) {
      return <String>{};
    }
  }

  /// Downloads the products already generated at [lempNo] (any employee).
  /// Older servers (404) or a failed download keep the stored list.
  Future<void> _fetchGeneratedHere(int lempNo) async {
    try {
      final res = await crud.get('${AppLink.gestqrGenerated}?lemp_no=$lempNo');
      final body = res.body;
      if (res.isSuccess && body is Map && body['products'] is List) {
        await appController.dbHelper.setMeta(_generatedKey(lempNo), jsonEncode(body['products']));
      }
    } catch (e) {
      debugPrint('Generated-at-emplacement list not refreshed: $e');
    }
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
        await _fetchGeneratedHere(u.usrLemp!);
        debugPrint('Refresh: $result');
        if (!result.productsOk || !result.gestQrOk) {
          dialogfun.showSnackWarning('Serveur injoignable', 'Données du téléphone conservées.');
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
      // Assignment, client mode and catalog are fetched at the same time.
      final online = await appController.verifyOnline();
      await Future.wait([
        if (online) refreshEmployeeContext(),
        if (online) appController.refreshClientMode(),
        fetchArticles(),
      ]);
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
      dialogfun.showWarningDialog('Génération désactivée', 'Ce client utilise les codes-barres.', null);
      return;
    }
    if (user?.usrLemp == null || user?.usrNo == null) {
      dialogfun.showWarningDialog('Génération impossible', 'Aucun emplacement affecté à votre compte.', null);
      return;
    }
    Get.to(() => QrPage())?.then((_) => appController.refreshPendingCounts());
  }

  Future<void> exportDatabase() async {
    try {
      final path = await appController.dbHelper.exportDatabase();
      dialogfun.showSuccessDialog('Sauvegarde effectuée', path, null);
    } catch (e) {
      dialogfun.showErrorDialog('Sauvegarde impossible', 'Réessayez.', null);
      debugPrint('Backup failed: $e');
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
