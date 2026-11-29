class Product {
  String? prdNo;
  String? prdNom;
  String? prdQr;
  double? prdQte;
  String? uploaded;

  Product({this.prdNo, this.prdNom, this.prdQr, this.prdQte});

  Product.fromJson(Map<String, dynamic> json) {
    prdNo = json['prd_no'];
    prdNom = json['prd_nom'];
    prdQr = json['prd_qr'];
    final rawQte = json['prd_qte'];
    if (rawQte is num) {
      prdQte = rawQte.toDouble();
    } else if (rawQte is String) {
      prdQte = double.tryParse(rawQte.replaceAll(',', '.'));
    }
    uploaded = (json['prd_qr'] == null || json['prd_qr'] == '') ? '0' : '1';
  }

  Map<String, dynamic> toJson() {
    return {
      'prd_no': prdNo,
      'prd_nom': prdNom,
      'prd_qr': prdQr,
      'prd_qte': prdQte,
      'uploaded': uploaded,
    };
  }
}
