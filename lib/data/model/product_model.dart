import 'package:invontaire_local/sync/sync_models.dart';

class Product {
  String? prdNo;
  String? prdNom;
  String? prdQr;
  double? prdQte;

  /// Barcode already printed on the product (imported on the server).
  String? prdBarcode;

  /// SyncState of the local QR value (0 pending, 1 synced, 2 failed).
  int uploaded;
  String? syncError;
  String? syncErrorCode;

  Product({this.prdNo, this.prdNom, this.prdQr, this.prdQte, this.prdBarcode, this.uploaded = SyncState.synced, this.syncError, this.syncErrorCode});

  Product.fromJson(Map<String, dynamic> json) : uploaded = SyncState.synced {
    prdNo = json['prd_no']?.toString();
    prdNom = json['prd_nom'];
    prdQr = json['prd_qr'];
    final rawBarcode = json['prd_barcode']?.toString().trim();
    prdBarcode = (rawBarcode == null || rawBarcode.isEmpty) ? null : rawBarcode;
    final rawQte = json['prd_qte'];
    if (rawQte is num) {
      prdQte = rawQte.toDouble();
    } else if (rawQte is String) {
      prdQte = double.tryParse(rawQte.replaceAll(',', '.'));
    }
    // SQLite rows carry their own state. It used to be re-derived from prd_qr,
    // which silently turned a pending QR into "uploaded" on the next write.
    final raw = json['uploaded'];
    if (raw is num) {
      uploaded = raw.toInt();
    } else if (raw is String && int.tryParse(raw) != null) {
      uploaded = int.parse(raw);
    }
    syncError = json['sync_error'];
    syncErrorCode = json['sync_error_code'];
  }

  bool get hasQr => (prdQr ?? '').isNotEmpty;

  Product copyWith({String? prdQr}) => Product(
    prdNo: prdNo,
    prdNom: prdNom,
    prdQr: prdQr ?? this.prdQr,
    prdQte: prdQte,
    prdBarcode: prdBarcode,
    uploaded: uploaded,
    syncError: syncError,
    syncErrorCode: syncErrorCode,
  );

  Map<String, dynamic> toJson() {
    return {'prd_no': prdNo, 'prd_nom': prdNom, 'prd_qr': prdQr, 'prd_qte': prdQte, 'prd_barcode': prdBarcode, 'uploaded': uploaded};
  }
}
