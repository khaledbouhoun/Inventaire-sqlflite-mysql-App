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

  /// Employee logged in on this phone (sends their token). Only meaningful
  /// when the device was created with [user] (scoped sync).
  int? user;

  /// [user]: the phone runs like the app, logged in as that employee: only
  /// their records are uploaded, with their token. Without it every pending
  /// record is uploaded without a token (legacy behaviour).
  static Future<Device> create(FakeServer server, {String? path, int? user, DateTime Function()? clock, int feedPageSize = 500, bool autoResolve = false}) async {
    final file = path ?? p.join((await Directory.systemTemp.createTemp('inv_dev_')).path, 'db.sqlite');
    final db = await openTestDb(file);
    final api = FakeApi(server);
    late Device device;
    final sync = SyncService(
      db: db,
      api: api,
      canReachServer: () async => device.reachable && !api.offline,
      enableTimers: false,
      currentUserNo: user == null ? null : () => device.user,
      clock: clock,
      feedPageSize: feedPageSize,
      autoResolveConflicts: autoResolve,
    );
    device = Device._(db, api, sync, file);
    if (user != null) device.login(user);
    return device;
  }

  /// The employee logs in on this phone (new token).
  void login(int usrNo) {
    user = usrNo;
    api
      ..actingAs = usrNo
      ..tokenValid = true;
    sync.sessionExpired.value = false;
  }

  /// Logout: token forgotten; local data kept.
  void logout() {
    user = null;
    api.actingAs = null;
  }

  Future<void> close() async => (await db.database).close();
}
