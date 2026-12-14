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
import 'package:roomie_split/screens/room/room_detail_screen.dart';
import 'package:roomie_split/services/notification_service.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FlowAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _FlowAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

ResponseBody _json(Object data, int code) => ResponseBody.fromString(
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
    upiId: 'amit@okicici',
  );
  final rahul = User(
    id: 2,
    email: 'rahul@example.com',
    username: 'rahul',
    fullName: 'Rahul Verma',
    upiId: 'rahul@ybl',
  );

  setUp(() {
    Get.reset();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() {
    try {
      Get.closeAllSnackbars();
    } catch (_) {}
    Get.reset();
  });

  testWidgets('Pay -> Offline/Online UPI & Receiver Settle/Deny UI flow works', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    final client = ApiClient();
    client.dio.httpClientAdapter = _FlowAdapter((options) async {
      if (options.path == '/auth/me') return _json(rahul.toJson(), 200);
      if (options.path == '/auth/upi-lookup') {
        return _json({'found': true, 'upi_id': 'amit@okicici'}, 200);
      }
      if (options.path == '/rooms') {
        return _json([
          {
            'id': 10,
            'name': 'Flat 402',
            'room_code': 'FLT402',
            'created_by_id': 1,
            'total_members': 2,
            'my_status': 'ACCEPTED',
          },
        ], 200);
      }
      if (options.path == '/rooms/10') {
        return _json({
          'id': 10,
          'name': 'Flat 402',
          'room_code': 'FLT402',
          'created_by_id': 1,
          'total_members': 2,
          'my_status': 'ACCEPTED',
          'memberships': [
            {'id': 1, 'user_id': 1, 'user': amit.toJson(), 'status': 'ACCEPTED'},
            {'id': 2, 'user_id': 2, 'user': rahul.toJson(), 'status': 'ACCEPTED'},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/expenses') return _json([], 200);
      if (options.path == '/rooms/10/balances') {
        return _json({
          'room_id': 10,
          'total_room_expenses': 5200.0,
          'member_balances': [
            {'user_id': 1, 'user': amit.toJson(), 'total_paid': 5200.0, 'total_share': 2600.0, 'net_balance': 2600.0},
            {'user_id': 2, 'user': rahul.toJson(), 'total_paid': 0.0, 'total_share': 2600.0, 'net_balance': -2600.0},
          ],
          'suggested_settlements': [
            {'from_user': rahul.toJson(), 'to_user': amit.toJson(), 'amount': 2600.0},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/settlements') {
        return _json([
          {
            'id': 21,
            'room_id': 10,
            'payer_id': 1,
            'payer': amit.toJson(),
            'receiver_id': 2,
            'receiver': rahul.toJson(),
            'amount': 300.0,
            'settled_at': '2026-12-10T10:00:00',
            'notes': 'Paid via Online UPI',
            'status': 'PENDING',
            'payment_mode': 'ONLINE_UPI',
            'is_verified': false,
          },
        ], 200);
      }
      if (options.path == '/rooms/10/settle' && options.method == 'POST') {
        return _json({
          'id': 22,
          'room_id': 10,
          'payer_id': 2,
          'payer': rahul.toJson(),
          'receiver_id': 1,
          'receiver': amit.toJson(),
          'amount': 2600.0,
          'settled_at': '2026-12-11T10:00:00',
          'notes': 'Paid via Offline / Cash',
          'status': 'PENDING',
          'payment_mode': 'OFFLINE_CASH',
          'is_verified': false,
        }, 201);
      }
      if (options.path == '/rooms/10/settlements/21/deny') {
        return _json({
          'id': 21,
          'status': 'DENIED',
          'is_verified': false,
          'verified_by_id': 2,
          'verified_at': '2026-12-11T10:05:00',
          'denied_reason': 'Payment not received',
        }, 200);
      }
      return _json([], 200);
    });

    SharedPreferences.setMockInitialValues({
      'auth_token': 'tok',
      'user_data': jsonEncode(rahul.toJson()),
    });
    Get.put(client);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(SettingsController());
    final auth = Get.put(AuthController());
    await auth.loadUserFromStorage();
    Get.put(NotificationService(enablePlatformNotifications: false));
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: RoomDetailScreen(roomId: 10)));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Balances'));
    await tester.pumpAndSettle();

    expect(find.text('Pay'), findsOneWidget);
    await tester.tap(find.text('Pay'));
    await tester.pumpAndSettle();

    expect(find.text('How would you like to pay?'), findsOneWidget);
    expect(find.text('Offline / Cash'), findsOneWidget);
    expect(find.text('Online (UPI App)'), findsOneWidget);

    await tester.tap(find.text('Online (UPI App)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('amit@okicici'), findsWidgets);
    expect(find.textContaining('Open UPI App & Pay'), findsOneWidget);

    await tester.tap(find.text('Offline / Cash'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Paid Cash • Notify Amit'), findsOneWidget);
    await tester.tap(find.textContaining('Paid Cash • Notify Amit'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Settlements'));
    await tester.pumpAndSettle();
    expect(find.text('Settle'), findsOneWidget);
    expect(find.text('Deny'), findsOneWidget);
    await tester.tap(find.text('Deny'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
  });
}
