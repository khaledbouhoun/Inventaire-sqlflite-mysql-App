// What the phone does when its synchronized data is no longer on the server,
// and the automatic handling that replaced the "Éléments à vérifier" screen.
//
//  * deleted by the administrator (tombstone)  -> removed from the phone;
//  * vanished without trace (DELETE in the DB) -> sent again, never dropped;
//  * a 200 that is not the server's answer      -> never marked as sent;
//  * a conflict                                 -> the phone's value is kept.
import 'package:flutter_test/flutter_test.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/data/model/product_model.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/inventory_editor.dart';
import 'package:invontaire_local/sync/product_lookup.dart';
import 'package:invontaire_local/sync/sync_models.dart';

import 'helpers/fake_server.dart';
import 'helpers/test_env.dart';

final emp = User(usrNo: 7, usrNom: 'employe', usrLemp: 1, usrPntg: 1);
const key = '1|1|7|P1';

Future<void> count(Device d, num q, {String prd = 'P1'}) =>
    saveInventoryCount(db: d.db, user: emp, prdNo: prd, exp: '$q', qte: q.toDouble());

Future<void> generateQr(Device d, String prdNo) async {
  final p = Product(prdNo: prdNo, prdNom: 'Produit $prdNo', prdQr: '$prdNo / Produit $prdNo', uploaded: SyncState.pending);
  await d.db.insertGestQrAndProductInTransaction(p, 7, 1);
}

void main() {
  late FakeServer server;
  setUp(() {
    server = FakeServer()
      ..tombstonesSupported = true
      ..addProduct('P1', 'Produit 1')
      ..addProduct('P2', 'Produit 2');
  });

  group('inventory line missing on the server', () {
    test('deleted directly in the database: sent again, not dropped', () async {
      final d = await Device.create(server, user: 7, autoResolve: true);
      await count(d, 12);
      await d.sync.requestSync();
      expect(server.inventory[key]!['inv_qte'], 12);

      server.adminDelete(key, hard: true);
      await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);

      expect(server.inventory[key]!['inv_qte'], 12, reason: 'the phone recreated it');
      final local = (await d.db.getAllInvontaies()).single;
      expect(local.isUploaded, SyncState.synced);
      expect(local.invQte, 12);
    });

    test('deleted by the administrator: removed from the phone', () async {
      final d = await Device.create(server, user: 7, autoResolve: true);
      await count(d, 12);
      await d.sync.requestSync();

      server.adminDelete(key);
      await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);

      expect(await d.db.getAllInvontaies(), isEmpty);
      expect(server.inventory[key]!['inv_deleted'], true, reason: 'not recreated');
    });

    test('older server (no deletion list): previous behaviour, the line is removed', () async {
      server.tombstonesSupported = false;
      final d = await Device.create(server, user: 7, autoResolve: true);
      await count(d, 12);
      await d.sync.requestSync();
      server.adminDelete(key, hard: true);
      await d.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);
      expect(await d.db.getAllInvontaies(), isEmpty);
    });
  });

  group('QR record missing on the server', () {
    test('deleted directly in the database: sent again with its QR value', () async {
      final d = await Device.create(server, user: 7, autoResolve: true);
      await generateQr(d, 'P1');
      await d.sync.requestSync();
      expect(server.gestqr.length, 1);

      server.adminDeleteQr(1, 7, 'P1', hard: true);
      server.products['P1']!['prd_qr'] = null;
      await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);

      expect(server.gestqr.single['gqr_prd_no'], 'P1');
      expect(server.products['P1']!['prd_qr'], 'P1 / Produit P1');
      expect((await d.db.getSyncCounts()).unsynced, 0);
    });

    test('deleted by the administrator: removed from the phone', () async {
      final d = await Device.create(server, user: 7, autoResolve: true);
      await generateQr(d, 'P1');
      await d.sync.requestSync();

      server.adminDeleteQr(1, 7, 'P1');
      await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);

      expect(server.gestqr, isEmpty, reason: 'not sent again');
      expect(await d.db.getGestQrFor(1, 7), isEmpty);
    });
  });

  test('a 200 that is not the server\'s answer never marks a line as sent', () async {
    final d = await Device.create(server, user: 7, autoResolve: true);
    await count(d, 5);
    d.api.injected['uploadInventory'] = [const ApiResponse(statusCode: 200, body: '<html>Wi-Fi login</html>')];
    await d.sync.requestSync();
    expect((await d.db.getAllInvontaies()).single.isUploaded, SyncState.pending);
    expect(server.inventory, isEmpty);

    await d.sync.requestSync();
    expect((await d.db.getAllInvontaies()).single.isUploaded, SyncState.synced);
    expect(server.inventory[key]!['inv_qte'], 5);
  });

  test('conflict: the phone\'s value is kept automatically and sent', () async {
    final a = await Device.create(server, user: 7, autoResolve: true);
    final b = await Device.create(server, user: 7, autoResolve: true);
    await count(a, 10);
    await a.sync.requestSync();
    await b.sync.refreshInventory(usrNo: 7, lempNo: 1, pntgNo: 1);

    await count(a, 11);
    await a.sync.requestSync();
    await count(b, 15); // b did not see 11
    await b.sync.requestSync();

    expect(server.inventory[key]!['inv_qte'], 15);
    expect((await b.db.getSyncCounts()).unsynced, 0, reason: 'nothing left to review');
  });

  test('unchanged product list is not downloaded again (304)', () async {
    final d = await Device.create(server, user: 7, autoResolve: true);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    expect(d.api.productDownloads, 1);
    expect((await d.db.getAllProducts()).length, 2);

    server.addProduct('P3', 'Produit 3');
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    expect(d.api.productDownloads, 2);
    expect((await d.db.getAllProducts()).length, 3);
  });

  test('a scanned barcode is found in the database even if the screen list is old', () async {
    server.products['P2']!['prd_barcode'] = '6130000000012';
    final d = await Device.create(server, user: 7);
    final oldList = <Product>[Product(prdNo: 'P1', prdNom: 'Produit 1')];
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);

    expect(findProductByScan(oldList, '6130000000012'), isNull);
    final found = findProductByScan(await d.db.findProductsByScan('6130000000012'), '6130000000012');
    expect(found?.prdNo, 'P2');
    // UPC read with a leading zero.
    server.products['P1']!['prd_barcode'] = '123456789012';
    await d.sync.refreshCatalog(lempNo: 1, usrNo: 7);
    expect(findProductByScan(await d.db.findProductsByScan('0123456789012'), '0123456789012')?.prdNo, 'P1');
  });
}
