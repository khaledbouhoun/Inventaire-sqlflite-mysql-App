import 'dart:convert';
import 'dart:async';

import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/sync/sync_api.dart';

/// In-memory model of the Laravel API, implementing the same rules as the
/// real controllers (GestQrController / InvontaieController::store), with
/// hooks to inject failures. Shared by several "devices" in a test.
class FakeServer {
  final Map<String, Map<String, dynamic>> products = {};
  final List<Map<String, dynamic>> gestqr = [];
  final Map<String, Map<String, dynamic>> inventory = {};
  int _invSeq = 0;

  /// Change numbers (App\\Services\\SyncSequence): every write bumps it.
  int changeSeq = 0;

  /// False: server without the change feed (404, as before the deletion work).
  bool feedSupported = true;

  /// Send `X-API-KEY`? false simulates a rotated / wrong key.
  bool apiKeyValid = true;

  /// Old server (before the sync deployment): 409 without the record.
  bool legacyGestQr409 = false;

  /// False: server deployed before POST /gestqr/generate (404).
  bool generateSupported = true;

  /// Server with the Dec 2026 refresh lists (`?with_deleted=1`): deletions
  /// made through the API are listed as tombstones (X-Sync-Tombstones: 1).
  bool tombstonesSupported = false;

  /// QR records deleted through the API: 'lemp|usr|prd'.
  final Set<String> gestqrDeletions = {};

  /// Back-office DELETE /gestqr: [hard] = removed outside the API (no trace).
  void adminDeleteQr(int lemp, int usr, String prd, {bool hard = false}) {
    gestqr.removeWhere((g) => g['gqr_lemp_no'] == lemp && g['gqr_usr_no'] == usr && g['gqr_prd_no'] == prd);
    if (!hard) gestqrDeletions.add('$lemp|$usr|$prd');
  }

  /// Requests without a personal token are refused (401 token_required), as
  /// on the production server once ALLOW_LEGACY_CLIENTS is off.
  bool requireToken = false;

  void addProduct(String no, String nom, {String? qr}) => products[no] = {'prd_no': no, 'prd_nom': nom, 'prd_qr': qr, 'prd_qte': null};

  String _key(Map<String, dynamic> b) => '${b['inv_lemp_no']}|${b['inv_pntg_no']}|${b['inv_usr_no']}|${b['inv_prd_no']}';

  ApiResponse _unauth() => const ApiResponse(statusCode: 401, body: {'code': 'invalid_api_key', 'message': 'Unauthorized: Invalid or missing API key.'});

  static const forbiddenEmployee = ApiResponse(
    statusCode: 403,
    body: {'status': 'error', 'code': 'forbidden_employee', 'message': 'This record belongs to another employee.'},
  );

  ApiResponse postGestQr(Map<String, dynamic> b, {int? actor}) {
    if (!apiKeyValid) return _unauth();
    if (actor != null && b['gqr_usr_no'] != actor) return forbiddenEmployee;
    if (!products.containsKey(b['gqr_prd_no'])) {
      return const ApiResponse(
        statusCode: 422,
        body: {
          'message': 'The selected gqr prd no is invalid.',
          'errors': {
            'gqr_prd_no': ['The selected gqr prd no is invalid.'],
          },
        },
      );
    }
    final existing = gestqr.where(
      (g) => g['gqr_lemp_no'] == b['gqr_lemp_no'] && g['gqr_usr_no'] == b['gqr_usr_no'] && g['gqr_prd_no'] == b['gqr_prd_no'],
    );
    if (existing.isNotEmpty) {
      return ApiResponse(
        statusCode: 409,
        body: {
          'status': 'error',
          'message': 'This product already exists for this user and emplacement.',
          if (!legacyGestQr409) 'code': 'duplicate',
          if (!legacyGestQr409) 'data': existing.first,
        },
      );
    }
    final mine = gestqr.where((g) => g['gqr_lemp_no'] == b['gqr_lemp_no'] && g['gqr_usr_no'] == b['gqr_usr_no']);
    final next = mine.isEmpty ? 1 : mine.map((g) => g['gqr_no'] as int).reduce((a, c) => a > c ? a : c) + 1;
    final row = {
      'gqr_no': next,
      'gqr_lemp_no': b['gqr_lemp_no'],
      'gqr_usr_no': b['gqr_usr_no'],
      'gqr_prd_no': b['gqr_prd_no'],
      'gqr_date': b['gqr_date'],
    };
    gestqr.add(row);
    gestqrDeletions.remove('${b['gqr_lemp_no']}|${b['gqr_usr_no']}|${b['gqr_prd_no']}');
    return ApiResponse(statusCode: 201, body: {'status': 'success', 'data': row});
  }

  /// POST /gestqr/generate (GestQrController::generate): the product's QR
  /// value and the QR record in one transaction. A duplicate still stores
  /// the value and answers 409 with the existing record.
  ApiResponse generateQr(Map<String, dynamic> b, {int? actor}) {
    if (!generateSupported) return const ApiResponse(statusCode: 404, body: {'message': 'Not Found'});
    if (!apiKeyValid) return _unauth();
    if (actor != null && b['gqr_usr_no'] != actor) return forbiddenEmployee;
    final product = products[b['gqr_prd_no']];
    if (product == null || (b['prd_qr'] ?? '').toString().isEmpty) {
      final field = product == null ? 'gqr_prd_no' : 'prd_qr';
      return ApiResponse(statusCode: 422, body: {
        'message': 'The $field field is invalid.',
        'errors': {field: ['The $field field is invalid.']},
      });
    }
    final before = gestqr.length;
    final res = postGestQr(b, actor: actor);
    if (res.statusCode == 201 || res.statusCode == 409) {
      product['prd_qr'] = b['prd_qr'];
      final body = Map<String, dynamic>.of(res.body as Map<String, dynamic>)
        ..['product'] = {'prd_no': product['prd_no'], 'prd_qr': product['prd_qr']};
      if (res.statusCode == 201) body['code'] = 'created';
      return ApiResponse(statusCode: res.statusCode, body: body);
    }
    assert(gestqr.length == before);
    return res;
  }

  /// [actor]: employee of the token (null: legacy client, shared key only).
  ApiResponse postInventory(Map<String, dynamic> b, {int? actor}) {
    if (!apiKeyValid) return _unauth();
    // Never trust inv_usr_no: it must be the authenticated employee.
    if (actor != null && b['inv_usr_no'] != actor) return forbiddenEmployee;
    final errors = <String, List<String>>{};
    if (actor != null && (b['inv_uuid'] ?? '') == '') errors['inv_uuid'] = ['The inv uuid field is required.'];
    if ((b['inv_uuid'] ?? '') != '' && b['inv_client_rev'] is! int) {
      errors['inv_client_rev'] = ['The inv client rev field is required when inv uuid is present.'];
    }
    if (b['inv_qte'] is! num) errors['inv_qte'] = ['The inv qte field must be a number.'];
    if ((b['inv_exp'] ?? '').toString().isEmpty) errors['inv_exp'] = ['The inv exp field is required.'];
    if (!products.containsKey(b['inv_prd_no'])) errors['inv_prd_no'] = ['The selected inv prd no is invalid.'];
    if (errors.isNotEmpty) {
      return ApiResponse(statusCode: 422, body: {'message': errors.values.first.first, 'errors': errors});
    }
    final key = _key(b);
    final uuid = b['inv_uuid'] as String?;
    final clientRev = b['inv_client_rev'] as int?;
    final baseRev = b['base_rev'] as int?;
    final baseNo = b['base_no'] as int?;
    final existing = inventory[key];
    if (existing == null) {
      if (uuid != null && baseRev != null && baseRev > 0 && baseNo != null) {
        // Deleted outside the API: the copy came from the server.
        return ApiResponse(statusCode: 409, body: {
          'status': 'error',
          'code': 'deleted_on_server',
          'data': {..._identity(b), 'inv_no': null, 'inv_exp': null, 'inv_qte': null, 'inv_rev': null, 'inv_deleted': true},
        });
      }
      final row = {..._identity(b), 'inv_no': ++_invSeq, 'inv_exp': b['inv_exp'], 'inv_qte': (b['inv_qte'] as num).toDouble(), 'inv_date': b['inv_date'], 'inv_rev': 1, 'inv_uuid': uuid, 'inv_client_rev': clientRev, 'inv_updated_at': _stamp(), 'inv_corrected': false, 'inv_deleted': false, 'inv_seq': ++changeSeq};
      inventory[key] = row;
      return ApiResponse(statusCode: 201, body: {'status': 'success', 'code': 'created', 'data': Map.of(row)});
    }
    final rev = existing['inv_rev'] as int;
    if (existing['inv_deleted'] == true) {
      // The administrator's deletion wins over anything based on the deleted
      // line; only a new count (no base, another edit id) is stored again.
      final freshCount = uuid != null && baseNo == null && (baseRev == null || baseRev == 0) && existing['inv_uuid'] != uuid;
      if (freshCount) {
        existing
          ..['inv_exp'] = b['inv_exp']
          ..['inv_qte'] = (b['inv_qte'] as num).toDouble()
          ..['inv_updated_at'] = _stamp()
          ..['inv_rev'] = rev + 1
          ..['inv_uuid'] = uuid
          ..['inv_client_rev'] = clientRev
          ..['inv_deleted'] = false
          ..['inv_seq'] = ++changeSeq;
        return ApiResponse(statusCode: 201, body: {'status': 'success', 'code': 'created', 'data': Map.of(existing)});
      }
      return ApiResponse(statusCode: 409, body: {'status': 'error', 'code': 'deleted_on_server', 'data': Map.of(existing)});
    }
    if (uuid != null && baseNo != null && baseNo != existing['inv_no']) {
      return ApiResponse(statusCode: 409, body: {'status': 'error', 'code': 'stale_revision', 'data': Map.of(existing)});
    }
    if (uuid != null) {
      if (existing['inv_uuid'] == uuid) {
        final applied = existing['inv_client_rev'] as int?;
        if (clientRev != null && applied != null && clientRev <= applied) {
          return ApiResponse(statusCode: 200, body: {'status': 'success', 'code': 'already_applied', 'data': Map.of(existing)});
        }
      } else if (baseRev != rev) {
        return ApiResponse(statusCode: 409, body: {'status': 'error', 'code': 'stale_revision', 'data': Map.of(existing)});
      }
    } else if (existing['inv_corrected'] == true) {
      return ApiResponse(statusCode: 409, body: {'status': 'error', 'code': 'correction_protected', 'data': Map.of(existing)});
    } else if (existing['inv_uuid'] != null) {
      return ApiResponse(statusCode: 409, body: {'status': 'error', 'code': 'upgrade_required', 'data': Map.of(existing)});
    }
    existing
      ..['inv_exp'] = b['inv_exp']
      ..['inv_qte'] = (b['inv_qte'] as num).toDouble()
      ..['inv_updated_at'] = _stamp()
      ..['inv_rev'] = rev + 1
      ..['inv_uuid'] = uuid
      ..['inv_client_rev'] = clientRev
      ..['inv_seq'] = ++changeSeq;
    return ApiResponse(statusCode: 200, body: {'status': 'success', 'code': 'updated', 'data': Map.of(existing)});
  }

  Map<String, dynamic> _identity(Map<String, dynamic> b) => {
    'inv_lemp_no': b['inv_lemp_no'],
    'inv_pntg_no': b['inv_pntg_no'],
    'inv_usr_no': b['inv_usr_no'],
    'inv_prd_no': b['inv_prd_no'],
  };

  int _clock = 0;
  String _stamp() => DateTime.utc(2026, 12, 1, 10).add(Duration(minutes: ++_clock)).toIso8601String();

  /// Back-office correction (POST /invontaies/{id}): marked as corrected.
  void adminCorrect(String key, String exp, double qte) {
    final row = inventory[key]!;
    row
      ..['inv_corrected'] = true
      ..['inv_updated_at'] = _stamp()
      ..['inv_exp'] = exp
      ..['inv_qte'] = qte
      ..['inv_rev'] = (row['inv_rev'] as int) + 1
      ..['inv_uuid'] = null
      ..['inv_client_rev'] = null
      ..['inv_seq'] = ++changeSeq;
  }

  /// Back-office DELETE /invontaies/{id}: tombstone (new revision and change
  /// number). [hard]: the row is removed outside the API (manual SQL).
  void adminDelete(String key, {bool hard = false}) {
    if (hard) {
      inventory.remove(key);
      return;
    }
    final row = inventory[key]!;
    row
      ..['inv_deleted'] = true
      ..['inv_rev'] = (row['inv_rev'] as int) + 1
      ..['inv_updated_at'] = _stamp()
      ..['inv_seq'] = ++changeSeq;
  }

  /// POST /invontaies/{id}/restore.
  void adminRestore(String key) {
    final row = inventory[key]!;
    row
      ..['inv_deleted'] = false
      ..['inv_uuid'] = null
      ..['inv_client_rev'] = null
      ..['inv_rev'] = (row['inv_rev'] as int) + 1
      ..['inv_updated_at'] = _stamp()
      ..['inv_seq'] = ++changeSeq;
  }

  /// GET /invontaies/changes for employee [usrNo].
  ApiResponse changes(int? usrNo, int since, int limit) {
    if (!feedSupported) return const ApiResponse(statusCode: 404, body: {'message': 'Invontaie not found'});
    final rows = inventory.values
        .where((r) => (usrNo == null || r['inv_usr_no'] == usrNo) && (r['inv_seq'] as int) > since)
        .toList()
      ..sort((a, b) => (a['inv_seq'] as int).compareTo(b['inv_seq'] as int));
    final page = rows.take(limit).map((r) => {...r, 'inv_date': (r['inv_date'] ?? '2026-12-01T10:00:00').toString()}).toList();
    return ApiResponse(statusCode: 200, body: {
      'data': page,
      'next_since': page.isEmpty ? since : page.last['inv_seq'],
      'has_more': rows.length > limit,
    });
  }
}

/// One device's connection to the [FakeServer], with failure injection.
class FakeApi implements SyncApi {
  FakeApi(this.server);

  final FakeServer server;
  final List<String> calls = [];

  /// When true, every call fails at network level.
  bool offline = false;

  /// Calls (by name) that must fail with this response, consumed in order.
  final Map<String, List<ApiResponse>> injected = {};

  /// Fail only the n-th call (1-based) of a given name.
  final Map<String, Map<int, ApiResponse>> injectedAt = {};
  final Map<String, int> _counts = {};

  /// Calls whose effect is applied on the server but whose answer is lost.
  final Set<String> loseAnswerOf = {};

  /// Optional pause inside uploads (to test concurrent requests).
  Completer<void>? gate;

  /// Employee whose personal token this phone sends (null: no token).
  int? actingAs;

  /// False: the token was revoked / expired (401 invalid_token).
  bool tokenValid = true;

  static const sessionRejected = ApiResponse(
    statusCode: 401,
    body: {'status': 'error', 'code': 'invalid_token', 'message': 'Session expired or invalid: please log in again.'},
  );
  static const tokenRequired = ApiResponse(
    statusCode: 401,
    body: {'status': 'error', 'code': 'token_required', 'message': 'Authentication required.'},
  );

  static const network = ApiResponse.failed(ApiFailure.network, 'SocketException');

  Future<ApiResponse> _call(String name, ApiResponse Function() real) async {
    calls.add(name);
    final n = _counts[name] = (_counts[name] ?? 0) + 1;
    if (gate != null) await gate!.future;
    if (offline) return network;
    final at = injectedAt[name]?.remove(n);
    if (at != null) return at;
    final queue = injected[name];
    if (queue != null && queue.isNotEmpty) return queue.removeAt(0);
    if (actingAs != null && !tokenValid) return sessionRejected;
    if (actingAs == null && server.requireToken) return tokenRequired;
    final r = real();
    if (loseAnswerOf.remove(name)) return const ApiResponse.failed(ApiFailure.timeout, 'answer lost');
    return r;
  }

  @override
  Future<ApiResponse> uploadProductQr(String prdNo, String qr) => _call('uploadProductQr', () {
    if (!server.apiKeyValid) return server._unauth();
    final p = server.products[prdNo];
    if (p == null) return const ApiResponse(statusCode: 404, body: {'message': 'Product not found'});
    p['prd_qr'] = qr;
    return ApiResponse(statusCode: 200, body: Map.of(p));
  });

  @override
  Future<ApiResponse> uploadGestQr(GestQr qr) => _call(
    'uploadGestQr',
    () => server.postGestQr({
      'gqr_lemp_no': qr.gqrLempNo,
      'gqr_usr_no': qr.gqrUsrNo,
      'gqr_prd_no': qr.gqrPrdNo,
      'gqr_date': qr.gqrDate?.toIso8601String(),
    }, actor: actingAs),
  );

  @override
  Future<ApiResponse> generateQr(GestQr qr, String prdQr) => _call(
    'generateQr',
    () => server.generateQr({
      'gqr_lemp_no': qr.gqrLempNo,
      'gqr_usr_no': qr.gqrUsrNo,
      'gqr_prd_no': qr.gqrPrdNo,
      'gqr_date': qr.gqrDate?.toIso8601String(),
      'prd_qr': prdQr,
    }, actor: actingAs),
  );

  @override
  Future<ApiResponse> findGestQr(int lempNo, int usrNo, String prdNo) => _call('findGestQr', () {
    final rows = server.gestqr.where((g) => g['gqr_lemp_no'] == lempNo && g['gqr_usr_no'] == usrNo && g['gqr_prd_no'] == prdNo).toList();
    return rows.isEmpty ? const ApiResponse(statusCode: 404, body: []) : ApiResponse(statusCode: 200, body: rows);
  });

  @override
  Future<ApiResponse> uploadInventory(Invontaie line) => _call('uploadInventory', () => server.postInventory(line.toUploadJson(), actor: actingAs));

  /// Number of product lists actually sent (not answered 304).
  int productDownloads = 0;

  @override
  Future<ApiResponse> fetchProducts({String? etag}) => _call('fetchProducts', () {
    final list = server.products.values.map(Map.of).toList();
    final tag = '"${jsonEncode(list).hashCode}"';
    if (etag == tag) return ApiResponse(statusCode: 304, headers: {'etag': tag});
    productDownloads++;
    return ApiResponse(statusCode: 200, body: list, headers: {'etag': tag});
  });

  @override
  Future<ApiResponse> fetchGestQr(int lempNo, int usrNo) => _call('fetchGestQr', () {
    final rows = server.gestqr.where((g) => g['gqr_lemp_no'] == lempNo && g['gqr_usr_no'] == usrNo).map(Map.of).toList();
    if (server.tombstonesSupported) {
      final live = rows.map((r) => r['gqr_prd_no']).toSet();
      for (final k in server.gestqrDeletions) {
        final p = k.split('|');
        if (p[0] == '$lempNo' && p[1] == '$usrNo' && !live.contains(p[2])) {
          rows.add({'gqr_lemp_no': lempNo, 'gqr_usr_no': usrNo, 'gqr_prd_no': p[2], 'gqr_deleted': true});
        }
      }
      return ApiResponse(statusCode: 200, body: rows, headers: const {'x-sync-tombstones': '1'});
    }
    return rows.isEmpty ? const ApiResponse(statusCode: 404, body: {'message': 'Record not found'}) : ApiResponse(statusCode: 200, body: rows);
  });

  @override
  Future<ApiResponse> fetchInventory({required int usrNo, required int lempNo, required int pntgNo}) => _call('fetchInventory', () {
    final rows = server.inventory.values
        .where((r) => (server.tombstonesSupported || r['inv_deleted'] != true) && r['inv_usr_no'] == usrNo && r['inv_lemp_no'] == lempNo && r['inv_pntg_no'] == pntgNo)
        .map((r) => {...r, 'inv_date': (r['inv_date'] ?? '2026-12-01T10:00:00').toString()})
        .toList();
    return ApiResponse(statusCode: 200, body: rows, headers: server.tombstonesSupported ? const {'x-sync-tombstones': '1'} : const {});
  });

  @override
  Future<ApiResponse> fetchInventoryChanges({required int since, int limit = 500}) =>
      _call('fetchInventoryChanges', () => server.changes(actingAs, since, limit));
}
