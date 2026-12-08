/// Result of a guarded conflict action on the phone.
enum ConflictResolution {
  /// Done.
  applied,

  /// The line changed since it was shown (new edit, new server value, already
  /// resolved): nothing was changed; the screen must be reloaded.
  stale,

  /// The line no longer exists.
  notFound,

  /// The line belongs to another employee.
  forbidden,
}

/// One value set aside while resolving a conflict (table conflict_history).
class ConflictHistoryEntry {
  /// The employee kept their value: the server value shown was replaced.
  static const String keptLocal = 'kept_local';

  /// The employee took the server value: their local value was set aside
  /// (restorable).
  static const String tookServer = 'took_server';

  final int id;
  final int? invNo;
  final int? usrNo;
  final int? lempNo;
  final String? lempNom;
  final int? pntgNo;
  final String? pntgNom;
  final String? prdNo;
  final String? prdNom;
  final String action;
  final String? discardedExp;
  final double? discardedQte;
  final String? keptExp;
  final double? keptQte;
  final int? serverRev;
  final bool serverCorrected;
  final DateTime? createdAt;
  final DateTime? restoredAt;

  const ConflictHistoryEntry({
    required this.id,
    required this.action,
    this.invNo,
    this.usrNo,
    this.lempNo,
    this.lempNom,
    this.pntgNo,
    this.pntgNom,
    this.prdNo,
    this.prdNom,
    this.discardedExp,
    this.discardedQte,
    this.keptExp,
    this.keptQte,
    this.serverRev,
    this.serverCorrected = false,
    this.createdAt,
    this.restoredAt,
  });

  bool get restorable => action == tookServer && restoredAt == null && discardedExp != null;

  static int? _int(Object? v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
  static double? _double(Object? v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);
  static DateTime? _date(Object? v) => v == null ? null : DateTime.tryParse(v.toString());

  factory ConflictHistoryEntry.fromRow(Map<String, Object?> r) => ConflictHistoryEntry(
    id: _int(r['id']) ?? 0,
    invNo: _int(r['inv_no']),
    usrNo: _int(r['inv_usr_no']),
    lempNo: _int(r['inv_lemp_no']),
    lempNom: r['inv_lemp_nom']?.toString(),
    pntgNo: _int(r['inv_pntg_no']),
    pntgNom: r['inv_pntg_nom']?.toString(),
    prdNo: r['inv_prd_no']?.toString(),
    prdNom: r['inv_prd_nom']?.toString(),
    action: r['action']?.toString() ?? '',
    discardedExp: r['discarded_exp']?.toString(),
    discardedQte: _double(r['discarded_qte']),
    keptExp: r['kept_exp']?.toString(),
    keptQte: _double(r['kept_qte']),
    serverRev: _int(r['server_rev']),
    serverCorrected: _int(r['server_corrected']) == 1,
    createdAt: _date(r['created_at']),
    restoredAt: _date(r['restored_at']),
  );
}
