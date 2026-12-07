import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/constant/linkapi.dart';
import 'package:invontaire_local/data/model/gestqr.dart';
import 'package:invontaire_local/data/model/invontaie_model.dart';

/// Server calls used by the synchronization service (faked in tests).
abstract class SyncApi {
  Future<ApiResponse> uploadProductQr(String prdNo, String qr);
  Future<ApiResponse> uploadGestQr(GestQr qr);

  /// POST /gestqr/generate — one QR generation (the product's QR value and
  /// the QR record) in a single request and a single server transaction.
  /// 404/405 on servers that do not have it yet.
  Future<ApiResponse> generateQr(GestQr qr, String prdQr);

  /// GET /gestqr?lemp_no=&usr_no=&prd_no= — 404 when nothing matches.
  Future<ApiResponse> findGestQr(int lempNo, int usrNo, String prdNo);
  Future<ApiResponse> uploadInventory(Invontaie line);

  Future<ApiResponse> fetchProducts();

  /// GET /gestqr/{lemp}/{usr} — 404 "Record not found" means an empty list.
  Future<ApiResponse> fetchGestQr(int lempNo, int usrNo);
  Future<ApiResponse> fetchInventory({required int usrNo, required int lempNo, required int pntgNo});

  /// GET /invontaies/changes?since=&limit= — the employee's inventory
  /// changes after [since], deletions included (tombstones). 404 on servers
  /// that do not have the change feed yet.
  Future<ApiResponse> fetchInventoryChanges({required int since, int limit = 500});
}

class HttpSyncApi implements SyncApi {
  HttpSyncApi(this.crud);

  final Crud crud;

  @override
  Future<ApiResponse> uploadProductQr(String prdNo, String qr) =>
      crud.post('${AppLink.products}/${Uri.encodeComponent(prdNo)}', {'prd_qr': qr});

  @override
  Future<ApiResponse> uploadGestQr(GestQr qr) => crud.post(AppLink.gestqr, {
    'gqr_lemp_no': qr.gqrLempNo,
    'gqr_usr_no': qr.gqrUsrNo,
    'gqr_prd_no': qr.gqrPrdNo,
    'gqr_no': qr.gqrNo,
    'gqr_date': (qr.gqrDate ?? DateTime.now()).toIso8601String(),
  });

  @override
  Future<ApiResponse> generateQr(GestQr qr, String prdQr) => crud.post(AppLink.gestqrGenerate, {
    'gqr_lemp_no': qr.gqrLempNo,
    'gqr_usr_no': qr.gqrUsrNo,
    'gqr_prd_no': qr.gqrPrdNo,
    'gqr_date': (qr.gqrDate ?? DateTime.now()).toIso8601String(),
    'prd_qr': prdQr,
  });

  @override
  Future<ApiResponse> findGestQr(int lempNo, int usrNo, String prdNo) => crud.get(
    Uri.parse(AppLink.gestqr).replace(queryParameters: {'lemp_no': '$lempNo', 'usr_no': '$usrNo', 'prd_no': prdNo}).toString(),
  );

  @override
  Future<ApiResponse> uploadInventory(Invontaie line) => crud.post(AppLink.invontaies, line.toUploadJson());

  @override
  Future<ApiResponse> fetchProducts() => crud.get(AppLink.products);

  @override
  Future<ApiResponse> fetchGestQr(int lempNo, int usrNo) => crud.get('${AppLink.gestqr}/$lempNo/$usrNo');

  @override
  Future<ApiResponse> fetchInventory({required int usrNo, required int lempNo, required int pntgNo}) => crud.get(
    Uri.parse(AppLink.invontaies).replace(queryParameters: {'usr_no': '$usrNo', 'lemp_no': '$lempNo', 'pntg_no': '$pntgNo'}).toString(),
  );

  @override
  Future<ApiResponse> fetchInventoryChanges({required int since, int limit = 500}) => crud.get(
    Uri.parse('${AppLink.invontaies}/changes').replace(queryParameters: {'since': '$since', 'limit': '$limit'}).toString(),
  );
}
