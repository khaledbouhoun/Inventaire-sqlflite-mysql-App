import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:invontaire_local/constant/app_theme.dart';
import 'package:invontaire_local/constant/color.dart';
import 'package:invontaire_local/controoler/login_controller.dart';
import 'package:invontaire_local/data/model/user_model.dart';
import 'package:invontaire_local/fonctions/alertexitapp.dart';
import 'package:invontaire_local/view/widget/onlinewidget.dart';

class Login extends StatelessWidget {
  const Login({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColor.background,
      body: GetBuilder<LoginController>(
        init: LoginController(),
        builder: (controller) {
          return PopScope(
            canPop: false,
            onPopInvokedWithResult: (didPop, _) {
              if (!didPop) alertExitApp();
            },
            child: SafeArea(
              child: RefreshIndicator(
                onRefresh: () => controller.fetchUsers(),
                child: LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: constraints.maxHeight - 32),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 440),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const OnlineLoginWidget(),
                              const SizedBox(height: 32),
                              const _Brand(),
                              const SizedBox(height: 28),
                              _LoginCard(controller: controller),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Brand extends StatelessWidget {
  const _Brand();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: AppColor.primaryColor,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: AppColor.primaryColor.withValues(alpha: 0.25), blurRadius: 24, offset: const Offset(0, 10))],
          ),
          child: const Icon(Icons.inventory_2_rounded, color: Colors.white, size: 36),
        ),
        const SizedBox(height: 16),
        const Text(
          'Bienvenue',
          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: AppColor.black, letterSpacing: -0.5),
        ),
        const SizedBox(height: 4),
        const Text('Veuillez vous connecter pour continuer', style: AppText.muted, textAlign: TextAlign.center),
      ],
    );
  }
}

class _LoginCard extends StatelessWidget {
  final LoginController controller;
  const _LoginCard({required this.controller});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppColor.surface,
        borderRadius: BorderRadius.circular(AppRadius.card),
        border: Border.all(color: AppColor.border),
      ),
      child: Form(
        key: controller.formStateLogin,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text("Utilisateur", style: AppText.heading),
            const SizedBox(height: 8),
            Obx(
              () => DropdownButtonFormField<User>(
                initialValue: controller.selectedUser.value,
                isExpanded: true,
                icon: const Icon(Icons.expand_more_rounded),
                borderRadius: BorderRadius.circular(AppRadius.field),
                dropdownColor: AppColor.surface,
                decoration: const InputDecoration(
                  hintText: "Sélectionner l'utilisateur",
                  prefixIcon: Icon(Icons.person_outline_rounded),
                ),
                style: AppText.body.copyWith(fontSize: 15),
                items: controller.users
                    .map((user) => DropdownMenuItem(value: user, child: Text(user.usrNom ?? '', overflow: TextOverflow.ellipsis)))
                    .toList(),
                onChanged: controller.onUserChanged,
              ),
            ),
            const SizedBox(height: 16),
            const Text("Mot de passe", style: AppText.heading),
            const SizedBox(height: 8),
            Obx(
              () => TextFormField(
                controller: controller.passwordController,
                obscureText: controller.obscurePassword.value,
                style: AppText.body.copyWith(fontSize: 15),
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) {
                  if (!controller.isLoading.value) controller.login();
                },
                validator: (value) {
                  if (value == null || value.isEmpty) {
                    return 'Veuillez entrer un mot de passe';
                  }
                  return null;
                },
                decoration: InputDecoration(
                  hintText: '••••••••',
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                  suffixIcon: IconButton(
                    tooltip: controller.obscurePassword.value ? 'Afficher' : 'Masquer',
                    onPressed: controller.togglePasswordVisibility,
                    icon: Icon(controller.obscurePassword.value ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),
            Obx(() {
              final loading = controller.isLoading.value;
              return FilledButton(
                onPressed: loading ? null : controller.login,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  child: loading
                      ? const SizedBox(
                          key: ValueKey('loading'),
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                        )
                      : const Row(
                          key: ValueKey('label'),
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text('Se connecter'),
                            SizedBox(width: 8),
                            Icon(Icons.arrow_forward_rounded, size: 20),
                          ],
                        ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
