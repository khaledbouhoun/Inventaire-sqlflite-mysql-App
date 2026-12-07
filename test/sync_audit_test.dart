// Pre-deployment audit scenarios. The former "GAP" tests (weaknesses found
// by the audit) now assert the corrected behaviour.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/inventory_editor.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/sync/sync_policy.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_env.dart';

final emp = User(usrNo: 7, usrNom: 'employe', usrLemp: 1, usrPntg: 1);
final other = User(usrNo: 8, usrNom: 'autre', usrLemp: 1, usrPntg: 1);
const key = '1|1|7|P1';

Future<void> count(Device d, String prd, num q, {User? user}) =>
    saveInventoryCount(db: d.db, user: user ?? emp, prdNo: prd, exp: '$q', qte: q.toDouble());

/// What the issues screen does: a guarded action on the line it displayed.
Future<ConflictResolution> keepMine(Device d, Invontaie shown, {int usrNo = 7}) => d.db.resolveConflictKeepLocal(
  shown.invNo!,
  expectedClientRev: shown.invClientRev,
  expectedServerRev: shown.invServerRev,
  usrNo: usrNo,
);

Future<ConflictResolution> takeServer(Device d, Invontaie shown, {int usrNo = 7}) => d.db.resolveConflictTakeServer(
  shown.invNo!,
  expectedClientRev: shown.invClientRev,
  expectedServerRev: shown.invServerRev,
  usrNo: usrNo,
);

void main() {
  late FakeServer server;
  setUp(() {
    server = FakeServer()
      ..addProduct('P1', 'Produit 1')
      ..addProduct('P2', 'Produit 2');
  });

  /// Both phones hold the synchronized line at rev 1, then go offline.
  Future<(Device, Device)> twoPhonesOnSharedLine() async {
    // Both phones are logged in as employee 7 (personal token).
    final a = await Device.create(server, user: 7);
    final b = await Device.create(server, user: 7);
    await count(a, 'P1', 10);
    await a.sync.requestSync();
    await b.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    expect((await b.db.getAllInvontaies()).single.invRev, 1);
    a.api.offline = true;
    b.api.offline = true;
    await count(a, 'P1', 20);
    await count(b, 'P1', 30);
    a.api.offline = false;
    b.api.offline = false;
    return (a, b);
  }

  for (final aFirst in [true, false]) {
    test('1+2. two phones offline, ${aFirst ? 'A then B' : 'B then A'}: first wins, second keeps its value as a conflict', () async {
      final (a, b) = await twoPhonesOnSharedLine();
      final first = aFirst ? a : b, second = aFirst ? b : a;
      final firstQte = aFirst ? 20.0 : 30.0, secondQte = aFirst ? 30.0 : 20.0;

      await first.sync.requestSync();
      await second.sync.requestSync();

      expect(server.inventory[key]!['inv_qte'], firstQte, reason: 'second phone did not overwrite');
      expect(server.inventory.length, 1);
      final c = (await second.db.getFailedInvontaies()).single;
      expect(c.syncErrorCode, SyncErrorCode.conflict);
      expect(c.invQte, secondQte, reason: 'local quantity preserved');
      expect(c.invServerQte, firstQte, reason: 'server version stored beside it');
      expect(c.invServerRev, 2);
      expect((await first.db.getSyncCounts()).unsynced, 0);

      // Retrying without a decision never overwrites the server.
      await second.sync.requestSync(force: true);
      expect(server.inventory[key]!['inv_qte'], firstQte);
    });
  }

  test('3. "keep mine" based on an outdated snapshot conflicts again with the newest server value', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync(); // 20, rev 2
    await b.sync.requestSync(); // conflict, snapshot rev 2
    final snapshot = (await b.db.getFailedInvontaies()).single;
    await count(a, 'P1', 25);
    await a.sync.requestSync(); // rev 3

    // B has not seen rev 3 yet: its decision is based on rev 2.
    expect(await keepMine(b, snapshot), ConflictResolution.applied);
    await b.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 25, reason: 'decision made on rev 2 cannot overwrite rev 3');
    final again = (await b.db.getFailedInvontaies()).single;
    expect(again.invQte, 30);
    expect(again.invServerQte, 25);
  });

  test('3b. "keep mine" on the current snapshot wins, and A cannot then overwrite it offline', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync();
    await b.sync.requestSync();
    expect(await keepMine(b, (await b.db.getFailedInvontaies()).single), ConflictResolution.applied);
    await b.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 30);
    expect((await b.db.getSyncCounts()).unsynced, 0);

    await count(a, 'P1', 21); // A still based on rev 2
    await a.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 30);
    expect((await a.db.getFailedInvontaies()).single.invServerQte, 30);
  });

  test('3c. after "take server", a later edit uploads normally (no stuck conflict)', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync();
    await b.sync.requestSync();
    expect(await takeServer(b, (await b.db.getFailedInvontaies()).single), ConflictResolution.applied);
    expect((await b.db.getAllInvontaies()).single.invQte, 20);
    await count(b, 'P1', 31);
    await b.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 31);
    expect((await b.db.getSyncCounts()).unsynced, 0);
  });

  test('3d. editing a line in conflict keeps the conflict until the employee decides', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync();
    await b.sync.requestSync();
    await count(b, 'P1', 33);
    await b.sync.requestSync(force: true);
    final c = (await b.db.getFailedInvontaies()).single;
    expect(c.invQte, 33);
    expect(c.syncErrorCode, SyncErrorCode.conflict);
    expect(server.inventory[key]!['inv_qte'], 20);
  });

  test('4. answer lost, then edited again before the retry: server ends with the newest value, one line', () async {
    final d = await Device.create(server, user: 7);
    await count(d, 'P1', 4);
    d.api.loseAnswerOf.add('uploadInventory');
    await d.sync.requestSync(); // cr1 applied, answer lost
    await count(d, 'P1', 6); // cr2
    await d.sync.requestSync();
    await d.sync.requestSync();
    expect(server.inventory.length, 1);
    expect(server.inventory[key]!['inv_qte'], 6);
    expect(server.inventory[key]!['inv_client_rev'], 2);
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('4b. a 200 already_applied for an OLDER edit never marks the newer local edit synced', () async {
    final d = await Device.create(server);
    await count(d, 'P1', 4);
    await d.sync.requestSync();
    await count(d, 'P1', 5); // cr2 pending
    final line = (await d.db.getPendingInvontaies()).single;
    // A stale ack for cr1 arrives (e.g. duplicated retry): conditional mark.
    final marked = await d.db.markInvontaieSynced(line.invNo!, sentClientRev: 1, serverRev: 1);
    expect(marked, isFalse);
    expect((await d.db.getPendingInvontaies()).single.invQte, 5);
  });

  test('5. pending + conflict rows survive logout and another employee\'s session; they are sent only with their owner\'s token', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync();
    await b.sync.requestSync(); // b: conflict for employee 7
    await count(b, 'P2', 9); // pending for employee 7
    b.api.offline = true;
    await b.sync.flushBeforeLeaving(); // logout with pending data (kept)
    b.api.offline = false;
    b.logout();

    // Employee 8 logs in on phone B and refreshes their own context.
    b.login(8);
    await b.sync.requestSync();
    await b.sync.refreshInventory(usrNo: 8, lempNo: 1, pntgNo: 1);
    await b.sync.refreshCatalog(lempNo: 1, usrNo: 8);
    final mine = await b.db.getInventoryFor(usrNo: 7, lempNo: 1, pntgNo: 1);
    expect(mine.map((l) => l.invPrdNo), containsAll(['P1', 'P2']));
    expect(mine.firstWhere((l) => l.invPrdNo == 'P1').syncErrorCode, SyncErrorCode.conflict);
    expect(await b.db.getInventoryFor(usrNo: 8, lempNo: 1, pntgNo: 1), isEmpty);
    expect(server.inventory.containsKey('1|1|7|P2'), isFalse, reason: 'never sent with employee 8\'s token');
    expect(b.api.calls.where((c) => c == 'uploadInventory').length, 1, reason: 'only the conflicting upload made by 7 earlier; nothing during 8\'s session');

    // Employee 7 logs in again on phone B: their pending line is sent.
    b.logout();
    b.login(7);
    await b.sync.requestSync();
    expect(server.inventory['1|1|7|P2']!['inv_qte'], 9);
    expect((await b.db.getFailedInvontaies(usrNo: 7)).single.syncErrorCode, SyncErrorCode.conflict, reason: 'conflict still waits for a decision');
  });

  test('5b. the issues screen only lists (and only lets resolve) the logged-in employee\'s conflicts', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync();
    await b.sync.requestSync();
    // Employee 8 now uses phone B.
    expect(await b.db.getFailedInvontaies(usrNo: 8), isEmpty);
    final conflict = (await b.db.getFailedInvontaies(usrNo: 7)).single;
    expect(await takeServer(b, conflict, usrNo: 8), ConflictResolution.forbidden);
    expect(await keepMine(b, conflict, usrNo: 8), ConflictResolution.forbidden);
    final after = (await b.db.getFailedInvontaies(usrNo: 7)).single;
    expect((after.invQte, after.syncErrorCode), (30.0, SyncErrorCode.conflict), reason: 'unchanged');
    expect(await b.db.getConflictHistory(usrNo: 7), isEmpty);
  });

  test('5e. a resolution based on a stale screen is refused: new server value (refresh) or new local edit', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync(); // 20, rev 2
    await b.sync.requestSync(); // conflict shown with rev 2
    final shown = (await b.db.getFailedInvontaies(usrNo: 7)).single;

    // The server value changes and B's refresh updates the conflict...
    await count(a, 'P1', 25);
    await a.sync.requestSync(); // rev 3
    await b.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    // ...but the screen still shows rev 2: both actions are refused.
    expect(await takeServer(b, shown), ConflictResolution.stale);
    expect(await keepMine(b, shown), ConflictResolution.stale);
    var line = (await b.db.getFailedInvontaies(usrNo: 7)).single;
    expect((line.invQte, line.invServerQte, line.invServerRev), (30.0, 25.0, 3));

    // A new local edit also makes the displayed snapshot stale.
    final reloaded = line;
    await count(b, 'P1', 31);
    expect(await takeServer(b, reloaded), ConflictResolution.stale);
    line = (await b.db.getFailedInvontaies(usrNo: 7)).single;
    expect(line.invQte, 31, reason: 'the newer local edit was not discarded');

    // Reloaded screen: the action applies.
    expect(await keepMine(b, line), ConflictResolution.applied);
    await b.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 31);
  });

  test('5f. "take server" keeps the discarded local value in the history and it can be restored', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync(); // 20
    await b.sync.requestSync(); // conflict, local 30
    final shown = (await b.db.getFailedInvontaies(usrNo: 7)).single;
    expect(shown.invServerUpdatedAt, isNotNull, reason: 'server update date shown');
    expect(await takeServer(b, shown), ConflictResolution.applied);
    expect((await b.db.getAllInvontaies()).single.invQte, 20);

    final history = await b.db.getConflictHistory(usrNo: 7);
    expect(history.single.action, ConflictHistoryEntry.tookServer);
    expect((history.single.discardedExp, history.single.discardedQte), ('30', 30.0));
    expect(history.single.serverRev, 2);
    expect(await b.db.getConflictHistory(usrNo: 8), isEmpty);
    expect(await b.db.restoreFromHistory(history.single.id, usrNo: 8), ConflictResolution.forbidden);

    // Taking the same decision twice from the old screen does nothing.
    expect(await takeServer(b, shown), ConflictResolution.stale);

    expect(await b.db.restoreFromHistory(history.single.id, usrNo: 7), ConflictResolution.applied);
    expect(await b.db.restoreFromHistory(history.single.id, usrNo: 7), ConflictResolution.stale, reason: 'restored once');
    await b.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 30, reason: 'restored value sent as a new edit on rev 2');
    expect((await b.db.getSyncCounts()).unsynced, 0);
  });

  test('5g. "keep mine" records the server value it replaces; an admin correction is flagged', () async {
    final (a, b) = await twoPhonesOnSharedLine();
    await a.sync.requestSync(); // 20, rev 2
    server.adminCorrect(key, '5*4+1', 21); // rev 3, corrected
    await b.sync.requestSync();
    final shown = (await b.db.getFailedInvontaies(usrNo: 7)).single;
    expect(shown.invServerCorrected, isTrue);
    expect((shown.invServerExp, shown.invServerQte, shown.invServerRev), ('5*4+1', 21.0, 3));
    expect(await keepMine(b, shown), ConflictResolution.applied);
    final h = (await b.db.getConflictHistory(usrNo: 7)).single;
    expect((h.action, h.discardedExp, h.discardedQte, h.serverCorrected), (ConflictHistoryEntry.keptLocal, '5*4+1', 21.0, true));
    expect(h.restorable, isFalse);
  });

  test('5c. upgrade from schema v1 (no prd_qte) keeps pending rows', () async {
    sqfliteFfiInit();
    final path = p.join((await Directory.systemTemp.createTemp('v1_')).path, 'db.sqlite');
    final db = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(version: 1, onCreate: (db, v) async {
      await db.execute('CREATE TABLE products(prd_no TEXT PRIMARY KEY, prd_nom TEXT, prd_qr TEXT, uploaded INTEGER DEFAULT 0)');
      await db.execute('CREATE TABLE gestqr (gqr_no INTEGER, gqr_lemp_no INTEGER, gqr_usr_no INTEGER, gqr_prd_no TEXT, gqr_date TEXT, is_uploaded INTEGER DEFAULT 0, PRIMARY KEY (gqr_lemp_no, gqr_usr_no, gqr_no))');
      await db.execute('CREATE TABLE invontaie (inv_no INTEGER PRIMARY KEY AUTOINCREMENT, inv_lemp_no INTEGER, inv_lemp_nom TEXT, inv_pntg_no INTEGER, inv_pntg_nom TEXT, inv_usr_no INTEGER, inv_usr_nom TEXT, inv_prd_no TEXT, inv_prd_nom TEXT, inv_exp TEXT, inv_qte REAL, inv_date TEXT, is_uploaded INTEGER DEFAULT 0)');
    }));
    await db.insert('invontaie', {'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P1', 'inv_exp': '2*4', 'inv_qte': 8.0, 'inv_date': '2026-12-01T10:00:00', 'is_uploaded': 0});
    await db.close();

    final d = await Device.create(server, path: path, user: 7);
    final rows = await d.db.getPendingInvontaies();
    expect(rows.single.invQte, 8);
    expect(rows.single.invUuid, isNotEmpty);
    await d.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 8);
  });

  test('5d. row pending at upgrade time vs a server line changed since by an old APK: conflict, value kept', () async {
    // Server line written by an old APK and then re-written (rev 2, no uuid).
    server.postInventory({'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P1', 'inv_exp': '1', 'inv_qte': 1});
    server.postInventory({'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P1', 'inv_exp': '2', 'inv_qte': 2});
    final d = await Device.create(server, user: 7);
    final db = await d.db.database;
    // What the v3 migration leaves for a v2 pending row: new uuid, rev 1, client rev 1.
    await db.insert('invontaie', {'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P1', 'inv_exp': '7', 'inv_qte': 7.0, 'inv_date': '2026-12-01T10:00:00', 'is_uploaded': 0, 'inv_uuid': 'legacy-1', 'inv_rev': 1, 'inv_client_rev': 1});
    await d.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 2);
    final c = (await d.db.getFailedInvontaies()).single;
    expect((c.invQte, c.invServerQte), (7.0, 2.0));
  });

  test('6. refresh while the upload keeps failing (5xx): pending local value never replaced', () async {
    final d = await Device.create(server, user: 7);
    await count(d, 'P1', 10);
    await d.sync.requestSync();
    server.adminCorrect(key, '99', 99);
    await count(d, 'P1', 11);
    d.api.injected['uploadInventory'] = [const ApiResponse(statusCode: 503, body: 'down'), const ApiResponse(statusCode: 503, body: 'down')];
    await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    final l = (await d.db.getAllInvontaies()).single;
    expect(l.invQte, 11);
    expect(l.isUploaded, SyncState.pending);
  });

  test('6b. server rows with a NULL inv_qte (legacy data) are merged without crashing', () async {
    final d = await Device.create(server);
    server.inventory[key] = {'inv_no': 1, 'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P1', 'inv_exp': '3+4', 'inv_qte': null, 'inv_rev': 1, 'inv_uuid': null, 'inv_client_rev': null};
    final r = await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    expect(r.lastFailure, isNull);
    final line = (await d.db.getAllInvontaies()).single;
    expect((line.invExp, line.invQte), ('3+4', 7.0), reason: 'quantity computed from the expression, not 0');

    server.inventory[key]!['inv_exp'] = '2*(';
    server.inventory[key]!['inv_rev'] = 2;
    await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
    expect((await d.db.getAllInvontaies()).single.invQte, isNull, reason: 'invalid legacy expression: no misleading 0');
  });

  test('7. HTTP 429 stops the pass at once: one request, nothing lost, nothing marked failed', () async {
    var now = DateTime(2026, 12, 6, 10);
    final d = await Device.create(server, user: 7, clock: () => now);
    for (var i = 0; i < 20; i++) {
      server.addProduct('X$i', 'x');
      await count(d, 'X$i', i);
    }
    d.api.injected['uploadInventory'] = [
      ApiResponse(statusCode: 429, body: const {'message': 'Too Many Attempts.'}, headers: const {'retry-after': '30'}),
    ];
    final report = await d.sync.requestSync();
    expect(report.aborted, SyncAbort.rateLimited);
    expect(d.api.calls.where((c) => c == 'uploadInventory').length, 1, reason: 'no request storm');
    expect((await d.db.getSyncCounts()).pendingInventory, 20, reason: 'nothing lost');
    expect(await d.db.getFailedInvontaies(), isEmpty, reason: 'nothing flagged as refused');
    expect(d.sync.notBefore, now.add(const Duration(seconds: 30)));
  });

  test('7b. Retry-After is respected: no request before it, normal sync after it', () async {
    var now = DateTime(2026, 12, 6, 10);
    final d = await Device.create(server, user: 7, clock: () => now);
    await count(d, 'P1', 3);
    await count(d, 'P2', 4);
    d.api.injected['uploadInventory'] = [
      ApiResponse(statusCode: 429, body: const {'message': 'Too Many Attempts.'}, headers: const {'retry-after': '45'}),
    ];
    await d.sync.requestSync();
    expect(d.api.calls.length, 1);

    now = now.add(const Duration(seconds: 44));
    final early = await d.sync.requestSync(force: true); // even a manual retry waits
    expect(early.aborted, SyncAbort.rateLimited);
    expect(d.api.calls.length, 1, reason: 'no request before Retry-After');

    now = now.add(const Duration(seconds: 2));
    final later = await d.sync.requestSync();
    expect(later.aborted, isNull);
    expect(server.inventory.length, 2);
    expect((await d.db.getSyncCounts()).unsynced, 0);
  });

  test('7c. 503 busy with Retry-After (database deadlock on the server) also pauses the pass', () async {
    var now = DateTime(2026, 12, 6, 10);
    final d = await Device.create(server, user: 7, clock: () => now);
    await count(d, 'P1', 3);
    await count(d, 'P2', 4);
    d.api.injected['uploadInventory'] = [
      ApiResponse(statusCode: 503, body: const {'code': 'busy'}, headers: const {'retry-after': '2'}),
    ];
    final r = await d.sync.requestSync();
    expect(r.aborted, SyncAbort.rateLimited);
    expect(d.api.calls.length, 1);
    now = now.add(const Duration(seconds: 3));
    await d.sync.requestSync();
    expect(server.inventory.length, 2);
  });

  test('7d. 429 without Retry-After waits the default delay', () {
    final decision = classifyUpload(const ApiResponse(statusCode: 429, body: {'message': 'Too Many Attempts.'}));
    expect(decision.kind, SyncDecisionKind.rateLimited);
    expect(decision.retryAfter, defaultRateLimitWait);
  });

  test('8. an expired / revoked token stops the pass; data waits for the next login', () async {
    final d = await Device.create(server, user: 7);
    await count(d, 'P1', 3);
    await count(d, 'P2', 4);
    d.api.tokenValid = false;
    final r = await d.sync.requestSync();
    expect(r.aborted, SyncAbort.sessionExpired);
    expect(d.sync.sessionExpired.value, isTrue);
    expect(d.api.calls.length, 1);
    expect((await d.db.getSyncCounts()).pendingInventory, 2);
    expect((await d.sync.requestSync()).aborted, SyncAbort.sessionExpired, reason: 'no retry loop with a dead token');
    expect(d.api.calls.length, 1);

    d.login(7);
    await d.sync.requestSync();
    expect(server.inventory.length, 2);
  });

  test('8b. nobody logged in: nothing is sent', () async {
    final d = await Device.create(server, user: 7);
    await count(d, 'P1', 3);
    d.logout();
    final r = await d.sync.requestSync();
    expect(r.aborted, SyncAbort.sessionRequired);
    expect(d.api.calls, isEmpty);
  });

  test('8c. the server refuses a line of another employee (forbidden_employee): flagged, never retried in a loop', () async {
    final d = await Device.create(server); // unscoped phone (old behaviour)
    d.api.actingAs = 8;
    await count(d, 'P1', 3); // employee 7's line
    await d.sync.requestSync();
    expect(server.inventory, isEmpty);
    final l = (await d.db.getFailedInvontaies()).single;
    expect(l.syncErrorCode, SyncErrorCode.forbidden);
  });

  test('9. invalid quantity expressions are refused, never saved as 0', () async {
    final d = await Device.create(server, user: 7);
    for (final bad in ['2*(', '', '1/0', 'abc', '3+', '2**3']) {
      await expectLater(
        saveInventoryCount(db: d.db, user: emp, prdNo: 'P1', exp: bad),
        throwsArgumentError,
        reason: bad,
      );
    }
    await expectLater(saveInventoryCount(db: d.db, user: emp, prdNo: 'P1', exp: '2*3', qte: 7), throwsArgumentError);
    expect(await d.db.getAllInvontaies(), isEmpty);

    final ok = await saveInventoryCount(db: d.db, user: emp, prdNo: 'P1', exp: '2,5*(4-1)');
    expect(ok.invQte, 7.5);
  });

  test('9b. every upload carries inv_client_rev with inv_uuid', () async {
    final d = await Device.create(server, user: 7);
    await count(d, 'P1', 3);
    final body = (await d.db.getPendingInvontaies()).single.toUploadJson();
    expect(body['inv_uuid'], isNotEmpty);
    expect(body['inv_client_rev'], isA<int>());
  });
}
