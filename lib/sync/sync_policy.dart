import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/sync/sync_models.dart';

enum SyncDecisionKind {
  /// 200/201: mark the record synchronized.
  synced,

  /// 409: the caller must check whether the server holds the same record.
  conflict,

  /// Permanent refusal (404, 422, other 4xx): keep the record, flag it.
  failed,

  /// Transient server problem (5xx, 429...): keep pending, retry with backoff.
  retry,

  /// No answer (network, timeout): stop the pass, retry when back online.
  offline,

  /// 401/403 or missing API key: stop the pass, do not retry in a loop.
  unauthorized,

  /// 401 token_required / invalid_token: the employee must log in again.
  sessionExpired,

  /// 429, or 503 with Retry-After: stop the pass, wait [SyncDecision.retryAfter].
  rateLimited,
}

class SyncDecision {
  final SyncDecisionKind kind;
  final String? errorCode;
  final String? message;
  final Duration? retryAfter;

  const SyncDecision(this.kind, {this.errorCode, this.message, this.retryAfter});

  @override
  String toString() => 'SyncDecision($kind, $errorCode, $message)';
}

/// Fields that reference another server resource: a 422 on them means the
/// product / user / emplacement was deleted on the server.
const _referenceFields = {'inv_prd_no', 'gqr_prd_no', 'inv_usr_no', 'gqr_usr_no', 'inv_lemp_no', 'gqr_lemp_no', 'inv_pntg_no'};

/// Wait applied after a 429 that carries no Retry-After.
const Duration defaultRateLimitWait = Duration(seconds: 60);

/// Maps an HTTP outcome to what the sync queue must do with the record.
SyncDecision classifyUpload(ApiResponse r) {
  if (r.isApiKeyRejected) return const SyncDecision(SyncDecisionKind.unauthorized);
  if (!r.answered) return const SyncDecision(SyncDecisionKind.offline, errorCode: SyncErrorCode.network);

  final status = r.statusCode;
  if (status == 200 || status == 201) return const SyncDecision(SyncDecisionKind.synced);
  if (r.isSessionRejected) {
    return SyncDecision(SyncDecisionKind.sessionExpired, errorCode: SyncErrorCode.server, message: r.serverMessage);
  }
  if (status == 403 && (r.code == 'forbidden_employee' || r.code == 'admin_required')) {
    // This record cannot be sent with the current employee's account.
    return SyncDecision(SyncDecisionKind.failed, errorCode: SyncErrorCode.forbidden, message: r.serverMessage);
  }
  if (status == 401 || status == 403) return const SyncDecision(SyncDecisionKind.unauthorized);
  if (status == 429 || (status == 503 && r.retryAfter != null)) {
    return SyncDecision(
      SyncDecisionKind.rateLimited,
      errorCode: SyncErrorCode.server,
      message: 'HTTP $status',
      retryAfter: r.retryAfter ?? defaultRateLimitWait,
    );
  }
  if (status == 409) return SyncDecision(SyncDecisionKind.conflict, errorCode: SyncErrorCode.conflict, message: r.serverMessage);
  if (status == 404) {
    return SyncDecision(SyncDecisionKind.failed, errorCode: SyncErrorCode.notFound, message: r.serverMessage);
  }
  if (status == 422) return _validation(r);
  if (status == 408 || status == 425 || status >= 500) {
    return SyncDecision(SyncDecisionKind.retry, errorCode: SyncErrorCode.server, message: 'HTTP $status');
  }
  if (status >= 400) {
    return SyncDecision(SyncDecisionKind.failed, errorCode: SyncErrorCode.rejected, message: r.serverMessage ?? 'HTTP $status');
  }
  return SyncDecision(SyncDecisionKind.retry, errorCode: SyncErrorCode.server, message: 'HTTP $status');
}

SyncDecision _validation(ApiResponse r) {
  final body = r.body;
  final errors = body is Map && body['errors'] is Map ? body['errors'] as Map : const {};
  final messages = <String>[];
  var referenceMissing = false;
  errors.forEach((field, value) {
    if (_referenceFields.contains(field) && value.toString().toLowerCase().contains('invalid')) {
      referenceMissing = true;
    }
    if (value is List) {
      messages.addAll(value.map((e) => e.toString()));
    } else {
      messages.add(value.toString());
    }
  });
  final detail = messages.isEmpty ? (r.serverMessage ?? 'HTTP 422') : messages.join(' ');
  return SyncDecision(
    SyncDecisionKind.failed,
    errorCode: referenceMissing ? SyncErrorCode.notFound : SyncErrorCode.validation,
    message: detail,
  );
}
