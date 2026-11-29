import 'dart:io';
import 'package:invontaire_local/data/model/invontaie_model.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/data/model/gestqr.dart'; // Ensure this import exists
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';
import 'dart:async';

class DBHelper {
  static final DBHelper _instance = DBHelper._internal();
  factory DBHelper() => _instance;
  DBHelper._internal();

  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _initDB();
    return _db!;
  }

  Future<Database> _initDB() async {
    print("------DBHelper _initDB called");

    // 1. Get the safe internal path (Works on Android & iOS)
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, 'zakawatt_inventaire_Database.db');

    print("Database path = $path");

    // 2. Open the database
    return await openDatabase(
      path,
      version: 2,
      onConfigure: _onConfigure, // Essential for Foreign Keys
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      try {
        await db.execute('ALTER TABLE products ADD COLUMN prd_qte REAL');
      } catch (_) {}
    }
  }

  // Enable Foreign Keys every time DB is opened
  Future<void> _onConfigure(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  Future<void> _onCreate(Database db, int version) async {
    // 1. Create Products Table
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
    print("Products table created");

    // 2. Create GestQR Table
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

    // 3. Create Invontaies Table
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
    print("------- created all tables successfully -------");
  }

  // ========================= GEST QR METHODS =========================

  Future<List<GestQr>> insertAllGestqr(List<GestQr> gestQrs) async {
    final db = await database;
    String key(Object? lemp, Object? usr, Object? no) => '$lemp|$usr|$no';

    try {
      var deleted = 0;
      await db.transaction((txn) async {
        // O(1) lookups via a Set of composite keys (was O(N×M) with .any()).
        final incomingKeys = {for (final g in gestQrs) key(g.gqrLempNo, g.gqrUsrNo, g.gqrNo)};
        final local = await txn.query('gestqr', columns: ['gqr_lemp_no', 'gqr_usr_no', 'gqr_no']);

        final batch = txn.batch();
        for (final g in gestQrs) {
          batch.insert('gestqr', g.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);
        }
        for (final e in local) {
          if (!incomingKeys.contains(key(e['gqr_lemp_no'], e['gqr_usr_no'], e['gqr_no']))) {
            batch.delete(
              'gestqr',
              where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
              whereArgs: [e['gqr_lemp_no'], e['gqr_usr_no'], e['gqr_no']],
            );
            deleted++;
          }
        }
        await batch.commit(noResult: true);
      });
      print("✅ Gestqr Synced: ${gestQrs.length} upserted, $deleted deleted.");
      return gestQrs;
    } catch (e) {
      print("❌ Batch sync failed: $e");
      return [];
    }
  }

  Future<List<GestQr>> getallgestqr() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('gestqr');
    return List.generate(maps.length, (i) => GestQr.fromJson(maps[i]));
  }

  Future<List<GestQr>> getPendingGestQr() async {
    final db = await database;
    var result = await db.query('gestqr', where: 'is_uploaded = ?', whereArgs: [0]);
    return List.generate(result.length, (i) => GestQr.fromJson(result[i]));
  }

  Future<int> markGestQrAsUploaded(GestQr gestQr) async {
    final db = await database;
    return await db.update(
      'gestqr',
      {'is_uploaded': 1},
      where: 'gqr_lemp_no = ? AND gqr_usr_no = ? AND gqr_no = ?',
      whereArgs: [gestQr.gqrLempNo, gestQr.gqrUsrNo, gestQr.gqrNo],
    );
  }

  // ========================= PRODUCT METHODS =========================

  Future<List<Product>> insertAllProducts(List<Product> products) async {
    final db = await database;

    try {
      var deleted = 0;
      await db.transaction((txn) async {
        final incomingNos = {for (final p in products) p.prdNo!};
        final local = await txn.query('products', columns: ['prd_no']);
        final toDelete = [
          for (final e in local)
            if (!incomingNos.contains(e['prd_no'] as String)) e['prd_no'] as String,
        ];
        deleted = toDelete.length;

        final batch = txn.batch();
        for (final p in products) {
          batch.insert('products', p.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);
        }
        _batchDeleteIn(batch, 'products', 'prd_no', toDelete);
        await batch.commit(noResult: true);
      });
      print("✅ Products Synced: ${products.length} upserted, $deleted deleted.");
      return products;
    } catch (e) {
      print("❌ Batch sync failed: $e");
      return [];
    }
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
    final List<Map<String, dynamic>> maps = await db.query('products');
    return List.generate(maps.length, (i) => Product.fromJson(maps[i]));
  }

  Future<List<Product>> getPendingProducts() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'products',
      where: '''uploaded = ? AND (prd_qr IS NOT NULL AND prd_qr != '')''',
      whereArgs: [0],
    );
    return List.generate(maps.length, (i) => Product.fromJson(maps[i]));
  }

  Future<int> markProductAsUploaded(String prdNo) async {
    final db = await database;
    return await db.update('products', {'uploaded': 1}, where: 'prd_no = ?', whereArgs: [prdNo]);
  }

  // ========================= Invontaire METHODS =========================

  Future<List<Invontaie>> insertAllInvontaie(List<Invontaie> invontaies) async {
    final db = await database;

    try {
      var deleted = 0;
      await db.transaction((txn) async {
        final incomingNos = {for (final p in invontaies) p.invNo!};
        final local = await txn.query('invontaie', columns: ['inv_no', 'is_uploaded']);
        // Local rows not yet uploaded must never be overwritten or deleted by a server sync.
        final pendingNos = {
          for (final e in local)
            if (e['is_uploaded'] == 0) e['inv_no'] as int,
        };
        final toDelete = <Object>[
          for (final e in local)
            if (!incomingNos.contains(e['inv_no'] as int) && !pendingNos.contains(e['inv_no'] as int))
              e['inv_no'] as int,
        ];
        deleted = toDelete.length;

        final batch = txn.batch();
        for (final p in invontaies) {
          if (pendingNos.contains(p.invNo)) continue;
          batch.insert('invontaie', p.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);
        }
        _batchDeleteIn(batch, 'invontaie', 'inv_no', toDelete);
        await batch.commit(noResult: true);
      });
      print("✅ Invontaies Synced: ${invontaies.length} upserted, $deleted deleted.");
      return invontaies;
    } catch (e) {
      print("❌ Batch sync failed: $e");
      return [];
    }
  }

  Future<List<Invontaie>> getAllInvontaies() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('invontaie');
    return List.generate(maps.length, (i) => Invontaie.fromJson(maps[i]));
  }

  /// Get a single Invontaie by ID
  Future<Invontaie?> getInvontaieById(int invNo) async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query(
      'invontaie',
      where: 'inv_no = ?',
      whereArgs: [invNo],
      limit: 1,
    );

    if (maps.isEmpty) {
      return null;
    }

    return Invontaie.fromJson(maps.first);
  }

  Future<List<Invontaie>> getPendingInvontaies() async {
    final db = await database;
    final List<Map<String, dynamic>> maps = await db.query('invontaie', where: 'is_uploaded = ?', whereArgs: [0]);
    return List.generate(maps.length, (i) => Invontaie.fromJson(maps[i]));
  }

  Future<int> markInvontaieAsUploaded(int invNo) async {
    final db = await database;
    return await db.update('invontaie', {'is_uploaded': 1}, where: 'inv_no = ?', whereArgs: [invNo]);
  }

  /// Insert or update a single Invontaie record
  Future<int?> insertOrUpdateInvontaie(Invontaie invontaie) async {
    final db = await database;
    try {
      final id = await db.insert('invontaie', invontaie.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);
      print("Invontaie saved locally with id: $id");
      return id;
    } catch (e) {
      print("Error saving invontaie locally: $e");
      return null;
    }
  }

  // ========================= UTILS (DEBUGGING) =========================

  Future<bool> insertGestQrAndProductInTransaction(Product product, int gqrUsrNo, int gqrLempNo) async {
    try {
      final db = await database;

      await db.transaction((txn) async {
        // Compute next gqr_no directly in SQL
        final result = await txn.rawQuery(
          '''
      SELECT COALESCE(MAX(gqr_no), 0) + 1 as nextNo
      FROM gestqr
      WHERE gqr_lemp_no = ? AND gqr_usr_no = ?
      ''',
          [gqrLempNo, gqrUsrNo],
        );
        int nextNo = result.first['nextNo'] as int;

        // Insert or replace product
        await txn.insert('products', product.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);

        // Insert gestqr
        final gestQr = GestQr(
          gqrLempNo: gqrLempNo,
          gqrUsrNo: gqrUsrNo,
          gqrPrdNo: product.prdNo!,
          gqrNo: nextNo,
          gqrDate: DateTime.now(),
          isUploaded: 0,
        );

        await txn.insert('gestqr', gestQr.toJson(), conflictAlgorithm: ConflictAlgorithm.replace);
      });
      return true;
    } catch (e) {
      print("Error inserting gestqr and product: $e");
      return false;
    }
  }

  // Use this ONLY when you want to extract the DB for checking on PC
  // Do not use this to OPEN the database

  Future<void> clearDatabase() async {
    final db = await database;
    await db.delete('products');
    await db.delete('gestqr');
    print("Database cleared");
  }

  Future<void> copyDatabaseToDownloads() async {
    try {
      final dbPath = await getDatabasesPath();
      final path = join(dbPath, 'InvontaireData.db');

      // NOTE: This path requires storage permissions on Android 10+
      final newPath = '/storage/emulated/0/Download/InvontaireData_Backup3.db';

      final file = File(path);
      if (await file.exists()) {
        await file.copy(newPath);
        print("Database successfully backed up to $newPath");
      } else {
        print("Database not found at internal path");
      }
    } catch (e) {
      print("Error copying database: $e");
    }
  }
}
