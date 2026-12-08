import 'dart:math';

/// Values of the existing `uploaded` (products) and `is_uploaded`
/// (gestqr, invontaie) SQLite columns. Old app versions only wrote 0/1,
/// so rows created before the upgrade keep their meaning.
class SyncState {
  SyncState._();

  /// Saved locally, waiting to be sent (retried automatically).
  static const int pending = 0;

  /// Confirmed by the server.
  static const int synced = 1;

  /// Refused by the server: kept locally, needs the employee's attention.
  /// Never retried automatically and never deleted by a refresh.
  static const int failed = 2;
}

/// Machine-readable reason stored in `sync_error_code`.
class SyncErrorCode {
  SyncErrorCode._();

  static const String conflict = 'conflict';
  static const String validation = 'validation';
  static const String notFound = 'not_found';
  static const String rejected = 'rejected';

  /// The record belongs to another employee or needs an administrator.
  static const String forbidden = 'forbidden';
  static const String server = 'server'; // transient, record stays pending
  static const String network = 'network'; // transient, record stays pending
}

/// French, non-technical explanation shown to employees.
String syncErrorLabel(String? code) {
  switch (code) {
    case SyncErrorCode.conflict:
      return 'Conflit : une valeur plus récente existe sur le serveur.';
    case SyncErrorCode.validation:
      return 'Données refusées par le serveur.';
    case SyncErrorCode.notFound:
      return "L'article n'existe plus sur le serveur.";
    case SyncErrorCode.rejected:
      return 'Envoi refusé par le serveur.';
    case SyncErrorCode.forbidden:
      return "Envoi refusé : cette saisie n'appartient pas à l'employé connecté.";
    case SyncErrorCode.server:
      return 'Serveur momentanément indisponible, nouvel essai automatique.';
    case SyncErrorCode.network:
      return 'Connexion interrompue, nouvel essai automatique.';
    default:
      return 'Erreur de synchronisation.';
  }
}

/// RFC 4122 version 4 identifier (no extra dependency needed).
String newUuid([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String hex(int from, int to) => b.sublist(from, to).map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}

/// Pending / failed counters shown in the status card.
class SyncCounts {
  final int pendingQr;
  final int pendingProducts;
  final int pendingInventory;
  final int failed;

  const SyncCounts({this.pendingQr = 0, this.pendingProducts = 0, this.pendingInventory = 0, this.failed = 0});

  int get pending => pendingQr + pendingProducts + pendingInventory;

  /// Everything not yet confirmed by the server (pending + needs attention).
  int get unsynced => pending + failed;
}

/// What one synchronization pass achieved.
class SyncReport {
  int uploaded = 0;
  int failed = 0;
  int retryLater = 0;

  /// Server changes applied from the change feed (lines updated/added/removed).
  int downloaded = 0;

  /// Unsent local values whose server line was deleted (to resolve).
  int deletedOnServer = 0;

  /// Set when the pass stopped early.
  SyncAbort? aborted;

  bool get completed => aborted == null && retryLater == 0;

  void add(SyncReport other) {
    uploaded += other.uploaded;
    failed += other.failed;
    retryLater += other.retryLater;
    downloaded += other.downloaded;
    deletedOnServer += other.deletedOnServer;
    aborted = other.aborted ?? aborted;
  }

  @override
  String toString() =>
      'SyncReport(uploaded: $uploaded, failed: $failed, retryLater: $retryLater, downloaded: $downloaded, deletedOnServer: $deletedOnServer, aborted: $aborted)';
}

enum SyncAbort {
  /// Server not reachable (offline, timeout).
  offline,

  /// API key refused / missing: stop, never hammer the server.
  unauthorized,

  /// The employee's token was refused (expired / revoked): stop until they
  /// log in again. Nothing is lost: records stay pending.
  sessionExpired,

  /// HTTP 429 (or 503 busy with Retry-After): stop the pass immediately and
  /// wait at least the time the server asked for.
  rateLimited,

  /// Nobody is logged in: pending records wait for their employee.
  sessionRequired,
}

/// Backoff between automatic retries: 5 s, 15 s, 30 s, 1 min, 2 min, then 5 min.
Duration retryDelay(int attempt) {
  const steps = [5, 15, 30, 60, 120, 300];
  return Duration(seconds: steps[attempt.clamp(0, steps.length - 1)]);
}

/// What one page of the server change feed did on the phone.
class ChangeApplyResult {
  /// Synchronized lines updated or added from the server.
  int updated = 0;

  /// Synchronized lines removed because they were deleted on the server.
  int removed = 0;

  /// Unsent local values whose server line was deleted: kept, shown as
  /// conflicts to resolve.
  int deletedConflicts = 0;

  @override
  String toString() => 'ChangeApplyResult(updated: $updated, removed: $removed, deletedConflicts: $deletedConflicts)';
}
