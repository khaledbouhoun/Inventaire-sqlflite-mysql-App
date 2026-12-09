import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/fonctions/navigation.dart';
import 'package:invontaire_local/sync/quantity_expression.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/invontaire_controller.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/view/widget/InventaireWidget.dart';
import 'package:invontaire_local/view/widget/onlinewidget.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

class Invontaire extends GetView<InvontaireController> {
  const Invontaire({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColor.background,
      appBar: AppBar(
        toolbarHeight: 64,
        leading: AppBackButton(onPressed: () => closeRoute()),
        leadingWidth: 60,
        title: AppBarTitle(
          title: 'Liste Inventaire',
          subtitle: '${controller.user?.usrLempNom ?? ''} / ${controller.user?.usrPntgNom ?? ''}',
        ),
        actions: [MiniOnlineWidget(count: controller.appController.countInvontaies)],
      ),
      body: _buildBody(),
      resizeToAvoidBottomInset: false,
      bottomNavigationBar: _BottomActions(controller: controller, onSearch: () => _showSearchDialog(context)),
    );
  }

  Widget _buildBody() {
    return Obx(() {
      if (controller.isLoading.value) {
        return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
      }

      return SafeArea(
        child: SingleChildScrollView(
          controller: controller.scrollController,
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          physics: const BouncingScrollPhysics(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Obx(() {
                if (controller.selectedArticle.value != null) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 20),
                    child: _SelectedArticleCard(controller: controller),
                  );
                }
                return const SizedBox.shrink();
              }),
              Obx(() {
                if (controller.inventaireDetaileList.isEmpty) {
                  return const AppCard(
                    child: EmptyState(
                      icon: Icons.inventory_2_outlined,
                      title: 'La liste est vide',
                      subtitle: 'Scannez un QR ou recherchez un article pour commencer',
                    ),
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 10),
                      child: Text(
                        'SAISIES (${formatFrNumber(controller.inventaireDetaileList.length)})',
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppColor.textMuted,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    ListView.builder(
                      itemCount: controller.inventaireDetaileList.length,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemBuilder: (_, index) => InventaireWidget(item: controller.inventaireDetaileList[index]),
                    ),
                  ],
                );
              }),
            ],
          ),
        ),
      );
    });
  }

  void _showSearchDialog(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => _SearchDialog(controller: controller),
    );
  }
}

// ==================== BOTTOM ACTIONS ====================

class _BottomActions extends StatelessWidget {
  final InvontaireController controller;
  final VoidCallback onSearch;
  const _BottomActions({required this.controller, required this.onSearch});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColor.surface,
        border: Border(top: BorderSide(color: AppColor.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onSearch,
                  icon: const Icon(Icons.search_rounded),
                  label: const Text('Code / Désignation', overflow: TextOverflow.ellipsis),
                ),
              ),
              const SizedBox(width: 10),
              SizedBox(
                height: 56,
                width: 56,
                child: FilledButton(
                  onPressed: controller.scanQRCode,
                  style: FilledButton.styleFrom(
                    padding: EdgeInsets.zero,
                    minimumSize: const Size(56, 56),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  ),
                  // QR icon in both modes (the scanner reads QR codes and barcodes).
                  child: const Icon(Icons.qr_code_scanner_rounded, size: 28),
                ),
              ),
              const SizedBox(width: 10),
              Obx(
                () => Container(
                  height: 52,
                  constraints: const BoxConstraints(minWidth: 52),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColor.black,
                    borderRadius: BorderRadius.circular(AppRadius.field),
                  ),
                  child: Text(
                    formatFrNumber(controller.inventaireDetaileList.length),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      fontFeatures: AppText.tabular,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ==================== SELECTED ARTICLE CARD ====================

class _SelectedArticleCard extends StatelessWidget {
  final InvontaireController controller;

  const _SelectedArticleCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    final article = controller.selectedArticle.value;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColor.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColor.primaryColor, width: 1.5),
        boxShadow: [
          BoxShadow(color: AppColor.primaryColor.withValues(alpha: 0.12), blurRadius: 20, offset: const Offset(0, 8)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (article?.prdNo != null) ...[CodeBadge(article!.prdNo!), const SizedBox(height: 8)],
                    Text(cleanDesignation(article?.prdNom), style: AppText.title.copyWith(fontSize: 18)),
                  ],
                ),
              ),
              IconButton(
                onPressed: controller.clearSelection,
                tooltip: 'Annuler',
                icon: const Icon(Icons.close_rounded),
                style: IconButton.styleFrom(backgroundColor: AppColor.background, minimumSize: const Size(44, 44)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Form(
            key: controller.formState,
            child: GetBuilder<InvontaireController>(builder: (_) => _QuantityInputField(controller: controller)),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 52,
            child: Obx(
              () => FilledButton.icon(
                onPressed: controller.isSaving.value
                    ? null
                    : () async {
                        if (controller.formState.currentState!.validate()) {
                          await controller.saveInvontaire();
                        }
                      },
                icon: controller.isSaving.value
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      )
                    : const Icon(Icons.save_rounded),
                label: const Text('Enregistrer'),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== QUANTITY INPUT FIELD ====================

class _QuantityInputField extends StatelessWidget {
  final InvontaireController controller;

  const _QuantityInputField({required this.controller});

  @override
  Widget build(BuildContext context) {
    final value = controller.calculate(controller.quantityController.text);
    final result = value == null ? (controller.quantityController.text.trim().isEmpty ? '—' : 'invalide') : formatFrNumber(value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          autofocus: true,
          controller: controller.quantityController,
          keyboardType: TextInputType.phone,
          validator: _validateQuantity,
          onChanged: (value) {
            controller.formState.currentState!.validate();
          },
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d+\-*.]'))],
          style: const TextStyle(
            fontSize: 20,
            fontWeight: FontWeight.w700,
            color: AppColor.black,
            fontFeatures: AppText.tabular,
          ),
          decoration: const InputDecoration(
            labelText: 'Quantité',
            hintText: 'ex: 25*5-3+4…',
            prefixIcon: Icon(Icons.calculate_outlined),
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: AppColor.primarySoft, borderRadius: BorderRadius.circular(AppRadius.field)),
          child: Row(
            children: [
              const Text(
                'Total',
                style: TextStyle(fontWeight: FontWeight.w700, color: AppColor.primaryDark),
              ),
              const Spacer(),
              Text(result, style: AppText.number.copyWith(color: AppColor.primaryDark, fontSize: 20)),
            ],
          ),
        ),
      ],
    );
  }

  String? _validateQuantity(String? value) {
    if (value == null || value.isEmpty) {
      return 'Veuillez entrer une valeur';
    }

    final decimalExpressionRegex = RegExp(r'^[+-]?(\d+(\.\d*)?|\.\d+)([+\-*](\d+(\.\d*)?|\.\d+))*$');

    if (!decimalExpressionRegex.hasMatch(value)) {
      return 'Veuillez entrer un nombre ou une expression valide utilisant +, -, et * '
          '(ex. : 123.5, 5*10-3, 45.2+56)';
    }
    if (evaluateQuantity(value) == null) {
      return 'Expression invalide : impossible de calculer la quantité.';
    }

    return null;
  }
}

// ==================== SEARCH SHEET ====================

class _SearchDialog extends StatelessWidget {
  final InvontaireController controller;

  const _SearchDialog({required this.controller});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.85,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Text('Recherche article', style: AppText.title),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: true,
                onChanged: controller.filterProducts,
                decoration: const InputDecoration(
                  hintText: 'Code / Désignation',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: Obx(() {
                if (controller.filteredProducts.isEmpty) {
                  return Center(
                    child: EmptyState(
                      icon: Icons.search_off_rounded,
                      title: controller.searchQuery.isEmpty ? 'Recherche article' : 'Aucun article trouvé',
                    ),
                  );
                }
                return ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  itemCount: controller.filteredProducts.length,
                  itemBuilder: (context, index) {
                    final article = controller.filteredProducts[index];
                    return _SearchResultItem(
                      article: article!,
                      onTap: () {
                        closeRoute();
                        controller.selectArticle(article);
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
  }
}

class _SearchResultItem extends StatelessWidget {
  final Product article;
  final VoidCallback onTap;

  const _SearchResultItem({required this.article, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if ((article.prdNo ?? '').isNotEmpty) ...[CodeBadge(article.prdNo!), const SizedBox(height: 6)],
                  Text(
                    cleanDesignation(article.prdNom),
                    style: AppText.body.copyWith(fontWeight: FontWeight.w600),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right_rounded, color: AppColor.grey),
          ],
        ),
      ),
    );
  }
}
