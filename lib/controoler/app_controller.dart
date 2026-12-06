import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/constant/linkapi.dart';
import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/fonctions/dialog.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

class AppController extends GetxController with WidgetsBindingObserver {
  final Connectivity _connectivity = Connectivity();
  late DBHelper dbHelper;
  final Completer<void> _dbReady = Completer<void>();
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;

  /// Re-probes the server while offline. The OS only emits a connectivity event
  /// when a network interface changes, so if the first probe fails transiently
  /// (e.g. right after a fresh install, before the system has finished granting
  /// the new app network access) nothing else would ever flip us back online.
  Timer? _retryTimer;
  int _retryAttempt = 0;
  static const List<int> _retryBackoffSeconds = [2, 4, 8, 10];

  /// Server probe timeout (generous for slow networks).
  static const Duration probeTimeout = Duration(seconds: 10);

  /// Consecutive failed probes needed before showing "Hors ligne".
  static const int _failThreshold = 2;
  int _failCount = 0;

  /// A successful probe is trusted for this long (avoids probing before every request).
  static const Duration _okCacheDuration = Duration(seconds: 15);
  DateTime? _lastOk;

  /// True when the server answered successfully in the last few seconds.
  bool get recentlyOnline =>
      isOnline.value && _lastOk != null && DateTime.now().difference(_lastOk!) < _okCacheDuration;
  RxBool isOnline = true.obs;
  RxBool isUploading = false.obs;
  RxInt countProducts = 0.obs;
  RxInt countGestQr = 0.obs;
  RxInt countInvontaies = 0.obs;

  final Crud crud = Get.find();
  final Dialogfun dialogfun = Get.find();

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    _initDB();
    _initConnectivityListener();
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    _connectivitySub?.cancel();
    _retryTimer?.cancel();
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refreshPendingCounts();
      verifyOnline();
    }
  }

  /// ------------------- Initialize Database -------------------
  Future<void> _initDB() async {
    dbHelper = DBHelper();
    await dbHelper.database;
    if (!_dbReady.isCompleted) _dbReady.complete();
    debugPrint("Database opened");

    await refreshPendingCounts();

    // Defer sync until the widget tree is ready (context is available)
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await syncPendingData();
      await syncPendingInvontaies();
    });
  }

  /// ------------------- Pending counters (always from SQLite, works offline) -------------------
  Future<void> refreshPendingCounts() async {
    try {
      await _dbReady.future;
      final pendingInv = await dbHelper.getPendingInvontaies();
      final pendingQr = await dbHelper.getPendingGestQr();
      countInvontaies.value = pendingInv.length;
      countGestQr.value = pendingQr.length;
    } catch (e) {
      debugPrint('refreshPendingCounts error: $e');
    }
  }

  /// ------------------- Connectivity Listener -------------------
  Future<void> _initConnectivityListener() async {
    final status = await _connectivity.checkConnectivity();
    await _updateConnectivityStatus(status);

    _connectivitySub = _connectivity.onConnectivityChanged.listen(_updateConnectivityStatus);
  }

  bool _hasNetwork(List<ConnectivityResult> status) {
    // Any interface other than `none` (wifi, ethernet, mobile, vpn, other...) counts as a network.
    return !(status.isEmpty || status.every((s) => s == ConnectivityResult.none));
  }

  Future<void> _updateConnectivityStatus(List<ConnectivityResult> status) async {
    if (!_hasNetwork(status)) {
      // No network at all: go offline immediately, no HTTP probe needed.
      _setOnline(false);
      return;
    }
    if (await hasInternet()) {
      markOnline();
    } else {
      markOffline();
    }
  }

  /// Applies a new online state; triggers a sync when coming back online.
  void _setOnline(bool nowOnline) {
    if (nowOnline) {
      _cancelRetry();
    } else {
      _scheduleRetry();
    }
    if (isOnline.value == nowOnline) return;
    isOnline.value = nowOnline;
    debugPrint('Connectivity changed: $nowOnline');
    if (nowOnline) {
      syncPendingData().then((_) => syncPendingInvontaies());
    } else {
      debugPrint('Offline mode: sync paused.');
    }
  }

  void _scheduleRetry() {
    if (_retryTimer?.isActive ?? false) return;
    final secs = _retryBackoffSeconds[_retryAttempt.clamp(0, _retryBackoffSeconds.length - 1)];
    _retryAttempt++;
    _retryTimer = Timer(Duration(seconds: secs), () {
      _retryTimer = null;
      verifyOnline(); // reschedules itself via _setOnline(false) if still offline
    });
  }

  void _cancelRetry() {
    _retryTimer?.cancel();
    _retryTimer = null;
    _retryAttempt = 0;
  }

  /// Re-checks real connectivity (network + HTTP) and updates [isOnline].
  Future<bool> verifyOnline() async {
    final status = await _connectivity.checkConnectivity();
    if (!_hasNetwork(status)) {
      _failCount = _failThreshold;
      _setOnline(false);
      return false;
    }
    final online = await hasInternet();
    online ? markOnline() : markOffline();
    return isOnline.value && online;
  }

  /// To be called when a server request succeeds (server proven reachable).
  void markOnline() {
    _failCount = 0;
    _lastOk = DateTime.now();
    _setOnline(true);
  }

  /// To be called when an HTTP request fails or times out.
  /// A single failure only schedules a quick re-check; the badge turns red
  /// after [_failThreshold] consecutive failures.
  void markOffline() {
    _lastOk = null;
    _failCount++;
    if (_failCount >= _failThreshold) {
      _setOnline(false);
    } else {
      _scheduleRetry();
    }
  }

  /// ------------------- Check Internet via HTTP -------------------
  Future<bool> hasInternet() async {
    try {
      final response = await http
          .get(Uri.parse(AppLink.test), headers: Crud.headers)
          .timeout(probeTimeout);
      final ok = response.statusCode == 200;
      if (ok) _lastOk = DateTime.now();
      return ok;
    } catch (e) {
      debugPrint('No internet via HTTP: $e');
      return false;
    }
  }

  /// ------------------- Sync Pending Data -------------------
  Future<void> syncPendingData() async {
    if (isUploading.value || !isOnline.value) {
      await refreshPendingCounts();
      return;
    }
    try {
      if (!await hasInternet()) {
        markOffline();
        return;
      }
      isUploading.value = true;

      final int uploadedProducts = await _syncPendingProducts();
      final int uploadedGestQr = await _syncPendingGestQr();

      if (uploadedProducts > 0 || uploadedGestQr > 0) {
        dialogfun.showSnackSuccess(
          "Synchronisation terminée",
          "Synchronisation réussie : ${formatFrNumber(uploadedProducts)} produit(s), ${formatFrNumber(uploadedGestQr)} QR envoyé(s).",
        );
      } else {
        debugPrint('No pending data to upload.');
      }
    } catch (e) {
      debugPrint("Sync error: $e");
    } finally {
      isUploading.value = false;
      await refreshPendingCounts();
    }
  }

  Future<int> _syncPendingProducts() async {
    final pendingProducts = await dbHelper.getPendingProducts();
    if (pendingProducts.isEmpty) return 0;

    int successCount = 0;
    for (var product in pendingProducts) {
      try {
        final prdNo = product.prdNo;
        if (prdNo == null || prdNo.isEmpty) continue;

        final response = await crud.post("${AppLink.products}/$prdNo", {'prd_qr': product.prdQr});

        if (response.statusCode == 200 || response.statusCode == 201) {
          await dbHelper.markProductAsUploaded(prdNo);
          successCount++;
        }
      } catch (e) {
        debugPrint('Failed to upload product ${product.prdNo}: $e');
        if (!await verifyOnline()) break;
      }
    }
    return successCount;
  }

  Future<int> _syncPendingGestQr() async {
    final pendingGestQr = await dbHelper.getPendingGestQr();
    if (pendingGestQr.isEmpty) return 0;

    int successCount = 0;
    for (var gestQr in pendingGestQr) {
      try {
        final response = await crud.post(AppLink.gestqr, {
          'gqr_lemp_no': gestQr.gqrLempNo,
          'gqr_usr_no': gestQr.gqrUsrNo,
          'gqr_prd_no': gestQr.gqrPrdNo,
          'gqr_no': gestQr.gqrNo,
          'gqr_date': gestQr.gqrDate == null ? DateTime.now().toIso8601String() : gestQr.gqrDate!.toIso8601String(),
        });

        if (response.statusCode == 200 || response.statusCode == 201) {
          await dbHelper.markGestQrAsUploaded(gestQr);
          successCount++;
          await refreshPendingCounts();
        }
      } catch (e) {
        debugPrint('Failed to upload gestQr ${gestQr.gqrNo}: $e');
        if (!await verifyOnline()) break;
      }
    }
    return successCount;
  }

  /// Uploads pending inventory rows. Returns how many were accepted (HTTP 200/201).
  Future<int> syncPendingInvontaies() async {
    if (isUploading.value || !isOnline.value) {
      await refreshPendingCounts();
      return 0;
    }
    int uploaded = 0;
    try {
      if (!await hasInternet()) {
        markOffline();
        return 0;
      }
      isUploading.value = true;

      final pendingInvontaies = await dbHelper.getPendingInvontaies();
      for (var invontaie in pendingInvontaies) {
        try {
          final response = await crud.post(AppLink.invontaies, {
            'inv_lemp_no': invontaie.invLempNo,
            'inv_pntg_no': invontaie.invPntgNo,
            'inv_usr_no': invontaie.invUsrNo,
            'inv_prd_no': invontaie.invPrdNo,
            'inv_exp': invontaie.invExp,
            'inv_qte': invontaie.invQte,
            'inv_date': invontaie.invDate?.toIso8601String() ?? DateTime.now().toIso8601String(),
          });

          if ((response.statusCode == 200 || response.statusCode == 201) && invontaie.invNo != null) {
            await dbHelper.markInvontaieAsUploaded(invontaie.invNo!);
            uploaded++;
            await refreshPendingCounts();
          }
        } catch (e) {
          debugPrint('Failed to upload invontaie ${invontaie.invNo}: $e');
          if (!await verifyOnline()) break;
        }
      }
    } catch (e) {
      debugPrint('Failed to upload invontaies: $e');
    } finally {
      isUploading.value = false;
      await refreshPendingCounts();
    }
    return uploaded;
  }

  Map<String, String> removeQtyFromName(String name) {
    String qtyText = "";
    String cleanName = name;

    final qtyRegex = RegExp(r'/\s*Qte\s*[:=]?\s*(\d+)\s*$', caseSensitive: false);
    final match = qtyRegex.firstMatch(name);
    if (match != null) {
      qtyText = match.group(0) ?? "";
      // Extract clean name without modifying the original
      cleanName = name.replaceAll(qtyRegex, '').trim();
    }
    return {'qtyText': qtyText, 'cleanName': cleanName};
  }

  // /// ------------------- Optional: Sync server products -------------------
  // Future<void> syncProductsFromServer(List<Product> serverProducts) async {
  //   for (var product in serverProducts) {
  //     try {
  //       await dbHelper.insertOrUpdateProduct(product); // you should implement this in DBHelper
  //     } catch (e) {
  //       print("Failed to save server product ${product.prdNo}: $e");
  //     }
  //   }
  // }
}
