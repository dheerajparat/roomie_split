import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:roomie_split/utils/upi_helper.dart';
import 'package:roomie_split/controllers/auth_controller.dart';
import 'package:roomie_split/controllers/expense_controller.dart';
import 'package:roomie_split/controllers/room_controller.dart';
import 'package:roomie_split/controllers/settings_controller.dart';
import 'package:roomie_split/controllers/working_pile_controller.dart';
import 'package:roomie_split/core/api_client.dart';
import 'package:roomie_split/models/balance.dart';
import 'package:roomie_split/models/expense.dart';
import 'package:roomie_split/models/room.dart';
import 'package:roomie_split/models/user.dart';
import 'package:roomie_split/screens/apps/ai_chat_screen.dart';
import 'package:roomie_split/screens/notifications/notification_center_screen.dart';
import 'package:roomie_split/services/local_ai_assistant.dart';
import 'package:roomie_split/services/notification_service.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
import 'package:roomie_split/services/receipt_analyzer_service.dart';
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

  test('LocalAiAssistant answers questions and parses Hinglish expenses', () {
    final now = DateTime.now();
    final expenses = [
      Expense(
        id: 1,
        roomId: 10,
        title: 'Blinkit',
        amount: 450,
        category: 'Groceries',
        expenseDate: now,
        paidById: 1,
        paidBy: amit,
        createdAt: now,
      ),
    ];
    final balances = BalanceSummary(
      roomId: 10,
      totalRoomExpenses: 450,
      memberBalances: [
        MemberBalance(
          userId: 1,
          user: amit,
          totalPaid: 450,
          totalShare: 225,
          netBalance: 225,
        ),
        MemberBalance(
          userId: 2,
          user: rahul,
          totalPaid: 0,
          totalShare: 225,
          netBalance: -225,
        ),
      ],
      suggestedSettlements: [
        DebtTransaction(fromUser: rahul, toUser: amit, amount: 225),
      ],
    );

    final oweAns = LocalAiAssistant.respond(
      message: 'Who owes whom?',
      language: 'auto',
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(oweAns.intent, 'answer');
    expect(oweAns.reply, contains('Rahul Verma → Amit Sharma: ₹225.00'));

    final addAns = LocalAiAssistant.respond(
      message: 'sabzi 120 today',
      language: 'hinglish',
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(addAns.intent, 'create_expense');
    expect(addAns.draft?.amount, 120);
    expect(addAns.draft?.category, 'Vegetables');
  });

  test('ReceiptAnalyzerService parses conversational Hinglish text', () {
    final parsed = ReceiptAnalyzerService.parseReceiptText('doodh 60 today');
    expect(parsed.amount, 60);
    expect(parsed.category, 'Groceries');
    expect(parsed.expenseDate, isNotNull);
  });

  test('NotificationService tracks invites, settlements, and read state', () async {
    Get.put(SettingsController());
    final svc = Get.put(
      NotificationService(enablePlatformNotifications: false),
    );
    await svc.syncFromRoomAlerts(
      invitations: [
        RoomInvitation(
          membershipId: 5,
          roomId: 10,
          roomName: 'Flat 402',
          invitedBy: rahul,
          createdAt: DateTime(2026, 12, 6),
        ),
      ],
      settlements: [
        SettlementNotification(
          settlementId: 8,
          roomId: 10,
          roomName: 'Flat 402',
          payer: rahul,
          amount: 300,
          settledAt: DateTime(2026, 12, 6),
        ),
      ],
    );

    expect(svc.notifications.length, 2);
    expect(svc.unreadCount, 2);

    await svc.markRead('invite_5');
    expect(svc.unreadCount, 1);

    await svc.markAllRead();
    expect(svc.unreadCount, 0);
  });

  test('WorkingPileController preserves explicit Clear on a workday', () async {
    final ctrl = Get.put(WorkingPileController());
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final monday = DateTime(2026, 12, 7);
    final beforeRev = ctrl.revision.value;
    await ctrl.saveAttendance(
      date: monday,
      status: WorkStatus.none,
      otHours: 0,
      note: '',
    );
    expect(ctrl.revision.value, greaterThan(beforeRev));
    expect(ctrl.statusFor(monday), WorkStatus.none);

    await ctrl.reload();
    expect(ctrl.statusFor(monday), WorkStatus.none);
  });

  testWidgets('NotificationCenterScreen renders alerts and allows marking read', (
    tester,
  ) async {
    Get.put(ApiClient());
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(SettingsController());
    Get.put(AuthController());
    Get.put(RoomController());
    final svc = Get.put(
      NotificationService(enablePlatformNotifications: false),
    );
    await svc.notifyOfflineSynced(2);

    await tester.pumpWidget(
      const GetMaterialApp(home: NotificationCenterScreen()),
    );
    await tester.pumpAndSettle();

    expect(find.text('Offline expenses synced'), findsOneWidget);
    expect(find.text('Mark all read'), findsOneWidget);

    await tester.tap(find.text('Mark all read'));
    await tester.pump();
    expect(svc.unreadCount, 0);
  });

  testWidgets('AiChatScreen handles quick prompts and local fallback cleanly', (
    tester,
  ) async {
    final apiClient = ApiClient();
    apiClient.dio.httpClientAdapter = _MockAdapter((options) async {
      if (options.path == '/rooms') {
        return _json([
          {
            'id': 10,
            'name': 'Flat 402',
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
          'created_by_id': 1,
          'total_members': 2,
          'my_status': 'ACCEPTED',
          'memberships': [
            {
              'id': 1,
              'user_id': 1,
              'user': amit.toJson(),
              'status': 'ACCEPTED',
            },
            {
              'id': 2,
              'user_id': 2,
              'user': rahul.toJson(),
              'status': 'ACCEPTED',
            },
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/expenses') {
        return _json([
          {
            'id': 1,
            'room_id': 10,
            'title': 'Milk',
            'amount': 120.0,
            'category': 'Groceries',
            'expense_date': '2026-12-06',
            'paid_by_id': 1,
            'paid_by': amit.toJson(),
            'created_at': '2026-12-06T09:00:00',
            'splits': [],
          },
        ], 200);
      }
      if (options.path == '/rooms/10/balances') {
        return _json({
          'room_id': 10,
          'total_room_expenses': 120.0,
          'member_balances': [
            {
              'user_id': 1,
              'user': amit.toJson(),
              'total_paid': 120.0,
              'total_share': 60.0,
              'net_balance': 60.0,
            },
            {
              'user_id': 2,
              'user': rahul.toJson(),
              'total_paid': 0.0,
              'total_share': 60.0,
              'net_balance': -60.0,
            },
          ],
          'suggested_settlements': [
            {
              'from_user': rahul.toJson(),
              'to_user': amit.toJson(),
              'amount': 60.0,
            },
          ],
        }, 200);
      }
      if (options.path == '/ai/chat') {
        // Simulate unconfigured backend returning generic stub
        return _json({
          'reply':
              "Please share the expense name and amount, for example: 'Blinkit ₹450 today'.",
          'intent': 'needs_details',
          'missing_fields': ['title', 'amount'],
          'provider': 'rules',
        }, 200);
      }
      return _json({}, 404);
    });

    Get.put(apiClient);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(AuthController());
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: AiChatScreen()));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Who owes whom?'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      find.textContaining('Rahul Verma → Amit Sharma: ₹60.00'),
      findsOneWidget,
    );
  });

  test('LocalAiAssistant detects exclusions, only-subsets, and follow-up edits', () {
    final dheeraj = User(
      id: 3,
      email: 'dheeraj@example.com',
      username: 'dheeraj',
      fullName: 'Dheeraj Parat',
    );
    final room = Room(
      id: 10,
      name: 'Flat 402',
      createdById: 1,
      memberships: [
        RoomMembership(id: 1, userId: 1, user: amit, status: 'ACCEPTED'),
        RoomMembership(id: 2, userId: 2, user: rahul, status: 'ACCEPTED'),
        RoomMembership(id: 3, userId: 3, user: dheeraj, status: 'ACCEPTED'),
      ],
    );

    // 1. Exclusion: "bas rahul ko chhor ke sabke liye"
    final exclRes = LocalAiAssistant.respond(
      message: 'kal raat maine 600 ka khana mangwaya tha sabke liye bas rahul ko chhor ke',
      language: 'hinglish',
      room: room,
      expenses: const [],
      currentUserId: 3,
    );
    expect(exclRes.intent, 'create_expense');
    expect(exclRes.draft?.amount, 600);
    expect(exclRes.draft?.paidById, 3);
    expect(exclRes.draft?.splitUserIds, containsAll([1, 3]));
    expect(exclRes.draft?.splitUserIds, isNot(contains(2)));

    // 2. Inclusion: "bas mere aur rahul ke liye"
    final inclRes = LocalAiAssistant.respond(
      message: 'swiggy se 450 ka pizza order kiya bas mere aur rahul ke liye',
      language: 'hinglish',
      room: room,
      expenses: const [],
      currentUserId: 3,
    );
    expect(inclRes.intent, 'create_expense');
    expect(inclRes.draft?.amount, 450);
    expect(inclRes.draft?.splitUserIds, unorderedEquals([2, 3]));

    // 3. Follow-up edit: change amount on pending draft
    final followEdit = LocalAiAssistant.respond(
      message: 'amount 500 kar do',
      language: 'hinglish',
      room: room,
      expenses: const [],
      currentUserId: 3,
      pendingDraft: inclRes.draft,
    );
    expect(followEdit.intent, 'create_expense');
    expect(followEdit.draft?.amount, 500);
    expect(followEdit.draft?.splitUserIds, unorderedEquals([2, 3]));
  });

  test('UpiHelper validates VPA handles and builds exact QR payment URI', () {
    final valid = UpiHelper.validateUpiId('dheeraj@okicici');
    expect(valid.valid, isTrue);
    expect(valid.verified, isTrue);
    expect(valid.pspName, contains('ICICI'));

    final bad = UpiHelper.validateUpiId('not a upi id');
    expect(bad.valid, isFalse);

    final uri = UpiHelper.buildUpiPayUri(
      upiId: 'dheeraj@okicici',
      payeeName: 'Dheeraj   Parat',
      amount: 345.5,
      note: 'Rent & WiFi split',
    );
    final raw = uri.toString();
    expect(uri.scheme, 'upi');
    expect(uri.host, 'pay');
    expect(raw, contains('pa=dheeraj@okicici'));
    expect(raw, contains('pn=Dheeraj%20Parat'));
    expect(raw, contains('tn=Rent%20%26%20WiFi%20split'));
    expect(raw, isNot(contains('%40')));
    expect(raw, isNot(contains('+')));
    expect(uri.queryParameters['pa'], 'dheeraj@okicici');
    expect(uri.queryParameters['pn'], 'Dheeraj Parat');
    expect(uri.queryParameters['am'], '345.50');
    expect(uri.queryParameters['cu'], 'INR');
    expect(uri.queryParameters['tn'], 'Rent & WiFi split');
  });

  testWidgets('AiChatScreen Edit Draft dialog shows Split With and cancels cleanly without error', (tester) async {
    final apiClient = ApiClient();
    apiClient.dio.httpClientAdapter = _MockAdapter((options) async {
      if (options.path == '/rooms') {
        return _json([
          {
            'id': 10,
            'name': 'Flat 402',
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
          'created_by_id': 1,
          'total_members': 2,
          'my_status': 'ACCEPTED',
          'memberships': [
            {'id': 1, 'user_id': 1, 'user': amit.toJson(), 'status': 'ACCEPTED'},
            {'id': 2, 'user_id': 2, 'user': rahul.toJson(), 'status': 'ACCEPTED'},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/expenses' || options.path == '/rooms/10/balances') {
        if (options.path.endsWith('/balances')) {
          return _json({
            'room_id': 10,
            'total_room_expenses': 0.0,
            'member_balances': [],
            'suggested_settlements': [],
          }, 200);
        }
        return _json([], 200);
      }
      if (options.path == '/ai/chat') {
        return _json({
          'reply': 'Prepared draft',
          'intent': 'create_expense',
          'missing_fields': [],
          'draft': {
            'title': 'Pizza',
            'amount': 400.0,
            'category': 'Food & Dining',
            'paid_by_id': 1,
            'paid_by_name': 'Amit Sharma',
            'split_user_ids': [1, 2],
            'split_with_names': ['Amit Sharma', 'Rahul Verma'],
          },
          'provider': 'rules',
        }, 200);
      }
      return _json({}, 404);
    });

    Get.put(apiClient);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(AuthController());
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: AiChatScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'Pizza 400');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    // Open Edit Draft dialog and verify Split With section is visible
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    expect(find.text('Edit Expense Draft'), findsOneWidget);
    expect(find.text('Split With'), findsOneWidget);

    // Focus a TextField, then tap Cancel -> must close with zero controller errors
    await tester.tap(find.widgetWithText(TextField, 'Title'));
    await tester.pump();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.text('Edit Expense Draft'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('LocalAiAssistant supports split math, simulations, budgets, diagnostics, and exports', () {
    final now = DateTime.now();
    final room = Room(
      id: 10,
      name: 'Flat 402',
      createdById: 1,
      monthlyBudget: 15000,
      memberships: [
        RoomMembership(id: 1, userId: 1, user: amit, status: 'ACCEPTED'),
        RoomMembership(id: 2, userId: 2, user: rahul, status: 'ACCEPTED'),
      ],
    );
    final expenses = [
      Expense(
        id: 1,
        roomId: 10,
        title: 'Monthly Rent',
        amount: 9000,
        category: 'Rent',
        expenseDate: now,
        paidById: 1,
        paidBy: amit,
        createdAt: now,
      ),
      Expense(
        id: 2,
        roomId: 10,
        title: 'Blinkit',
        amount: 500,
        category: 'Groceries',
        expenseDate: now,
        paidById: 1,
        paidBy: amit,
        createdAt: now,
      ),
      Expense(
        id: 3,
        roomId: 10,
        title: 'Blinkit',
        amount: 500,
        category: 'Groceries',
        expenseDate: now,
        paidById: 1,
        paidBy: amit,
        createdAt: now,
      ),
    ];
    final balances = BalanceSummary(
      roomId: 10,
      totalRoomExpenses: 10000,
      memberBalances: [
        MemberBalance(
          userId: 1,
          user: amit,
          totalPaid: 10000,
          totalShare: 5000,
          netBalance: 5000,
        ),
        MemberBalance(
          userId: 2,
          user: rahul,
          totalPaid: 0,
          totalShare: 5000,
          netBalance: -5000,
        ),
      ],
      suggestedSettlements: [
        DebtTransaction(fromUser: rahul, toUser: amit, amount: 5000),
      ],
    );

    // 4-digit receipt text parsing
    final fourDigit = ReceiptAnalyzerService.parseReceiptText(
      'Mere ₹1200 rent expense ko 3 logon mein split karo.',
    );
    expect(fourDigit.amount, 1200.0);
    expect(fourDigit.category, 'Rent');

    // Weighted split calculator
    final weighted = LocalAiAssistant.respond(
      message: '₹2000 ka bill 4 logon mein split karo, ek person ka double share',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(weighted.reply, contains('800.00'));
    expect(weighted.reply, contains('400.00'));

    // What-if payment simulation
    final whatIf = LocalAiAssistant.respond(
      message: 'Agar main Rahul ko ₹500 de doon toh mera balance kya hoga?',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(whatIf.reply, contains('5500.00'));

    // Budget query
    final budgetRes = LocalAiAssistant.respond(
      message: 'Is month ka total budget kitna hai?',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(budgetRes.reply, contains('15000'));

    // Daily savings projection
    final saveRes = LocalAiAssistant.respond(
      message: 'Agar hum daily ₹50 save karein toh yearly savings kitni hogi?',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(saveRes.reply, contains('18250'));

    // Duplicate detection & Financial health report
    final dupRes = LocalAiAssistant.respond(
      message: 'Duplicate transactions identify karo.',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(dupRes.reply, contains('Blinkit'));

    final healthRes = LocalAiAssistant.respond(
      message: 'Hamare group ka complete financial health report banao.',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(healthRes.reply, contains('Financial Health Report'));

    // CSV Export & Payment reminder
    final exportRes = LocalAiAssistant.respond(
      message: 'Is month ke saare expenses export karo.',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(exportRes.exportData, contains('Monthly Rent'));

    final remRes = LocalAiAssistant.respond(
      message: 'Rahul ko pending payment reminder bhejo.',
      language: 'hinglish',
      room: room,
      expenses: expenses,
      balances: balances,
      currentUserId: 1,
    );
    expect(remRes.shareText, contains('Rahul'));
  });

  testWidgets('AiChatScreen renders action confirmation card and CSV copy button', (tester) async {
    final apiClient = ApiClient();
    apiClient.dio.httpClientAdapter = _MockAdapter((options) async {
      if (options.path == '/rooms') {
        return _json([
          {
            'id': 10,
            'name': 'Flat 402',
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
          'created_by_id': 1,
          'total_members': 2,
          'my_status': 'ACCEPTED',
          'memberships': [
            {'id': 1, 'user_id': 1, 'user': amit.toJson(), 'status': 'ACCEPTED'},
            {'id': 2, 'user_id': 2, 'user': rahul.toJson(), 'status': 'ACCEPTED'},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/expenses' || options.path == '/rooms/10/settlements') {
        return _json([], 200);
      }
      if (options.path == '/rooms/10/balances') {
        return _json({
          'room_id': 10,
          'total_room_expenses': 0.0,
          'member_balances': [],
          'suggested_settlements': [],
        }, 200);
      }
      if (options.path == '/ai/chat') {
        final body = options.data as Map<String, dynamic>;
        if (body['confirm'] == true && body['pending_action'] != null) {
          return _json({
            'reply': 'Monthly room budget updated to ₹15,000!',
            'intent': 'action_completed',
            'missing_fields': [],
            'provider': 'rules',
          }, 200);
        }
        return _json({
          'reply': 'Confirm setting Monthly room budget to ₹15,000?',
          'intent': 'confirm_action',
          'missing_fields': [],
          'pending_action': {
            'action_type': 'set_budget',
            'summary': 'Set Monthly room budget to ₹15,000',
            'payload': {'monthly_budget': 15000.0},
          },
          'export_data': 'ID,Date,Title\n1,2026-12-06,Milk',
          'provider': 'rules',
        }, 200);
      }
      return _json({}, 404);
    });

    Get.put(apiClient);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(AuthController());
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: AiChatScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'Monthly budget 15000 set karo');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.text('Set Monthly room budget to ₹15,000'), findsOneWidget);
    expect(find.text('Confirm'), findsOneWidget);
    expect(find.text('Copy CSV'), findsOneWidget);

    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();

    expect(find.text('Monthly room budget updated to ₹15,000!'), findsOneWidget);
    expect(find.text('Confirm'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('AiChatScreen decodes Markdown tables, headings, and code blocks', (tester) async {
    final apiClient = ApiClient();
    apiClient.dio.httpClientAdapter = _MockAdapter((options) async {
      if (options.path == '/rooms') {
        return _json([
          {
            'id': 10,
            'name': 'Flat 402',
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
          'created_by_id': 1,
          'total_members': 2,
          'my_status': 'ACCEPTED',
          'memberships': [
            {'id': 1, 'user_id': 1, 'user': amit.toJson(), 'status': 'ACCEPTED'},
            {'id': 2, 'user_id': 2, 'user': rahul.toJson(), 'status': 'ACCEPTED'},
          ],
        }, 200);
      }
      if (options.path == '/rooms/10/expenses' || options.path == '/rooms/10/settlements') {
        return _json([], 200);
      }
      if (options.path == '/rooms/10/balances') {
        return _json({
          'room_id': 10,
          'total_room_expenses': 0.0,
          'member_balances': [],
          'suggested_settlements': [],
        }, 200);
      }
      if (options.path == '/ai/chat') {
        return _json({
          'reply':
              '### Category Summary\n> **Top Category:** Rent\n\n| Category | Amount |\n| --- | ---: |\n| Rent | ₹9,000 |\n\n```\nDec 2026  ██████████ ₹9,000\n```',
          'intent': 'answer',
          'missing_fields': [],
          'provider': 'gemini',
        }, 200);
      }
      return _json({}, 404);
    });

    Get.put(apiClient);
    Get.put(OfflineSyncService(enablePlatformListeners: false));
    Get.put(AuthController());
    Get.put(RoomController());
    Get.put(ExpenseController());

    await tester.pumpWidget(const GetMaterialApp(home: AiChatScreen()));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).last, 'Monthly expense graph');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();

    expect(find.textContaining('Category Summary'), findsOneWidget);
    expect(find.textContaining('₹9,000'), findsWidgets);
    expect(find.textContaining('██████████'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
