import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:roomie_split/controllers/apps_controller.dart';
import 'package:roomie_split/controllers/auth_controller.dart';
import 'package:roomie_split/controllers/expense_controller.dart';
import 'package:roomie_split/controllers/room_controller.dart';
import 'package:roomie_split/controllers/settings_controller.dart';
import 'package:roomie_split/core/api_client.dart';
import 'package:roomie_split/models/expense.dart';
import 'package:roomie_split/models/user.dart';
import 'package:roomie_split/screens/auth/auth_wrapper.dart';
import 'package:roomie_split/screens/auth/login_screen.dart';
import 'package:roomie_split/screens/settings/settings_screen.dart';
import 'package:roomie_split/services/app_update_service.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
import 'package:roomie_split/utils/expense_export_formatter.dart';
import 'package:roomie_split/widgets/app_update_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _MockAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

ResponseBody _jsonBody(Object data, int code) => ResponseBody.fromString(
  jsonEncode(data),
  code,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final amit = User(
    id: 1,
    email: 'amit@example.com',
    username: 'amit',
    fullName: 'Amit Sharma',
  );
  final rahul = User(
    id: 2,
    email: 'rahul@example.com',
    username: 'rahul',
    fullName: 'Rahul Verma',
  );
  final priya = User(
    id: 3,
    email: 'priya@example.com',
    username: 'priya',
    fullName: 'Priya Singh',
  );

  setUp(() {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    Get.reset();
  });

  test('ExpenseExportFormatter includes payer and all split participants', () {
    final equalExpense = Expense(
      id: 10,
      roomId: 1,
      title: 'Groceries',
      description: 'Weekly veggies',
      amount: 300,
      category: 'Groceries',
      expenseDate: DateTime(2026, 12, 10),
      paidById: amit.id,
      paidBy: amit,
      splits: [
        ExpenseSplit(id: 1, userId: amit.id, user: amit, shareAmount: 100),
        ExpenseSplit(id: 2, userId: rahul.id, user: rahul, shareAmount: 100),
        ExpenseSplit(id: 3, userId: priya.id, user: priya, shareAmount: 100),
      ],
    );

    final summary = ExpenseExportFormatter.formatSummary(
      [equalExpense],
      roomName: 'Flat 302',
    );
    expect(summary, contains('Paid by Amit Sharma'));
    expect(
      summary,
      contains(
        'Split among (3): Amit Sharma (₹100.00), Rahul Verma (₹100.00), Priya Singh (₹100.00)',
      ),
    );
    expect(summary, contains('Note: Weekly veggies'));

    final single = ExpenseExportFormatter.formatSingleExpense(equalExpense);
    expect(single, contains('Paid by: Amit Sharma'));
    expect(
      single,
      contains(
        'Split among (3): Amit Sharma (₹100.00), Rahul Verma (₹100.00), Priya Singh (₹100.00)',
      ),
    );

    final csv = ExpenseExportFormatter.formatCsv([equalExpense]);
    expect(csv, contains('SplitCount,SplitAmong'));
    expect(
      csv,
      contains(
        '3,"Amit Sharma (₹100.00), Rahul Verma (₹100.00), Priya Singh (₹100.00)"',
      ),
    );

    final unequalExpense = Expense(
      id: 11,
      roomId: 1,
      title: 'Electricity',
      amount: 500,
      category: 'Utilities',
      expenseDate: DateTime(2026, 12, 11),
      paidById: rahul.id,
      paidBy: rahul,
      splits: [
        ExpenseSplit(id: 4, userId: amit.id, user: amit, shareAmount: 300),
        ExpenseSplit(id: 5, userId: rahul.id, user: rahul, shareAmount: 200),
      ],
    );
    expect(
      ExpenseExportFormatter.splitSummaryBadge(unequalExpense),
      contains(
        'Custom split (2): Amit Sharma (₹300.00), Rahul Verma (₹200.00)',
      ),
    );
  });

  test('AppUpdateService compares semver tags and parses GitHub release APK', () async {
    expect(AppUpdateService.isNewerVersion('v1.0.4', '1.0.3'), isTrue);
    expect(AppUpdateService.isNewerVersion('v1.1.0', '1.0.9'), isTrue);
    expect(
      AppUpdateService.isNewerVersion('v1.0.3+5', '1.0.3', localBuild: 4),
      isTrue,
    );
    expect(AppUpdateService.isNewerVersion('v1.0.3', '1.0.3'), isFalse);
    expect(AppUpdateService.isNewerVersion('v1.0.2', '1.0.3'), isFalse);

    final mockDio = Dio()
      ..httpClientAdapter = _MockAdapter((opts) async {
        return _jsonBody({
          'tag_name': 'v9.9.9',
          'name': 'RoomieSplit v9.9.9',
          'body': '- Added in-app GitHub updates\n- Fixed split copy breakdown',
          'html_url': 'https://github.com/dheerajparat/roomie_split/releases/tag/v9.9.9',
          'draft': false,
          'prerelease': false,
          'assets': [
            {
              'name': 'roomie_split-v9.9.9.apk',
              'size': 52428800,
              'browser_download_url':
                  'https://github.com/dheerajparat/roomie_split/releases/download/v9.9.9/roomie_split-v9.9.9.apk',
            },
          ],
        }, 200);
      });

    final updater = AppUpdateService(dio: mockDio);
    final info = await updater.checkForUpdates();
    expect(info, isNotNull);
    expect(info!.tagName, 'v9.9.9');
    expect(info.apkFileName, 'roomie_split-v9.9.9.apk');
    expect(info.apkDownloadUrl, contains('roomie_split-v9.9.9.apk'));
    expect(info.formattedSize, '50.0 MB');
  });

  testWidgets('AppUpdateDialog renders release details and Update CTA', (
    tester,
  ) async {
    final updater = Get.put(AppUpdateService(), permanent: true);
    final info = AppUpdateInfo(
      tagName: 'v9.9.9',
      version: '9.9.9',
      title: 'Release v9.9.9',
      releaseNotes: 'Fixes export split details and logout flow.',
      htmlUrl: 'https://github.com/dheerajparat/roomie_split/releases',
      apkDownloadUrl: 'https://example.com/app-release.apk',
      apkFileName: 'app-release.apk',
      apkSizeBytes: 25 * 1024 * 1024,
    );

    await tester.pumpWidget(
      GetMaterialApp(home: AppUpdateDialog(info: info)),
    );
    await tester.pump();

    expect(find.text('Update Available'), findsOneWidget);
    expect(
      find.text('v${updater.currentVersion.value} → v9.9.9 • 25.0 MB'),
      findsOneWidget,
    );
    expect(find.text('Update & Install'), findsOneWidget);
  });

  testWidgets(
    'Logging out from pushed SettingsScreen redirects to LoginScreen and clears session',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'auth_token': 'stale-token',
        'refresh_token': 'stale-refresh',
        'user_data': jsonEncode(amit.toJson()),
      });

      final api = Get.put(ApiClient(), permanent: true);
      api.dio.httpClientAdapter = _MockAdapter((opts) async {
        if (opts.path.endsWith('/auth/logout')) {
          return _jsonBody({'message': 'ok'}, 200);
        }
        return _jsonBody([], 200);
      });

      Get.put(
        OfflineSyncService(enablePlatformListeners: false),
        permanent: true,
      );
      Get.put(SettingsController(), permanent: true);
      Get.put(AppsController(), permanent: true);
      final roomCtrl = Get.put(RoomController(), permanent: true);
      Get.put(ExpenseController(), permanent: true);
      final auth = Get.put(AuthController(), permanent: true);

      await tester.runAsync(() => auth.loadUserFromStorage());
      expect(auth.isAuthenticated, isTrue);

      await tester.pumpWidget(const GetMaterialApp(home: AuthWrapper()));
      await tester.pumpAndSettle();

      Get.to(() => const SettingsScreen());
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen), findsOneWidget);

      final logoutButton = find.text('Log Out');
      await tester.scrollUntilVisible(
        logoutButton,
        250,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.pumpAndSettle();
      await tester.tap(logoutButton);
      await tester.pumpAndSettle();

      expect(auth.isAuthenticated, isFalse);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.byType(LoginScreen), findsOneWidget);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('auth_token'), isNull);
      expect(prefs.getString('refresh_token'), isNull);
      expect(prefs.getString('user_data'), isNull);
      expect(roomCtrl.rooms, isEmpty);
    },
  );
}
