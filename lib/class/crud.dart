import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:http/http.dart' as http;
import 'package:invontaire_local/constant/linkapi.dart';
import 'package:invontaire_local/controoler/app_controller.dart';

class Crud {
  static const String _apiKey = String.fromEnvironment('API_KEY');
  static const Map<String, String> headers = {
    'Content-Type': 'application/json',
    'Accept': 'application/json',
    'X-API-KEY': _apiKey,
  };

  Future<Response> post(String linkurl, Map<String, dynamic> data) async {
    if (await checkInternet()) {
      try {
        var response = await http.post(Uri.parse(linkurl), headers: headers, body: jsonEncode(data));
        print("Response status code: ${response.statusCode}");
        print("Response body length: ${response.body.length}");
        print("Request URL: $linkurl");
        if (response.statusCode == 401) {
          debugPrint('❌ API Key rejected or unauthorized. Check X-API-KEY header.');
        }

        _reportReachable(response.statusCode);
        return Response(statusCode: response.statusCode, body: jsonDecode(response.body));
      } catch (e) {
        print("Error in POST request: $e");
        throw Exception('Server exception: $e');
      }
    } else {
      print("No internet connection");
      throw Exception('No internet connection');
    }
  }

  /// Large bodies are JSON-decoded on a background isolate so the UI thread
  /// doesn't freeze while syncing big lists.
  static Future<dynamic> _decode(String body) =>
      body.length > 64 * 1024 ? Isolate.run(() => jsonDecode(body)) : Future.value(jsonDecode(body));

  Future<Response> get(String linkurl) async {
    if (await checkInternet()) {
      try {
        var response = await http.get(Uri.parse(linkurl), headers: headers);
        print("Response status code: ${response.statusCode}");
        print("Response body length: ${response.body.length}");
        print("Request URL: $linkurl");
        if (response.statusCode == 401) {
          debugPrint('❌ API Key rejected or unauthorized. Check X-API-KEY header.');
        }

        _reportReachable(response.statusCode);
        return Response(statusCode: response.statusCode, body: await _decode(response.body));
      } catch (e) {
        print("Error in GET request: $e");
        throw Exception('Server exception: $e');
      }
    } else {
      print("No internet connection");
      throw Exception('No internet connection');
    }
  }

  /// A 200/201 proves the server is reachable: make sure the app shows online.
  void _reportReachable(int statusCode) {
    if ((statusCode == 200 || statusCode == 201) && Get.isRegistered<AppController>()) {
      Get.find<AppController>().markOnline();
    }
  }

  Future<bool> checkInternet() async {
    // Skip the probe if the server answered successfully a few seconds ago.
    if (Get.isRegistered<AppController>() && Get.find<AppController>().recentlyOnline) return true;
    // Probe our own server (works on a local network without internet access).
    try {
      final response = await http.get(Uri.parse(AppLink.test), headers: headers).timeout(AppController.probeTimeout);
      final ok = response.statusCode == 200;
      if (Get.isRegistered<AppController>()) {
        final c = Get.find<AppController>();
        ok ? c.markOnline() : c.markOffline();
      }
      return ok;
    } catch (e) {
      debugPrint("Server unreachable in checkInternet: $e");
      if (Get.isRegistered<AppController>()) Get.find<AppController>().markOffline();
      return false;
    }
  }
}
