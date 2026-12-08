// One QR generation = one request (POST /gestqr/generate): the product's QR
// value and the QR record are written by the server in one transaction, and
// the phone counts and marks them as one item.
import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/sync/sync_models.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_env.dart';

const serverError = ApiResponse(statusCode: 500, body: 'Internal Server Error');

Future<void> generateQr(Device d, String prdNo, {int usrNo = 7, int lempNo = 1}) async {
  final p = Product(prdNo: prdNo, prdNom: 'Produit $prdNo', prdQr: '$prdNo / Produit $prdNo', uploaded: SyncState.pending);
  await d.db.insertGestQrAndProductInTransaction(p, usrNo, lempNo);
}

Future<Map<String, Product>> products(Device d) async => {for (final p in await d.db.getAllProducts()) p.prdNo!: p};

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer()
      ..addProduct('P1', 'Produit 1')
      ..addProduct('P2', 'Produit 2');
  });

  test('a generation is sent as one request and counted as one upload', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await generateQr(d, 'P1');

    final before = await d.db.getSyncCounts();
    expect(before.pendingQr, 1);
    expect(before.pendingProducts, 0, reason: 'the value is part of the pending generation');
    expect(before.pending, 1);

    d.api.calls.clear();
    final report = await d.sync.requestSync(reason: 'qr_generated');
    expect(d.api.calls, ['generateQr']);
    expect(report.uploaded, 1);
    expect(report.failed, 0);

    expect(server.gestqr.single['gqr_prd_no'], 'P1');
    expect(server.products['P1']!['prd_qr'], 'P1 / Produit P1');
    expect((await d.db.getGestQrFor(1, 7)).single.isUploaded, SyncState.synced);
    expect((await products(d))['P1']!.uploaded, SyncState.synced);
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('transient failure: both stay pending, no two-request retry in the same pass', () async {
    final d = await Device.create(server);
    await generateQr(d, 'P1');
    d.api.injected['generateQr'] = [serverError];

    final report = await d.sync.requestSync();
    expect(d.api.calls, isNot(contains('uploadProductQr')));
    expect(d.api.calls, isNot(contains('uploadGestQr')));
    expect(report.retryLater, 1);
    expect((await d.db.getGestQrFor(1, 7)).single.isUploaded, SyncState.pending);
    expect((await products(d))['P1']!.uploaded, SyncState.pending);
    expect(server.gestqr, isEmpty);
    expect(server.products['P1']!['prd_qr'], isNull);

    await d.sync.requestSync();
    expect((await d.db.getSyncCounts()).unsynced, 0);
    expect(server.gestqr.length, 1);
  });

  test('answer lost after the server applied it: the retry gets 409 and nothing is duplicated', () async {
    final d = await Device.create(server);
    await generateQr(d, 'P1');
    d.api.loseAnswerOf.add('generateQr');

    await d.sync.requestSync();
    expect((await d.db.getGestQrFor(1, 7)).single.isUploaded, SyncState.pending);

    await d.sync.requestSync();
    expect(server.gestqr.length, 1);
    expect((await d.db.getGestQrFor(1, 7)).single.isUploaded, SyncState.synced);
    expect((await products(d))['P1']!.uploaded, SyncState.synced);
  });

  test('half-sent by an older app (record on the server, value missing): completed by one request', () async {
    server.postGestQr({'gqr_lemp_no': 1, 'gqr_usr_no': 7, 'gqr_prd_no': 'P1', 'gqr_date': '2026-12-01'});
    final d = await Device.create(server);
    await generateQr(d, 'P1');

    final report = await d.sync.requestSync();
    expect(d.api.calls, contains('generateQr'));
    expect(report.uploaded, 1);
    expect(server.gestqr.length, 1);
    expect(server.products['P1']!['prd_qr'], 'P1 / Produit P1');
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('refused (422): both flagged together as one failure', () async {
    final d = await Device.create(server);
    await generateQr(d, 'P1');
    server.products.remove('P1');

    final report = await d.sync.requestSync();
    expect(report.failed, 1);
    final qr = (await d.db.getGestQrFor(1, 7)).single;
    expect(qr.isUploaded, SyncState.failed);
    expect((await d.db.getFailedProducts()).single.prdNo, 'P1');
  });

  test('older server without the endpoint: falls back to the two requests, asked only once', () async {
    server.generateSupported = false;
    final d = await Device.create(server);
    await generateQr(d, 'P1');
    await generateQr(d, 'P2');

    await d.sync.requestSync();
    expect(d.api.calls.where((c) => c == 'generateQr').length, 1);
    expect(d.api.calls.where((c) => c == 'uploadProductQr').length, 2);
    expect(d.api.calls.where((c) => c == 'uploadGestQr').length, 2);
    expect(d.sync.generateSupported, isFalse);
    expect(server.gestqr.length, 2);
    expect(server.products['P2']!['prd_qr'], 'P2 / Produit P2');
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('rows queued by the previous app version upload after the update', () async {
    final d = await Device.create(server);
    // Both pending (nothing sent yet): one generation request.
    await generateQr(d, 'P1');
    // Half sent before the update: QR record confirmed, value still pending.
    await generateQr(d, 'P2');
    final p2 = (await d.db.getGestQrFor(1, 7)).firstWhere((g) => g.gqrPrdNo == 'P2');
    server.postGestQr({'gqr_lemp_no': 1, 'gqr_usr_no': 7, 'gqr_prd_no': 'P2', 'gqr_date': '2026-12-01'});
    await d.db.markGestQrSynced(p2, serverNo: 1);

    final c = await d.db.getSyncCounts();
    expect(c.pendingQr + c.pendingProducts, 2);

    final report = await d.sync.requestSync(reason: 'startup');
    expect(d.api.calls.where((c) => c == 'generateQr').length, 1, reason: 'P1 only');
    expect(d.api.calls.where((c) => c == 'uploadProductQr').length, 1, reason: 'P2 value alone');
    expect(d.api.calls, isNot(contains('uploadGestQr')));
    expect(report.uploaded, 2);
    expect(server.products['P1']!['prd_qr'], 'P1 / Produit P1');
    expect(server.products['P2']!['prd_qr'], 'P2 / Produit P2');
    expect(server.gestqr.length, 2);
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('a QR record whose value was already sent goes alone', () async {
    final d = await Device.create(server);
    await generateQr(d, 'P1');
    await d.db.markProductAsUploaded('P1');
    server.products['P1']!['prd_qr'] = 'P1 / Produit P1';

    await d.sync.requestSync();
    expect(d.api.calls, ['uploadGestQr']);
    expect(server.gestqr.length, 1);
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test("scoped sync: another employee's generation waits for them, the shared value too", () async {
    final d = await Device.create(server, user: 7);
    await generateQr(d, 'P1', usrNo: 8, lempNo: 2);

    await d.sync.requestSync();
    expect(d.api.calls, isNot(contains('generateQr')));
    expect(d.api.calls, isNot(contains('uploadProductQr')), reason: 'the value waits with its record');
    expect(server.gestqr, isEmpty);
    expect(server.products['P1']!['prd_qr'], isNull);

    d.login(8);
    await d.sync.requestSync();
    expect(d.api.calls, contains('generateQr'));
    expect(server.gestqr.single['gqr_usr_no'], 8);
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });
}
