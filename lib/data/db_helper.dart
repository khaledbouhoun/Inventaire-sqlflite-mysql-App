import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/conflict_history.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import 'package:invontaire_local/sync/product_lookup.dart';

/// Local working database (SQLite).
///
/// Data-protection rules enforced here (see docs/SYNC.md):
///  * a row whose state is pending (0) or failed (2) is never deleted or
///    overwritten by data downloaded from the server;
///  * server data is merged only after a *successful* download, never after
///    a failed one (callers only pass lists they actually received);
///  * every multi-row change runs in a transaction.
class DBHelper {
  static final DBHelper _instance = DBHelper._internal();
  factory DBHelper() => _instance;
  DBHelper._internal();

  /// Non-singleton instance on an already opened database (tests).
  DBHelper.forDatabase(Database db) : _db = db;

  /// File name of the local database. The old backup code used another name
  /// ('InvontaireData.db') and therefore never exported anything.
  static const String databaseName = 'zakawatt_inventaire_Database.db';
  static const int schemaVersion = 7;

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _opening ??= _initDB();
    _db = await _opening!;
    return _db!;
  }

  Future<String> get databaseFilePath async => join(await getDatabasesPath(), databaseName);

  Future<Database> _initDB() async {
    final path = await databaseFilePath;
    debugPrint("Database path = $path");
    return open(path);
  }

  /// Opens (creating or migrating) a database at [path].
  static Future<Database> open(String path, {DatabaseFactory? factory}) {
    final options = OpenDatabaseOptions(
      version: schemaVersion,
      onConfigure: (db) => db.execute('PRAGMA foreign_keys = ON'),
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
    return (factory ?? databaseFactory).openDatabase(path, options: options);
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE products(
        prd_no TEXT PRIMARY KEY,
        prd_nom TEXT,
        prd_qr TEXT,
        prd_qte REAL,
        uploaded INTEGER DEFAULT 0
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_products_qr ON products(prd_qr)');

    await db.execute('''
      CREATE TABLE gestqr (
        gqr_no INTEGER,
        gqr_lemp_no INTEGER,
        gqr_usr_no INTEGER,
        gqr_prd_no TEXT,
        gqr_date TEXT,
        is_uploaded INTEGER DEFAULT 0,
        PRIMARY KEY (gqr_lemp_no, gqr_usr_no, gqr_no)
      )
    ''');

    await db.execute('''
      CREATE TABLE invontaie (
        inv_no INTEGER PRIMARY KEY AUTOINCREMENT,
        inv_lemp_no INTEGER,
        inv_lemp_nom TEXT,
        inv_pntg_no INTEGER,
        inv_pntg_nom TEXT,
        inv_usr_no INTEGER,
        inv_usr_nom TEXT,
        inv_prd_no TEXT,
        inv_prd_nom TEXT,
        inv_exp TEXT,
        inv_qte REAL,
        inv_date TEXT,
        is_uploaded INTEGER DEFAULT 0
      )
    ''');
    await _migrateToV3(db, freshInstall: true);
    await _migrateToV4(db);
    await _migrateToV5(db);
    await _migrateToV6(db);
    await _migrateToV7(db);
  }

  static Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _addColumn(db, 'products', 'prd_qte REAL');
    }
    if (oldVersion < 3) {
      await _migrateToV3(db, freshInstall: false);
    }
    if (oldVersion < 4) {
      await _migrateToV4(db);
    }
    if (oldVersion < 5) {
      await _migrateToV5(db);
    }
    if (oldVersion < 6) {
      await _migrateToV6(db);
    }
    if (oldVersion < 7) {
      await _migrateToV7(db);
    }
  }

  /// v7: small key/value store (e.g. the ETag of the product list, so an
  /// unchanged list is not downloaded again). Additive only.
  static Future<void> _migrateToV7(Database db) async {
    await db.execute('CREATE TABLE IF NOT EXISTS app_meta (name TEXT PRIMARY KEY, value TEXT)');
  }

  Future<String?> getMeta(String name) async {
    final db = await database;
    final rows = await db.query('app_meta', where: 'name = ?', whereArgs: [name], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setMeta(String name, String? value) async {
    final db = await database;
    if (value == null) {
      await db.delete('app_meta', where: 'name = ?', whereArgs: [name]);
    } else {
      await db.insert('app_meta', {'name': name, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  Future<int> countProducts() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery('SELECT COUNT(*) FROM products')) ?? 0;
  }

  /// v6: barcode client mode. `prd_barcode` holds the barcode imported on
  /// the server, so a scan finds the product offline. Additive only.
  static Future<void> _migrateToV6(Database db) async {
    await _addColumn(db, 'products', 'prd_barcode TEXT');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_products_barcode ON products(prd_barcode)');
  }

  /// v5: remote deletions. `inv_server_deleted` marks a local line whose
  /// server line was deleted (shown as a conflict, never dropped silently);
  /// `sync_cursor` holds each employee's position in the server change feed.
  /// Additive only: existing rows and pending edits are untouched.
  static Future<void> _migrateToV5(Database db) async {
    await _addColumn(db, 'invontaie', 'inv_server_deleted INTEGER DEFAULT 0');
    await db.execute('CREATE TABLE IF NOT EXISTS sync_cursor (name TEXT PRIMARY KEY, value INTEGER NOT NULL)');
  }

  /// v4: server metadata shown during a conflict + history of the values an
  /// employee discarded when resolving one (so a wrong choice can be undone).
  /// Additive only.
  static Future<void> _migrateToV4(Database db) async {
    await _addColumn(db, 'invontaie', 'inv_server_updated_at TEXT');
    await _addColumn(db, 'invontaie', 'inv_server_corrected INTEGER DEFAULT 0');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS conflict_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        inv_no INTEGER,
        inv_usr_no INTEGER,
        inv_lemp_no INTEGER,
        inv_lemp_nom TEXT,
        inv_pntg_no INTEGER,
        inv_pntg_nom TEXT,
        inv_prd_no TEXT,
        inv_prd_nom TEXT,
        action TEXT,
        discarded_exp TEXT,
        discarded_qte REAL,
        kept_exp TEXT,
        kept_qte REAL,
        server_rev INTEGER,
        server_corrected INTEGER DEFAULT 0,
        created_at TEXT,
        restored_at TEXT
      )
    ''');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_conflict_history_usr ON conflict_history(inv_usr_no)');
  }

  static Future<bool> _hasColumn(DatabaseExecutor db, String table, String column) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    return cols.any((c) => c['name'] == column);
  }

  static Future<void> _addColumn(DatabaseExecutor db, String table, String definition) async {
    final column = definition.split(' ').first;
    if (!await _hasColumn(db, table, column)) {
      await db.execute('ALTER TABLE $table ADD COLUMN $definition');
    }
  }

  /// v3: sync status details + inventory sync protocol columns. Additive only.
  static Future<void> _migrateToV3(Database db, {required bool freshInstall}) async {
    for (final table in ['products', 'gestqr', 'invontaie']) {
      await _addColumn(db, table, 'sync_error TEXT');
      await _addColumn(db, table, 'sync_error_code TEXT');
      await _addColumn(db, table, 'last_sync_attempt TEXT');
      await _addColumn(db, table, 'retry_count INTEGER DEFAULT 0');
    }
    await _addColumn(db, 'invontaie', 'inv_uuid TEXT');
    await _addColumn(db, 'invontaie', 'inv_client_rev INTEGER DEFAULT 1');
    await _addColumn(db, 'invontaie', 'inv_rev INTEGER');
    await _addColumn(db, 'invontaie', 'inv_server_no INTEGER');
    await _addColumn(db, 'invontaie', 'inv_server_qte REAL');
    await _addColumn(db, 'invontaie', 'inv_server_exp TEXT');
    await _addColumn(db, 'invontaie', 'inv_server_rev INTEGER');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_inv_identity ON invontaie(inv_usr_no, inv_lemp_no, inv_pntg_no, inv_prd_no)',
    );
    await db.execute('CREATE INDEX IF NOT EXISTS idx_inv_state ON invontaie(is_uploaded)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gestqr_identity ON gestqr(gqr_lemp_no, gqr_usr_no, gqr_prd_no)');
    await db.execute('CREATE INDEX IF NOT EXISTS idx_gestqr_state ON gestqr(is_uploaded)');

    if (!freshInstall) {
      // Rows written by older versions: give each one a stable client id.
      // They were created against legacy server lines (revision 1), so they
      // keep the previous "last upload wins" behaviour for that one upload.
      await db.execute(
        "UPDATE invontaie SET inv_uuid = lower(hex(randomblob(16))) WHERE inv_uuid IS NULL OR inv_uuid = ''",
      );
      await db.execute('UPDATE invontaie SET inv_rev = 1 WHERE inv_rev IS NULL');
      await db.execute('UPDATE invontaie SET inv_client_rev = 1 WHERE inv_client_rev IS NULL');
      await db.execute("UPDATE products SET uploaded = 1 WHERE uploaded IS NULL OR uploaded = ''");
    }
  }

  static String _now() => DateTime.now().toIso8601String();

  // ========================= GEST QR =========================

  /// QR records of one employee at one emplacement (pending ones included).
  Future<List<GestQr>> getGestQrFor(int lempNo, int usrNo) async {
    final db = await database;
    final rows = await db.query(
      'gestqr',
      where: 'gqr_lemp_no = ? AND gqr_usr_no = ?',
      whereArgs: [lempNo, usrNo],
      orderBy: 'gqr_no',
    );
    return rows.map(GestQr.fromJson).toList();
  }

  Future<List<GestQr>> getallgestqr() async {
    final db = await database;
    final rows = await db.query('gestqr');
    return rows.map(GestQr.fromJson).toList();
  }

  /// QR records waiting for upload, oldest first: those of [usrNo], or of
  /// every employee of this device when null.
  Future<List<GestQr>> getPendingGestQr({int? usrNo}) async {
    final db = await database;
    final rows = await db.query(
      'gestqr',
      where: usrNo == null ? 'is_uploaded = ?' : 'is_uploaded = ? AND gqr_usr_no = ?',
      whereArgs: [SyncState.pending, if (usrNo != null) usrNo],
      orderBy: 'gqr_date, gqr_no',
    );
    return rows.map(GestQr.fromJson).toList();
  }

  /// Merges the server's QR list for (lemp, usr) after a SUCCESSFUL download
  /// (an HTTP 404 "Record not found" counts as a successful empty list).
  ///
  /// The identity of a QR record is (emplacement, user, product); `gqr_no` is
  /// a number assigned by the server and only provisional on the phone.
  ///  * synchronized local rows are replaced by the server's list;
  ///  * a pending/failed row whose product is on the server is confirmed;
  ///  * every other pending/failed row is kept (renumbered if its provisional
  ///    number collides with a server number).
  ///
  /// [deletedOnServer] (servers listing deletions): products whose QR record
  /// the administrator deleted. A synchronized local record found neither
  /// live nor deleted vanished without trace (row removed in the database):
  /// with [resendMissing] it goes back to the queue instead of being
  /// dropped, with its product QR value. Returns how many were re-queued.
  Future<int> mergeServerGestQr(
    int lempNo,
    int usrNo,
    List<GestQr> server, {
    Set<String>? deletedOnServer,
    bool resendMissing = false,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      var requeued = 0;
      if (deletedOnServer != null && resendMissing) {
        final live = server.map((g) => g.gqrPrdNo).toSet();
        final synced = (await txn.query(
          'gestqr',
          where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND is_uploaded = ?',
          whereArgs: [lempNo, usrNo, SyncState.synced],
        )).map(GestQr.fromJson);
        for (final g in synced) {
          if (live.contains(g.gqrPrdNo) || deletedOnServer.contains(g.gqrPrdNo)) continue;
          await txn.update(
            'gestqr',
            {'is_uploaded': SyncState.pending, 'sync_error': null, 'sync_error_code': null, 'retry_count': 0},
            where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
            whereArgs: [g.gqrLempNo, g.gqrUsrNo, g.gqrNo],
          );
          // The product's QR value goes with it (one generation request).
          await txn.rawUpdate(
            "UPDATE products SET uploaded = ?, sync_error = NULL, sync_error_code = NULL WHERE prd_no = ? AND prd_qr IS NOT NULL AND prd_qr != ''",
            [SyncState.pending, g.gqrPrdNo],
          );
          requeued++;
        }
      }

      final local = (await txn.query(
        'gestqr',
        where: 'gqr_lemp_no = ? AND gqr_usr_no = ?',
        whereArgs: [lempNo, usrNo],
      )).map(GestQr.fromJson).toList();

      final serverByPrd = {for (final g in server) g.gqrPrdNo: g};
      final serverNos = server.map((g) => g.gqrNo ?? 0).toSet();

      // Drop synchronized rows (re-inserted from the server list) and
      // unsynchronized rows the server already holds.
      await txn.delete(
        'gestqr',
        where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND is_uploaded = ?',
        whereArgs: [lempNo, usrNo, SyncState.synced],
      );
      final kept = <GestQr>[];
      for (final g in local.where((g) => g.isUploaded != SyncState.synced)) {
        if (serverByPrd.containsKey(g.gqrPrdNo)) {
          await _deleteGestQrRow(txn, g);
        } else {
          kept.add(g);
        }
      }

      // Keep provisional numbers clear of the server's numbers.
      var next = [...serverNos, ...kept.map((g) => g.gqrNo ?? 0), 0].reduce((a, b) => a > b ? a : b) + 1;
      for (final g in kept) {
        if (serverNos.contains(g.gqrNo)) {
          await txn.update(
            'gestqr',
            {'gqr_no': next},
            where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
            whereArgs: [lempNo, usrNo, g.gqrNo],
          );
          next++;
        }
      }

      final batch = txn.batch();
      for (final g in server) {
        batch.insert('gestqr', {
          'gqr_no': g.gqrNo,
          'gqr_lemp_no': lempNo,
          'gqr_usr_no': usrNo,
          'gqr_prd_no': g.gqrPrdNo,
          'gqr_date': g.gqrDate?.toIso8601String(),
          'is_uploaded': SyncState.synced,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      await batch.commit(noResult: true);
      return requeued;
    });
  }

  Future<void> _deleteGestQrRow(DatabaseExecutor txn, GestQr g) => txn.delete(
    'gestqr',
    where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
    whereArgs: [g.gqrLempNo, g.gqrUsrNo, g.gqrNo],
  );

  /// Creates a local (pending) QR record for [product] and stores its QR
  /// value, in one transaction. Returns false if this employee already has a
  /// QR record for the product at this emplacement (no duplicate is created).
  Future<bool> insertGestQrAndProductInTransaction(Product product, int gqrUsrNo, int gqrLempNo) async {
    final db = await database;
    return db.transaction((txn) async {
      final existing = await txn.query(
        'gestqr',
        where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_prd_no = ?',
        whereArgs: [gqrLempNo, gqrUsrNo, product.prdNo],
        limit: 1,
      );

      // Store the QR value without touching other columns of the product row.
      final updated = await txn.update(
        'products',
        {'prd_qr': product.prdQr, 'uploaded': SyncState.pending, 'sync_error': null, 'sync_error_code': null},
        where: 'prd_no = ?',
        whereArgs: [product.prdNo],
      );
      if (updated == 0) {
        await txn.insert('products', {...product.toJson(), 'uploaded': SyncState.pending});
      }

      if (existing.isNotEmpty) return false;

      final result = await txn.rawQuery(
        'SELECT COALESCE(MAX(gqr_no), 0) + 1 AS nextNo FROM gestqr WHERE gqr_lemp_no = ? AND gqr_usr_no = ?',
        [gqrLempNo, gqrUsrNo],
      );
      await txn.insert('gestqr', {
        'gqr_no': result.first['nextNo'] as int,
        'gqr_lemp_no': gqrLempNo,
        'gqr_usr_no': gqrUsrNo,
        'gqr_prd_no': product.prdNo,
        'gqr_date': _now(),
        'is_uploaded': SyncState.pending,
        'retry_count': 0,
      });
      return true;
    });
  }

  /// Marks a QR record synchronized and adopts the number the server gave it.
  Future<void> markGestQrSynced(GestQr local, {int? serverNo}) async {
    final db = await database;
    await db.transaction((txn) async {
      if (serverNo != null && serverNo != local.gqrNo) {
        // Move any other local row out of the way first (primary key).
        final clash = await txn.query(
          'gestqr',
          where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
          whereArgs: [local.gqrLempNo, local.gqrUsrNo, serverNo],
        );
        if (clash.isNotEmpty) {
          final clashRow = GestQr.fromJson(clash.first);
          if (clashRow.gqrPrdNo == local.gqrPrdNo || clashRow.isUploaded == SyncState.synced) {
            // Same record already present (or a stale synced copy): drop it.
            await _deleteGestQrRow(txn, clashRow);
          } else {
            final max = await txn.rawQuery(
              'SELECT COALESCE(MAX(gqr_no), 0) + 1 AS nextNo FROM gestqr WHERE gqr_lemp_no = ? AND gqr_usr_no = ?',
              [local.gqrLempNo, local.gqrUsrNo],
            );
            await txn.update(
              'gestqr',
              {'gqr_no': max.first['nextNo'] as int},
              where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
              whereArgs: [local.gqrLempNo, local.gqrUsrNo, serverNo],
            );
          }
        }
      }
      await txn.update(
        'gestqr',
        {
          if (serverNo != null) 'gqr_no': serverNo,
          'is_uploaded': SyncState.synced,
          'sync_error': null,
          'sync_error_code': null,
          'last_sync_attempt': _now(),
        },
        where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
        whereArgs: [local.gqrLempNo, local.gqrUsrNo, local.gqrNo],
      );
    });
  }

  Future<void> markGestQrFailed(GestQr g, String code, String? message) async {
    final db = await database;
    await db.update(
      'gestqr',
      {
        'is_uploaded': SyncState.failed,
        'sync_error_code': code,
        'sync_error': message,
        'last_sync_attempt': _now(),
        'retry_count': g.retryCount + 1,
      },
      where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
      whereArgs: [g.gqrLempNo, g.gqrUsrNo, g.gqrNo],
    );
  }

  Future<void> markGestQrRetry(GestQr g, String code, String? message) async {
    final db = await database;
    await db.update(
      'gestqr',
      {'sync_error_code': code, 'sync_error': message, 'last_sync_attempt': _now(), 'retry_count': g.retryCount + 1},
      where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
      whereArgs: [g.gqrLempNo, g.gqrUsrNo, g.gqrNo],
    );
  }

  // ========================= PRODUCTS =========================

  /// Merges the server's product list after a SUCCESSFUL download.
  /// Products with an unsent or refused local QR value are left untouched;
  /// local products absent from the server are removed only if nothing
  /// local is pending on them.
  Future<void> mergeServerProducts(List<Product> server) async {
    final db = await database;
    await db.transaction((txn) async {
      final local = await txn.query('products', columns: ['prd_no', 'prd_qr', 'uploaded']);
      final protected = <String>{
        for (final p in local)
          if (_isProtectedProduct(p)) p['prd_no'] as String,
      };
      final incoming = <String>{};
      final batch = txn.batch();
      for (final p in server) {
        final no = p.prdNo;
        if (no == null || no.isEmpty) continue;
        incoming.add(no);
        if (protected.contains(no)) {
          // Pending local QR value kept; the barcode comes from the server only.
          batch.update('products', {'prd_barcode': p.prdBarcode}, where: 'prd_no = ?', whereArgs: [no]);
          continue;
        }
        batch.insert('products', {
          'prd_no': no,
          'prd_nom': p.prdNom,
          'prd_qr': p.prdQr,
          'prd_qte': p.prdQte,
          'prd_barcode': p.prdBarcode,
          'uploaded': SyncState.synced,
          'sync_error': null,
          'sync_error_code': null,
          'retry_count': 0,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      final toDelete = <Object>[
        for (final p in local)
          if (!incoming.contains(p['prd_no']) && !protected.contains(p['prd_no'])) p['prd_no'] as String,
      ];
      _batchDeleteIn(batch, 'products', 'prd_no', toDelete);
      await batch.commit(noResult: true);
    });
  }

  static bool _isProtectedProduct(Map<String, Object?> row) {
    final state = row['uploaded'];
    final qr = (row['prd_qr'] ?? '').toString();
    if (state == SyncState.failed) return true;
    return state != SyncState.synced && qr.isNotEmpty;
  }

  /// Deletes `column IN (...)` in chunks to stay under SQLite's bound-variable limit.
  void _batchDeleteIn(Batch batch, String table, String column, List<Object> ids) {
    const chunk = 500;
    for (var i = 0; i < ids.length; i += chunk) {
      final part = ids.sublist(i, i + chunk > ids.length ? ids.length : i + chunk);
      final placeholders = List.filled(part.length, '?').join(',');
      batch.delete(table, where: '$column IN ($placeholders)', whereArgs: part);
    }
  }

  Future<List<Product>> getAllProducts() async {
    final db = await database;
    final rows = await db.query('products');
    return rows.map(Product.fromJson).toList();
  }

  /// Candidates for a scanned code, read straight from SQLite (indexed):
  /// same barcode, product code (QR label "<prd_no> / ..."), or an all-digit
  /// barcode equal without leading zeros. [findProductByScan] picks the match.
  Future<List<Product>> findProductsByScan(String scanned) async {
    final value = cleanScan(scanned);
    if (value.isEmpty) return const [];
    final db = await database;
    final code = value.split('/').first.trim();
    final rows = await db.query(
      'products',
      where: 'trim(prd_barcode) = ? COLLATE NOCASE OR trim(prd_no) = ? COLLATE NOCASE',
      whereArgs: [value, code],
      limit: 5,
    );
    if (rows.isNotEmpty || !RegExp(r'^\d+$').hasMatch(value)) return rows.map(Product.fromJson).toList();
    final digits = value.replaceFirst(RegExp(r'^0+'), '');
    final padded = await db.rawQuery(
      "SELECT * FROM products WHERE prd_barcode IS NOT NULL AND ltrim(prd_barcode, '0') = ? LIMIT 5",
      [digits],
    );
    return padded.map(Product.fromJson).toList();
  }

  /// Products whose local QR value has not reached the server yet.
  Future<List<Product>> getPendingProducts() async {
    final db = await database;
    final rows = await db.query(
      'products',
      where: "uploaded = ? AND prd_qr IS NOT NULL AND prd_qr != ''",
      whereArgs: [SyncState.pending],
    );
    return rows.map(Product.fromJson).toList();
  }

  /// Marks the QR value as received, only if it was not changed meanwhile.
  Future<int> markProductAsUploaded(String prdNo, {String? sentQr}) async {
    final db = await database;
    return db.update(
      'products',
      {'uploaded': SyncState.synced, 'sync_error': null, 'sync_error_code': null, 'last_sync_attempt': _now()},
      where: sentQr == null ? 'prd_no = ?' : 'prd_no = ? AND prd_qr = ?',
      whereArgs: sentQr == null ? [prdNo] : [prdNo, sentQr],
    );
  }

  Future<void> markProductFailed(Product p, String code, String? message) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE products SET uploaded = ?, sync_error_code = ?, sync_error = ?, last_sync_attempt = ?, '
      'retry_count = COALESCE(retry_count, 0) + 1 WHERE prd_no = ?',
      [SyncState.failed, code, message, _now(), p.prdNo],
    );
  }

  Future<void> markProductRetry(Product p, String code, String? message) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE products SET sync_error_code = ?, sync_error = ?, last_sync_attempt = ?, '
      'retry_count = COALESCE(retry_count, 0) + 1 WHERE prd_no = ?',
      [code, message, _now(), p.prdNo],
    );
  }

  Future<List<Product>> getFailedProducts() async {
    final db = await database;
    final rows = await db.query('products', where: 'uploaded = ?', whereArgs: [SyncState.failed]);
    return rows.map(Product.fromJson).toList();
  }

  // ========================= INVENTORY =========================

  /// Lines of the current context (user + emplacement + round), newest first.
  Future<List<Invontaie>> getInventoryFor({required int usrNo, required int lempNo, required int pntgNo}) async {
    final db = await database;
    final rows = await db.query(
      'invontaie',
      where: 'inv_usr_no = ? AND inv_lemp_no = ? AND inv_pntg_no = ?',
      whereArgs: [usrNo, lempNo, pntgNo],
      orderBy: 'inv_date DESC, inv_no DESC',
    );
    return rows.map(Invontaie.fromJson).toList();
  }

  Future<List<Invontaie>> getAllInvontaies() async {
    final db = await database;
    final rows = await db.query('invontaie');
    return rows.map(Invontaie.fromJson).toList();
  }

  Future<Invontaie?> getInvontaieById(int invNo) async {
    final db = await database;
    final rows = await db.query('invontaie', where: 'inv_no = ?', whereArgs: [invNo], limit: 1);
    return rows.isEmpty ? null : Invontaie.fromJson(rows.first);
  }

  /// The local line for the full business identity
  /// (Product + Round + User + Emplacement); an unsynchronized copy wins.
  Future<Invontaie?> findInventoryLine({
    required int usrNo,
    required int lempNo,
    required int pntgNo,
    required String prdNo,
  }) async {
    final db = await database;
    final rows = await db.query(
      'invontaie',
      where: 'inv_usr_no = ? AND inv_lemp_no = ? AND inv_pntg_no = ? AND inv_prd_no = ?',
      whereArgs: [usrNo, lempNo, pntgNo, prdNo],
      orderBy: 'CASE WHEN is_uploaded = 1 THEN 1 ELSE 0 END, inv_no DESC',
      limit: 1,
    );
    return rows.isEmpty ? null : Invontaie.fromJson(rows.first);
  }

  /// Inventory lines waiting for upload, oldest first: those of [usrNo], or
  /// of every employee of this device when null.
  Future<List<Invontaie>> getPendingInvontaies({int? usrNo}) async {
    final db = await database;
    final rows = await db.query(
      'invontaie',
      where: usrNo == null ? 'is_uploaded = ?' : 'is_uploaded = ? AND inv_usr_no = ?',
      whereArgs: [SyncState.pending, if (usrNo != null) usrNo],
      orderBy: 'inv_no',
    );
    return rows.map(Invontaie.fromJson).toList();
  }

  /// Refused lines of [usrNo] (every employee when null).
  Future<List<Invontaie>> getFailedInvontaies({int? usrNo}) async {
    final db = await database;
    final rows = await db.query(
      'invontaie',
      where: usrNo == null ? 'is_uploaded = ?' : 'is_uploaded = ? AND inv_usr_no = ?',
      whereArgs: [SyncState.failed, if (usrNo != null) usrNo],
      orderBy: 'inv_no',
    );
    return rows.map(Invontaie.fromJson).toList();
  }

  /// Insert (inv_no null) or update one local line. Returns its local id.
  Future<int?> insertOrUpdateInvontaie(Invontaie line) async {
    final db = await database;
    try {
      final values = line.toJson();
      if (line.invNo == null) {
        values.remove('inv_no');
        return await db.insert('invontaie', values);
      }
      await db.update('invontaie', values, where: 'inv_no = ?', whereArgs: [line.invNo]);
      return line.invNo;
    } catch (e) {
      debugPrint("Error saving invontaie locally: $e");
      return null;
    }
  }

  /// Server accepted the upload of edit [sentClientRev]. If the employee
  /// edited the line again meanwhile, it stays pending (only its server
  /// revision is updated), so the newer value is uploaded next.
  Future<bool> markInvontaieSynced(int invNo, {required int sentClientRev, int? serverRev, int? serverNo}) async {
    final db = await database;
    return db.transaction((txn) async {
      final common = <String, Object?>{
        if (serverRev != null) 'inv_rev': serverRev,
        if (serverNo != null) 'inv_server_no': serverNo,
        'last_sync_attempt': _now(),
      };
      final done = await txn.update(
        'invontaie',
        {
          ...common,
          'is_uploaded': SyncState.synced,
          'sync_error': null,
          'sync_error_code': null,
          'inv_server_qte': null,
          'inv_server_exp': null,
          'inv_server_rev': null,
          'inv_server_updated_at': null,
          'inv_server_corrected': 0,
          'inv_server_deleted': 0,
          'retry_count': 0,
        },
        where: 'inv_no = ? AND inv_client_rev = ?',
        whereArgs: [invNo, sentClientRev],
      );
      if (done == 0) {
        await txn.update('invontaie', common, where: 'inv_no = ?', whereArgs: [invNo]);
      }
      return done > 0;
    });
  }

  /// Kept for older call sites.
  Future<int> markInvontaieAsUploaded(int invNo) async {
    final db = await database;
    return db.update('invontaie', {'is_uploaded': SyncState.synced}, where: 'inv_no = ?', whereArgs: [invNo]);
  }

  /// Server refused the line. With [server] set (409), its current value is
  /// kept beside the local one so the employee can choose.
  Future<void> markInvontaieFailed(
    Invontaie line,
    String code,
    String? message, {
    Invontaie? server,
  }) async {
    final db = await database;
    await db.update(
      'invontaie',
      {
        'is_uploaded': SyncState.failed,
        'sync_error_code': code,
        'sync_error': message,
        'last_sync_attempt': _now(),
        'retry_count': line.retryCount + 1,
        if (server != null) 'inv_server_qte': server.invQte,
        if (server != null) 'inv_server_exp': server.invExp,
        if (server != null) 'inv_server_rev': server.invRev,
        if (server != null) 'inv_server_updated_at': server.invServerUpdatedAt?.toIso8601String(),
        if (server != null) 'inv_server_corrected': server.invServerCorrected ? 1 : 0,
        if (server != null) 'inv_server_deleted': server.invServerDeleted ? 1 : 0,
        if (server?.invServerNo != null) 'inv_server_no': server!.invServerNo,
      },
      where: 'inv_no = ? AND inv_client_rev = ?',
      whereArgs: [line.invNo, line.invClientRev],
    );
  }

  Future<void> markInvontaieRetry(Invontaie line, String code, String? message) async {
    final db = await database;
    await db.rawUpdate(
      'UPDATE invontaie SET sync_error_code = ?, sync_error = ?, last_sync_attempt = ?, '
      'retry_count = COALESCE(retry_count, 0) + 1 WHERE inv_no = ?',
      [code, message, _now(), line.invNo],
    );
  }

  /// Conflict resolution — "keep my value": resend it, based on the server
  /// revision the employee was shown. The server value it will replace is
  /// recorded in [conflictHistory].
  ///
  /// Guarded: nothing changes unless the line still is, in the database, the
  /// conflict the employee saw ([expectedClientRev] = local edit counter,
  /// [expectedServerRev] = server revision shown) and belongs to [usrNo].
  Future<ConflictResolution> resolveConflictKeepLocal(
    int invNo, {
    required int expectedClientRev,
    required int? expectedServerRev,
    required int usrNo,
  }) => _resolveConflict(invNo, expectedClientRev, expectedServerRev, usrNo, keepLocal: true);

  /// Conflict resolution — "take the server value": the local value is
  /// replaced by the server's, after it was saved in [conflictHistory]
  /// (restorable with [restoreFromHistory]). Same guards as
  /// [resolveConflictKeepLocal].
  Future<ConflictResolution> resolveConflictTakeServer(
    int invNo, {
    required int expectedClientRev,
    required int? expectedServerRev,
    required int usrNo,
  }) => _resolveConflict(invNo, expectedClientRev, expectedServerRev, usrNo, keepLocal: false);

  Future<ConflictResolution> _resolveConflict(
    int invNo,
    int expectedClientRev,
    int? expectedServerRev,
    int usrNo, {
    required bool keepLocal,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query('invontaie', where: 'inv_no = ?', whereArgs: [invNo], limit: 1);
      if (rows.isEmpty) return ConflictResolution.notFound;
      final line = Invontaie.fromJson(rows.first);
      if (line.invUsrNo != usrNo) return ConflictResolution.forbidden;
      final stillTheSameConflict =
          line.isUploaded == SyncState.failed &&
          line.syncErrorCode == SyncErrorCode.conflict &&
          line.invClientRev == expectedClientRev &&
          line.invServerRev == expectedServerRev;
      if (!stillTheSameConflict) return ConflictResolution.stale;
      final deleted = line.invServerDeleted;
      if (!keepLocal && line.invServerRev == null && !deleted) return ConflictResolution.stale;

      await txn.insert('conflict_history', {
        'inv_no': line.invNo,
        'inv_usr_no': line.invUsrNo,
        'inv_lemp_no': line.invLempNo,
        'inv_lemp_nom': line.invLempNom,
        'inv_pntg_no': line.invPntgNo,
        'inv_pntg_nom': line.invPntgNom,
        'inv_prd_no': line.invPrdNo,
        'inv_prd_nom': line.invPrdNom,
        'action': keepLocal ? ConflictHistoryEntry.keptLocal : ConflictHistoryEntry.tookServer,
        // Accepting a deletion keeps nothing on the server side: the local
        // value is what is discarded (restorable from the history).
        'discarded_exp': keepLocal ? (deleted ? null : line.invServerExp) : line.invExp,
        'discarded_qte': keepLocal ? (deleted ? null : line.invServerQte) : line.invQte,
        'kept_exp': keepLocal ? line.invExp : (deleted ? null : line.invServerExp),
        'kept_qte': keepLocal ? line.invQte : (deleted ? null : line.invServerQte),
        'server_rev': line.invServerRev,
        'server_corrected': line.invServerCorrected ? 1 : 0,
        'created_at': _now(),
      });

      final cleared = <String, Object?>{
        'sync_error': null,
        'sync_error_code': null,
        'inv_server_qte': null,
        'inv_server_exp': null,
        'inv_server_rev': null,
        'inv_server_updated_at': null,
        'inv_server_corrected': 0,
        'inv_server_deleted': 0,
        'retry_count': 0,
      };
      if (!keepLocal && deleted) {
        // "Accept the deletion": the line leaves the phone (its value is in
        // conflict_history, restorable).
        final n = await txn.delete(
          'invontaie',
          where: 'inv_no = ? AND inv_client_rev = ? AND is_uploaded = ?',
          whereArgs: [invNo, expectedClientRev, SyncState.failed],
        );
        if (n != 1) throw StateError('conflict line changed during resolution');
        return ConflictResolution.applied;
      }
      final values = keepLocal
          ? {
              ...cleared,
              'is_uploaded': SyncState.pending,
              // Deleted on the server: send the tombstone's revision to
              // restore the line with this value, or 0 (explicit recreate)
              // when the line was removed without a tombstone.
              'inv_rev': deleted ? (line.invServerRev ?? 0) : (line.invServerRev ?? line.invRev),
              if (deleted && line.invServerRev == null) 'inv_server_no': null,
              'inv_client_rev': line.invClientRev + 1,
            }
          : {
              ...cleared,
              'is_uploaded': SyncState.synced,
              'inv_qte': line.invServerQte,
              'inv_exp': line.invServerExp,
              'inv_rev': line.invServerRev,
            };
      final n = await txn.update(
        'invontaie',
        values,
        where: 'inv_no = ? AND inv_client_rev = ? AND is_uploaded = ?',
        whereArgs: [invNo, expectedClientRev, SyncState.failed],
      );
      if (n != 1) throw StateError('conflict line changed during resolution');
      return ConflictResolution.applied;
    });
  }

  /// Values discarded while resolving conflicts, newest first ([usrNo] only).
  Future<List<ConflictHistoryEntry>> getConflictHistory({required int usrNo, int limit = 100}) async {
    final db = await database;
    final rows = await db.query(
      'conflict_history',
      where: 'inv_usr_no = ?',
      whereArgs: [usrNo],
      orderBy: 'id DESC',
      limit: limit,
    );
    return rows.map(ConflictHistoryEntry.fromRow).toList();
  }

  /// Puts back the local value an employee discarded with "take the server
  /// value": it becomes a new local edit (pending), based on the server
  /// revision taken, so the normal conflict rules apply when it is sent.
  Future<ConflictResolution> restoreFromHistory(int historyId, {required int usrNo}) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query('conflict_history', where: 'id = ?', whereArgs: [historyId], limit: 1);
      if (rows.isEmpty) return ConflictResolution.notFound;
      final h = ConflictHistoryEntry.fromRow(rows.first);
      if (h.usrNo != usrNo) return ConflictResolution.forbidden;
      if (h.action != ConflictHistoryEntry.tookServer || h.restoredAt != null || h.discardedExp == null) {
        return ConflictResolution.stale;
      }
      final lines = await txn.query(
        'invontaie',
        where: 'inv_usr_no = ? AND inv_lemp_no = ? AND inv_pntg_no = ? AND inv_prd_no = ?',
        whereArgs: [h.usrNo, h.lempNo, h.pntgNo, h.prdNo],
        orderBy: 'CASE WHEN is_uploaded = 1 THEN 1 ELSE 0 END, inv_no DESC',
        limit: 1,
      );
      if (lines.isEmpty) {
        await txn.insert('invontaie', {
          'inv_lemp_no': h.lempNo,
          'inv_lemp_nom': h.lempNom,
          'inv_pntg_no': h.pntgNo,
          'inv_pntg_nom': h.pntgNom,
          'inv_usr_no': h.usrNo,
          'inv_prd_no': h.prdNo,
          'inv_prd_nom': h.prdNom,
          'inv_exp': h.discardedExp,
          'inv_qte': h.discardedQte,
          'inv_date': _now(),
          'is_uploaded': SyncState.pending,
          'inv_uuid': newUuid(),
          'inv_client_rev': 1,
          'inv_rev': h.serverRev,
          'retry_count': 0,
        });
      } else {
        final line = Invontaie.fromJson(lines.first);
        if (line.isUploaded != SyncState.synced) {
          // A newer local edit (pending) or a new conflict exists on this
          // line: restoring now would overwrite it. Sync / resolve it first.
          return ConflictResolution.stale;
        }
        await txn.update(
          'invontaie',
          {
            'inv_exp': h.discardedExp,
            'inv_qte': h.discardedQte,
            'inv_uuid': (line.invUuid ?? '').isEmpty ? newUuid() : line.invUuid,
            'inv_client_rev': line.invClientRev + 1,
            'is_uploaded': SyncState.pending,
            'sync_error': null,
            'sync_error_code': null,
            'retry_count': 0,
          },
          where: 'inv_no = ?',
          whereArgs: [line.invNo],
        );
      }
      await txn.update('conflict_history', {'restored_at': _now()}, where: 'id = ?', whereArgs: [historyId]);
      return ConflictResolution.applied;
    });
  }

  /// Puts every failed record back in the queue (employee pressed "Réessayer").
  /// [usrNo]: only that employee's inventory / QR records (every
  /// employee's when null). Products are shared.
  Future<void> retryFailed({int? usrNo}) async {
    final db = await database;
    await db.transaction((txn) async {
      // Conflicts are excluded: resending unchanged would only conflict again.
      await txn.update(
        'invontaie',
        {'is_uploaded': SyncState.pending, 'retry_count': 0},
        where: 'is_uploaded = ? AND (sync_error_code IS NULL OR sync_error_code != ?)${usrNo == null ? '' : ' AND inv_usr_no = ?'}',
        whereArgs: [SyncState.failed, SyncErrorCode.conflict, if (usrNo != null) usrNo],
      );
      await txn.update(
        'gestqr',
        {'is_uploaded': SyncState.pending, 'retry_count': 0},
        where: 'is_uploaded = ?${usrNo == null ? '' : ' AND gqr_usr_no = ?'}',
        whereArgs: [SyncState.failed, if (usrNo != null) usrNo],
      );
      await txn.update(
        'products',
        {'uploaded': SyncState.pending, 'retry_count': 0},
        where: 'uploaded = ?',
        whereArgs: [SyncState.failed],
      );
    });
  }

  /// Merges the server lines of one context (user + emplacement + round)
  /// after a SUCCESSFUL download, matching by business identity.
  ///  * synchronized local lines take the server value (server is the truth);
  ///  * pending/failed local lines keep their value (a conflict snapshot is
  ///    refreshed for failed ones);
  ///  * synchronized local lines missing on the server are removed;
  ///  * pending/failed lines are never removed.
  ///
  /// [withTombstones]: [server] also lists the lines deleted on the server
  /// (inv_deleted). Then a synchronized local line is removed only when the
  /// server says it was deleted; a line missing from the server entirely
  /// (removed in the database) goes back to the queue and is sent again
  /// (explicit recreate, base_rev 0). Returns how many were re-queued.
  Future<int> mergeServerInventory({
    required int usrNo,
    required int lempNo,
    required int pntgNo,
    required List<Invontaie> server,
    bool withTombstones = false,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      var requeued = 0;
      final local = (await txn.query(
        'invontaie',
        where: 'inv_usr_no = ? AND inv_lemp_no = ? AND inv_pntg_no = ?',
        whereArgs: [usrNo, lempNo, pntgNo],
        orderBy: 'inv_no DESC',
      )).map(Invontaie.fromJson).toList();

      final localByPrd = <String?, List<Invontaie>>{};
      for (final l in local) {
        localByPrd.putIfAbsent(l.invPrdNo, () => []).add(l);
      }

      final seen = <String?>{};
      // Deleted on the server: synchronized copies go; unsent edits stay
      // (their upload meets the deletion and is handled as a conflict).
      for (final s in server.where((s) => s.invServerDeleted)) {
        if (s.invUsrNo != usrNo || s.invLempNo != lempNo || s.invPntgNo != pntgNo) continue;
        if (server.any((o) => !o.invServerDeleted && o.invPrdNo == s.invPrdNo && o.invUsrNo == usrNo && o.invLempNo == lempNo && o.invPntgNo == pntgNo)) continue;
        seen.add(s.invPrdNo);
        for (final d in (localByPrd[s.invPrdNo] ?? const <Invontaie>[]).where((l) => l.isUploaded == SyncState.synced)) {
          await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [d.invNo]);
        }
      }
      for (final s in server.where((s) => !s.invServerDeleted)) {
        if (s.invUsrNo != usrNo || s.invLempNo != lempNo || s.invPntgNo != pntgNo) continue;
        if (!seen.add(s.invPrdNo)) continue;
        final copies = localByPrd[s.invPrdNo] ?? const <Invontaie>[];
        final unsynced = copies.where((l) => l.isUploaded != SyncState.synced).toList();
        final synced = copies.where((l) => l.isUploaded == SyncState.synced).toList();

        if (unsynced.isNotEmpty) {
          for (final u in unsynced) {
            await txn.update(
              'invontaie',
              {
                'inv_server_no': s.invServerNo,
                if (u.isUploaded == SyncState.failed && u.syncErrorCode == SyncErrorCode.conflict) ...{
                  'inv_server_qte': s.invQte,
                  'inv_server_exp': s.invExp,
                  'inv_server_rev': s.invRev,
                  'inv_server_updated_at': s.invServerUpdatedAt?.toIso8601String(),
                  'inv_server_corrected': s.invServerCorrected ? 1 : 0,
                  'inv_server_deleted': 0,
                },
              },
              where: 'inv_no = ?',
              whereArgs: [u.invNo],
            );
          }
          // Stale synced duplicates of the same identity are redundant.
          for (final d in synced) {
            await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [d.invNo]);
          }
          continue;
        }

        final values = <String, Object?>{
          'inv_lemp_no': lempNo,
          'inv_lemp_nom': s.invLempNom,
          'inv_pntg_no': pntgNo,
          'inv_pntg_nom': s.invPntgNom,
          'inv_usr_no': usrNo,
          'inv_usr_nom': s.invUsrNom,
          'inv_prd_no': s.invPrdNo,
          'inv_prd_nom': s.invPrdNom,
          'inv_exp': s.invExp,
          'inv_qte': s.invQte,
          'inv_date': s.invDate?.toIso8601String(),
          'is_uploaded': SyncState.synced,
          'inv_rev': s.invRev,
          'inv_server_no': s.invServerNo,
        };
        if (synced.isEmpty) {
          await txn.insert('invontaie', {...values, 'inv_uuid': newUuid(), 'inv_client_rev': 1, 'retry_count': 0});
        } else {
          await txn.update('invontaie', values, where: 'inv_no = ?', whereArgs: [synced.first.invNo]);
          for (final d in synced.skip(1)) {
            await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [d.invNo]);
          }
        }
      }

      for (final l in local) {
        if (l.isUploaded != SyncState.synced || seen.contains(l.invPrdNo)) continue;
        if (!withTombstones) {
          // Older server: a missing line is taken as deleted on the server.
          await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [l.invNo]);
          continue;
        }
        // Not on the server, not deleted there: it vanished without trace.
        // The phone's value is sent again (base_rev 0 = explicit recreate).
        await txn.update(
          'invontaie',
          {
            'is_uploaded': SyncState.pending,
            'inv_rev': 0,
            'inv_server_no': null,
            'inv_uuid': (l.invUuid ?? '').isEmpty ? newUuid() : l.invUuid,
            'inv_client_rev': l.invClientRev + 1,
            'sync_error': null,
            'sync_error_code': null,
            'retry_count': 0,
          },
          where: 'inv_no = ?',
          whereArgs: [l.invNo],
        );
        seen.add(l.invPrdNo);
        requeued++;
      }
      return requeued;
    });
  }

  // ========================= CHANGE FEED =========================

  static String inventoryCursorName(int usrNo) => 'inv_changes:$usrNo';

  /// Last change number of the server feed applied for [usrNo] (0: none).
  Future<int> getInventoryCursor(int usrNo) async {
    final db = await database;
    final rows = await db.query('sync_cursor', where: 'name = ?', whereArgs: [inventoryCursorName(usrNo)], limit: 1);
    return rows.isEmpty ? 0 : (rows.first['value'] as int);
  }

  /// Applies one page of the server change feed (GET /invontaies/changes)
  /// for [usrNo] and moves the cursor to [nextSince] IN THE SAME
  /// TRANSACTION: if anything fails, neither the lines nor the cursor change,
  /// and the same page is fetched again next time.
  ///
  /// The server is the authority for what it has confirmed; unsynchronized
  /// local work is never overwritten or dropped:
  ///  * live line   → synchronized local copies take the server value (one
  ///    copy kept, inserted if missing); an unsent edit is left as it is, a
  ///    line in conflict gets the fresh server snapshot;
  ///  * tombstone   → synchronized local copies are removed; an unsent or
  ///    refused local value becomes a "deleted on the server" conflict the
  ///    employee must resolve (keep = restore on the server, or accept).
  Future<ChangeApplyResult> applyInventoryChanges({
    required int usrNo,
    required List<Invontaie> changes,
    required int nextSince,
  }) async {
    final db = await database;
    return db.transaction((txn) async {
      final result = ChangeApplyResult();
      final cursorRows = await txn.query('sync_cursor', where: 'name = ?', whereArgs: [inventoryCursorName(usrNo)], limit: 1);
      final current = cursorRows.isEmpty ? 0 : cursorRows.first['value'] as int;

      for (final c in changes) {
        if (c.invUsrNo != usrNo || c.invPrdNo == null) continue;
        final copies = (await txn.query(
          'invontaie',
          where: 'inv_usr_no = ? AND inv_lemp_no = ? AND inv_pntg_no = ? AND inv_prd_no = ?',
          whereArgs: [usrNo, c.invLempNo, c.invPntgNo, c.invPrdNo],
          orderBy: 'inv_no DESC',
        )).map(Invontaie.fromJson).toList();
        final unsynced = copies.where((l) => l.isUploaded != SyncState.synced).toList();
        final synced = copies.where((l) => l.isUploaded == SyncState.synced).toList();

        if (c.invServerDeleted) {
          for (final d in synced) {
            await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [d.invNo]);
            result.removed++;
          }
          for (final u in unsynced) {
            // A new count started on the phone (no server line behind it)
            // is not an edit of the deleted line: it is sent as it is and
            // the server stores it as a new count.
            final freshCount = u.invServerNo == null && (u.invRev ?? 0) == 0 && u.isUploaded == SyncState.pending;
            if (freshCount) continue;
            await txn.update(
              'invontaie',
              {
                'is_uploaded': SyncState.failed,
                'sync_error_code': SyncErrorCode.conflict,
                'sync_error': 'Ligne supprimée sur le serveur (votre valeur : ${u.invExp ?? u.invQte}).',
                'inv_server_deleted': 1,
                'inv_server_rev': c.invRev,
                'inv_server_qte': c.invQte,
                'inv_server_exp': c.invExp,
                'inv_server_no': c.invServerNo,
                'inv_server_updated_at': c.invServerUpdatedAt?.toIso8601String(),
                'inv_server_corrected': c.invServerCorrected ? 1 : 0,
              },
              where: 'inv_no = ? AND inv_client_rev = ?',
              whereArgs: [u.invNo, u.invClientRev],
            );
            final alreadyKnown =
                u.isUploaded == SyncState.failed && u.syncErrorCode == SyncErrorCode.conflict && u.invServerDeleted && u.invServerRev == c.invRev;
            if (!alreadyKnown) result.deletedConflicts++;
          }
          continue;
        }

        if (unsynced.isNotEmpty) {
          for (final u in unsynced.where((u) => u.isUploaded == SyncState.failed && u.syncErrorCode == SyncErrorCode.conflict)) {
            await txn.update(
              'invontaie',
              {
                'inv_server_deleted': 0,
                'inv_server_rev': c.invRev,
                'inv_server_qte': c.invQte,
                'inv_server_exp': c.invExp,
                'inv_server_no': c.invServerNo,
                'inv_server_updated_at': c.invServerUpdatedAt?.toIso8601String(),
                'inv_server_corrected': c.invServerCorrected ? 1 : 0,
              },
              where: 'inv_no = ? AND inv_client_rev = ?',
              whereArgs: [u.invNo, u.invClientRev],
            );
          }
          // Synchronized duplicates of the same identity are redundant.
          for (final d in synced) {
            await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [d.invNo]);
          }
          continue;
        }

        final values = <String, Object?>{
          'inv_lemp_no': c.invLempNo,
          if (c.invLempNom != null) 'inv_lemp_nom': c.invLempNom,
          'inv_pntg_no': c.invPntgNo,
          if (c.invPntgNom != null) 'inv_pntg_nom': c.invPntgNom,
          'inv_usr_no': usrNo,
          if (c.invUsrNom != null) 'inv_usr_nom': c.invUsrNom,
          'inv_prd_no': c.invPrdNo,
          if (c.invPrdNom != null) 'inv_prd_nom': c.invPrdNom,
          'inv_exp': c.invExp,
          'inv_qte': c.invQte,
          if (c.invDate != null) 'inv_date': c.invDate!.toIso8601String(),
          'is_uploaded': SyncState.synced,
          'inv_rev': c.invRev,
          'inv_server_no': c.invServerNo,
          'inv_server_deleted': 0,
        };
        if (synced.isEmpty) {
          await txn.insert('invontaie', {...values, 'inv_uuid': newUuid(), 'inv_client_rev': 1, 'retry_count': 0});
        } else {
          await txn.update('invontaie', values, where: 'inv_no = ?', whereArgs: [synced.first.invNo]);
          for (final d in synced.skip(1)) {
            await txn.delete('invontaie', where: 'inv_no = ?', whereArgs: [d.invNo]);
          }
        }
        result.updated++;
      }

      // The cursor only moves forward, and only with the page it belongs to.
      if (nextSince > current) {
        await txn.insert('sync_cursor', {'name': inventoryCursorName(usrNo), 'value': nextSince},
            conflictAlgorithm: ConflictAlgorithm.replace);
      }
      return result;
    });
  }

  // ========================= COUNTS =========================

  /// Device-wide counters (every employee who used this phone).
  Future<SyncCounts> getSyncCounts() async {
    final db = await database;
    int count(List<Map<String, Object?>> r) => (r.first['c'] as int?) ?? 0;
    final qr = await db.rawQuery('SELECT COUNT(*) c FROM gestqr WHERE is_uploaded = ?', [SyncState.pending]);
    // A product QR value waiting with its pending QR record is one QR
    // generation (sent as one request): it is counted once, under pendingQr.
    final prd = await db.rawQuery(
      "SELECT COUNT(*) c FROM products p WHERE p.uploaded = ? AND p.prd_qr IS NOT NULL AND p.prd_qr != '' "
      'AND NOT EXISTS (SELECT 1 FROM gestqr g WHERE g.gqr_prd_no = p.prd_no AND g.is_uploaded = ?)',
      [SyncState.pending, SyncState.pending],
    );
    final inv = await db.rawQuery('SELECT COUNT(*) c FROM invontaie WHERE is_uploaded = ?', [SyncState.pending]);
    final failed = await db.rawQuery(
      'SELECT (SELECT COUNT(*) FROM gestqr WHERE is_uploaded = ?) + '
      '(SELECT COUNT(*) FROM invontaie WHERE is_uploaded = ?) + '
      '(SELECT COUNT(*) FROM products WHERE uploaded = ?) c',
      [SyncState.failed, SyncState.failed, SyncState.failed],
    );
    return SyncCounts(pendingQr: count(qr), pendingProducts: count(prd), pendingInventory: count(inv), failed: count(failed));
  }

  // ========================= BACKUP =========================

  /// Copies the whole database file (every table, pending rows included) to
  /// the public Download folder, or next to the database if that folder is
  /// not writable. Returns the path of the copy.
  Future<String> exportDatabase() async {
    final db = await database;
    // Flush the write-ahead log so the copied file contains every row.
    try {
      await db.rawQuery('PRAGMA wal_checkpoint(FULL)');
    } catch (_) {}
    final source = File(await databaseFilePath);
    if (!await source.exists()) {
      throw StateError('Base locale introuvable : ${source.path}');
    }
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final fileName = 'inventaire_backup_$stamp.db';
    final targets = <String>[
      if (Platform.isAndroid) '/storage/emulated/0/Download/$fileName',
      join(dirname(source.path), fileName),
    ];
    Object? lastError;
    for (final target in targets) {
      try {
        await source.copy(target);
        return target;
      } catch (e) {
        lastError = e;
      }
    }
    throw StateError('Copie impossible : $lastError');
  }

  /// Kept for compatibility; use [exportDatabase].
  Future<void> copyDatabaseToDownloads() async {
    try {
      final path = await exportDatabase();
      debugPrint("Database backed up to $path");
    } catch (e) {
      debugPrint("Error copying database: $e");
    }
  }
}
