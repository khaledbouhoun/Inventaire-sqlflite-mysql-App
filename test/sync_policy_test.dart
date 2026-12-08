import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/class/api_messages.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/constant/app_config.dart';
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/employee_context.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/sync/sync_policy.dart';
import 'package:invontaire_local/sync/sync_status_view.dart';

void main() {
  group('HTTP outcome classification', () {
    SyncDecision c(int status, [dynamic body]) => classifyUpload(ApiResponse(statusCode: status, body: body));

    test('200/201 are synchronized', () {
      expect(c(200).kind, SyncDecisionKind.synced);
      expect(c(201).kind, SyncDecisionKind.synced);
    });

    test('409 asks for verification, never blind success', () {
      expect(c(409).kind, SyncDecisionKind.conflict);
    });

    test('404 flags the record, keeps it', () {
      final d = c(404, {'message': 'Product not found'});
      expect(d.kind, SyncDecisionKind.failed);
      expect(d.errorCode, SyncErrorCode.notFound);
    });

    test('422 extracts Laravel validation messages', () {
      final d = c(422, {
        'message': 'The inv qte field must be a number.',
        'errors': {
          'inv_qte': ['The inv qte field must be a number.'],
        },
      });
      expect(d.kind, SyncDecisionKind.failed);
      expect(d.errorCode, SyncErrorCode.validation);
      expect(d.message, contains('must be a number'));
    });

    test('422 on a deleted product is reported as "not found"', () {
      final d = c(422, {
        'errors': {
          'inv_prd_no': ['The selected inv prd no is invalid.'],
        },
      });
      expect(d.errorCode, SyncErrorCode.notFound);
    });

    test('401/403 with API key code stop the queue', () {
      expect(c(401, {'code': 'invalid_api_key'}).kind, SyncDecisionKind.unauthorized);
      expect(c(401, {'message': 'Unauthorized: Invalid or missing API key.'}).kind, SyncDecisionKind.unauthorized);
      expect(c(403).kind, SyncDecisionKind.unauthorized);
    });

    test('5xx are retried later; 429 pauses the queue (rate limited)', () {
      expect(c(500).kind, SyncDecisionKind.retry);
      expect(c(503).kind, SyncDecisionKind.retry);
      expect(c(429).kind, SyncDecisionKind.rateLimited);
    });

    test('network failure and timeout stop the pass as offline', () {
      expect(classifyUpload(const ApiResponse.failed(ApiFailure.network)).kind, SyncDecisionKind.offline);
      expect(classifyUpload(const ApiResponse.failed(ApiFailure.timeout)).kind, SyncDecisionKind.offline);
    });

    test('other 4xx are permanent refusals', () {
      expect(c(400).kind, SyncDecisionKind.failed);
    });
  });

  group('Scenario 4 — APK built without API key', () {
    test('no request is sent and the error is a configuration error, not "offline"', () async {
      expect(AppConfig.isApiKeyConfigured, isFalse, reason: 'tests run without --dart-define API_KEY');
      final r = await Crud().get('https://example.invalid/api/test');
      expect(r.failure, ApiFailure.missingApiKey);
      expect(r.isApiKeyRejected, isTrue);
      expect(classifyUpload(r).kind, SyncDecisionKind.unauthorized);
      final (title, message) = describeApiProblem(r);
      expect(title, 'Configuration invalide');
      expect(message, contains('sans clé API'));
    });

    test('status shows "configuration invalide", never "Hors ligne"', () {
      final s = resolveSyncUiState(
        server: ServerStatus.notConfigured,
        online: false,
        syncing: false,
        authBlocked: false,
        counts: const SyncCounts(pendingInventory: 3),
      );
      expect(s, SyncUiState.notConfigured);
      expect(styleOfSyncState(s).badge, isNot('Hors ligne'));
    });
  });

  group('Status card priorities', () {
    SyncUiState r({ServerStatus server = ServerStatus.ok, bool online = true, bool syncing = false, bool auth = false, SyncCounts counts = const SyncCounts()}) =>
        resolveSyncUiState(server: server, online: online, syncing: syncing, authBlocked: auth, counts: counts);

    test('401 shows invalid key, not offline', () {
      expect(r(server: ServerStatus.unauthorized), SyncUiState.unauthorized);
      expect(r(auth: true), SyncUiState.unauthorized);
    });
    test('offline / server down / syncing / errors / pending / synced', () {
      expect(r(online: false, server: ServerStatus.unreachable), SyncUiState.offline);
      expect(r(online: false, server: ServerStatus.serverError), SyncUiState.serverDown);
      expect(r(syncing: true), SyncUiState.syncing);
      expect(r(counts: const SyncCounts(failed: 1, pendingQr: 2)), SyncUiState.errors);
      expect(r(counts: const SyncCounts(pendingQr: 2)), SyncUiState.pending);
      expect(r(), SyncUiState.synced);
    });
    test('wrong password (401 without API key code) is not an API key problem', () {
      const r = ApiResponse(statusCode: 401, body: {'message': 'Invalid credentials'});
      expect(r.isApiKeyRejected, isFalse);
    });
  });

  group('Employee context', () {
    test('detects round and emplacement changes', () {
      final before = User(usrNo: 7, usrLemp: 1, usrLempNom: 'Dépôt A', usrPntg: 1, usrPntgNom: 'Tour 1');
      final after = User(usrNo: 7, usrLemp: 2, usrLempNom: 'Dépôt B', usrPntg: 2, usrPntgNom: 'Tour 2');
      final change = EmployeeContextChange.between(before, after);
      expect(change.hasChanged, isTrue);
      expect(change.describe(), contains('Tournée : Tour 2'));
      expect(change.describe(), contains('Emplacement : Dépôt B'));
      expect(EmployeeContextChange.between(before, before).hasChanged, isFalse);
    });

    test('missing round or emplacement blocks inventory with a clear message', () {
      expect(EmployeeContextChange.missingContext(User(usrNo: 7, usrLemp: 1)), contains('tournée'));
      expect(EmployeeContextChange.missingContext(User(usrNo: 7, usrPntg: 1)), contains('emplacement'));
      expect(EmployeeContextChange.missingContext(User(usrNo: 7, usrLemp: 1, usrPntg: 1)), isNull);
    });
  });

  test('UUIDs are v4 and unique', () {
    final ids = {for (var i = 0; i < 1000; i++) newUuid()};
    expect(ids.length, 1000);
    expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(ids.first), isTrue);
  });

  test('retry backoff grows and is capped at 5 minutes', () {
    expect(retryDelay(0), const Duration(seconds: 5));
    expect(retryDelay(3), const Duration(minutes: 1));
    expect(retryDelay(50), const Duration(minutes: 5));
  });
}
