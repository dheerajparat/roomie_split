import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/notification_service.dart';

class SettingsController extends GetxController {
  static const _pushKey = 'settings_push_notifications_v1';
  static const _darkModeKey = 'settings_dark_mode_v1';

  final pushNotifications = true.obs;
  final darkMode =
      (WidgetsBinding.instance.platformDispatcher.platformBrightness ==
              Brightness.dark)
          .obs;

  @override
  void onInit() {
    super.onInit();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedPush = prefs.getBool(_pushKey);
      if (savedPush != null) {
        pushNotifications.value = savedPush;
      }
      final savedDark = prefs.getBool(_darkModeKey);
      if (savedDark != null) {
        darkMode.value = savedDark;
        Get.changeThemeMode(savedDark ? ThemeMode.dark : ThemeMode.light);
      }
    } catch (_) {
      // Ignore in widget tests without SharedPreferences channel
    }
  }

  Future<void> setPushNotifications(bool value) async {
    pushNotifications.value = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_pushKey, value);
    if (value && Get.isRegistered<NotificationService>()) {
      await Get.find<NotificationService>().requestPermissions();
    }
  }

  Future<void> setDarkMode(bool value) async {
    darkMode.value = value;
    Get.changeThemeMode(value ? ThemeMode.dark : ThemeMode.light);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkModeKey, value);
  }
}
