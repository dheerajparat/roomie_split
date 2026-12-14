import 'dart:convert';

import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/api_client.dart';
import '../models/user.dart';
import '../screens/auth/auth_wrapper.dart';
import '../services/notification_service.dart';
import '../services/offline_sync_service.dart';
import 'apps_controller.dart';
import 'expense_controller.dart';
import 'room_controller.dart';

class AuthController extends GetxController {
  final Rxn<User> _currentUser = Rxn<User>();
  final RxnString _token = RxnString();
  String? _refreshToken;
  bool _isLoggingOut = false;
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
    final api = Get.find<ApiClient>();
    api.onTokensRefreshed = (access, refresh) async {
      _token.value = access;
      _refreshToken = refresh;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', access);
      if (refresh != null && refresh.isNotEmpty) {
        await prefs.setString('refresh_token', refresh);
      }
    };
    api.onSessionExpired = () async {
      await logout(remote: false, navigateToLogin: true);
    };
    loadUserFromStorage();
  }

  Future<void> loadUserFromStorage() async {
    final prefs = await SharedPreferences.getInstance();
    final savedToken = prefs.getString('auth_token');
    final savedRefreshToken = prefs.getString('refresh_token');
    final savedUserStr = prefs.getString('user_data');

    if (savedToken != null && savedUserStr != null) {
      _token.value = savedToken;
      _refreshToken = savedRefreshToken;
      _currentUser.value = User.fromJson(jsonDecode(savedUserStr));
      Get.find<ApiClient>().setTokens(
        _token.value,
        refreshToken: _refreshToken,
      );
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
      _refreshToken = response.data['refresh_token']?.toString();
      _currentUser.value = User.fromJson(response.data['user']);
      Get.find<ApiClient>().setTokens(
        _token.value,
        refreshToken: _refreshToken,
      );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', _token.value!);
      if (_refreshToken != null && _refreshToken!.isNotEmpty) {
        await prefs.setString('refresh_token', _refreshToken!);
      } else {
        await prefs.remove('refresh_token');
      }
      await prefs.setString(
        'user_data',
        jsonEncode(_currentUser.value!.toJson()),
      );

      if (Get.isRegistered<OfflineSyncService>()) {
        await Get.find<OfflineSyncService>().refreshPendingCount(
          userId: _currentUser.value?.id,
        );
      }
      if (Get.isRegistered<NotificationService>()) {
        await Get.find<NotificationService>().loadSavedNotifications();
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
      _refreshToken = response.data['refresh_token']?.toString();
      _currentUser.value = User.fromJson(response.data['user']);
      Get.find<ApiClient>().setTokens(
        _token.value,
        refreshToken: _refreshToken,
      );

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('auth_token', _token.value!);
      if (_refreshToken != null && _refreshToken!.isNotEmpty) {
        await prefs.setString('refresh_token', _refreshToken!);
      } else {
        await prefs.remove('refresh_token');
      }
      await prefs.setString(
        'user_data',
        jsonEncode(_currentUser.value!.toJson()),
      );

      if (Get.isRegistered<OfflineSyncService>()) {
        await Get.find<OfflineSyncService>().refreshPendingCount(
          userId: _currentUser.value?.id,
        );
      }
      if (Get.isRegistered<NotificationService>()) {
        await Get.find<NotificationService>().loadSavedNotifications();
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

  Future<bool> updateUpiProfile({
    String? upiId,
    String? phoneNumber,
  }) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      final response = await Get.find<ApiClient>().dio.put(
        '/auth/me/upi',
        data: {
          if (upiId != null) 'upi_id': upiId.trim(),
          if (phoneNumber != null) 'phone_number': phoneNumber.trim(),
        },
      );

      _currentUser.value = User.fromJson(response.data);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'user_data',
        jsonEncode(_currentUser.value!.toJson()),
      );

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

  Future<Map<String, dynamic>?> lookupUpi({
    String? phone,
    int? userId,
  }) async {
    try {
      final response = await Get.find<ApiClient>().dio.get(
        '/auth/upi-lookup',
        queryParameters: {
          if (phone != null && phone.trim().isNotEmpty) 'phone': phone.trim(),
          if (userId != null) 'user_id': userId,
        },
      );
      if (response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>?> verifyUpiRemote(String upiId) async {
    try {
      final response = await Get.find<ApiClient>().dio.post(
        '/auth/verify-upi',
        data: {'upi_id': upiId.trim()},
      );
      if (response.data is Map) {
        return Map<String, dynamic>.from(response.data as Map);
      }
    } catch (_) {}
    return null;
  }

  Future<void> logout({
    bool remote = true,
    bool navigateToLogin = true,
  }) async {
    if (_isLoggingOut) return;
    _isLoggingOut = true;
    try {
      final tokenBeforeClear = _token.value;
      final refreshBeforeClear = _refreshToken;
      if (remote && tokenBeforeClear != null && tokenBeforeClear.isNotEmpty) {
        try {
          await Get.find<ApiClient>().dio.post(
            '/auth/logout',
            data: {
              if (refreshBeforeClear != null && refreshBeforeClear.isNotEmpty)
                'refresh_token': refreshBeforeClear,
            },
          );
        } catch (_) {
          // Proceed with local logout even if offline or server unreachable.
        }
      }

      _token.value = null;
      _refreshToken = null;
      _currentUser.value = null;
      _errorMessage.value = null;
      Get.find<ApiClient>().setTokens(null, refreshToken: null);

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('auth_token');
      await prefs.remove('refresh_token');
      await prefs.remove('user_data');

      if (Get.isRegistered<OfflineSyncService>()) {
        Get.find<OfflineSyncService>().pendingCount.value = 0;
      }
      if (Get.isRegistered<NotificationService>()) {
        Get.find<NotificationService>().resetSession();
      }
      if (Get.isRegistered<ExpenseController>()) {
        Get.find<ExpenseController>().clearSessionData();
      }
      if (Get.isRegistered<RoomController>()) {
        Get.find<RoomController>().clearSessionData();
      }
      if (Get.isRegistered<AppsController>()) {
        Get.find<AppsController>().selectedApp.value = -1;
      }
      update();

      if (navigateToLogin && Get.key.currentState != null) {
        Get.offAll(() => const AuthWrapper());
      }
    } finally {
      _isLoggingOut = false;
    }
  }
}
