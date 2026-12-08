import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/controoler/home_controller.dart';
import 'package:intl/intl.dart';
import 'package:invontaire_local/fonctions/alertexitapp.dart';
import 'package:invontaire_local/sync/sync_status_view.dart';
import 'package:invontaire_local/view/widget/Goto_widget.dart';
import 'package:invontaire_local/view/widget/onlinewidget.dart';
import 'package:invontaire_local/view/widget/ui_kit.dart';

class Home extends StatelessWidget {
  const Home({super.key});

  @override
  Widget build(BuildContext context) {
    return GetBuilder<HomeController>(
      init: HomeController(),
      builder: (controller) {
        return Scaffold(
          backgroundColor: AppColor.background,
          appBar: AppBar(
            toolbarHeight: 64,
            titleSpacing: 16,
            title: const AppBarTitle(title: 'Inventaire', subtitle: 'Tableau de bord'),
            actions: [
              const OnlineWidget(),
              PopupMenuButton<String>(
                tooltip: 'Menu',
                icon: const Icon(Icons.more_vert_rounded, color: AppColor.black),
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'refresh',
                    child: ListTile(leading: Icon(Icons.refresh_rounded), title: Text('Actualiser'), contentPadding: EdgeInsets.zero),
                  ),
                  PopupMenuItem(
                    value: 'issues',
                    child: ListTile(leading: Icon(Icons.rule_rounded), title: Text('Éléments à vérifier'), contentPadding: EdgeInsets.zero),
                  ),
                  PopupMenuItem(
                    value: 'backup',
                    child: ListTile(leading: Icon(Icons.save_alt_rounded), title: Text('Sauvegarder la base'), contentPadding: EdgeInsets.zero),
                  ),
                  PopupMenuItem(
                    value: 'logout',
                    child: ListTile(
                      leading: Icon(Icons.logout_rounded, color: AppColor.danger),
                      title: Text('Déconnexion', style: TextStyle(color: AppColor.danger)),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ],
                onSelected: (value) {
                  if (value == 'refresh') {
                    controller.onRefresh();
                  } else if (value == 'issues') {
                    controller.goToSyncIssues();
                  } else if (value == 'backup') {
                    controller.exportDatabase();
                  } else if (value == 'logout') {
                    controller.onLogout();
                  }
                },
              ),
              const SizedBox(width: 4),
            ],
          ),
          body: PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) alertExitApp();
            },
            child: SafeArea(
              child: RefreshIndicator(
                onRefresh: controller.onRefresh,
                child: Obx(() {
                  if (controller.isLoading.value) {
                    return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
                  }
                  return ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    children: [
                      _UserBadge(
                        name: controller.user?.usrNom ?? '',
                        emplacement: controller.user?.usrLempNom ?? '',
                        pointage: controller.user?.usrPntgNom ?? '',
                      ),
                      const SizedBox(height: 12),
                      _SyncCard(onShowIssues: controller.goToSyncIssues),
                      const SizedBox(height: 24),
                      const Padding(
                        padding: EdgeInsets.only(left: 4, bottom: 10),
                        child: Text(
                          'ACTIONS RAPIDES',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppColor.textMuted, letterSpacing: 1),
                        ),
                      ),
                      GotoWidget(
                        text: "Liste Inventaire",
                        subtitle: "Saisir et consulter les comptages",
                        icon: Icons.fact_check_outlined,
                        onTap: controller.goToInventaireList,
                      ),
                      // Hidden for barcode clients (set by the administrator).
                      if (controller.appController.qrGenerationEnabled)
                        GotoWidget(
                          text: "Génération Code Qr",
                          subtitle: "Créer et imprimer les tickets QR",
                          icon: Icons.qr_code_2_rounded,
                          color: AppColor.success,
                          background: AppColor.successSoft,
                          onTap: controller.goToQrCodeSettings,
                        ),
                    ],
                  );
                }),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _UserBadge extends StatelessWidget {
  final String name;
  final String emplacement;
  final String pointage;
  const _UserBadge({required this.name, required this.emplacement, required this.pointage});

  @override
  Widget build(BuildContext context) {
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    return AppCard(
      child: Row(
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: AppColor.primaryColor,
            child: Text(initial, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name.isEmpty ? 'Utilisateur' : name, style: AppText.heading, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    if (emplacement.isNotEmpty) AppPill(label: emplacement, icon: Icons.place_outlined),
                    if (pointage.isNotEmpty) AppPill(label: pointage, icon: Icons.schedule_rounded),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Synchronization state: online/offline, pending, refused items, last sync.
class _SyncCard extends StatelessWidget {
  final VoidCallback onShowIssues;
  const _SyncCard({required this.onShowIssues});

  @override
  Widget build(BuildContext context) {
    final app = Get.find<AppController>();
    final sync = app.sync;
    return Obx(() {
      final c = sync.counts.value;
      final state = resolveSyncUiState(
        server: app.serverStatus.value,
        online: app.isOnline.value,
        syncing: sync.isSyncing.value,
        authBlocked: sync.authBlocked.value,
        counts: c,
      );
      final st = styleOfSyncState(state);
      final last = sync.lastSuccess.value;
      final detail = sync.lastError.value;
      final pendingQr = c.pendingQr + c.pendingProducts;
      // Barcode clients: the QR counter only shows if old QR work is left.
      final showQr = app.qrGenerationEnabled || pendingQr > 0;

      return AppCard(
        onTap: c.failed > 0 ? onShowIssues : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconTile(icon: st.icon, color: st.fg, background: st.bg, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(st.title, style: AppText.body.copyWith(fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        last == null ? 'Aucune synchronisation complète' : 'Dernière synchronisation : ${DateFormat('dd/MM HH:mm').format(last)}',
                        style: AppText.muted.copyWith(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                if (!sync.isSyncing.value && state != SyncUiState.notConfigured)
                  IconButton(
                    tooltip: 'Synchroniser maintenant',
                    icon: const Icon(Icons.sync_rounded),
                    onPressed: () async {
                      if (await app.verifyOnline()) sync.requestSync(reason: 'manual', force: true);
                    },
                  ),
              ],
            ),
            if (detail != null && state != SyncUiState.synced) ...[
              const SizedBox(height: 10),
              Text(detail, style: AppText.muted.copyWith(fontSize: 12.5, color: st.fg)),
            ],
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _Stat(label: 'Inventaire en attente', value: c.pendingInventory, color: c.pendingInventory > 0 ? AppColor.warning : AppColor.success),
                ),
                if (showQr) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: _Stat(label: 'QR en attente', value: pendingQr, color: pendingQr > 0 ? AppColor.warning : AppColor.success),
                  ),
                ],
                const SizedBox(width: 8),
                Expanded(
                  child: _Stat(label: 'À vérifier', value: c.failed, color: c.failed > 0 ? AppColor.danger : AppColor.success),
                ),
              ],
            ),
            if (c.failed > 0) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  onPressed: onShowIssues,
                  icon: const Icon(Icons.chevron_right_rounded),
                  label: const Text('Voir les éléments à vérifier'),
                ),
              ),
            ],
          ],
        ),
      );
    });
  }
}

class _Stat extends StatelessWidget {
  final String label;
  final int value;
  final Color color;
  const _Stat({required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(color: AppColor.background, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(formatFrNumber(value), style: AppText.number.copyWith(color: color)),
          Text(label, style: AppText.muted.copyWith(fontSize: 12), overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}
