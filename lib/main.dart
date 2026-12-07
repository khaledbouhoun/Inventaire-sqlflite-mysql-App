import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/intialbindings.dart';
import 'package:invontaire_local/view/screen/home.dart';
import 'package:invontaire_local/view/screen/login.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Get.putAsync(() => MyServices().init());
  runApp(const MyApp());
}

class MyServices extends GetxService {
  static const String _deviceIdKey = 'device_id';

  late SharedPreferences sharedPreferences;
  Future<MyServices> init() async {
    sharedPreferences = await SharedPreferences.getInstance();
    var deviceId = sharedPreferences.getString(_deviceIdKey);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = newDeviceId();
      await sharedPreferences.setString(_deviceIdKey, deviceId);
    }
    // The employee stays logged in across restarts (offline work), with
    // their token kept in encrypted storage.
    await SessionManager.instance.load(deviceId: deviceId);
    return this;
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      initialBinding: InitialBindings(),
      // A stored session reopens the dashboard, even offline. An expired
      // token is detected at the first request (the employee logs in again;
      // local data is kept).
      home: SessionManager.instance.current != null ? const Home() : const Login(),
    );
  }
}
