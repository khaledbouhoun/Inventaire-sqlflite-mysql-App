import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

/// Inventory entry card. Shows the counted quantity (inv_qte) — never prd_qte.
class InventaireWidget extends StatelessWidget {
  final Invontaie item;

  const InventaireWidget({super.key, required this.item});

  @override
  Widget build(BuildContext context) {
    final qte = item.invQte; // null: invalid legacy expression, shown as —
    final state = item.isUploaded ?? SyncState.synced;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (item.invPrdNo != null && item.invPrdNo!.isNotEmpty) ...[CodeBadge(item.invPrdNo!), const SizedBox(height: 6)],
                      Text(
                        cleanDesignation(item.invPrdNom).isEmpty ? 'Article' : cleanDesignation(item.invPrdNom),
                        style: AppText.heading,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  constraints: const BoxConstraints(minWidth: 64),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: AppColor.primarySoft, borderRadius: BorderRadius.circular(12)),
                  child: Column(
                    children: [
                      Text(qte == null ? '—' : formatFrNumber(qte), style: AppText.number.copyWith(color: AppColor.primaryDark, fontSize: 20)),
                      const Text('Pcs', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColor.textMuted)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if ((item.invLempNom ?? '').isNotEmpty) AppPill(label: item.invLempNom!, icon: Icons.place_outlined),
                if ((item.invPntgNom ?? '').isNotEmpty) AppPill(label: item.invPntgNom!, icon: Icons.schedule_rounded),
                if ((item.invExp ?? '').isNotEmpty) AppPill.warning(label: 'Exp: ${item.invExp!}', icon: Icons.calculate_outlined, tabular: true),
                if (state == SyncState.pending)
                  const AppPill.warning(label: 'En attente', icon: Icons.cloud_upload_outlined)
                else if (state == SyncState.failed)
                  AppPill.danger(
                    label: item.syncErrorCode == SyncErrorCode.conflict ? 'Conflit' : 'À vérifier',
                    icon: Icons.error_outline_rounded,
                  )
                else
                  const AppPill.success(label: 'Synchronisé', icon: Icons.cloud_done_outlined),
              ],
            ),
            if (state == SyncState.failed) ...[
              const SizedBox(height: 8),
              Text(syncErrorLabel(item.syncErrorCode), style: AppText.muted.copyWith(fontSize: 12, color: AppColor.danger)),
            ],
            if (item.invDate != null) ...[
              const SizedBox(height: 8),
              Text(
                DateFormat("dd MMM | HH:mm").format(item.invDate!),
                style: AppText.muted.copyWith(fontSize: 12, fontFeatures: AppText.tabular),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
