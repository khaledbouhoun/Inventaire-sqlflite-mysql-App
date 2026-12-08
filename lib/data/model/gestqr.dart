class GestQr {
  int? gqrNo;
  int? gqrLempNo;
  int? gqrUsrNo;
  String? gqrPrdNo;
  DateTime? gqrDate;

  /// SyncState (0 pending, 1 synced, 2 failed).
  int? isUploaded;
  String? syncError;
  String? syncErrorCode;
  int retryCount;

  GestQr({
    this.gqrNo,
    this.gqrLempNo,
    this.gqrUsrNo,
    this.gqrPrdNo,
    this.gqrDate,
    this.isUploaded,
    this.syncError,
    this.syncErrorCode,
    this.retryCount = 0,
  });

  static int? _int(dynamic v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

  GestQr.fromJson(Map<String, dynamic> json) : retryCount = _int(json['retry_count']) ?? 0 {
    gqrNo = _int(json['gqr_no']);
    gqrLempNo = _int(json['gqr_lemp_no']);
    gqrUsrNo = _int(json['gqr_usr_no']);
    gqrPrdNo = json['gqr_prd_no']?.toString();
    gqrDate = json['gqr_date'] == null ? null : DateTime.tryParse(json['gqr_date'].toString());
    // SQLite rows carry is_uploaded; server payloads don't (=> already on the server).
    isUploaded = _int(json['is_uploaded']) ?? 1;
    syncError = json['sync_error'];
    syncErrorCode = json['sync_error_code'];
  }

  /// Columns of the local `gestqr` table.
  Map<String, dynamic> toJson() {
    final Map<String, dynamic> data = <String, dynamic>{};
    data['gqr_no'] = gqrNo;
    data['gqr_lemp_no'] = gqrLempNo;
    data['gqr_usr_no'] = gqrUsrNo;
    data['gqr_prd_no'] = gqrPrdNo;
    data['gqr_date'] = gqrDate?.toIso8601String();
    data['is_uploaded'] = isUploaded;
    return data;
  }
}
