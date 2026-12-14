import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/auth_controller.dart';
import '../home/mainhome.dart';
import 'login_screen.dart';

/// Root authentication gate switching reactively between [Home] and [LoginScreen].
class AuthWrapper extends StatelessWidget {
  const AuthWrapper({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final auth = Get.find<AuthController>();
      return auth.isAuthenticated ? const Home() : const LoginScreen();
    });
  }
}
