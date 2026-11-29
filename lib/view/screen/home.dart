import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/controoler/home_controller.dart';
import 'package:invontaire_local/fonctions/alertexitapp.dart';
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
                      const _SyncCard(),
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

/// Online state plus pending (offline) items vs. synced.
class _SyncCard extends StatelessWidget {
  const _SyncCard();

  @override
  Widget build(BuildContext context) {
    final app = Get.find<AppController>();
    return Obx(() {
      final pendingInv = app.countInvontaies.value;
      final pendingQr = app.countGestQr.value;
      final pending = pendingInv + pendingQr;
      final uploading = app.isUploading.value;
      final online = app.isOnline.value;

      final Color fg;
      final Color bg;
      final IconData icon;
      final String title;
      if (uploading) {
        fg = AppColor.primaryColor;
        bg = AppColor.primarySoft;
        icon = Icons.cloud_sync_rounded;
        title = 'Synchronisation en cours…';
      } else if (!online) {
        fg = AppColor.danger;
        bg = AppColor.dangerSoft;
        icon = Icons.cloud_off_rounded;
        title = 'Hors ligne — données enregistrées localement';
      } else if (pending > 0) {
        fg = AppColor.warning;
        bg = AppColor.warningSoft;
        icon = Icons.cloud_upload_outlined;
        title = 'En ligne — éléments en attente';
      } else {
        fg = AppColor.success;
        bg = AppColor.successSoft;
        icon = Icons.cloud_done_rounded;
        title = 'En ligne — tout est synchronisé';
      }

      return AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                IconTile(icon: icon, color: fg, background: bg, size: 40),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: AppText.body.copyWith(fontWeight: FontWeight.w700))),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: _Stat(label: 'Inventaire en attente', value: pendingInv, color: pendingInv > 0 ? AppColor.warning : AppColor.success),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _Stat(label: 'QR en attente', value: pendingQr, color: pendingQr > 0 ? AppColor.warning : AppColor.success),
                ),
              ],
            ),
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
