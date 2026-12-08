import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/auth/session.dart';
import 'package:invontaire_local/class/api_messages.dart';
import 'package:invontaire_local/class/crud.dart';
import 'package:invontaire_local/constant/linkapi.dart'; // Assumed to contain base API link
import 'package:invontaire_local/controoler/app_controller.dart';
import 'package:invontaire_local/fonctions/dialog.dart';
import 'package:invontaire_local/main.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/view/screen/home.dart';

class LoginController extends GetxController {
  // Dependencies (assuming these are correctly configured)
  final Crud crud = Get.find<Crud>();
  // final AppLink appLink = Get.find<AppLink>(); // Removed as it's not used here
  final MyServices myServices = Get.find();
  Dialogfun dialogfun = Dialogfun();
  AppController appController = Get.find<AppController>();

  // Form keys
  final formStateLogin = GlobalKey<FormState>();

  // Text controllers
  final passwordController = TextEditingController();

  // Observable state
  final isLoading = false.obs;
  final obscurePassword = true.obs;
  var rememberMe = false.obs;

  // Selected values
  final Rx<User?> selectedUser = Rx<User?>(null);
  // Lists
  final RxList<User> users = <User>[].obs;

  // --- NEW: Define the server-side login API link ---
  // static const String loginApiLink = "";

  Worker? _onlineWorker;
  bool _fetchingUsers = false;

  @override
  void onInit() {
    super.onInit();
    // If the first fetch fails (server not reachable yet on first launch), load
    // the list as soon as connectivity is confirmed instead of waiting for a
    // manual pull-to-refresh.
    _onlineWorker = ever<bool>(appController.isOnline, (online) {
      if (online && users.isEmpty) fetchUsers();
    });
    fetchUsers();
  }

  // Fetch users for selection (Name/ID only)
  Future<void> fetchUsers() async {
    if (_fetchingUsers) return;
    _fetchingUsers = true;
    try {
      isLoading.value = true;
      // Names only: assignments and roles need a personal token.
      final response = await crud.get(AppLink.userDirectory);

      if (response.isSuccess && response.body is List) {
        users.value = (response.body as List)
            .map((e) => User.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList();

        if (users.isEmpty) {
          dialogfun.showSnackWarning(
            'Avertissement',
            'Aucun utilisateur trouvé pour ce dossier',
          );
        }
      } else {
        users.clear();
        final (title, message) = describeApiProblem(response);
        dialogfun.showSnackError(title, message);
      }
    } finally {
      isLoading.value = false;
      _fetchingUsers = false;
    }
  }

  // Handle user selection
  void onUserChanged(User? user) {
    selectedUser.value = user;
    passwordController.clear(); // Clear password on user change
  }

  // Toggle password visibility
  void togglePasswordVisibility() {
    obscurePassword.value = !obscurePassword.value;
  }

  // Perform secure login via API call
  Future<void> login() async {
    if (selectedUser.value != null && formStateLogin.currentState!.validate()) {
      try {
        isLoading.value = true;

        final loginData = {
          'usr_nom': selectedUser.value!.usrNom,
          'usr_pas': passwordController.text, // Send plain password to server
          'remember': false,
          // Asks the server for this employee's personal token.
          'device_name': SessionManager.instance.deviceName,
        };

        final response = await crud.post(AppLink.login, loginData);

        final session = response.statusCode == 200 ? Session.fromLoginAnswer(response.body, selected: selectedUser.value) : null;
        if (session != null) {
          appController.markOnline();
          await SessionManager.instance.start(session);
          passwordController.clear();
          appController.sync.onSessionStarted();
          // The login answer carries the CURRENT emplacement / round.
          final user = _mergeLoginAnswer(selectedUser.value!, response.body);
          Get.off(() => Home(), arguments: {'user': user, 'success': true});
        } else if (response.statusCode == 401 && !response.isApiKeyRejected) {
          dialogfun.showSnackError(
            'Erreur',
            'Mot de passe ou utilisateur incorrect.',
          );
        } else {
          final (title, message) = describeApiProblem(response);
          dialogfun.showSnackError(title, message);
        }
      } finally {
        isLoading.value = false;
      }
    }
  }

  User _mergeLoginAnswer(User selected, dynamic body) {
    if (body is! Map) return selected;
    int? asInt(dynamic v) => v is num ? v.toInt() : (v is String ? int.tryParse(v) : null);
    final lemp = asInt(body['usr_lemp']);
    final pntg = asInt(body['usr_pntg']);
    return User(
      usrNo: asInt(body['usr_no']) ?? selected.usrNo,
      usrNom: body['usr_nom']?.toString() ?? selected.usrNom,
      usrLemp: body.containsKey('usr_lemp') ? lemp : selected.usrLemp,
      usrPntg: body.containsKey('usr_pntg') ? pntg : selected.usrPntg,
      // Names come from the user list; keep them only if the ids did not change.
      usrLempNom: lemp == selected.usrLemp ? selected.usrLempNom : null,
      usrPntgNom: pntg == selected.usrPntg ? selected.usrPntgNom : null,
    );
  }

  @override
  void onClose() {
    _onlineWorker?.dispose();
    passwordController.dispose();
    super.onClose();
  }
}
