import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/controoler/home_controller.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/data/model/settings_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/employee_context.dart';
import 'package:invontaire_local/sync/sync_guard.dart';
import 'package:invontaire_local/sync/inventory_editor.dart';
import 'package:invontaire_local/view/screen/login.dart';
import 'package:invontaire_local/view/screen/qrviewExample.dart';
import 'package:invontaire_local/sync/quantity_expression.dart';
import 'package:invontaire_local/sync/product_lookup.dart';

/// Controller for managing inventory operations
class InvontaireController extends GetxController {
  // ==================== DEPENDENCIES ====================
  final HomeController _homeController = Get.find<HomeController>();
  final AppController _appController = Get.find<AppController>();

  final GlobalKey<FormState> formState = GlobalKey<FormState>();
  final ScrollController scrollController = ScrollController();
  final TextEditingController quantityController = TextEditingController();

  // ==================== GETTERS ====================
  AppController get appController => _appController;
  User? get user => _user;

  /// Always the latest employee context known by Home.
  User? get _user => _homeController.user;
  BuySettings? get buySettings => _buySettings;
  SellSettings? get sellSettings => _sellSettings;

  // ==================== PRIVATE DATA ====================
  BuySettings? _buySettings;
  SellSettings? _sellSettings;

  // ==================== OBSERVABLE STATE ====================
  final selectedArticle = Rx<Product?>(null);
  final inventaireDetaileList = <Invontaie>[].obs;
  final isLoading = false.obs;
  final isSaving = false.obs;

  // ==================== SEARCH STATE ====================
  final filteredProducts = <Product?>[].obs;
  final _searchQuery = ''.obs;
  String get searchQuery => _searchQuery.value;

  List<Product?> _allProducts = [];

  // ==================== LIFECYCLE ====================
  @override
  void onInit() {
    super.onInit();
    _initializeData();
    quantityController.addListener(_onQuantityChanged);
  }

  @override
  void onClose() {
    quantityController.removeListener(_onQuantityChanged);
    quantityController.dispose();
    scrollController.dispose();
    super.onClose();
  }

  // ==================== INITIALIZATION ====================
  Future<void> _initializeData() async {
    try {
      _buySettings = _homeController.buySettings;
      _sellSettings = _homeController.sellSettings;
      _allProducts = _homeController.products;

      await fetchInvontaires();
    } catch (e) {
      _showErrorSnackbar('Échec de l\'initialisation : $e');
    }
  }

  void _onQuantityChanged() {
    if (formState.currentState != null) {
      formState.currentState!.validate();
    }
    update();
  }

  /// Called by Home when the administrator changed the employee's
  /// emplacement or round during the session.
  Future<void> onEmployeeContextChanged() async {
    clearSelection();
    await fetchInvontaires();
  }

  // ==================== DATA OPERATIONS ====================

  /// Loads the lines of the current context from SQLite, then (if online)
  /// sends pending lines and merges the server's lines without ever
  /// overwriting unsynchronized local values.
  Future<void> fetchInvontaires() async {
    if (_fetching) return;
    _fetching = true;
    isLoading.value = inventaireDetaileList.isEmpty;

    try {
      await _loadLocalInventory();

      final u = _user;
      if (EmployeeContextChange.missingContext(u) == null && await _appController.verifyOnline()) {
        final result = await _appController.sync.refreshInventory(usrNo: u!.usrNo!, lempNo: u.usrLemp!, pntgNo: u.usrPntg!);
        if (result.inventoryOk) await _loadLocalInventory();
      } else {
        debugPrint("Offline mode: Using local inventory data");
      }
      await _appController.refreshPendingCounts();
    } catch (e) {
      debugPrint("Error fetching inventory: $e");
    } finally {
      _fetching = false;
      isLoading.value = false;
      update();
    }
  }

  bool _fetching = false;

  /// Enrich inventory items with product names from the products list
  void _enrichInventoryWithProductNames(List<Invontaie> items) {
    for (var item in items) {
      if (item.invPrdNo != null) {
        final product = _allProducts.firstWhereOrNull((p) => p?.prdNo == item.invPrdNo);
        if (product != null && product.prdNom != null) {
          item.invPrdNom = _appController.removeQtyFromName(product.prdNom!)["cleanName"];
        }
      }
      if (item.invPrdNom != null) {
        item.invPrdNom = _appController.removeQtyFromName(item.invPrdNom!)["cleanName"];
      }
    }
  }

  /// Lines of the current user + emplacement + round only: another round's
  /// lines are never shown (nor reused) here.
  Future<void> _loadLocalInventory() async {
    final u = _user;
    if (EmployeeContextChange.missingContext(u) != null) {
      inventaireDetaileList.clear();
      return;
    }
    final items = await _appController.dbHelper.getInventoryFor(usrNo: u!.usrNo!, lempNo: u.usrLemp!, pntgNo: u.usrPntg!);
    _enrichInventoryWithProductNames(items);
    inventaireDetaileList.assignAll(items);
    debugPrint("Loaded ${inventaireDetaileList.length} items from local DB");
  }

  /// Saves or updates inventory item
  Future<void> saveInvontaire() async {
    if (selectedArticle.value == null || !formState.currentState!.validate()) {
      return;
    }
    final missing = EmployeeContextChange.missingContext(_user);
    if (missing != null) {
      _showErrorSnackbar(missing);
      return;
    }

    isSaving.value = true;

    try {
      final saved = await saveInventoryCount(
        db: _appController.dbHelper,
        user: _user!,
        prdNo: selectedArticle.value!.prdNo!,
        prdNom: selectedArticle.value!.prdNom,
        exp: quantityController.text.trim(),
      );

      if (saved.invNo != null) {
        await _loadLocalInventory();
        _showSuccessSnackbar("Article enregistré avec succès");

        // Row is pending (is_uploaded = 0) until the server confirms it.
        await _appController.refreshPendingCounts();
        clearSelection();
        _syncAndRefreshStatus();
        update();
      } else {
        _showErrorSnackbar("Échec de l'enregistrement local de l'article");
      }
    } catch (e) {
      _showErrorSnackbar("Erreur lors de l'enregistrement : $e");
    } finally {
      isSaving.value = false;
      update();
    }
  }

  /// Queues an upload (never skipped, even if a sync is already running),
  /// then refreshes the badges of the list from SQLite.
  Future<void> _syncAndRefreshStatus() async {
    await _appController.sync.requestSync(reason: 'record_saved');
    await _loadLocalInventory();
  }

  // ==================== ARTICLE SELECTION ====================

  void selectArticle(Product? article) {
    if (article == null) return;

    // Clean product name
    article.prdNom = _appController.removeQtyFromName(
      article.prdNom!,
    )['cleanName'];

    selectedArticle.value = article;
    _scrollToTop();
    _loadExistingQuantity(article);
  }

  void _scrollToTop() {
    if (scrollController.hasClients) {
      scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  void _loadExistingQuantity(Product article) {
    final existingItem = inventaireDetaileList.firstWhereOrNull(
      (e) => e.invPrdNo == article.prdNo,
    );

    if (existingItem != null) {
      quantityController.text = existingItem.invExp ?? '';
    } else {
      quantityController.clear();
    }
  }

  void clearSelection() {
    selectedArticle.value = null;
    quantityController.clear();
    _searchQuery.value = '';
    filteredProducts.clear();
  }

  // ==================== SEARCH FUNCTIONALITY ====================

  void filterProducts(String query) {
    _searchQuery.value = query.toLowerCase().trim();

    if (_searchQuery.value.isEmpty) {
      filteredProducts.clear();
      return;
    }

    filteredProducts.value = _allProducts
        .where(_matchesSearchQuery)
        .map(_createCleanProduct)
        .toList();

    _sortSearchResults();
  }

  bool _matchesSearchQuery(Product? product) {
    if (product == null) return false;

    final query = _searchQuery.value;
    final parts = query.split(' ').where((p) => p.isNotEmpty).toList();

    final name = (product.prdNom ?? "").toLowerCase();
    final code = (product.prdNo ?? "").toLowerCase();
    final qr = (product.prdQr ?? "").toLowerCase();
    final barcode = (product.prdBarcode ?? "").toLowerCase();
    final combinedText = "$code $name $qr $barcode";

    if (parts.length > 1) {
      return parts.every((word) => combinedText.contains(word));
    }

    return name.contains(query) || code.contains(query) || qr.contains(query) || barcode.contains(query);
  }

  Product _createCleanProduct(Product? p) {
    return Product(
      prdNo: p!.prdNo,
      prdNom: p.prdNom != null
          ? _appController.removeQtyFromName(p.prdNom!)["cleanName"]
          : p.prdNom,
      prdQr: p.prdQr,
      prdBarcode: p.prdBarcode,
    );
  }

  void _sortSearchResults() {
    filteredProducts.sort((a, b) {
      final aName = (a?.prdNom ?? "").toLowerCase();
      final bName = (b?.prdNom ?? "").toLowerCase();

      // Exact matches first
      final aExact = aName == _searchQuery.value;
      final bExact = bName == _searchQuery.value;

      if (aExact && !bExact) return -1;
      if (!aExact && bExact) return 1;

      return aName.compareTo(bName);
    });
  }

  // ==================== QR CODE SCANNING ====================

  Future<void> scanQRCode() async {
    try {
      final barcode = _appController.barcodeMode;
      final result = await Get.to<String>(() => QRViewExample(barcodeMode: barcode));

      if (result != null && result.isNotEmpty) {
        debugPrint("SCANNED CODE: $result");

        final product = findProductByScan(_allProducts, result);
        if (product != null) {
          selectArticle(product);
        } else {
          _showErrorSnackbar(barcode
              ? "Aucun article trouvé pour le code-barres : $result"
              : "Aucun article trouvé pour le QR : $result");
        }
      }
    } catch (e) {
      debugPrint("QR Scan error: $e");
    }
  }

  // ==================== UTILITIES ====================

  /// Value of the quantity expression; null when it is not a valid number
  /// (never 0 by default, which would be saved as a real count).
  double? calculate(String expr) => evaluateQuantity(expr);

  String formatNumber(double number) {
    return number.toStringAsFixed(number % 1 == 0 ? 0 : 2);
  }

  Future<void> onLogout() async {
    if (await SyncGuard.confirmLeave(LeaveAction.logout)) {
      await _appController.endSession();
      Get.offAll(() => const Login());
    }
  }

  // ==================== UI FEEDBACK ====================

  void _showSuccessSnackbar(String message) {
    if (Get.context == null) {
      debugPrint("Success: $message");
      return;
    }

    ScaffoldMessenger.of(Get.context!).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: Colors.green.shade600,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(10),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _showErrorSnackbar(String message) {
    if (Get.context == null) {
      debugPrint("Error: $message");
      return;
    }

    ScaffoldMessenger.of(Get.context!).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white),
            const SizedBox(width: 10),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: Colors.red.shade600,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(10),
        duration: const Duration(seconds: 3),
      ),
    );
  }
}
