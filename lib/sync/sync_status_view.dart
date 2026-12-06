import 'package:flutter/material.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/sync/sync_models.dart';

/// What the status card / badge shows, by priority.
enum SyncUiState { notConfigured, unauthorized, syncing, offline, serverDown, errors, pending, synced }

SyncUiState resolveSyncUiState({
  required ServerStatus server,
  required bool online,
  required bool syncing,
  required bool authBlocked,
  required SyncCounts counts,
}) {
  if (server == ServerStatus.notConfigured) return SyncUiState.notConfigured;
  if (server == ServerStatus.unauthorized || authBlocked) return SyncUiState.unauthorized;
  if (syncing) return SyncUiState.syncing;
  if (!online) return server == ServerStatus.serverError ? SyncUiState.serverDown : SyncUiState.offline;
  if (counts.failed > 0) return SyncUiState.errors;
  if (counts.pending > 0) return SyncUiState.pending;
  return SyncUiState.synced;
}

class SyncUiStyle {
  final Color fg;
  final Color bg;
  final IconData icon;

  /// Short label for the app-bar badge.
  final String badge;

  /// Sentence for the Home status card.
  final String title;
  const SyncUiStyle(this.fg, this.bg, this.icon, this.badge, this.title);
}

SyncUiStyle styleOfSyncState(SyncUiState s) {
  switch (s) {
    case SyncUiState.notConfigured:
      return const SyncUiStyle(
        AppColor.danger,
        AppColor.dangerSoft,
        Icons.key_off_rounded,
        'Config. invalide',
        'Configuration API invalide — application compilée sans clé API',
      );
    case SyncUiState.unauthorized:
      return const SyncUiStyle(
        AppColor.danger,
        AppColor.dangerSoft,
        Icons.key_off_rounded,
        'Clé refusée',
        'Clé API refusée par le serveur — synchronisation suspendue',
      );
    case SyncUiState.syncing:
      return const SyncUiStyle(
        AppColor.primaryColor,
        AppColor.primarySoft,
        Icons.cloud_sync_rounded,
        'Synchronisation…',
        'Synchronisation en cours…',
      );
    case SyncUiState.offline:
      return const SyncUiStyle(
        AppColor.danger,
        AppColor.dangerSoft,
        Icons.cloud_off_rounded,
        'Hors ligne',
        'Hors ligne — données enregistrées localement',
      );
    case SyncUiState.serverDown:
      return const SyncUiStyle(
        AppColor.danger,
        AppColor.dangerSoft,
        Icons.cloud_off_rounded,
        'Serveur indisponible',
        'Serveur indisponible — données enregistrées localement',
      );
    case SyncUiState.errors:
      return const SyncUiStyle(
        AppColor.danger,
        AppColor.dangerSoft,
        Icons.error_outline_rounded,
        'À vérifier',
        'En ligne — des éléments ont été refusés',
      );
    case SyncUiState.pending:
      return const SyncUiStyle(
        AppColor.warning,
        AppColor.warningSoft,
        Icons.cloud_upload_outlined,
        'En ligne',
        'En ligne — éléments en attente',
      );
    case SyncUiState.synced:
      return const SyncUiStyle(
        AppColor.success,
        AppColor.successSoft,
        Icons.cloud_done_rounded,
        'En ligne',
        'En ligne — tout est synchronisé',
      );
  }
}
