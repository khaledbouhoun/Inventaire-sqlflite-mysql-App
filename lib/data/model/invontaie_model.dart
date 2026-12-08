import 'package:invontaire_local/sync/quantity_expression.dart';

class Invontaie {
  /// Local SQLite id (never sent to the server).
  int? invNo;
  int? invLempNo;
  String? invLempNom;
  int? invPntgNo;
  String? invPntgNom;
  int? invUsrNo;
  String? invUsrNom;
  String? invPrdNo;
  String? invPrdNom;
  String? invExp;
  double? invQte;
  DateTime? invDate;

  /// SyncState: 0 = pending, 1 = synchronized, 2 = needs attention.
  int? isUploaded;

  // ---- Sync protocol (see docs/SYNC.md) ----
  /// Stable client id of this local record (idempotency key on the server).
  String? invUuid;

  /// Local edit counter, incremented on every save.
  int invClientRev;

  /// Server revision this local value is based on (null: never seen one).
  int? invRev;

  /// Server id of the line, when known.
  int? invServerNo;

  /// Server value captured when a conflict was detected.
  double? invServerQte;
  String? invServerExp;
  int? invServerRev;

  /// When the server line was last written, and whether an administrator
  /// corrected it (server metadata shown during a conflict).
  DateTime? invServerUpdatedAt;
  bool invServerCorrected;

  /// The server reported this line as deleted (tombstone, or missing). Set
  /// on a local line in conflict; on a server payload, the line itself is a
  /// tombstone.
  bool invServerDeleted;

  String? syncError;
  String? syncErrorCode;
  int retryCount;

  Invontaie({
    this.invNo,
    this.invLempNo,
    this.invLempNom,
    this.invPntgNo,
    this.invPntgNom,
    this.invUsrNo,
    this.invUsrNom,
    this.invPrdNo,
    this.invPrdNom,
    this.invExp,
    this.invDate,
    this.invQte,
    this.isUploaded,
    this.invUuid,
    this.invClientRev = 1,
    this.invRev,
    this.invServerNo,
    this.invServerQte,
    this.invServerExp,
    this.invServerRev,
    this.invServerUpdatedAt,
    this.invServerCorrected = false,
    this.invServerDeleted = false,
    this.syncError,
    this.syncErrorCode,
    this.retryCount = 0,
  });

  static int? _int(dynamic v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
  static double? _double(dynamic v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v.replaceAll(',', '.')) : null);

  /// Builds from a SQLite row.
  Invontaie.fromJson(Map<String, dynamic> json)
    : invClientRev = _int(json['inv_client_rev']) ?? 1,
      retryCount = _int(json['retry_count']) ?? 0,
      invServerCorrected = _int(json['inv_server_corrected']) == 1,
      invServerDeleted = _int(json['inv_server_deleted']) == 1 {
    invNo = _int(json['inv_no']);
    invLempNo = _int(json['inv_lemp_no']);
    invLempNom = json['inv_lemp_nom'];
    invPntgNo = _int(json['inv_pntg_no']);
    invPntgNom = json['inv_pntg_nom'];
    invUsrNo = _int(json['inv_usr_no']);
    invUsrNom = json['inv_usr_nom'];
    invPrdNo = json['inv_prd_no']?.toString();
    invPrdNom = json['inv_prd_nom'];
    invExp = json['inv_exp']?.toString();
    invDate = json['inv_date'] != null ? DateTime.tryParse(json['inv_date'].toString()) : null;
    // Lines written before the server had inv_qte carry only the expression:
    // compute it. An invalid expression gives null (shown as —), never 0.
    invQte = _double(json['inv_qte']) ?? evaluateQuantity(json['inv_exp']?.toString());
    // SQLite rows carry is_uploaded; server payloads don't (=> already uploaded).
    isUploaded = _int(json['is_uploaded']) ?? 1;
    invUuid = json['inv_uuid'];
    invRev = _int(json['inv_rev']);
    invServerNo = _int(json['inv_server_no']);
    invServerQte = _double(json['inv_server_qte']);
    invServerExp = json['inv_server_exp']?.toString();
    invServerRev = _int(json['inv_server_rev']);
    invServerUpdatedAt = json['inv_server_updated_at'] == null ? null : DateTime.tryParse(json['inv_server_updated_at'].toString());
    syncError = json['sync_error'];
    syncErrorCode = json['sync_error_code'];
  }

  /// Builds from a server line (GET /invontaies or a POST response `data`).
  factory Invontaie.fromServer(Map<String, dynamic> json) {
    final line = Invontaie.fromJson(json);
    final deleted = json['inv_deleted'] == true || json['inv_deleted'] == 1;
    line
      ..invServerNo = _int(json['inv_no'])
      ..invNo = null
      // A line deleted outside the API has no revision: keep null (base_rev
      // 0 then recreates it explicitly), never pretend it was revision 1.
      ..invRev = _int(json['inv_rev']) ?? (deleted ? null : 1)
      ..invServerDeleted = deleted
      ..isUploaded = 1
      ..invUuid = null
      ..invClientRev = 1
      ..retryCount = 0
      ..invServerUpdatedAt = json['inv_updated_at'] == null ? null : DateTime.tryParse(json['inv_updated_at'].toString())
      ..invServerCorrected = json['inv_corrected'] == true || json['inv_corrected'] == 1;
    return line;
  }

  /// Business identity: Product + Round + User + Emplacement.
  String get identityKey => '$invUsrNo|$invLempNo|$invPntgNo|$invPrdNo';

  /// Columns of the local `invontaie` table.
  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['inv_no'] = invNo;
    data['inv_lemp_no'] = invLempNo;
    data['inv_lemp_nom'] = invLempNom;
    data['inv_pntg_no'] = invPntgNo;
    data['inv_pntg_nom'] = invPntgNom;
    data['inv_usr_no'] = invUsrNo;
    data['inv_usr_nom'] = invUsrNom;
    data['inv_prd_no'] = invPrdNo;
    data['inv_prd_nom'] = invPrdNom;
    data['inv_exp'] = invExp;
    data['inv_date'] = invDate?.toIso8601String(); // Convert DateTime to String
    data['inv_qte'] = invQte;
    data['is_uploaded'] = isUploaded;
    data['inv_uuid'] = invUuid;
    data['inv_client_rev'] = invClientRev;
    data['inv_rev'] = invRev;
    data['inv_server_no'] = invServerNo;
    data['inv_server_qte'] = invServerQte;
    data['inv_server_exp'] = invServerExp;
    data['inv_server_rev'] = invServerRev;
    data['inv_server_updated_at'] = invServerUpdatedAt?.toIso8601String();
    data['inv_server_corrected'] = invServerCorrected ? 1 : 0;
    data['inv_server_deleted'] = invServerDeleted ? 1 : 0;
    data['sync_error'] = syncError;
    data['sync_error_code'] = syncErrorCode;
    data['retry_count'] = retryCount;
    return data;
  }

  /// Body of POST /invontaies (sync protocol fields included).
  Map<String, dynamic> toUploadJson() => {
    'inv_lemp_no': invLempNo,
    'inv_pntg_no': invPntgNo,
    'inv_usr_no': invUsrNo,
    'inv_prd_no': invPrdNo,
    'inv_exp': invExp,
    'inv_qte': invQte,
    'inv_date': (invDate ?? DateTime.now()).toIso8601String(),
    'inv_uuid': invUuid,
    'inv_client_rev': invClientRev,
    'base_rev': invRev,
    // Server line this copy came from: lets the server notice that line was
    // deleted and replaced by another one with the same identity.
    if (invRev != null && invRev! > 0 && invServerNo != null) 'base_no': invServerNo,
  };
}
