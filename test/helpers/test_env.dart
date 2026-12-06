import 'dart:io';

import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/sync/sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fake_server.dart';

/// Opens a fresh on-disk SQLite database (real schema + migrations) through
/// sqflite's FFI implementation.
Future<DBHelper> openTestDb([String? path]) async {
  sqfliteFfiInit();
  final file = path ?? p.join((await Directory.systemTemp.createTemp('inv_test_')).path, 'db.sqlite');
  final db = await DBHelper.open(file, factory: databaseFactoryFfi);
  return DBHelper.forDatabase(db);
}

/// One phone: its own database and connection to the shared [FakeServer].
class Device {
  Device._(this.db, this.api, this.sync, this.path);

  final DBHelper db;
  final FakeApi api;
  final SyncService sync;
  final String path;
  bool reachable = true;

  static Future<Device> create(FakeServer server, {String? path}) async {
    final file = path ?? p.join((await Directory.systemTemp.createTemp('inv_dev_')).path, 'db.sqlite');
    final db = await openTestDb(file);
    final api = FakeApi(server);
    late Device device;
    final sync = SyncService(
      db: db,
      api: api,
      canReachServer: () async => device.reachable && !api.offline,
      enableTimers: false,
    );
    device = Device._(db, api, sync, file);
    return device;
  }

  Future<void> close() async => (await db.database).close();
}
