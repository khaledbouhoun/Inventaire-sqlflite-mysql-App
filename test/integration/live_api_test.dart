// Live integration test: the phone's real sync engine (SyncService + SQLite
// schema v5 through sqflite FFI) against a REAL Laravel API backed by an
// isolated MySQL database. Skipped unless LIVE_API_URL is set.
//
// NEVER point it at production: it creates, edits and deletes inventory
// lines. Setup (isolated database, two employees 7/8 and admin 9, password
// "secret", products P1..P5): see docs/LOCAL_BUILD_GUIDE.md, "Live integration test".
//
//   LIVE_API_URL=http://127.0.0.1:8099/api LIVE_API_KEY=... \
//     flutter test test/integration/live_api_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/inventory_editor.dart';
import 'package:invontaire_local/sync/sync_api.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/sync/sync_service.dart';
import 'package:path/path.dart' as p;

import '../helpers/test_env.dart';

final String base = Platform.environment['LIVE_API_URL'] ?? '';
final String apiKey = Platform.environment['LIVE_API_KEY'] ?? '';

/// Same requests as HttpSyncApi (lib/sync/sync_api.dart), sent with one
/// device's own token, so several "phones" can run in one test.
class LiveApi implements SyncApi {
  LiveApi(this.deviceId);

  final String deviceId;
  String? token;
  bool offline = false;
  final calls = <String>[];

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'X-API-KEY': apiKey,
    'X-Device-Id': deviceId,
    if (token != null) 'Authorization': 'Bearer $token',
  };

  Future<ApiResponse> _send(String name, Future<http.Response> Function() f) async {
    calls.add(name);
    if (offline) return const ApiResponse.failed(ApiFailure.network, 'offline (simulated)');
    try {
      final r = await f().timeout(const Duration(seconds: 30));
      dynamic body;
      try {
        body = r.body.isEmpty ? null : jsonDecode(r.body);
      } on FormatException {
        body = r.body;
      }
      return ApiResponse(statusCode: r.statusCode, body: body, headers: r.headers);
    } catch (e) {
      return ApiResponse.failed(ApiFailure.network, '$e');
    }
  }

  Future<ApiResponse> _get(String name, String url) => _send(name, () => http.get(Uri.parse(url), headers: _headers));
  Future<ApiResponse> _post(String name, String url, Map<String, dynamic> b) =>
      _send(name, () => http.post(Uri.parse(url), headers: _headers, body: jsonEncode(b)));

  @override
  Future<ApiResponse> uploadProductQr(String prdNo, String qr) =>
      _post('uploadProductQr', '$base/products/${Uri.encodeComponent(prdNo)}', {'prd_qr': qr});

  @override
  Future<ApiResponse> uploadGestQr(GestQr qr) => _post('uploadGestQr', '$base/gestqr', {
    'gqr_lemp_no': qr.gqrLempNo,
    'gqr_usr_no': qr.gqrUsrNo,
    'gqr_prd_no': qr.gqrPrdNo,
    'gqr_no': qr.gqrNo,
    'gqr_date': (qr.gqrDate ?? DateTime.now()).toIso8601String(),
  });

  @override
  Future<ApiResponse> generateQr(GestQr qr, String prdQr) => _post('generateQr', '$base/gestqr/generate', {
    'gqr_lemp_no': qr.gqrLempNo,
    'gqr_usr_no': qr.gqrUsrNo,
    'gqr_prd_no': qr.gqrPrdNo,
    'gqr_date': (qr.gqrDate ?? DateTime.now()).toIso8601String(),
    'prd_qr': prdQr,
  });

  @override
  Future<ApiResponse> findGestQr(int lempNo, int usrNo, String prdNo) => _get(
    'findGestQr',
    Uri.parse('$base/gestqr').replace(queryParameters: {'lemp_no': '$lempNo', 'usr_no': '$usrNo', 'prd_no': prdNo}).toString(),
  );

  @override
  Future<ApiResponse> uploadInventory(Invontaie line) => _post('uploadInventory', '$base/invontaies', line.toUploadJson());

  @override
  Future<ApiResponse> fetchProducts({String? etag}) => _get('fetchProducts', '$base/products');

  @override
  Future<ApiResponse> fetchGestQr(int lempNo, int usrNo) => _get('fetchGestQr', '$base/gestqr/$lempNo/$usrNo');

  @override
  Future<ApiResponse> fetchInventory({required int usrNo, required int lempNo, required int pntgNo}) => _get(
    'fetchInventory',
    Uri.parse('$base/invontaies').replace(queryParameters: {'usr_no': '$usrNo', 'lemp_no': '$lempNo', 'pntg_no': '$pntgNo'}).toString(),
  );

  @override
  Future<ApiResponse> fetchInventoryChanges({required int since, int limit = 500}) => _get(
    'fetchInventoryChanges',
    Uri.parse('$base/invontaies/changes').replace(queryParameters: {'since': '$since', 'limit': '$limit'}).toString(),
  );
}

/// Direct API client for logins and administrator actions.
class Client {
  Client([this.token]);
  final String? token;

  Map<String, String> get h => {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'X-API-KEY': apiKey,
    if (token != null) 'Authorization': 'Bearer $token',
  };

  Future<(int, dynamic)> call(String method, String path, [Map<String, dynamic>? body]) async {
    final req = http.Request(method, Uri.parse('$base$path'))..headers.addAll(h);
    if (body != null) req.body = jsonEncode(body);
    final r = await http.Response.fromStream(await req.send());
    return (r.statusCode, r.body.isEmpty ? null : jsonDecode(r.body));
  }

  static Future<String> login(String nom, String device) async {
    final (code, body) = await Client().call('POST', '/user/login', {'usr_nom': nom, 'usr_pas': 'secret', 'device_name': device});
    expect(code, 200, reason: 'login $nom: $body');
    return body['token'] as String;
  }
}

class Phone {
  Phone._(this.db, this.api, this.sync);
  final DBHelper db;
  final LiveApi api;
  final SyncService sync;
  int? user;

  static Future<Phone> create(String id, {int pageSize = 500}) async {
    final file = p.join((await Directory.systemTemp.createTemp('inv_live_')).path, 'db.sqlite');
    final db = await openTestDb(file);
    final api = LiveApi(id);
    late Phone phone;
    final sync = SyncService(
      db: db,
      api: api,
      canReachServer: () async => !api.offline,
      enableTimers: false,
      currentUserNo: () => phone.user,
      feedPageSize: pageSize,
    );
    phone = Phone._(db, api, sync);
    return phone;
  }

  Future<void> login(int usrNo, String nom) async {
    api.token = await Client.login(nom, api.deviceId);
    user = usrNo;
    sync.sessionExpired.value = false;
  }

  void logout() {
    api.token = null;
    user = null;
  }

  Future<List<Invontaie>> lines() => db.getAllInvontaies();
}

final a = User(usrNo: 7, usrNom: 'employe_a', usrLemp: 1, usrPntg: 1);
final b = User(usrNo: 8, usrNom: 'employe_b', usrLemp: 2, usrPntg: 1);

Future<Invontaie> count(Phone ph, User u, String prd, num q) =>
    saveInventoryCount(db: ph.db, user: u, prdNo: prd, exp: '$q', qte: q.toDouble());

void main() {
  final skip = base.isEmpty ? 'LIVE_API_URL not set (live integration test against an isolated server)' : null;
  late Client admin;
  final run = DateTime.now().millisecondsSinceEpoch % 100000;

  setUpAll(() async {
    if (skip != null) return;
    HttpOverrides.global = null;
    admin = Client(await Client.login('chef', 'admin-$run'));
  });

  Future<Map<String, dynamic>> serverLine(int usr, String prd, {int lemp = 1, int pntg = 1}) async {
    final (code, body) = await admin.call('GET', '/invontaies/changes?since=0&limit=1000&usr_no=$usr');
    expect(code, 200);
    final rows = (body['data'] as List).cast<Map<String, dynamic>>().where(
      (r) => r['inv_prd_no'] == prd && r['inv_lemp_no'] == lemp && r['inv_pntg_no'] == pntg,
    );
    expect(rows, hasLength(1), reason: 'exactly one server line for $usr/$prd');
    return rows.single;
  }

  test('two employees online and offline, admin deletion, conflicts, duplicates, account switch, QR', () async {
    final pa = await Phone.create('phone-a-$run');
    final pb = await Phone.create('phone-b-$run');
    await pa.login(7, 'employe_a');
    await pb.login(8, 'employe_b');

    // 1. Online counts on both phones, automatic sync.
    await count(pa, a, 'P1', 10);
    await count(pb, b, 'P1', 20);
    expect((await pa.sync.requestSync()).uploaded, 1);
    expect((await pb.sync.requestSync()).uploaded, 1);
    final a1 = await serverLine(7, 'P1');
    expect((a1['inv_qte'], a1['inv_rev']), (10.0, 1));
    expect((await serverLine(8, 'P1', lemp: 2))['inv_qte'], 20.0);

    // 2. Ownership: employee B cannot read A's lines through the feed.
    final (c403, _) = await Client(pb.api.token).call('GET', '/invontaies/changes?since=0&usr_no=7');
    expect(c403, 403);

    // 3. Offline edits are kept, then sent on reconnection.
    pa.api.offline = true;
    await count(pa, a, 'P1', 15);
    await count(pa, a, 'P2', 5);
    await pa.sync.requestSync();
    expect((await pa.db.getSyncCounts()).pending, 2);
    pa.api.offline = false;
    await pa.sync.requestSync();
    expect((await pa.db.getSyncCounts()).pending, 0);
    expect((await serverLine(7, 'P1'))['inv_qte'], 15.0);

    // 4. Duplicate upload (lost answer, same request again): applied once.
    final line = (await pa.lines()).firstWhere((l) => l.invPrdNo == 'P2');
    final again = await pa.api.uploadInventory(line);
    expect(again.statusCode, anyOf(200, 201));
    final p2 = await serverLine(7, 'P2');
    expect(p2['inv_rev'], 1, reason: 'the retried request did not create a new revision');

    // 5. Admin deletes P1 while phone A has a pending edit: tombstone,
    //    conflict on the phone, value kept, nothing recreated silently.
    final p1 = await serverLine(7, 'P1');
    var (code, _) = await admin.call('DELETE', '/invontaies/${p1['inv_no']}');
    expect(code, 200);
    await count(pa, a, 'P1', 16);
    final r = await pa.sync.requestSync();
    expect(r.deletedOnServer, 1);
    final conflict = (await pa.lines()).firstWhere((l) => l.invPrdNo == 'P1');
    expect((conflict.invQte, conflict.invServerDeleted, conflict.isUploaded), (16.0, true, SyncState.failed));
    expect((await serverLine(7, 'P1'))['inv_deleted'], isTrue);

    //    Keep my value: restored on the server, same line number.
    expect(
      await pa.db.resolveConflictKeepLocal(conflict.invNo!,
          expectedClientRev: conflict.invClientRev, expectedServerRev: conflict.invServerRev, usrNo: 7),
      ConflictResolution.applied,
    );
    await pa.sync.requestSync();
    final restored = await serverLine(7, 'P1');
    expect((restored['inv_deleted'], restored['inv_qte'], restored['inv_no']), (false, 16.0, p1['inv_no']));

    // 6. Admin deletes P2 (synchronized on the phone): it disappears.
    (code, _) = await admin.call('DELETE', '/invontaies/${p2['inv_no']}');
    expect(code, 200);
    await pa.sync.requestSync();
    expect((await pa.lines()).where((l) => l.invPrdNo == 'P2'), isEmpty);

    // 7. Admin restore brings it back to the phone through the feed.
    (code, _) = await admin.call('POST', '/invontaies/${p2['inv_no']}/restore');
    expect(code, 200);
    await pa.sync.requestSync();
    expect((await pa.lines()).where((l) => l.invPrdNo == 'P2').single.invQte, 5.0);

    // 8. Two phones of the same employee: stale offline copy is a conflict.
    final pa2 = await Phone.create('phone-a2-$run');
    await pa2.login(7, 'employe_a');
    await pa2.sync.requestSync();
    expect((await pa2.lines()).firstWhere((l) => l.invPrdNo == 'P1').invQte, 16.0);
    pa2.api.offline = true;
    await count(pa2, a, 'P1', 99);
    await count(pa, a, 'P1', 17);
    await pa.sync.requestSync();
    pa2.api.offline = false;
    await pa2.sync.requestSync();
    expect((await serverLine(7, 'P1'))['inv_qte'], 17.0, reason: 'the stale value did not overwrite');
    final c2 = (await pa2.lines()).firstWhere((l) => l.invPrdNo == 'P1');
    expect((c2.invQte, c2.isUploaded, c2.invServerQte), (99.0, SyncState.failed, 17.0));
    //    Resolve by taking the server value.
    expect(
      await pa2.db.resolveConflictTakeServer(c2.invNo!,
          expectedClientRev: c2.invClientRev, expectedServerRev: c2.invServerRev, usrNo: 7),
      ConflictResolution.applied,
    );
    expect((await pa2.lines()).firstWhere((l) => l.invPrdNo == 'P1').invQte, 17.0);

    // 9. Account switch on phone B: A logs in there while B has pending work.
    pb.api.offline = true;
    await count(pb, b, 'P3', 7);
    pb.api.offline = false;
    pb.logout();
    await pb.login(7, 'employe_a');
    await pb.sync.requestSync();
    final bLine = (await pb.lines()).firstWhere((l) => l.invUsrNo == 8 && l.invPrdNo == 'P3');
    expect(bLine.isUploaded, SyncState.pending, reason: "B's pending work is never sent with A's token");
    pb.logout();
    await pb.login(8, 'employe_b');
    await pb.sync.requestSync();
    expect((await serverLine(8, 'P3', lemp: 2))['inv_qte'], 7.0);

    // 10. QR records: generated offline, uploaded, survive a catalog refresh.
    pa.api.offline = true;
    final ok = await pa.db.insertGestQrAndProductInTransaction(Product(prdNo: 'P4', prdNom: 'Produit é 4', prdQr: 'QR-P4-$run'), 7, 1);
    expect(ok, isTrue);
    await pa.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    expect((await pa.db.getGestQrFor(1, 7)).where((g) => g.gqrPrdNo == 'P4'), hasLength(1), reason: 'pending QR kept offline');
    pa.api.offline = false;
    pa.api.calls.clear();
    final qrReport = await pa.sync.requestSync();
    // One request for the whole generation (product value + QR record).
    expect(pa.api.calls.where((c) => c == 'generateQr'), hasLength(1));
    expect(pa.api.calls, isNot(contains('uploadProductQr')));
    expect(pa.api.calls, isNot(contains('uploadGestQr')));
    expect(qrReport.uploaded, 1);
    final (pc, pbody) = await Client(pa.api.token).call('GET', '/products/P4');
    expect((pc, pbody['prd_qr']), (200, 'QR-P4-$run'));
    await pa.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    final qrs = await pa.db.getGestQrFor(1, 7);
    expect(qrs.where((g) => g.gqrPrdNo == 'P4').single.isUploaded, SyncState.synced);
    final (qc, qbody) = await Client(pa.api.token).call('GET', '/gestqr/1/7');
    expect(qc, 200);
    expect((qbody as List).where((g) => g['gqr_prd_no'] == 'P4'), hasLength(1));

    // 11. Deletion restrictions: product, emplacement and round in use.
    (code, _) = await admin.call('DELETE', '/products/P1');
    expect(code, 409, reason: 'product with inventory lines');
    (code, _) = await admin.call('DELETE', '/lemplacements/1');
    expect(code, 409, reason: 'emplacement in use');
    (code, _) = await admin.call('DELETE', '/pointages/1');
    expect(code, 409, reason: 'round in use');
    //    Employees cannot delete at all.
    (code, _) = await Client(pa.api.token).call('DELETE', '/invontaies/${p1['inv_no']}');
    expect(code, 403);

    for (final ph in [pa, pa2, pb]) {
      await (await ph.db.database).close();
    }
  }, skip: skip);

  test('long-offline phone receives every change over several feed pages', () async {
    final ph = await Phone.create('phone-long-$run', pageSize: 1);
    await ph.login(8, 'employe_b');
    await count(ph, b, 'P4', 1);
    await count(ph, b, 'P5', 2);
    await ph.sync.requestSync();
    await ph.sync.requestSync();
    ph.api.offline = true;
    final p4 = await serverLine(8, 'P4', lemp: 2);
    final p5 = await serverLine(8, 'P5', lemp: 2);
    await admin.call('DELETE', '/invontaies/${p4['inv_no']}');
    await admin.call('POST', '/invontaies/${p5['inv_no']}', {'inv_exp': '50', 'base_rev': p5['inv_rev']});
    ph.api.offline = false;
    ph.api.calls.clear();
    await ph.sync.requestSync();
    final left = {for (final l in await ph.lines()) l.invPrdNo: l.invQte};
    expect(left.containsKey('P4'), isFalse);
    expect(left['P5'], 50.0);
    expect(ph.api.calls.where((c) => c == 'fetchInventoryChanges').length, greaterThanOrEqualTo(2));
    await (await ph.db.database).close();
  }, skip: skip);
}
