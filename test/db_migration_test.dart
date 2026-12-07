import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_env.dart';

/// Schema exactly as installed by the previous APK (version 2).
Future<void> createV2(String path) async {
  sqfliteFfiInit();
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 2,
      onCreate: (db, v) async {
        await db.execute('CREATE TABLE products(prd_no TEXT PRIMARY KEY, prd_nom TEXT, prd_qr TEXT, prd_qte REAL, uploaded INTEGER DEFAULT 0)');
        await db.execute(
          'CREATE TABLE gestqr (gqr_no INTEGER, gqr_lemp_no INTEGER, gqr_usr_no INTEGER, gqr_prd_no TEXT, gqr_date TEXT, '
          'is_uploaded INTEGER DEFAULT 0, PRIMARY KEY (gqr_lemp_no, gqr_usr_no, gqr_no))',
        );
        await db.execute(
          'CREATE TABLE invontaie (inv_no INTEGER PRIMARY KEY AUTOINCREMENT, inv_lemp_no INTEGER, inv_lemp_nom TEXT, '
          'inv_pntg_no INTEGER, inv_pntg_nom TEXT, inv_usr_no INTEGER, inv_usr_nom TEXT, inv_prd_no TEXT, inv_prd_nom TEXT, '
          'inv_exp TEXT, inv_qte REAL, inv_date TEXT, is_uploaded INTEGER DEFAULT 0)',
        );
      },
    ),
  );
  // Pending + synced rows written by the old version ('uploaded' stored as text).
  await db.insert('products', {'prd_no': 'P1', 'prd_nom': 'Produit 1', 'prd_qr': 'P1 / Produit 1', 'uploaded': '0'});
  await db.insert('products', {'prd_no': 'P2', 'prd_nom': 'Produit 2', 'prd_qr': '', 'uploaded': '1'});
  await db.insert('gestqr', {'gqr_no': 1, 'gqr_lemp_no': 1, 'gqr_usr_no': 7, 'gqr_prd_no': 'P1', 'gqr_date': '2026-12-01T10:00:00', 'is_uploaded': 0});
  await db.insert('invontaie', {
    'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P2',
    'inv_exp': '5+5', 'inv_qte': 10.0, 'inv_date': '2026-12-01T10:00:00', 'is_uploaded': 0,
  });
  await db.insert('invontaie', {
    'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P1',
    'inv_exp': '3', 'inv_qte': 3.0, 'inv_date': '2026-12-01T09:00:00', 'is_uploaded': 1,
  });
  await db.close();
}

void main() {
  test('v2 → v3 migration keeps every row and its pending state', () async {
    final path = p.join((await Directory.systemTemp.createTemp('inv_mig_')).path, 'db.sqlite');
    await createV2(path);

    final db = await openTestDb(path);
    final raw = await db.database;
    expect(await raw.getVersion(), DBHelper.schemaVersion);

    final counts = await db.getSyncCounts();
    expect(counts.pendingInventory, 1);
    expect(counts.pendingQr, 1);
    expect(counts.pendingProducts, 1, reason: "text '0' still means pending");

    final lines = await db.getAllInvontaies();
    expect(lines.length, 2);
    for (final l in lines) {
      expect(l.invUuid, isNotEmpty, reason: 'every legacy line gets a client id');
      expect(l.invRev, 1);
    }
    expect(lines.firstWhere((l) => l.invPrdNo == 'P2').invExp, '5+5');

    // Columns added, indexes created.
    final cols = (await raw.rawQuery('PRAGMA table_info(invontaie)')).map((c) => c['name']).toSet();
    expect(cols, containsAll(['inv_uuid', 'inv_rev', 'inv_client_rev', 'sync_error', 'retry_count', 'last_sync_attempt']));
    final idx = (await raw.rawQuery("SELECT name FROM sqlite_master WHERE type='index'")).map((r) => r['name']).toSet();
    expect(idx, containsAll(['idx_inv_identity', 'idx_gestqr_identity']));
  });

  test('migrated pending rows upload against a legacy server line', () async {
    final path = p.join((await Directory.systemTemp.createTemp('inv_mig2_')).path, 'db.sqlite');
    await createV2(path);
    final server = FakeServer()
      ..addProduct('P1', 'Produit 1')
      ..addProduct('P2', 'Produit 2');
    // Line written by an old APK before the upgrade (no client id, rev 1).
    server.postInventory({'inv_lemp_no': 1, 'inv_pntg_no': 1, 'inv_usr_no': 7, 'inv_prd_no': 'P2', 'inv_exp': '4', 'inv_qte': 4});

    final device = await Device.create(server, path: path);
    await device.sync.requestSync();
    expect((await device.db.getSyncCounts()).unsynced, 0);
    expect(server.inventory['1|1|7|P2']!['inv_qte'], 10);
    expect(server.gestqr.single['gqr_prd_no'], 'P1');
    expect((await device.db.getAllProducts()).firstWhere((x) => x.prdNo == 'P1').uploaded, SyncState.synced);
  });

  test('v3 → v4 migration keeps pending and conflict rows and adds the conflict history', () async {
    sqfliteFfiInit();
    final path = p.join((await Directory.systemTemp.createTemp('v3_')).path, 'db.sqlite');
    await createV2(path);
    // Bring it to the exact v3 layout (what the 1.0.0+1 sync build created).
    final v3 = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(version: 3, onUpgrade: (db, o, n) async {
      for (final t in ['products', 'gestqr', 'invontaie']) {
        for (final c in ['sync_error TEXT', 'sync_error_code TEXT', 'last_sync_attempt TEXT', 'retry_count INTEGER DEFAULT 0']) {
          await db.execute('ALTER TABLE $t ADD COLUMN $c');
        }
      }
      for (final c in ['inv_uuid TEXT', 'inv_client_rev INTEGER DEFAULT 1', 'inv_rev INTEGER', 'inv_server_no INTEGER', 'inv_server_qte REAL', 'inv_server_exp TEXT', 'inv_server_rev INTEGER']) {
        await db.execute('ALTER TABLE invontaie ADD COLUMN $c');
      }
    }));
    await v3.execute("UPDATE invontaie SET inv_uuid = 'u-' || inv_no, inv_rev = 1");
    await v3.execute(
      "UPDATE invontaie SET is_uploaded = 2, sync_error_code = 'conflict', inv_server_qte = 4, inv_server_exp = '2*2', inv_server_rev = 2 WHERE inv_prd_no = 'P1'",
    );
    final before = await v3.query('invontaie', orderBy: 'inv_no');
    await v3.close();

    final device = await Device.create(FakeServer(), path: path);
    final after = await (await device.db.database).query('invontaie', orderBy: 'inv_no');
    expect(after.length, before.length);
    for (var i = 0; i < before.length; i++) {
      for (final k in before[i].keys) {
        expect(after[i][k], before[i][k], reason: 'column $k kept');
      }
    }
    final conflict = (await device.db.getFailedInvontaies(usrNo: 7)).single;
    expect((conflict.invQte, conflict.invServerQte, conflict.invServerCorrected), (3.0, 4.0, false));
    expect(await device.db.getConflictHistory(usrNo: 7), isEmpty);
    expect((await device.db.getPendingInvontaies(usrNo: 7)).single.invExp, '5+5');
  });
}
