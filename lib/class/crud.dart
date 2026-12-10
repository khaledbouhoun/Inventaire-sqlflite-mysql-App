import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/constant/app_config.dart';
import 'package:invontaire_local/controoler/app_controller.dart';

/// Why a request did not produce a usable HTTP answer.
enum ApiFailure {
  /// The server answered (any status code); inspect [ApiResponse.statusCode].
  none,

  /// No network, DNS failure, connection refused/reset.
  network,

  /// The server did not answer in time.
  timeout,

  /// The app was built without API_KEY: nothing was sent.
  missingApiKey,
}

/// Result of an HTTP call. Never thrown: callers branch on [failure] and
/// [statusCode], so a network problem can never be mistaken for an empty
/// server answer (which used to wipe local tables).
class ApiResponse {
  final int statusCode;
  final dynamic body;
  final ApiFailure failure;
  final String? error;

  /// Response headers (lower-case names).
  final Map<String, String> headers;

  const ApiResponse({required this.statusCode, this.body, this.failure = ApiFailure.none, this.error, this.headers = const {}});

  const ApiResponse.failed(this.failure, [this.error]) : statusCode = 0, body = null, headers = const {};

  /// Server-requested wait (HTTP Retry-After in seconds, or a `retry_after`
  /// body field). Null when the server did not ask for one.
  Duration? get retryAfter {
    if (!answered) return null;
    final raw = headers['retry-after'];
    final fromHeader = raw == null ? null : int.tryParse(raw.trim());
    if (fromHeader != null) return Duration(seconds: fromHeader.clamp(0, 3600));
    if (raw != null) {
      // HTTP-date form.
      try {
        final at = HttpDate.parse(raw);
        final d = at.difference(DateTime.now());
        return d.isNegative ? Duration.zero : (d > const Duration(hours: 1) ? const Duration(hours: 1) : d);
      } catch (_) {}
    }
    final b = body;
    if (b is Map && b['retry_after'] is num) return Duration(seconds: (b['retry_after'] as num).toInt().clamp(0, 3600));
    return null;
  }

  /// HTTP 429: too many requests from this employee / phone.
  bool get isRateLimited => answered && statusCode == 429;

  /// The employee's personal token is missing, expired or revoked: they must
  /// log in again (distinct from a refused shared API key).
  bool get isSessionRejected {
    if (!answered || statusCode != 401) return false;
    final c = code;
    return c == 'token_required' || c == 'invalid_token';
  }

  bool get answered => failure == ApiFailure.none;
  bool get isSuccess => answered && (statusCode == 200 || statusCode == 201);

  /// Network-level problem (retry later), as opposed to a server answer.
  bool get isConnectivityFailure => failure == ApiFailure.network || failure == ApiFailure.timeout;

  /// The shared X-API-KEY was refused (or never configured in this build).
  /// Distinguishes it from a wrong employee password, which is also a 401.
  bool get isApiKeyRejected {
    if (failure == ApiFailure.missingApiKey) return true;
    if (!answered || (statusCode != 401 && statusCode != 403)) return false;
    final b = body;
    if (b is Map) {
      final code = b['code'];
      if (code == 'missing_api_key' || code == 'invalid_api_key') return true;
      if (code != null) return false;
      final msg = (b['message'] ?? '').toString().toLowerCase();
      if (msg.contains('api key')) return true;
    }
    return false;
  }

  /// `message` field of a JSON error body, when present.
  String? get serverMessage {
    final b = body;
    if (b is Map && b['message'] != null) return b['message'].toString();
    return null;
  }

  /// `code` field of a JSON body (sync protocol), when present.
  String? get code {
    final b = body;
    if (b is Map && b['code'] != null) return b['code'].toString();
    return null;
  }

  @override
  String toString() => 'ApiResponse($statusCode, failure: $failure${error == null ? '' : ', $error'})';
}

class Crud {
  Crud({http.Client? client}) : _client = client;

  final http.Client? _client;

  /// Headers without identity (health probe). Every API request uses
  /// [requestHeaders], which adds the employee's token.
  static const Map<String, String> headers = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'X-API-KEY': AppConfig.apiKey,
  };

  /// Shared key + the logged-in employee's personal token + this phone's id.
  static Map<String, String> get requestHeaders {
    final session = SessionManager.instance;
    final token = session.token;
    return {
      ...headers,
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      // Same token again: some hosts strip "Authorization" before PHP.
      if (token != null && token.isNotEmpty) 'X-Authorization': 'Bearer $token',
      if (session.deviceId != null) 'X-Device-Id': session.deviceId!,
    };
  }

  /// Per-request timeout. Uploads used to have none, so a stalled connection
  /// could block synchronization forever.
  static const Duration requestTimeout = Duration(seconds: 30);

  /// Large bodies are JSON-decoded on a background isolate so the UI thread
  /// doesn't freeze while syncing big lists.
  static Future<dynamic> _decode(String body) async {
    if (body.isEmpty) return null;
    try {
      return body.length > 64 * 1024 ? await Isolate.run(() => jsonDecode(body)) : jsonDecode(body);
    } on FormatException {
      // HTML error page (proxy, PHP fatal...): keep the raw text.
      return body;
    }
  }

  Future<ApiResponse> post(String linkurl, Map<String, dynamic> data) =>
      _send(() => (_client?.post ?? http.post)(Uri.parse(linkurl), headers: requestHeaders, body: jsonEncode(data)), linkurl);

  Future<ApiResponse> get(String linkurl, {Map<String, String>? headers}) => _send(
    () => (_client?.get ?? http.get)(Uri.parse(linkurl), headers: headers == null ? requestHeaders : {...requestHeaders, ...headers}),
    linkurl,
  );

  Future<ApiResponse> _send(Future<http.Response> Function() request, String url) async {
    if (!AppConfig.isApiKeyConfigured) {
      _report(const ApiResponse.failed(ApiFailure.missingApiKey));
      return const ApiResponse.failed(ApiFailure.missingApiKey, 'API_KEY missing from this build');
    }
    ApiResponse result;
    try {
      final response = await request().timeout(requestTimeout);
      result = ApiResponse(statusCode: response.statusCode, body: await _decode(response.body), headers: response.headers);
      debugPrint('HTTP ${response.statusCode} $url (${response.body.length} bytes)');
    } on TimeoutException catch (e) {
      result = ApiResponse.failed(ApiFailure.timeout, e.toString());
    } on SocketException catch (e) {
      result = ApiResponse.failed(ApiFailure.network, e.toString());
    } on http.ClientException catch (e) {
      result = ApiResponse.failed(ApiFailure.network, e.toString());
    } on HandshakeException catch (e) {
      result = ApiResponse.failed(ApiFailure.network, e.toString());
    } catch (e) {
      result = ApiResponse.failed(ApiFailure.network, e.toString());
    }
    if (!result.answered) debugPrint('HTTP failure $url: ${result.failure} ${result.error}');
    _report(result);
    return result;
  }

  /// Feeds every outcome to the connectivity state (server reachable or not,
  /// API key refused) so the status badge reflects what really happened.
  void _report(ApiResponse r) {
    if (Get.isRegistered<AppController>()) Get.find<AppController>().reportResponse(r);
  }
}
