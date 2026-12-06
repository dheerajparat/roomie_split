import 'dart:convert';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../models/user.dart';
import '../services/offline_sync_service.dart';
import 'expense_controller.dart';

class AuthController extends GetxController {
  final Rxn<User> _currentUser = Rxn<User>();
  final RxnString _token = RxnString();
  final RxBool _isLoading = false.obs;
  final RxnString _errorMessage = RxnString();
  final RxnString _infoMessage = RxnString();
  final RxnString _devResetToken = RxnString();

  User? get currentUser => _currentUser.value;
  String? get token => _token.value;
  bool get isAuthenticated =>
      _token.value != null && _currentUser.value != null;
  bool get isLoading => _isLoading.value;
  String? get errorMessage => _errorMessage.value;
  String? get infoMessage => _infoMessage.value;
  String? get devResetToken => _devResetToken.value;

  @override
  void onInit() {
    super.onInit();
    loadUserFromStorage();
  }

  Future<void> loadUserFromStorage() async {
    final prefs = await SharedPreferences.getInstance();
    final savedToken = prefs.getString('auth_token');
    final savedUserStr = prefs.getString('user_data');

    if (savedToken != null && savedUserStr != null) {
      _token.value = savedToken;
      _currentUser.value = User.fromJson(jsonDecode(savedUserStr));
      Get.find<ApiClient>().setToken(_token.value);
      if (Get.isRegistered<OfflineSyncService>()) {
        await Get.find<OfflineSyncService>().refreshPendingCount(
          userId: _currentUser.value?.id,
        );
      }
      if (Get.isRegistered<ExpenseController>()) {
        Get.find<ExpenseController>().syncPendingExpenses();
      }
      update();
    }
  }

  Future<bool> login(String usernameOrEmail, String password) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      final response = await Get.find<ApiClient>().dio.post(
        '/auth/login',
        data: {
          'username_or_email': usernameOrEmail.trim(),
          'password': password,
        },
      );

      _token.value = response.data['access_token'];
      _currentUser.value = User.fromJson(response.data['user']);
      Get.find<ApiClient>().setToken(_token.value);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', _token.value!);
      await prefs.setString(
        'user_data',
        jsonEncode(_currentUser.value!.toJson()),
      );

      if (Get.isRegistered<OfflineSyncService>()) {
        await Get.find<OfflineSyncService>().refreshPendingCount(
          userId: _currentUser.value?.id,
        );
      }
      if (Get.isRegistered<ExpenseController>()) {
        Get.find<ExpenseController>().syncPendingExpenses();
      }

      _isLoading.value = false;
      update();
      return true;
    } catch (e) {
      _isLoading.value = false;
      _errorMessage.value = Get.find<ApiClient>().getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> register(
    String fullName,
    String username,
    String email,
    String password,
  ) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      final response = await Get.find<ApiClient>().dio.post(
        '/auth/register',
        data: {
          'full_name': fullName.trim(),
          'username': username.trim(),
          'email': email.trim(),
          'password': password,
        },
      );

      _token.value = response.data['access_token'];
      _currentUser.value = User.fromJson(response.data['user']);
      Get.find<ApiClient>().setToken(_token.value);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', _token.value!);
      await prefs.setString(
        'user_data',
        jsonEncode(_currentUser.value!.toJson()),
      );

      if (Get.isRegistered<OfflineSyncService>()) {
        await Get.find<OfflineSyncService>().refreshPendingCount(
          userId: _currentUser.value?.id,
        );
      }
      if (Get.isRegistered<ExpenseController>()) {
        Get.find<ExpenseController>().syncPendingExpenses();
      }

      _isLoading.value = false;
      update();
      return true;
    } catch (e) {
      _isLoading.value = false;
      _errorMessage.value = Get.find<ApiClient>().getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> requestPasswordReset(String email) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    _infoMessage.value = null;
    _devResetToken.value = null;
    update();

    try {
      final response = await Get.find<ApiClient>().dio.post(
        '/auth/forgot-password',
        data: {'email': email.trim()},
      );

      _infoMessage.value =
          response.data['message']?.toString() ??
          'If this email exists, a password reset link has been sent.';
      _devResetToken.value = response.data['reset_token']?.toString();
      _isLoading.value = false;
      update();
      return true;
    } catch (e) {
      _isLoading.value = false;
      _errorMessage.value = Get.find<ApiClient>().getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> resetPassword(String token, String newPassword) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    _infoMessage.value = null;
    update();

    try {
      final response = await Get.find<ApiClient>().dio.post(
        '/auth/reset-password',
        data: {'token': token.trim(), 'new_password': newPassword},
      );

      _infoMessage.value =
          response.data['message']?.toString() ??
          'Password reset successfully.';
      _devResetToken.value = null;
      _isLoading.value = false;
      update();
      return true;
    } catch (e) {
      _isLoading.value = false;
      _errorMessage.value = Get.find<ApiClient>().getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<void> logout() async {
    _token.value = null;
    _currentUser.value = null;
    Get.find<ApiClient>().setToken(null);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('auth_token');
    await prefs.remove('user_data');
    if (Get.isRegistered<OfflineSyncService>()) {
      Get.find<OfflineSyncService>().pendingCount.value = 0;
    }
    if (Get.isRegistered<ExpenseController>()) {
      Get.find<ExpenseController>().clearSessionData();
    }
    update();
  }
}
