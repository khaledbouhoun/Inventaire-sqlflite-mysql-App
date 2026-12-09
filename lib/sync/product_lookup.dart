import 'package:invontaire_local/data/model/product_model.dart';

/// Finds the product behind a scanned code, in either client mode:
///  1. the product's barcode (barcode clients, imported on the server);
///  2. a QR label printed by the app, "<prd_no> / <designation>";
///  3. the product code itself (a barcode that is the product code);
///  4. for all-digit codes, the same number without leading zeros (a UPC-A
///     barcode can be read as 12 digits or as a 13-digit EAN with a leading 0).
///
/// Scanner output is cleaned first (control characters such as the GS1
/// separator, spaces), and codes are compared without regard to case
/// (Code 39 / Code 128 labels are often read in another case).
Product? findProductByScan(Iterable<Product?> products, String scanned) {
  final value = cleanScan(scanned);
  if (value.isEmpty) return null;
  final upper = value.toUpperCase();

  for (final p in products) {
    if (p != null && p.prdBarcode != null && p.prdBarcode!.trim().toUpperCase() == upper) return p;
  }

  final code = value.split('/').first.trim().toUpperCase();
  if (code.isNotEmpty) {
    for (final p in products) {
      if (p != null && (p.prdNo ?? '').trim().toUpperCase() == code) return p;
    }
  }

  if (RegExp(r'^\d+$').hasMatch(value)) {
    final digits = _stripZeros(value);
    for (final p in products) {
      final b = p?.prdBarcode?.trim();
      if (b != null && RegExp(r'^\d+$').hasMatch(b) && _stripZeros(b) == digits) return p;
    }
  }
  return null;
}

String _stripZeros(String s) {
  final t = s.replaceFirst(RegExp(r'^0+'), '');
  return t.isEmpty ? '0' : t;
}

/// Scanned text without control characters (GS1 group separator, CR/LF...)
/// and surrounding spaces.
String cleanScan(String scanned) => scanned.replaceAll(RegExp(r'[\x00-\x1F\x7F]'), '').trim();
