import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/data/db_helper.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/sync/product_lookup.dart';
import 'package:invontaire_local/sync/sync_models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'helpers/test_env.dart';

void main() {
  final products = [
    Product(prdNo: 'P1', prdNom: 'Vis', prdBarcode: '0612345678901'),
    Product(prdNo: 'P2', prdNom: 'Écrou'),
    Product(prdNo: 'P3', prdNom: 'Clou', prdBarcode: '012345678905'),
    null,
  ];

  group('findProductByScan', () {
    test('finds a product by its imported barcode', () {
      expect(findProductByScan(products, '0612345678901')?.prdNo, 'P1');
      expect(findProductByScan(products, ' 0612345678901 ')?.prdNo, 'P1');
    });

    test('still finds a product from an app QR label', () {
      expect(findProductByScan(products, 'P2 / Écrou')?.prdNo, 'P2');
    });

    test('finds a product whose code is the scanned value', () {
      expect(findProductByScan(products, 'P2')?.prdNo, 'P2');
    });

    test('UPC-A read as a 13-digit EAN still matches', () {
      expect(findProductByScan(products, '0012345678905')?.prdNo, 'P3');
    });

    test('scanner noise and letter case do not prevent a match', () {
      expect(findProductByScan(products, '0612345678901\n')?.prdNo, 'P1');
      expect(findProductByScan(products, '\x1d0612345678901')?.prdNo, 'P1');
      expect(findProductByScan(products, 'p2')?.prdNo, 'P2');
    });

    test('unknown or empty codes find nothing', () {
      expect(findProductByScan(products, '9999999999999'), isNull);
      expect(findProductByScan(products, '   '), isNull);
    });
  });

  group('Product JSON', () {
    test('reads prd_barcode, empty means none', () {
      expect(Product.fromJson({'prd_no': 'A', 'prd_barcode': '123'}).prdBarcode, '123');
      expect(Product.fromJson({'prd_no': 'A', 'prd_barcode': ''}).prdBarcode, isNull);
      expect(Product.fromJson({'prd_no': 'A'}).prdBarcode, isNull);
    });
  });

  test('server barcodes are stored locally, also on products with a pending QR', () async {
    final path = p.join((await Directory.systemTemp.createTemp('inv_bc_')).path, 'db.sqlite');
    final db = await openTestDb(path);
    final raw = await db.database;
    final cols = (await raw.rawQuery('PRAGMA table_info(products)')).map((r) => r['name']).toSet();
    expect(cols, contains('prd_barcode'));

    await db.mergeServerProducts([Product(prdNo: 'P1', prdNom: 'Vis'), Product(prdNo: 'P2', prdNom: 'Écrou')]);
    // P1 gets a QR value on the phone, not yet sent.
    await raw.update('products', {'prd_qr': 'P1 / Vis', 'uploaded': SyncState.pending}, where: 'prd_no = ?', whereArgs: ['P1']);

    await db.mergeServerProducts([
      Product(prdNo: 'P1', prdNom: 'Vis', prdBarcode: '111'),
      Product(prdNo: 'P2', prdNom: 'Écrou', prdBarcode: '222'),
    ]);

    final all = {for (final x in await db.getAllProducts()) x.prdNo: x};
    expect(all['P1']!.prdBarcode, '111');
    expect(all['P1']!.prdQr, 'P1 / Vis', reason: 'pending QR value kept');
    expect(all['P1']!.uploaded, SyncState.pending);
    expect(all['P2']!.prdBarcode, '222');
    await raw.close();
  });

  test('a v5 database gets the barcode column without losing products', () async {
    sqfliteFfiInit();
    final path = p.join((await Directory.systemTemp.createTemp('inv_v5_')).path, 'db.sqlite');
    // The v5 -> v6 step only touches products: a v5 products table is enough.
    final v5 = await databaseFactoryFfi.openDatabase(path, options: OpenDatabaseOptions(version: 5, onCreate: (db, v) async {
      await db.execute('CREATE TABLE products(prd_no TEXT PRIMARY KEY, prd_nom TEXT, prd_qr TEXT, prd_qte REAL, uploaded INTEGER DEFAULT 0)');
      await db.insert('products', {'prd_no': 'OLD', 'prd_nom': 'Ancien', 'prd_qr': 'OLD / Ancien', 'uploaded': 0});
    }));
    await v5.close();

    final db = await DBHelper.open(path, factory: databaseFactoryFfi);
    expect(await db.getVersion(), DBHelper.schemaVersion);
    final rows = await db.query('products');
    expect(rows.single['prd_no'], 'OLD');
    expect(rows.single['prd_qr'], 'OLD / Ancien');
    expect(rows.single['uploaded'], 0, reason: 'pending state kept');
    expect(rows.single.containsKey('prd_barcode'), isTrue);
    await db.close();
  });
}
