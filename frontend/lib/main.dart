import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:roomie_split/screens/home/mainhome.dart';
import 'package:shorebird_code_push/shorebird_code_push.dart';
import 'controllers/auth_controller.dart';
import 'controllers/apps_controller.dart';
import 'controllers/expense_controller.dart';
import 'controllers/room_controller.dart';
import 'controllers/settings_controller.dart';
import 'core/api_client.dart';
import 'screens/auth/login_screen.dart';
import 'screens/auth/reset_password_screen.dart';
import 'services/offline_sync_service.dart';
import 'services/shared_content_service.dart';

/// Seed colour used for both light and dark themes.
const _seedColor = Color(0xFF0F766E); // Deep teal

Future<void> _checkForShorebirdUpdates() async {
  final updater = ShorebirdUpdater();
  if (!updater.isAvailable) return;

  try {
    final status = await updater.checkForUpdate();
    if (status == UpdateStatus.outdated) {
      await updater.update();
    }
  } on Exception catch (error) {
    debugPrint('Shorebird update check failed: $error');
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _checkForShorebirdUpdates();
  runApp(const RoomieSplitApp());
}

class RoomieSplitApp extends StatelessWidget {
  const RoomieSplitApp({super.key});

  @override
  Widget build(BuildContext context) {
    final baseTextTheme = GoogleFonts.interTextTheme();
    final resetToken = _initialResetToken();

    return GetMaterialApp(
      title: 'RoomieSplit',
      debugShowCheckedModeBanner: false,
      initialBinding: BindingsBuilder(() {
        Get.put(ApiClient(), permanent: true);
        Get.put(OfflineSyncService(), permanent: true);
        Get.put(SharedContentService(), permanent: true);
        Get.put(AuthController(), permanent: true);
        Get.put(AppsController(), permanent: true);
        Get.put(RoomController(), permanent: true);
        Get.put(ExpenseController(), permanent: true);
        Get.put(SettingsController(), permanent: true);
      }),

      // Light theme
      theme: _buildTheme(Brightness.light, baseTextTheme),

      // Dark theme — automatically picked when device is in dark mode
      darkTheme: _buildTheme(Brightness.dark, baseTextTheme),

      // Follow device setting
      themeMode: ThemeMode.system,

      home: resetToken == null
          ? const AuthWrapper()
          : ResetPasswordScreen(initialToken: resetToken),
    );
  }

  String? _initialResetToken() {
    final uri = Uri.base;
    final directToken = uri.queryParameters['token'];
    if (directToken != null && directToken.isNotEmpty) {
      return directToken;
    }

    final fragment = uri.fragment;
    final queryIndex = fragment.indexOf('?');
    if (queryIndex == -1 || queryIndex == fragment.length - 1) {
      return null;
    }

    final fragmentQuery = Uri.splitQueryString(
      fragment.substring(queryIndex + 1),
    );
    final fragmentToken = fragmentQuery['token'];
    return fragmentToken?.isNotEmpty == true ? fragmentToken : null;
  }

  ThemeData _buildTheme(Brightness brightness, TextTheme baseTextTheme) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: _seedColor,
      brightness: brightness,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: colorScheme,
      textTheme: brightness == Brightness.dark
          ? GoogleFonts.interTextTheme(ThemeData.dark().textTheme)
          : baseTextTheme,
      appBarTheme: AppBarTheme(
        centerTitle: false,
        elevation: 0,
        scrolledUnderElevation: 1,
        backgroundColor: colorScheme.surfaceContainerLowest,
        foregroundColor: colorScheme.onSurface,
        surfaceTintColor: Colors.transparent,
        titleTextStyle: GoogleFonts.inter(
          color: colorScheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
        ),
      ),
      scaffoldBackgroundColor: colorScheme.surfaceContainerLowest,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: FadeForwardsPageTransitionsBuilder(),
        },
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: colorScheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: colorScheme.outlineVariant.withAlpha(140)),
        ),
      ),
      chipTheme: ChipThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        side: BorderSide(color: colorScheme.outlineVariant.withAlpha(140)),
      ),
      dialogTheme: DialogThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        showDragHandle: true,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colorScheme.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        labelStyle: TextStyle(color: colorScheme.onSurfaceVariant),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: colorScheme.primary, width: 2),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: colorScheme.outlineVariant.withAlpha(150),
        space: 1,
        thickness: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          side: BorderSide(color: colorScheme.outline),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        contentTextStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        iconColor: colorScheme.primary,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    );
  }
}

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
