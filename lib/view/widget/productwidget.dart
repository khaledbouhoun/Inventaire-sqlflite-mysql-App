import 'package:flutter/material.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';
import 'package:qr_flutter/qr_flutter.dart';

/// Product row for the QR ticket generation list.
/// This is the ONLY place where the product stock quantity (QTÉ) is shown.
String? _fmt(String? raw) => raw == null ? null : formatFrNumber(num.tryParse(raw) ?? 0);

class ProductWidget extends StatelessWidget {
  final Product item;
  final VoidCallback? onTap;
  final Widget? trailingWidget;
  final bool selected;

  const ProductWidget({super.key, required this.item, this.onTap, this.trailingWidget, this.selected = false});

  @override
  Widget build(BuildContext context) {
    final bool qrExists = (item.prdQr != null && item.prdQr!.isNotEmpty);
    final String? qty = item.prdQte != null ? formatFrNumber(item.prdQte) : _fmt(qtyFromDesignation(item.prdNom));

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        onTap: onTap,
        borderColor: selected ? AppColor.primaryColor : null,
        color: selected ? AppColor.primarySoft.withValues(alpha: 0.4) : null,
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Container(
              width: 56,
              height: 56,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: qrExists ? Colors.white : AppColor.background,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: qrExists ? AppColor.success.withValues(alpha: 0.35) : AppColor.border),
              ),
              child: qrExists
                  ? QrImageView(
                      data: item.prdQr!,
                      padding: EdgeInsets.zero,
                      backgroundColor: Colors.white,
                      version: QrVersions.auto,
                      errorStateBuilder: (cxt, err) => const Center(child: Icon(Icons.error_outline, color: AppColor.danger)),
                    )
                  : const Icon(Icons.qr_code_2_rounded, size: 28, color: AppColor.grey),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  CodeBadge(item.prdNo ?? 'N/A'),
                  const SizedBox(height: 6),
                  Text(cleanDesignation(item.prdNom), style: AppText.heading.copyWith(fontSize: 15), maxLines: 2, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 6),
                  qrExists
                      ? const AppPill.success(label: 'QR Code existant', icon: Icons.check_circle_rounded)
                      : const AppPill.warning(label: 'QR à générer', icon: Icons.info_outline_rounded),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (qty != null) QtyBadge(qty),
                if (trailingWidget != null) ...[if (qty != null) const SizedBox(height: 8), trailingWidget!],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
