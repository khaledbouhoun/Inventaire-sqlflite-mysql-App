import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/fonctions/navigation.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/qr_controller.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/view/widget/onlinewidget.dart';
import 'package:invontaire_local/view/widget/productwidget.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';
import 'package:qr_flutter/qr_flutter.dart';

class QrPage extends StatelessWidget {
  QrPage({super.key});

  // Make sure controller is created ONCE only (bindings recommended)
  final QrController controller = Get.put<QrController>(QrController());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColor.background,
      appBar: AppBar(
        toolbarHeight: 64,
        leading: AppBackButton(onPressed: () => closeRoute()),
        leadingWidth: 60,
        title: AppBarTitle(
          title: 'Génération Code Qr',
          subtitle: 'L\'emplacement : ${controller.homeController.user?.usrLempNom ?? ''}',
        ),
        actions: [MiniOnlineWidget(count: controller.appController.countGestQr)],
      ),
      body: Obx(() {
        if (controller.isLoading.value) {
          return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
        }
        if (controller.products.isEmpty) {
          return const Center(
            child: EmptyState(icon: Icons.inventory_2_outlined, title: 'La liste est vide'),
          );
        }

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: _SearchLauncher(onTap: () => _openSearchModal(context)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
              child: Row(
                children: [
                  Text(
                    'PRODUITS (${formatFrNumber(controller.fullResults.length)})',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColor.textMuted,
                      letterSpacing: 1,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView.builder(
                controller: controller.scrollController,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: controller.visibleResults.length,
                itemBuilder: (context, index) {
                  final item = controller.visibleResults[index];
                  return KeyedSubtree(
                    key: item.prdNo == controller.scrollTargetPrdNo ? controller.scrollTargetKey : ValueKey(item.prdNo),
                    child: Obx(
                      () => ProductWidget(
                        item: item,
                        selected: controller.selectedProduct.value?.prdNo == item.prdNo,
                        onTap: () => controller.selectProduct(item),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        );
      }),
      bottomNavigationBar: Obx(() {
        final item = controller.selectedProduct.value;
        if (item == null) return const SizedBox.shrink();
        return _SelectionBar(controller: controller, item: item);
      }),
    );
  }

  Widget _productItem(Product item, QrController controller, {required VoidCallback onTap}) {
    return Obx(() {
      final isProcessing = controller.processingProductId.value == item.prdNo;
      return ProductWidget(
        item: item,
        onTap: onTap,
        trailingWidget: isProcessing
            ? const SizedBox(height: 20, width: 20, child: CircularProgressIndicator(strokeWidth: 2))
            : null,
      );
    });
  }

  void _openSearchModal(BuildContext context) {
    controller.searchController.clear();
    controller.onSearchChanged('');

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) {
        return SizedBox(
          height: MediaQuery.of(context).size.height * 0.85,
          child: Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Text('Recherche produit', style: AppText.title),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: TextField(
                    autofocus: true,
                    controller: controller.searchController,
                    onChanged: controller.onSearchChanged,
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: "Code / Désignation",
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: Obx(() {
                    if (controller.fullResults.isEmpty) {
                      return const Center(
                        child: EmptyState(icon: Icons.search_off_rounded, title: 'Aucun produit trouvé'),
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      itemCount: controller.fullResults.length,
                      itemBuilder: (context, index) {
                        final product = controller.fullResults[index];
                        return _productItem(
                          product,
                          controller,
                          onTap: () {
                            closeRoute();
                            controller.selectProduct(product);
                          },
                        );
                      },
                    );
                  }),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SearchLauncher extends StatelessWidget {
  final VoidCallback onTap;
  const _SearchLauncher({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: const Row(
        children: [
          Icon(Icons.search_rounded, color: AppColor.textMuted),
          SizedBox(width: 12),
          Expanded(
            child: Text('Chercher — code / désignation', style: TextStyle(color: AppColor.grey, fontSize: 15)),
          ),
        ],
      ),
    );
  }
}

/// Floating summary bar for the selected product with the generate action.
class _SelectionBar extends StatelessWidget {
  final QrController controller;
  final Product item;
  const _SelectionBar({required this.controller, required this.item});

  @override
  Widget build(BuildContext context) {
    final hasQr = (item.prdQr ?? '').isNotEmpty;
    final rawQty = qtyFromDesignation(item.prdNom);
    final qty = item.prdQte != null
        ? formatFrNumber(item.prdQte)
        : (rawQty == null ? null : formatFrNumber(num.tryParse(rawQty) ?? 0));

    return Container(
      decoration: BoxDecoration(
        color: AppColor.surface,
        border: const Border(top: BorderSide(color: AppColor.border)),
        boxShadow: [
          BoxShadow(color: AppColor.black.withValues(alpha: 0.06), blurRadius: 16, offset: const Offset(0, -4)),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CodeBadge(item.prdNo ?? 'N/A'),
                        const SizedBox(height: 6),
                        Text(
                          cleanDesignation(item.prdNom),
                          style: AppText.heading,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  if (qty != null) ...[const SizedBox(width: 8), QtyBadge(qty)],
                  const SizedBox(width: 4),
                  IconButton(
                    onPressed: controller.clearSelection,
                    tooltip: 'Annuler',
                    icon: const Icon(Icons.close_rounded),
                    style: IconButton.styleFrom(backgroundColor: AppColor.background, minimumSize: const Size(44, 44)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (hasQr)
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColor.border),
                    ),
                    child: QrImageView(data: item.prdQr!, size: 140, backgroundColor: Colors.white),
                  ),
                )
              else
                Obx(() {
                  final busy = controller.processingProductId.value.isNotEmpty;
                  return FilledButton.icon(
                    onPressed: busy ? null : controller.generateQrForProduct,
                    icon: busy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                          )
                        : const Icon(Icons.qr_code_2_rounded),
                    label: const Text('Générer QR'),
                  );
                }),
            ],
          ),
        ),
      ),
    );
  }
}
