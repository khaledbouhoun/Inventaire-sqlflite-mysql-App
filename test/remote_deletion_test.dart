// Remote deletions: the audit scenario and its variants, end to end between
// a phone (real SQLite schema + SyncService) and the FakeServer, which
// follows the Laravel rules (tombstones, deleted_on_server, change feed).
//
// Behaviour before this work (verified on the previous code): a normal sync
// downloaded nothing, so the deleted line stayed on the phone as
// "synchronized"; the next local edit was uploaded and the server recreated
// the line (rev 1) silently.
import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/inventory_editor.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:invontaire_local/class/crud.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_env.dart';

final emp = User(usrNo: 7, usrNom: 'employe', usrLemp: 1, usrPntg: 1);
final other = User(usrNo: 8, usrNom: 'autre', usrLemp: 1, usrPntg: 1);
const key = '1|1|7|P1';

Future<void> count(Device d, num q, {String prd = 'P1', User? user}) =>
    saveInventoryCount(db: d.db, user: user ?? emp, prdNo: prd, exp: '$q', qte: q.toDouble());

Future<List<Invontaie>> lines(Device d) => d.db.getAllInvontaies();

Future<ConflictResolution> keepMine(Device d, Invontaie shown) => d.db.resolveConflictKeepLocal(
  shown.invNo!,
  expectedClientRev: shown.invClientRev,
  expectedServerRev: shown.invServerRev,
  usrNo: shown.invUsrNo!,
);

Future<ConflictResolution> acceptDeletion(Device d, Invontaie shown) => d.db.resolveConflictTakeServer(
  shown.invNo!,
  expectedClientRev: shown.invClientRev,
  expectedServerRev: shown.invServerRev,
  usrNo: shown.invUsrNo!,
);

void main() {
  late FakeServer server;
  setUp(() {
    server = FakeServer()
      ..addProduct('P1', 'Produit 1')
      ..addProduct('P2', 'Produit 2');
  });

  /// Steps 1-3: the employee counts 100, then 120; the server confirms 120.
  Future<Device> confirmed120() async {
    final d = await Device.create(server, user: 7);
    await count(d, 100);
    await d.sync.requestSync();
    await count(d, 120);
    await d.sync.requestSync();
    expect(server.inventory[key]!['inv_qte'], 120);
    expect(server.inventory[key]!['inv_rev'], 2);
    final l = (await lines(d)).single;
    expect((l.isUploaded, l.invRev, l.invServerNo), (SyncState.synced, 2, server.inventory[key]!['inv_no']));
    return d;
  }

  group('the audit scenario: admin deletes a confirmed line', () {
    test('a normal sync removes it from SQLite and uploads nothing', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      d.api.calls.clear();

      final r = await d.sync.requestSync();

      expect(await lines(d), isEmpty, reason: 'deleted line disappears from the phone');
      expect(d.api.calls, isNot(contains('uploadInventory')), reason: 'the old line is not uploaded again');
      expect(d.api.calls, contains('fetchInventoryChanges'));
      expect(server.inventory[key]!['inv_deleted'], isTrue, reason: 'not recreated');
      expect(r.downloaded, 1);
      expect((await d.db.getSyncCounts()).pending, 0);

      // Repeated syncs change nothing (idempotent).
      await d.sync.requestSync();
      expect(await lines(d), isEmpty);
      expect(server.inventory[key]!['inv_deleted'], isTrue);
    });

    test('another pending local edit is kept and shown as "deleted on the server", never recreated silently', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      await count(d, 130); // edited before the phone learned of the deletion

      final r = await d.sync.requestSync();

      expect(server.inventory[key]!['inv_deleted'], isTrue);
      expect(server.inventory[key]!['inv_qte'], 120, reason: 'the 130 was not written');
      final c = (await lines(d)).single;
      expect(c.isUploaded, SyncState.failed);
      expect(c.syncErrorCode, SyncErrorCode.conflict);
      expect(c.invServerDeleted, isTrue);
      expect(c.invQte, 130, reason: 'the employee value is kept');
      expect(c.invServerRev, 3);
      expect(r.deletedOnServer, 1);
      expect((await d.db.getSyncCounts()).failed, 1);

      // Not retried in a loop: the conflict waits for a decision.
      d.api.calls.clear();
      await d.sync.requestSync();
      expect(d.api.calls.where((c) => c == 'uploadInventory'), isEmpty);
    });

    test('keep my value cannot undo the administrator deletion (reported 2026-12-09)', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      await count(d, 130);
      await d.sync.requestSync();

      expect(await keepMine(d, (await lines(d)).single), ConflictResolution.applied);
      await d.sync.requestSync();

      final row = server.inventory[key]!;
      expect((row['inv_deleted'], row['inv_qte']), (true, 120), reason: 'still deleted, value untouched');
    });

    test('automatic mode (the app): an offline edit of a deleted line is dropped, the deletion wins', () async {
      final d = await Device.create(server, user: 7, autoResolve: true);
      await count(d, 100);
      await d.sync.requestSync();
      server.adminDelete(key);
      await count(d, 130); // edited offline, before the phone learned of the deletion

      final r = await d.sync.requestSync();

      expect(server.inventory[key]!['inv_deleted'], isTrue, reason: 'not revived');
      expect(server.inventory[key]!['inv_qte'], 100);
      expect(await lines(d), isEmpty, reason: 'the line leaves the phone');
      expect(r.deletedOnServer, greaterThan(0));
      final h = (await d.db.getConflictHistory(usrNo: 7)).single;
      expect((h.action, h.discardedQte), (ConflictHistoryEntry.tookServer, 130.0));

      // Later syncs leave it deleted.
      await d.sync.requestSync();
      expect(server.inventory[key]!['inv_deleted'], isTrue);
      expect(await lines(d), isEmpty);
    });

    test('automatic mode: counting the product again after the deletion is stored', () async {
      final d = await Device.create(server, user: 7, autoResolve: true);
      await count(d, 100);
      await d.sync.requestSync();
      server.adminDelete(key);
      await d.sync.requestSync(); // the phone learns of the deletion
      expect(await lines(d), isEmpty);

      await count(d, 40); // new count
      await d.sync.requestSync();

      final row = server.inventory[key]!;
      expect((row['inv_deleted'], row['inv_qte']), (false, 40.0));
      final l = (await lines(d)).single;
      expect((l.isUploaded, l.invQte), (SyncState.synced, 40.0));
    });

    test('accept the deletion: the line leaves the phone, its value stays restorable', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      await count(d, 130);
      await d.sync.requestSync();

      expect(await acceptDeletion(d, (await lines(d)).single), ConflictResolution.applied);
      expect(await lines(d), isEmpty);
      final h = (await d.db.getConflictHistory(usrNo: 7)).single;
      expect((h.action, h.discardedQte, h.keptQte), (ConflictHistoryEntry.tookServer, 130.0, null));
      await d.sync.requestSync();
      expect(server.inventory[key]!['inv_deleted'], isTrue);

      // Restoring the value from the history cannot undo the administrator
      // deletion either: only the administrator restores the line.
      expect(await d.db.restoreFromHistory(h.id, usrNo: 7), ConflictResolution.applied);
      await d.sync.requestSync();
      expect((server.inventory[key]!['inv_deleted'], server.inventory[key]!['inv_qte']), (true, 120.0));
    });
  });

  group('deletion while the phone is offline', () {
    test('offline edits made after the deletion are kept and reported on reconnection', () async {
      final d = await confirmed120();
      d.api.offline = true;
      server.adminDelete(key);
      await count(d, 140);
      await count(d, 150, prd: 'P2'); // unrelated new count
      await d.sync.requestSync();
      expect((await d.db.getSyncCounts()).pending, 2, reason: 'nothing lost while offline');

      d.api.offline = false;
      await d.sync.requestSync();

      expect(server.inventory[key]!['inv_deleted'], isTrue);
      expect(server.inventory['1|1|7|P2']!['inv_qte'], 150);
      final p1 = (await lines(d)).firstWhere((l) => l.invPrdNo == 'P1');
      expect((p1.invQte, p1.invServerDeleted, p1.isUploaded), (140.0, true, SyncState.failed));
    });

    test('a phone offline for a long time receives every deletion, over several pages', () async {
      final d = await Device.create(server, user: 7, feedPageSize: 3);
      for (var i = 0; i < 10; i++) {
        server.addProduct('X$i', 'X$i');
        await count(d, i, prd: 'X$i');
      }
      await d.sync.requestSync();
      expect(await lines(d), hasLength(10));

      d.api.offline = true;
      for (var i = 0; i < 10; i += 2) {
        server.adminDelete('1|1|7|X$i');
      }
      server.adminCorrect('1|1|7|X1', '99', 99);
      await d.sync.requestSync();
      d.api.offline = false;

      await d.sync.requestSync();

      final left = {for (final l in await lines(d)) l.invPrdNo: l.invQte};
      expect(left.keys.toSet(), {'X1', 'X3', 'X5', 'X7', 'X9'});
      expect(left['X1'], 99, reason: 'server corrections arrive through the same feed');
      expect(d.api.calls.where((c) => c == 'fetchInventoryChanges').length, greaterThan(2));
    });
  });

  group('deleted outside the API (no tombstone)', () {
    test('a pending edit of a vanished line is a conflict; keep = explicit recreation', () async {
      final d = await confirmed120();
      server.adminDelete(key, hard: true);
      await count(d, 130);
      await d.sync.requestSync();

      expect(server.inventory.containsKey(key), isFalse, reason: 'not recreated silently');
      final c = (await lines(d)).single;
      expect((c.invServerDeleted, c.invServerRev, c.invQte), (true, null, 130.0));

      expect(await keepMine(d, c), ConflictResolution.applied);
      await d.sync.requestSync();
      expect((server.inventory[key]!['inv_qte'], server.inventory[key]!['inv_rev']), (130.0, 1));
      expect((await lines(d)).single.isUploaded, SyncState.synced);
    });

    test('accepting it removes the line from the phone', () async {
      final d = await confirmed120();
      server.adminDelete(key, hard: true);
      await count(d, 130);
      await d.sync.requestSync();
      expect(await acceptDeletion(d, (await lines(d)).single), ConflictResolution.applied);
      expect(await lines(d), isEmpty);
      expect(server.inventory.containsKey(key), isFalse);
    });

    test('a synchronized copy disappears on the inventory screen refresh, as before', () async {
      final d = await confirmed120();
      server.adminDelete(key, hard: true);
      await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
      expect(await lines(d), isEmpty);
    });
  });

  group('cursor', () {
    test('advances only after a page is applied; failures and bad payloads leave it unchanged', () async {
      final d = await confirmed120();
      final before = await d.db.getInventoryCursor(7);
      expect(before, server.changeSeq);
      server.adminDelete(key);

      d.api.injected['fetchInventoryChanges'] = [const ApiResponse(statusCode: 503, body: {'message': 'busy'})];
      await d.sync.requestSync();
      expect(await d.db.getInventoryCursor(7), before);
      expect(await lines(d), hasLength(1), reason: 'nothing applied');

      d.api.injected['fetchInventoryChanges'] = [const ApiResponse(statusCode: 200, body: {'data': 'garbage'})];
      await d.sync.requestSync();
      expect(await d.db.getInventoryCursor(7), before);

      await d.sync.requestSync();
      expect(await d.db.getInventoryCursor(7), server.changeSeq);
      expect(await lines(d), isEmpty);
    });

    test('applying the same page twice gives the same result (safe to retry)', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      await count(d, 130);
      final page = (server.changes(7, 0, 500).body as Map)['data'] as List;
      final changes = page.map((e) => Invontaie.fromServer(Map<String, dynamic>.from(e as Map))).toList();
      await d.db.applyInventoryChanges(usrNo: 7, changes: changes, nextSince: server.changeSeq);
      final once = (await lines(d)).map((l) => l.toJson()).toList();
      await d.db.applyInventoryChanges(usrNo: 7, changes: changes, nextSince: server.changeSeq);
      expect((await lines(d)).map((l) => l.toJson()).toList(), once);
      expect(await d.db.getInventoryCursor(7), server.changeSeq);
      // A stale page (lower cursor) never moves the cursor back.
      await d.db.applyInventoryChanges(usrNo: 7, changes: const [], nextSince: 1);
      expect(await d.db.getInventoryCursor(7), server.changeSeq);
    });

    test('a server without the feed (404) still syncs uploads, without errors', () async {
      server.feedSupported = false;
      final d = await Device.create(server, user: 7);
      await count(d, 5);
      final r = await d.sync.requestSync();
      expect((r.uploaded, r.failed, r.retryLater, r.aborted), (1, 0, 0, null));
      expect(server.inventory[key]!['inv_qte'], 5);
    });
  });

  group('accounts and server-confirmed state', () {
    test('logout and another employee: pending deleted-line conflicts of the first one stay untouched', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      d.api.offline = true;
      await count(d, 130);
      d.logout();
      d.login(8);
      d.api.offline = false;
      await count(d, 3, user: other);
      await d.sync.requestSync();

      final mine = (await lines(d)).firstWhere((l) => l.invUsrNo == 7);
      expect((mine.invQte, mine.isUploaded), (130.0, SyncState.pending), reason: 'employee 8 never sends or changes it');
      expect(await d.db.getInventoryCursor(8), greaterThan(0));

      d.logout();
      d.login(7);
      await d.sync.requestSync();
      final back = (await lines(d)).firstWhere((l) => l.invUsrNo == 7);
      expect((back.invQte, back.invServerDeleted), (130.0, true));
    });

    test('a line restored by the administrator turns a "deleted" conflict into a normal one', () async {
      final d = await confirmed120();
      server.adminDelete(key);
      await count(d, 130);
      await d.sync.requestSync();
      expect((await lines(d)).single.invServerDeleted, isTrue);

      server.adminRestore(key); // back to 120, rev 4
      await d.sync.requestSync();
      final c = (await lines(d)).single;
      expect((c.invServerDeleted, c.invServerQte, c.invServerRev, c.invQte), (false, 120.0, 4, 130.0));
    });

    test('changes made on another phone arrive as server-confirmed; local unsent work is never overwritten', () async {
      final a = await confirmed120();
      final b = await Device.create(server, user: 7);
      await b.sync.requestSync();
      expect((await lines(b)).single.invQte, 120, reason: 'downloaded without opening the inventory screen');

      await count(a, 125);
      await a.sync.requestSync();
      await count(b, 200); // b edits its older copy before pulling
      await b.sync.requestSync();

      expect(server.inventory[key]!['inv_qte'], 125);
      final c = (await lines(b)).single;
      expect((c.invQte, c.isUploaded, c.invServerQte), (200.0, SyncState.failed, 125.0));
    });
  });
}
