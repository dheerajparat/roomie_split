import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:roomie_split/controllers/auth_controller.dart';
import 'package:roomie_split/controllers/expense_controller.dart';
import 'package:roomie_split/controllers/room_controller.dart';
import 'package:roomie_split/controllers/settings_controller.dart';
import 'package:roomie_split/core/api_client.dart';
import 'package:roomie_split/models/user.dart';
import 'package:roomie_split/screens/apps/app_views.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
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

  setUp(() {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    Get.reset();
  });

  test('SettingsController persists preferences in SharedPreferences', () async {
    final settings = Get.put(SettingsController());
    await settings.setPushNotifications(false);
    await settings.setDarkMode(true);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('settings_push_notifications_v1'), isFalse);
    expect(prefs.getBool('settings_dark_mode_v1'), isTrue);
  });

  testWidgets('HelpCenterScreen renders and filters FAQ topics', (
    tester,
  ) async {
    await tester.pumpWidget(const GetMaterialApp(home: HelpCenterScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Help centre'), findsOneWidget);
    expect(
      find.text('How do rooms and roommate invites work?'),
      findsOneWidget,
    );

    await tester.enterText(
      find.byType(TextField),
      'offline',
    );
    await tester.pump();

    expect(
      find.text('What happens when I add an expense offline?'),
      findsOneWidget,
    );
    expect(find.text('How do rooms and roommate invites work?'), findsNothing);
  });

  testWidgets('RemindersScreen displays pending settlements and adds reminder', (
    tester,
  ) async {
    final apiClient = ApiClient();
    apiClient.dio.httpClientAdapter = _MockAdapter((options) async {
      if (options.path == '/rooms/invitations/pending') {
        return _jsonBody([], 200);
      }
      if (options.path == '/rooms/settlements/pending') {
        return _jsonBody([
          {
            'settlement_id': 9,
            'room_id': 10,
            'room_name': 'Flat 402',
            'payer': rahul.toJson(),
            'amount': 300.0,
            'settled_at': '2026-12-05T10:00:00',
            'notes': 'UPI',
          },
        ], 200);
      }
      return _jsonBody({}, 404);
    });

    Get.put(apiClient);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(AuthController());
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: RemindersScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Pending Settlement Approvals (1)'), findsOneWidget);
    expect(find.text('Rahul Verma paid ₹300.00'), findsOneWidget);
    expect(find.text('Approve'), findsOneWidget);
  });

  testWidgets('InviteRoommatesScreen searches and lists users', (tester) async {
    final apiClient = ApiClient();
    apiClient.dio.httpClientAdapter = _MockAdapter((options) async {
      if (options.path == '/rooms') {
        return _jsonBody([
          {
            'id': 10,
            'name': 'Flat 402',
            'room_code': 'FLT402',
            'created_by_id': 1,
            'total_members': 1,
            'my_status': 'ACCEPTED',
          },
        ], 200);
      }
      if (options.path == '/rooms/10') {
        return _jsonBody({
          'id': 10,
          'name': 'Flat 402',
          'room_code': 'FLT402',
          'created_by_id': 1,
          'total_members': 1,
          'my_status': 'ACCEPTED',
          'memberships': [
            {
              'id': 1,
              'user_id': 1,
              'user': amit.toJson(),
              'status': 'ACCEPTED',
            },
          ],
        }, 200);
      }
      if (options.path == '/auth/users/search') {
        return _jsonBody([rahul.toJson()], 200);
      }
      return _jsonBody({}, 404);
    });

    Get.put(apiClient);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(AuthController());
    final roomCtrl = Get.put(RoomController());
    await roomCtrl.fetchRooms();

    await tester.pumpWidget(
      const GetMaterialApp(home: InviteRoommatesScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Room Code: FLT402'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'rah');
    // Keep the search field focused while the async lookup completes. A
    // focused TextField has a blinking cursor, so pumpAndSettle would wait
    // forever for an animation that is intentionally continuous.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Rahul Verma'), findsOneWidget);
    expect(find.text('Invite'), findsOneWidget);
  });
}
