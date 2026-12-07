import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/sync/sync_models.dart';

/// The employee logged in on this phone, with their personal API token.
///
/// The token identifies the employee to the server (Authorization: Bearer);
/// the shared X-API-KEY does not. It is stored with [SecureSessionStore]
/// (Android Keystore-backed encrypted storage), never in SharedPreferences
/// or SQLite.
class Session {
  final int usrNo;
  final String usrNom;

  /// Null when the server did not issue a token (server not yet upgraded):
  /// requests are then sent with the shared key only, as before.
  final String? token;
  final String role;
  final DateTime? expiresAt;

  /// Emplacement / round at login time (refreshed from GET /user/me).
  final int? usrLemp;
  final String? usrLempNom;
  final int? usrPntg;
  final String? usrPntgNom;

  const Session({
    required this.usrNo,
    required this.usrNom,
    this.token,
    this.role = 'employee',
    this.expiresAt,
    this.usrLemp,
    this.usrLempNom,
    this.usrPntg,
    this.usrPntgNom,
  });

  bool get hasToken => (token ?? '').isNotEmpty;
  bool get isAdmin => role == 'admin';

  bool isExpired([DateTime? now]) => expiresAt != null && !(now ?? DateTime.now()).isBefore(expiresAt!);

  User toUser() => User(
    usrNo: usrNo,
    usrNom: usrNom,
    usrLemp: usrLemp,
    usrLempNom: usrLempNom,
    usrPntg: usrPntg,
    usrPntgNom: usrPntgNom,
  );

  Session withUser(User u) => Session(
    usrNo: usrNo,
    usrNom: u.usrNom ?? usrNom,
    token: token,
    role: role,
    expiresAt: expiresAt,
    usrLemp: u.usrLemp,
    usrLempNom: u.usrLempNom,
    usrPntg: u.usrPntg,
    usrPntgNom: u.usrPntgNom,
  );

  static int? _int(dynamic v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);

  /// Builds the session from the POST /user/login answer. Returns null when
  /// the answer does not identify the employee.
  static Session? fromLoginAnswer(dynamic body, {User? selected}) {
    if (body is! Map) return null;
    final no = _int(body['usr_no']) ?? selected?.usrNo;
    if (no == null) return null;
    final lemp = body.containsKey('usr_lemp') ? _int(body['usr_lemp']) : selected?.usrLemp;
    final pntg = body.containsKey('usr_pntg') ? _int(body['usr_pntg']) : selected?.usrPntg;
    return Session(
      usrNo: no,
      usrNom: body['usr_nom']?.toString() ?? selected?.usrNom ?? '',
      token: body['token']?.toString(),
      role: body['usr_role']?.toString() ?? 'employee',
      expiresAt: body['expires_at'] == null ? null : DateTime.tryParse(body['expires_at'].toString()),
      usrLemp: lemp,
      usrLempNom: body['usr_lemp_nom']?.toString() ?? (lemp == selected?.usrLemp ? selected?.usrLempNom : null),
      usrPntg: pntg,
      usrPntgNom: body['usr_pntg_nom']?.toString() ?? (pntg == selected?.usrPntg ? selected?.usrPntgNom : null),
    );
  }

  Map<String, dynamic> toJson() => {
    'usr_no': usrNo,
    'usr_nom': usrNom,
    'token': token,
    'role': role,
    'expires_at': expiresAt?.toIso8601String(),
    'usr_lemp': usrLemp,
    'usr_lemp_nom': usrLempNom,
    'usr_pntg': usrPntg,
    'usr_pntg_nom': usrPntgNom,
  };

  factory Session.fromJson(Map<String, dynamic> j) => Session(
    usrNo: _int(j['usr_no']) ?? 0,
    usrNom: j['usr_nom']?.toString() ?? '',
    token: j['token']?.toString(),
    role: j['role']?.toString() ?? 'employee',
    expiresAt: j['expires_at'] == null ? null : DateTime.tryParse(j['expires_at'].toString()),
    usrLemp: _int(j['usr_lemp']),
    usrLempNom: j['usr_lemp_nom']?.toString(),
    usrPntg: _int(j['usr_pntg']),
    usrPntgNom: j['usr_pntg_nom']?.toString(),
  );
}

/// Where the session survives an app restart.
abstract class SessionStore {
  Future<Session?> read();
  Future<void> write(Session session);
  Future<void> clear();
}

/// Encrypted storage (Android Keystore). The token never reaches
/// SharedPreferences, SQLite or the database backup.
class SecureSessionStore implements SessionStore {
  SecureSessionStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  static const _key = 'employee_session_v1';

  @override
  Future<Session?> read() async {
    try {
      final raw = await _storage.read(key: _key);
      if (raw == null || raw.isEmpty) return null;
      return Session.fromJson(Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (e) {
      debugPrint('Stored session unreadable: $e');
      return null;
    }
  }

  @override
  Future<void> write(Session session) => _storage.write(key: _key, value: jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// In-memory store (tests).
class MemorySessionStore implements SessionStore {
  Session? value;

  @override
  Future<Session?> read() async => value;

  @override
  Future<void> write(Session session) async => value = session;

  @override
  Future<void> clear() async => value = null;
}

/// Current session of the app and the stable id of this installation.
///
/// Read synchronously by [Crud] to build request headers.
class SessionManager {
  SessionManager._();

  static final SessionManager instance = SessionManager._();

  SessionStore store = SecureSessionStore();
  Session? _current;
  String? deviceId;

  Session? get current => _current;
  int? get currentUserNo => _current?.usrNo;
  String? get token => _current?.token;

  /// Name under which the server stores this phone's token (one per device).
  String get deviceName => 'mobile-${deviceId ?? 'unknown'}';

  /// Loads the stored session. An expired one is kept for its user details
  /// (pending data stays attached to them) but sends no token.
  Future<Session?> load({String? deviceId}) async {
    if (deviceId != null) this.deviceId = deviceId;
    _current = await store.read();
    return _current;
  }

  Future<void> start(Session s) async {
    _current = s;
    await store.write(s);
  }

  Future<void> update(Session s) async {
    if (_current?.usrNo != s.usrNo) return;
    _current = s;
    await store.write(s);
  }

  /// Logout / session refused: the token is forgotten. Local inventory data
  /// is NOT touched.
  Future<void> end() async {
    _current = null;
    await store.clear();
  }

  /// Usable session: has a token that is not known to be expired.
  bool get hasValidToken => _current != null && _current!.hasToken && !_current!.isExpired();
}

/// Stable random id of this installation (sent as X-Device-Id; used for the
/// per-device rate limit and the token name). Not a hardware identifier.
String newDeviceId() => newUuid();
