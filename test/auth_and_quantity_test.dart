import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/sync/quantity_expression.dart';
import 'package:invontaire_local/sync/sync_policy.dart';
import 'package:invontaire_local/sync/sync_models.dart';

void main() {
  group('quantity expressions (same grammar as the server)', () {
    test('valid expressions', () {
      expect(evaluateQuantity('12'), 12);
      expect(evaluateQuantity('3*4+2'), 14);
      expect(evaluateQuantity('2,5*(4-1)'), 7.5);
      expect(evaluateQuantity(' 10 / 4 '), 2.5);
      expect(evaluateQuantity('-3+5'), 2);
      expect(evaluateQuantity('2^3^2'), 512);
      expect(evaluateQuantity('5.'), 5, reason: 'accepted by the previous form validator');
      expect(evaluateQuantity('.5'), 0.5);
    });

    test('invalid expressions give null, never 0', () {
      for (final bad in [null, '', '   ', '2*(', '1/0', 'abc', '3+', '2**3', '()', '1e5', '1..2', '0^-1', '9' * 300]) {
        expect(evaluateQuantity(bad), isNull, reason: '$bad');
      }
    });
  });

  group('HTTP answers', () {
    test('Retry-After header (seconds or HTTP date) and body field', () {
      expect(const ApiResponse(statusCode: 429, headers: {'retry-after': '17'}).retryAfter, const Duration(seconds: 17));
      expect(const ApiResponse(statusCode: 503, body: {'retry_after': 3}).retryAfter, const Duration(seconds: 3));
      expect(const ApiResponse(statusCode: 429).retryAfter, isNull);
      final date = ApiResponse(statusCode: 429, headers: {'retry-after': 'Sun, 06 Nov 1994 08:49:37 GMT'}).retryAfter;
      expect(date, Duration.zero, reason: 'a date in the past means no wait');
    });

    test('a refused employee token is not mistaken for a refused API key', () {
      const expired = ApiResponse(statusCode: 401, body: {'code': 'invalid_token', 'message': 'Session expired or invalid: please log in again.'});
      const key = ApiResponse(statusCode: 401, body: {'code': 'invalid_api_key', 'message': 'Unauthorized: Invalid or missing API key.'});
      expect((expired.isSessionRejected, expired.isApiKeyRejected), (true, false));
      expect((key.isSessionRejected, key.isApiKeyRejected), (false, true));
      expect(classifyUpload(expired).kind, SyncDecisionKind.sessionExpired);
      expect(classifyUpload(key).kind, SyncDecisionKind.unauthorized);
    });

    test('ownership / admin refusals flag the record instead of pausing everything', () {
      const r = ApiResponse(statusCode: 403, body: {'code': 'forbidden_employee'});
      final d = classifyUpload(r);
      expect((d.kind, d.errorCode), (SyncDecisionKind.failed, SyncErrorCode.forbidden));
    });

    test('429 and 503+Retry-After pause; plain 503 retries later', () {
      expect(classifyUpload(const ApiResponse(statusCode: 429, headers: {'retry-after': '5'})).retryAfter, const Duration(seconds: 5));
      expect(classifyUpload(const ApiResponse(statusCode: 503, headers: {'retry-after': '2'})).kind, SyncDecisionKind.rateLimited);
      expect(classifyUpload(const ApiResponse(statusCode: 503)).kind, SyncDecisionKind.retry);
    });
  });

  group('session', () {
    test('built from the login answer, with token and assignment', () {
      final s = Session.fromLoginAnswer({
        'usr_no': 7,
        'usr_nom': 'employe',
        'usr_lemp': 1,
        'usr_pntg': 2,
        'usr_lemp_nom': 'Dépôt A',
        'usr_pntg_nom': 'Tour 2',
        'usr_role': 'employee',
        'token': '1|abc',
        'expires_at': '2027-01-05T10:00:00+00:00',
      })!;
      expect((s.usrNo, s.token, s.usrLemp, s.usrPntgNom, s.isAdmin), (7, '1|abc', 1, 'Tour 2', false));
      expect(s.isExpired(DateTime.utc(2027, 1, 5, 9)), isFalse);
      expect(s.isExpired(DateTime.utc(2027, 1, 5, 11)), isTrue);
      final copy = Session.fromJson(s.toJson());
      expect((copy.token, copy.expiresAt, copy.usrLempNom), (s.token, s.expiresAt, s.usrLempNom));
    });

    test('old server answer (no token): session without token', () {
      final s = Session.fromLoginAnswer({'usr_no': 7, 'usr_nom': 'employe', 'usr_lemp': 1, 'usr_pntg': 1})!;
      expect(s.hasToken, isFalse);
    });

    test('the token is sent as Bearer with the device id; logout forgets it', () async {
      final m = SessionManager.instance..store = MemorySessionStore();
      await m.load(deviceId: 'dev-1');
      await m.start(const Session(usrNo: 7, usrNom: 'employe', token: '1|abc'));
      expect(Crud.requestHeaders['Authorization'], 'Bearer 1|abc');
      expect(Crud.requestHeaders['X-Authorization'], 'Bearer 1|abc');
      expect(Crud.requestHeaders['X-Device-Id'], 'dev-1');
      expect(m.deviceName, 'mobile-dev-1');
      await m.end();
      expect(Crud.requestHeaders.containsKey('Authorization'), isFalse);
      expect(Crud.requestHeaders.containsKey('X-Authorization'), isFalse);
      expect(await m.store.read(), isNull);
    });
  });
}
