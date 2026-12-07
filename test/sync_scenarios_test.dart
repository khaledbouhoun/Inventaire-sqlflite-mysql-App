import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/inventory_editor.dart';
import 'package:invontaire_local/sync/sync_guard.dart';
import 'package:invontaire_local/sync/sync_models.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_env.dart';

final employee = User(usrNo: 7, usrNom: 'employe', usrLemp: 1, usrLempNom: 'Dépôt A', usrPntg: 1, usrPntgNom: 'Tour 1');

Future<void> generateQr(Device d, String prdNo, {User? user}) async {
  final u = user ?? employee;
  final p = Product(prdNo: prdNo, prdNom: 'Produit $prdNo', prdQr: '$prdNo / Produit $prdNo', uploaded: SyncState.pending);
  await d.db.insertGestQrAndProductInTransaction(p, u.usrNo!, u.usrLemp!);
}

Future<void> count(Device d, String prdNo, num qte, {User? user}) =>
    saveInventoryCount(db: d.db, user: user ?? employee, prdNo: prdNo, exp: '$qte', qte: qte.toDouble());

Future<SyncCounts> counts(Device d) => d.db.getSyncCounts();

const serverError = ApiResponse(statusCode: 500, body: 'Internal Server Error');

void main() {
  late FakeServer server;

  setUp(() {
    server = FakeServer()
      ..addProduct('P1', 'Produit 1')
      ..addProduct('P2', 'Produit 2')
      ..addProduct('P3', 'Produit 3');
  });

  test('1. new employee without server QR generates QR offline: refresh (404) keeps them', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7); // products downloaded while online
    d.api.offline = true;
    await generateQr(d, 'P1');
    await generateQr(d, 'P2');

    // Back online, but the upload is refused once (5xx) so the rows are still
    // pending when the refresh downloads the (empty → HTTP 404) QR list.
    d.api.offline = false;
    d.api.injected['uploadProductQr'] = [serverError];
    d.api.injected['uploadGestQr'] = [serverError, serverError];
    final result = await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);

    expect(result.gestQrOk, isTrue, reason: '404 "Record not found" is a valid empty list');
    final qr = await d.db.getGestQrFor(1, 7);
    expect(qr.map((q) => q.gqrPrdNo), containsAll(['P1', 'P2']));
    expect(qr.where((q) => q.isUploaded == SyncState.pending).length, 2);
    final products = {for (final p in await d.db.getAllProducts()) p.prdNo: p};
    expect(products['P1']!.prdQr, 'P1 / Produit P1', reason: 'locally generated QR value preserved');

    await d.sync.requestSync();
    expect((await counts(d)).unsynced, 0);
    expect(server.gestqr.length, 2);
  });

  test('2. home refresh while QR are pending: server numbers never overwrite pending rows', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    // Same employee generated P2 on another phone: server gqr_no 1.
    server.postGestQr({'gqr_lemp_no': 1, 'gqr_usr_no': 7, 'gqr_prd_no': 'P2', 'gqr_date': '2026-12-01'});

    d.api.offline = true;
    await generateQr(d, 'P1'); // local provisional gqr_no 1 (collides)
    d.api.offline = false;
    d.api.injected['uploadGestQr'] = [serverError];
    d.api.injected['uploadProductQr'] = [serverError];

    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    final qr = {for (final q in await d.db.getGestQrFor(1, 7)) q.gqrPrdNo: q};
    expect(qr.keys, containsAll(['P1', 'P2']));
    expect(qr['P1']!.isUploaded, SyncState.pending);
    expect(qr['P2']!.isUploaded, SyncState.synced);
    expect(qr['P1']!.gqrNo, isNot(qr['P2']!.gqrNo));

    await d.sync.requestSync();
    final after = {for (final q in await d.db.getGestQrFor(1, 7)) q.gqrPrdNo: q};
    expect(after['P1']!.isUploaded, SyncState.synced);
    expect(after['P1']!.gqrNo, 2, reason: 'adopts the number assigned by the server');
  });

  test('3. /products fails: local products and QR are untouched', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await generateQr(d, 'P1');
    d.api.injected['uploadProductQr'] = [serverError];
    d.api.injected['uploadGestQr'] = [serverError];
    d.api.injected['fetchProducts'] = [serverError];
    d.api.injected['fetchGestQr'] = [FakeApi.network];

    final before = await d.db.getAllProducts();
    final r = await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    expect(r.productsOk, isFalse);
    expect(r.gestQrOk, isFalse);
    final after = await d.db.getAllProducts();
    expect(after.length, before.length);
    expect(after.length, 3);
    expect((await d.db.getGestQrFor(1, 7)).length, 1);
  });

  test('5. server API key changed: queue stops, nothing is lost or retried in a loop', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 4);
    server.apiKeyValid = false;

    final r = await d.sync.requestSync();
    expect(r.aborted, SyncAbort.unauthorized);
    expect(d.sync.authBlocked.value, isTrue);
    expect((await counts(d)).pendingInventory, 1);
    expect((await counts(d)).failed, 0, reason: 'auth errors do not flag records');

    final calls = d.api.calls.length;
    await d.sync.requestSync(reason: 'automatic');
    expect(d.api.calls.length, calls, reason: 'no new request while the key is refused');

    server.apiKeyValid = true;
    d.sync.onApiKeyAccepted(); // probe succeeded with the new APK/key
    await d.sync.requestSync();
    expect((await counts(d)).unsynced, 0);
  });

  test('6. 409 on an existing QR: verified then marked synchronized', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await generateQr(d, 'P1');
    server.postGestQr({'gqr_lemp_no': 1, 'gqr_usr_no': 7, 'gqr_prd_no': 'P1', 'gqr_date': 'x'}); // already there

    await d.sync.requestSync();
    final qr = await d.db.getGestQrFor(1, 7);
    expect(qr.single.isUploaded, SyncState.synced);
    expect(server.gestqr.length, 1, reason: 'no duplicate created');
  });

  test('6b. 409 from an older server (no record in body) is verified with a lookup', () async {
    server.legacyGestQr409 = true;
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await generateQr(d, 'P1');
    server.postGestQr({'gqr_lemp_no': 1, 'gqr_usr_no': 7, 'gqr_prd_no': 'P1', 'gqr_date': 'x'});

    await d.sync.requestSync();
    expect(d.api.calls, contains('findGestQr'));
    expect((await d.db.getGestQrFor(1, 7)).single.isUploaded, SyncState.synced);
  });

  test('6c. 409 that cannot be verified is flagged as a conflict, not marked synced', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await generateQr(d, 'P1');
    d.api.injected['uploadGestQr'] = [const ApiResponse(statusCode: 409, body: {'message': 'duplicate'})];

    await d.sync.requestSync();
    final qr = (await d.db.getGestQrFor(1, 7)).single;
    expect(qr.isUploaded, SyncState.failed);
    expect(qr.syncErrorCode, SyncErrorCode.conflict);
  });

  test('7. 422 for invalid inventory data: kept, flagged with the reason, not retried', () async {
    final d = await Device.create(server);
    await count(d, 'UNKNOWN', 3); // product deleted on the server
    await d.sync.requestSync();

    final failed = await d.db.getFailedInvontaies();
    expect(failed.single.syncErrorCode, SyncErrorCode.notFound);
    expect(failed.single.syncError, contains('invalid'));
    expect(failed.single.invQte, 3);

    final calls = d.api.calls.where((c) => c == 'uploadInventory').length;
    await d.sync.requestSync();
    expect(d.api.calls.where((c) => c == 'uploadInventory').length, calls);

    // Employee presses "Réessayer" after the product is restored.
    server.addProduct('UNKNOWN', 'Restored');
    await d.db.retryFailed();
    await d.sync.requestSync();
    expect((await counts(d)).unsynced, 0);
  });

  test('8. sync requested while another runs: queued, not dropped, no double send', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 1);
    d.api.gate = Completer<void>();

    final first = d.sync.requestSync(reason: 'first');
    await Future<void>.delayed(Duration.zero);
    await count(d, 'P2', 2); // saved during the running pass
    final second = d.sync.requestSync(reason: 'record_saved');
    expect(d.sync.isRunning, isTrue);

    d.api.gate!.complete();
    d.api.gate = null;
    await Future.wait([first, second]);

    expect((await counts(d)).pendingInventory, 0, reason: 'second record processed by the queued pass');
    expect(d.api.calls.where((c) => c == 'uploadInventory').length, 2);
    expect(server.inventory.length, 2);
  });

  test('8b. record edited while its upload is in flight stays pending with the new value', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 1);
    d.api.gate = Completer<void>();
    final run = d.sync.requestSync();
    await Future<void>.delayed(Duration.zero);
    await count(d, 'P1', 5); // employee corrects the count meanwhile
    d.api.gate!.complete();
    d.api.gate = null;
    await run;

    final line = (await d.db.getAllInvontaies()).single;
    expect(line.invQte, 5);
    expect(server.inventory.values.single['inv_qte'], 5, reason: 'queued pass uploads the newer value');
    expect(line.isUploaded, SyncState.synced);
  });

  test('9. internet disconnects during upload: sent rows synced, the rest stay pending', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 1);
    await count(d, 'P2', 2);
    await count(d, 'P3', 3);
    d.api.injectedAt['uploadInventory'] = {2: FakeApi.network}; // connection lost on the 2nd upload

    final cut = await d.sync.requestSync();
    expect(cut.aborted, SyncAbort.offline);
    expect(cut.uploaded, 1);
    final pending = await d.db.getPendingInvontaies();
    expect(pending.map((l) => l.invPrdNo), ['P2', 'P3'], reason: 'nothing lost, nothing wrongly marked synced');
    expect(pending.first.retryCount, 1);
    expect(pending.first.syncErrorCode, SyncErrorCode.network);

    await d.sync.requestSync(); // connectivity back
    expect((await counts(d)).unsynced, 0);
    expect(server.inventory.length, 3, reason: 'no duplicate line');
  });

  test('10. app closed with pending records: they survive and sync at next start', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 7);
    await generateQr(d, 'P2');
    await d.close();

    final reopened = await Device.create(server, path: d.path);
    expect((await counts(reopened)).pending, 3); // inventory + QR + product QR value
    await reopened.sync.requestSync(reason: 'startup');
    expect((await counts(reopened)).unsynced, 0);
    expect(server.inventory.values.single['inv_qte'], 7);
  });

  test('11. logout with pending records: warning, data kept, other employee isolated', () async {
    final d = await Device.create(server, user: 7);
    await count(d, 'P1', 7);
    d.api.offline = true;
    final left = await d.sync.flushBeforeLeaving();
    expect(left.unsynced, 1);
    final msg = pendingWarningMessage(left, LeaveAction.logout);
    expect(msg, contains("1 saisie(s) d'inventaire en attente"));
    expect(msg, contains('désinstallée'));

    expect(msg, contains('quand le même employé se reconnectera'));
    d.logout();

    // Another employee logs in on the same phone.
    d.login(8);
    final other = User(usrNo: 8, usrNom: 'autre', usrLemp: 1, usrPntg: 1);
    expect(await d.db.getInventoryFor(usrNo: 8, lempNo: 1, pntgNo: 1), isEmpty, reason: 'not exposed');
    await count(d, 'P2', 2, user: other);
    d.api.offline = false;
    await d.sync.requestSync();
    expect(server.inventory.values.map((r) => r['inv_usr_no']), [8], reason: 'employee 7\'s work is never sent with 8\'s token');
    expect((await d.db.getSyncCounts()).pendingInventory, 1, reason: 'employee 7\'s line kept, pending');

    // The first employee logs in again: their work is sent.
    d.logout();
    d.login(7);
    await d.sync.requestSync();
    expect(server.inventory.values.map((r) => r['inv_usr_no']), containsAll([7, 8]));
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('12. round changes during the session: old lines never reused or moved', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 5);
    final round2 = User(usrNo: 7, usrLemp: 1, usrPntg: 2);
    await count(d, 'P1', 9, user: round2);

    final r1 = await d.db.getInventoryFor(usrNo: 7, lempNo: 1, pntgNo: 1);
    final r2 = await d.db.getInventoryFor(usrNo: 7, lempNo: 1, pntgNo: 2);
    expect(r1.single.invQte, 5);
    expect(r2.single.invQte, 9);
    await d.sync.requestSync();
    expect(server.inventory.length, 2);
    expect(server.inventory['1|1|7|P1']!['inv_qte'], 5);
    expect(server.inventory['1|2|7|P1']!['inv_qte'], 9);
  });

  test('13. two devices upload in different orders: conflict is explicit, nothing overwritten', () async {
    final a = await Device.create(server);
    final b = await Device.create(server);
    await count(b, 'P1', 30);
    await b.sync.requestSync();

    await count(a, 'P1', 8); // A never saw B's line
    await a.sync.requestSync();
    expect(server.inventory['1|1|7|P1']!['inv_qte'], 30);
    final conflict = (await a.db.getFailedInvontaies()).single;
    expect(conflict.syncErrorCode, SyncErrorCode.conflict);
    expect(conflict.invQte, 8, reason: 'local value preserved');
    expect(conflict.invServerQte, 30, reason: 'server value shown to the employee');

    // Employee chooses to send their value.
    expect(
      await a.db.resolveConflictKeepLocal(conflict.invNo!, expectedClientRev: conflict.invClientRev, expectedServerRev: conflict.invServerRev, usrNo: 7),
      ConflictResolution.applied,
    );
    await a.sync.requestSync();
    expect(server.inventory['1|1|7|P1']!['inv_qte'], 8);
    expect((await counts(a)).unsynced, 0);
  });

  test('13b. conflict resolved by taking the server value', () async {
    final a = await Device.create(server);
    final b = await Device.create(server);
    await count(b, 'P1', 30);
    await b.sync.requestSync();
    await count(a, 'P1', 8);
    await a.sync.requestSync();

    final shown = (await a.db.getFailedInvontaies()).single;
    expect(
      await a.db.resolveConflictTakeServer(shown.invNo!, expectedClientRev: shown.invClientRev, expectedServerRev: shown.invServerRev, usrNo: 7),
      ConflictResolution.applied,
    );
    final line = (await a.db.getAllInvontaies()).single;
    expect(line.invQte, 30);
    expect(line.isUploaded, SyncState.synced);
  });

  test('14. old offline device reconnects after newer data: stale value rejected', () async {
    final a = await Device.create(server);
    final b = await Device.create(server);
    await count(b, 'P1', 10);
    await b.sync.requestSync(); // rev 1
    await a.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1); // A has rev 1

    a.api.offline = true;
    await count(a, 'P1', 3); // A edits offline, based on rev 1
    await count(b, 'P1', 15);
    await b.sync.requestSync(); // rev 2 (same writer as rev 1)
    a.api.offline = false;

    await a.sync.requestSync();
    expect(server.inventory['1|1|7|P1']!['inv_qte'], 15);
    final local = (await a.db.getAllInvontaies()).single;
    expect(local.isUploaded, SyncState.failed);
    expect(local.invQte, 3);
    expect(local.invServerQte, 15);

    // A refresh while in conflict never overwrites the local value.
    await a.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    expect((await a.db.getAllInvontaies()).single.invQte, 3);
  });

  test('14b. back-office correction is protected from a stale phone', () async {
    final a = await Device.create(server);
    await count(a, 'P1', 10);
    await a.sync.requestSync();
    server.adminCorrect('1|1|7|P1', '12', 12);
    await count(a, 'P1', 11); // phone still based on rev 1
    await a.sync.requestSync();
    expect(server.inventory['1|1|7|P1']!['inv_qte'], 12);
    expect((await a.db.getFailedInvontaies()).single.invServerQte, 12);
  });

  test('15. same request retried after lost answers: applied once, no duplicate', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await count(d, 'P1', 4);
    await generateQr(d, 'P2');
    d.api.loseAnswerOf.addAll({'uploadInventory', 'uploadGestQr'});

    final first = await d.sync.requestSync();
    expect(first.aborted, SyncAbort.offline);
    for (var i = 0; i < 3; i++) {
      await d.sync.requestSync();
    }
    expect((await counts(d)).unsynced, 0);
    expect(server.inventory.length, 1);
    expect(server.inventory.values.single['inv_rev'], 1, reason: 'replay did not create a new revision');
    expect(server.gestqr.length, 1);
  });

  test('inventory refresh: pending kept, synced updated, server deletions applied, other rounds untouched', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 1);
    await count(d, 'P2', 2);
    await d.sync.requestSync();
    await count(d, 'P1', 100); // pending local edit
    await count(d, 'P3', 3, user: User(usrNo: 7, usrLemp: 1, usrPntg: 2)); // other round, pending
    server.adminCorrect('1|1|7|P2', '22', 22);
    d.api.injected['uploadInventory'] = [serverError]; // keep P1 pending during refresh

    await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    final lines = {for (final l in await d.db.getAllInvontaies()) '${l.invPntgNo}|${l.invPrdNo}': l};
    expect(lines['1|P2']!.invQte, 22, reason: 'synced line takes the server value');
    expect(lines['2|P3']!.invQte, 3, reason: 'line of another round untouched by this refresh');
    expect(lines['1|P1']!.invQte, 100);

    server.inventory.remove('1|1|7|P2'); // deleted on the server
    d.api.injected['uploadInventory'] = [serverError, serverError];
    await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    final after = {for (final l in await d.db.getAllInvontaies()) '${l.invPntgNo}|${l.invPrdNo}': l};
    expect(after.containsKey('1|P2'), isFalse);
    expect(after['1|P1']!.invQte, 100, reason: 'pending edit never overwritten');
    expect(after.containsKey('2|P3'), isTrue);
  });

  test('products refresh never overwrites or deletes a pending QR value', () async {
    final d = await Device.create(server);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await generateQr(d, 'P1');
    server.products.remove('P1'); // removed from the server meanwhile
    d.api.injected['uploadProductQr'] = [serverError];
    d.api.injected['uploadGestQr'] = [serverError];
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);

    final products = {for (final p in await d.db.getAllProducts()) p.prdNo: p};
    expect(products['P1']!.prdQr, 'P1 / Produit P1');
    expect(products['P1']!.uploaded, SyncState.pending);

    // Server answers 404 for the product: flagged, still kept.
    await d.sync.requestSync();
    final failed = await d.db.getFailedProducts();
    expect(failed.single.prdNo, 'P1');
    expect(failed.single.syncErrorCode, SyncErrorCode.notFound);
  });
}
