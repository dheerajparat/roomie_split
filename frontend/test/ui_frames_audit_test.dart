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
import 'package:roomie_split/screens/apps/ai_chat_screen.dart';
import 'package:roomie_split/screens/apps/app_views.dart';
import 'package:roomie_split/screens/auth/login_screen.dart';
import 'package:roomie_split/screens/auth/register_screen.dart';
import 'package:roomie_split/screens/home/home_screen.dart';
import 'package:roomie_split/screens/notifications/notification_center_screen.dart';
import 'package:roomie_split/screens/room/add_expense_screen.dart';
import 'package:roomie_split/screens/room/room_detail_screen.dart';
import 'package:roomie_split/screens/settings/settings_screen.dart';
import 'package:roomie_split/services/notification_service.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
import 'package:roomie_split/widgets/floating_room_nav.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AuditAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _AuditAdapter(this.handler);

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
  final aman = User(
    id: 3,
    email: 'aman@example.com',
    username: 'aman',
    fullName: 'Aman Gupta',
  );

  ApiClient buildMockApi() {
    final client = ApiClient();
    client.dio.httpClientAdapter = _AuditAdapter((options) async {
      if (options.path == '/rooms') {
        return _json([
          {
            'id': 10,
            'name': 'Flat 402',
            'description': '3BHK near metro',
            'room_code': 'FLT402',
            'created_by_id': 1,
            'total_members': 3,
            'my_status': 'ACCEPTED',
            'monthly_budget': 15000.0,
          },
        ], 200);
      }
      if (options.path == '/rooms/invitations/pending' ||
          options.path == '/rooms/settlements/pending') {
        return _json([], 200);
      }
      if (options.path == '/rooms/10') {
        return _json({
          'id': 10,
          'name': 'Flat 402',
          'description': '3BHK near metro',
          'room_code': 'FLT402',
          'created_by_id': 1,
          'total_members': 3,
          'my_status': 'ACCEPTED',
          'monthly_budget': 15000.0,
          'memberships': [
            {'id': 1, 'user_id': 1, 'user': amit.toJson(), 'status': 'ACCEPTED'},
            {'id': 2, 'user_id': 2, 'user': rahul.toJson(), 'status': 'ACCEPTED'},
            {'id': 3, 'user_id': 3, 'user': aman.toJson(), 'status': 'ACCEPTED'},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/expenses') {
        return _json([
          {
            'id': 1,
            'room_id': 10,
            'title': 'Monthly Rent',
            'amount': 9000.0,
            'category': 'Rent',
            'expense_date': '2026-12-01',
            'paid_by_id': 1,
            'paid_by': amit.toJson(),
            'created_at': '2026-12-01T10:00:00',
            'splits': [
              {'id': 1, 'user_id': 1, 'user': amit.toJson(), 'share_amount': 3000.0},
              {'id': 2, 'user_id': 2, 'user': rahul.toJson(), 'share_amount': 3000.0},
              {'id': 3, 'user_id': 3, 'user': aman.toJson(), 'share_amount': 3000.0},
            ],
          },
          {
            'id': 2,
            'room_id': 10,
            'title': 'Blinkit Groceries',
            'amount': 600.0,
            'category': 'Groceries',
            'expense_date': '2026-12-05',
            'paid_by_id': 2,
            'paid_by': rahul.toJson(),
            'created_at': '2026-12-05T12:00:00',
            'splits': [
              {'id': 4, 'user_id': 1, 'user': amit.toJson(), 'share_amount': 200.0},
              {'id': 5, 'user_id': 2, 'user': rahul.toJson(), 'share_amount': 200.0},
              {'id': 6, 'user_id': 3, 'user': aman.toJson(), 'share_amount': 200.0},
            ],
          },
        ], 200);
      }
      if (options.path == '/rooms/10/balances') {
        return _json({
          'room_id': 10,
          'total_room_expenses': 9600.0,
          'member_balances': [
            {
              'user_id': 1,
              'user': amit.toJson(),
              'total_paid': 9000.0,
              'total_share': 3200.0,
              'net_balance': 5800.0,
            },
            {
              'user_id': 2,
              'user': rahul.toJson(),
              'total_paid': 600.0,
              'total_share': 3200.0,
              'net_balance': -2600.0,
            },
            {
              'user_id': 3,
              'user': aman.toJson(),
              'total_paid': 0.0,
              'total_share': 3200.0,
              'net_balance': -3200.0,
            },
          ],
          'suggested_settlements': [
            {'from_user': aman.toJson(), 'to_user': amit.toJson(), 'amount': 3200.0},
            {'from_user': rahul.toJson(), 'to_user': amit.toJson(), 'amount': 2600.0},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/settlements') {
        return _json([
          {
            'id': 11,
            'room_id': 10,
            'payer_id': 2,
            'payer': rahul.toJson(),
            'receiver_id': 1,
            'receiver': amit.toJson(),
            'amount': 500.0,
            'settled_at': '2026-12-06T10:00:00',
            'notes': 'Paid via Online UPI',
            'status': 'PENDING',
            'payment_mode': 'ONLINE_UPI',
            'is_verified': false,
          },
        ], 200);
      }
      if (options.path == '/rooms/10/settle' && options.method == 'POST') {
        return _json({
          'id': 12,
          'room_id': 10,
          'payer_id': 1,
          'payer': amit.toJson(),
          'receiver_id': 2,
          'receiver': rahul.toJson(),
          'amount': 200.0,
          'settled_at': '2026-12-11T10:00:00',
          'notes': 'Paid via Offline / Cash',
          'status': 'PENDING',
          'payment_mode': 'OFFLINE_CASH',
          'is_verified': false,
        }, 201);
      }
      if (options.path == '/rooms/10/settlements/11/deny' &&
          options.method == 'POST') {
        return _json({
          'id': 11,
          'status': 'DENIED',
          'is_verified': false,
          'verified_by_id': 1,
          'verified_at': '2026-12-11T10:05:00',
          'denied_reason': 'Payment not received',
        }, 200);
      }
      if (options.path == '/rooms/settlements/denied') {
        return _json([], 200);
      }
      if (options.path == '/ai/chat') {
        final data = options.data is Map ? options.data as Map : const {};
        if (data['confirm'] == true) {
          return _json({
            'reply': 'Deleted Blinkit Groceries from room expenses.',
            'intent': 'action_completed',
            'missing_fields': [],
            'provider': 'rules',
          }, 200);
        }
        final msg = (data['message'] ?? '').toString().toLowerCase();
        if (msg.contains('delete')) {
          return _json({
            'reply': '### Confirm Delete\nDelete **Blinkit Groceries** (`₹600`)?',
            'intent': 'confirm_action',
            'missing_fields': [],
            'pending_action': {
              'action_type': 'delete_expense',
              'summary': 'Delete Blinkit Groceries (₹600)',
              'payload': {'expense_id': 2},
            },
            'provider': 'rules',
          }, 200);
        }
        return _json({
          'reply':
              '### Financial Summary\n> **Budget:** ₹9,600 / ₹15,000\n\n| Member | Paid | Net |\n| --- | ---: | ---: |\n| Amit | ₹9,000 | +₹5,800 |\n| Rahul | ₹600 | -₹2,600 |\n\n```\nDec 2026  ██████████ ₹9,600\n```',
          'intent': 'answer',
          'missing_fields': [],
          'export_data': 'ID,Title,Amount\n1,Monthly Rent,9000',
          'share_text': 'Reminder: please pay ₹2,600',
          'provider': 'gemini',
        }, 200);
      }
      if (options.path == '/expenses/2' && options.method == 'DELETE') {
        return _json({'deleted': true}, 200);
      }
      if (options.path.contains('daily-summary')) {
        return _json({
          'room_id': 10,
          'room_name': 'Flat 402',
          'date': '2026-12-06',
          'total_spent': 9600.0,
          'expense_count': 2,
          'highlights': ['Rent is largest category'],
          'category_totals': {'Rent': 9000.0, 'Groceries': 600.0},
          'member_paid': {'Amit': 9000.0, 'Rahul': 600.0},
          'summary_text': 'Two expenses recorded in December.',
          'provider': 'rules',
        }, 200);
      }
      if (options.path == '/users/search') {
        return _json([], 200);
      }
      return _json({}, 404);
    });
    return client;
  }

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

  for (final size in [const Size(320, 640), const Size(390, 844), const Size(800, 1200)]) {
    testWidgets(
      'RoomDetailScreen + FloatingRoomNav + AiChatScreen render cleanly at ${size.width.toInt()}x${size.height.toInt()}',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        Get.put(buildMockApi());
        Get.put(OfflineSyncService(enablePlatformListeners: false));
        Get.put(SettingsController());
        Get.put(AuthController());
        Get.put(RoomController());
        Get.put(ExpenseController());

        await tester.pumpWidget(const GetMaterialApp(home: RoomDetailScreen(roomId: 10)));
        await tester.pumpAndSettle();

        // All 4 nav icons must be present in FloatingRoomNav; only 'Expenses' text is shown
        expect(find.byType(FloatingRoomNav), findsOneWidget);
        expect(find.text('Expenses'), findsOneWidget);
        expect(find.text('Balances'), findsNothing);
        expect(find.text('Roommates'), findsNothing);
        expect(find.text('Settlements'), findsNothing);

        // Slide horizontally across FloatingRoomNav from left toward right -> navigates across tabs
        final navRect = tester.getRect(find.byType(FloatingRoomNav));
        await tester.dragFrom(
          Offset(navRect.left + 20, navRect.center.dy),
          Offset(navRect.width * 0.82, 0),
        );
        await tester.pumpAndSettle();
        expect(find.text('Settlements'), findsOneWidget);
        expect(find.text('Expenses'), findsNothing);

        // Tap each tab icon and verify zero overflow/exceptions
        await tester.tap(find.byTooltip('Roommates'));
        await tester.pumpAndSettle();
        expect(find.text('Roommates'), findsOneWidget);

        await tester.tap(find.byTooltip('Balances'));
        await tester.pumpAndSettle();
        expect(find.text('Balances'), findsOneWidget);

        await tester.tap(find.byTooltip('Expenses'));
        await tester.pumpAndSettle();
        expect(find.text('Expenses'), findsOneWidget);
        expect(find.text('Monthly Rent'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Now render AiChatScreen at this same viewport and verify Markdown decode
        await tester.pumpWidget(const GetMaterialApp(home: AiChatScreen()));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).last, 'Financial summary');
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        expect(find.textContaining('Financial Summary'), findsOneWidget);
        expect(find.text('Copy CSV'), findsOneWidget);
        expect(find.text('Copy Reminder'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('HomeScreen renders cleanly without overflow', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    Get.put(buildMockApi());
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(SettingsController());
    Get.put(AuthController());
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Flat 402'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('All app screens and confirmation flows render cleanly', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });

    Get.put(buildMockApi());
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(SettingsController());
    Get.put(AuthController());
    Get.put(NotificationService(enablePlatformNotifications: false));
    final roomCtrl = Get.put(RoomController());
    Get.put(ExpenseController());
    await tester.runAsync(() async {
      await roomCtrl.fetchRooms();
      await roomCtrl.fetchRoomDetails(10);
    });

    for (final widget in <Widget>[
      const AddExpenseScreen(roomId: 10),
      const MonthlySummaryScreen(),
      const RemindersScreen(),
      const ExportDataScreen(),
      const InviteRoommatesScreen(),
      const HelpCenterScreen(),
      const SettingsScreen(),
      const NotificationCenterScreen(),
      const LoginScreen(),
      const RegisterScreen(),
    ]) {
      await tester.pumpWidget(GetMaterialApp(home: widget));
      await tester.pumpAndSettle();
      expect(
        tester.takeException(),
        isNull,
        reason: 'Overflow or exception while rendering ${widget.runtimeType}',
      );
    }

    // Verify AiChatScreen confirmation card flow
    await tester.pumpWidget(const GetMaterialApp(home: AiChatScreen()));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).last,
      'Delete last transaction',
    );
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Confirm'), findsOneWidget);
    expect(find.text('Cancel'), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
