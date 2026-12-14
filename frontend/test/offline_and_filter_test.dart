import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:roomie_split/controllers/auth_controller.dart';
import 'package:roomie_split/controllers/expense_controller.dart';
import 'package:roomie_split/controllers/room_controller.dart';
import 'package:roomie_split/core/api_client.dart';
import 'package:roomie_split/models/expense.dart';
import 'package:roomie_split/models/expense_filter.dart';
import 'package:roomie_split/models/user.dart';
import 'package:roomie_split/screens/room/room_detail_screen.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
import 'package:roomie_split/widgets/offline_sync_banner.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHttpClientAdapter implements HttpClientAdapter {
  Future<ResponseBody> Function(RequestOptions options) handler;

  _FakeHttpClientAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }
}

ResponseBody _jsonResponse(Object data, int statusCode) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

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

  List<Expense> buildSampleExpenses() {
    return [
      Expense(
        id: 1,
        roomId: 10,
        title: 'Milk & Bread',
        description: 'Morning breakfast',
        amount: 120,
        category: 'Groceries',
        expenseDate: DateTime(2026, 12, 5),
        paidById: 1,
        paidBy: amit,
        createdAt: DateTime(2026, 12, 5, 9),
        splits: [
          ExpenseSplit(id: 1, userId: 1, user: amit, shareAmount: 60),
          ExpenseSplit(id: 2, userId: 2, user: rahul, shareAmount: 60),
        ],
      ),
      Expense(
        id: 2,
        roomId: 10,
        title: 'Electricity Bill',
        description: 'November power bill',
        amount: 1450,
        category: 'Utilities',
        expenseDate: DateTime(2026, 11, 28),
        paidById: 2,
        paidBy: rahul,
        createdAt: DateTime(2026, 11, 28, 18),
        splits: [
          ExpenseSplit(id: 3, userId: 1, user: amit, shareAmount: 725),
          ExpenseSplit(id: 4, userId: 2, user: rahul, shareAmount: 725),
        ],
      ),
      Expense(
        id: 3,
        roomId: 10,
        title: 'Pizza Night',
        description: 'Dominos',
        amount: 600,
        category: 'Food & Dining',
        expenseDate: DateTime(2026, 12, 3),
        paidById: 2,
        paidBy: rahul,
        createdAt: DateTime(2026, 12, 3, 21),
        splits: [
          ExpenseSplit(id: 5, userId: 2, user: rahul, shareAmount: 600),
        ],
      ),
      Expense(
        id: -100,
        roomId: 10,
        title: 'Offline Tomatoes',
        amount: 80,
        category: 'Vegetables',
        expenseDate: DateTime(2026, 12, 5),
        paidById: 1,
        paidBy: amit,
        createdAt: DateTime(2026, 12, 5, 11),
        isPendingSync: true,
        localId: 'local_100',
        splits: [
          ExpenseSplit(id: -1, userId: 1, user: amit, shareAmount: 40),
          ExpenseSplit(id: -2, userId: 2, user: rahul, shareAmount: 40),
        ],
      ),
    ];
  }

  group('ExpenseFilterState', () {
    test('searches across title, description, payer, category, and amount', () {
      final list = buildSampleExpenses();

      expect(
        const ExpenseFilterState(searchQuery: 'dominos')
            .apply(list)
            .map((e) => e.id),
        [3],
      );
      expect(
        const ExpenseFilterState(searchQuery: 'rahul')
            .apply(list)
            .map((e) => e.id),
        [-100, 1, 3, 2], // Newest first; Amit's splits also include Rahul
      );
      expect(
        const ExpenseFilterState(searchQuery: '1450')
            .apply(list)
            .map((e) => e.id),
        [2],
      );
    });

    test('filters by category, payer, involvement, amount, and date', () {
      final list = buildSampleExpenses();
      final now = DateTime(2026, 12, 5, 15);

      expect(
        const ExpenseFilterState(category: 'Utilities')
            .apply(list, nowOverride: now)
            .map((e) => e.id),
        [2],
      );

      expect(
        const ExpenseFilterState(involvement: ExpenseInvolvementFilter.paidByMe)
            .apply(list, currentUserId: 1, nowOverride: now)
            .map((e) => e.id),
        [-100, 1],
      );

      expect(
        const ExpenseFilterState(
              involvement: ExpenseInvolvementFilter.pendingSync,
            )
            .apply(list, currentUserId: 1, nowOverride: now)
            .map((e) => e.id),
        [-100],
      );

      expect(
        const ExpenseFilterState(minAmount: 500, maxAmount: 1000)
            .apply(list, nowOverride: now)
            .map((e) => e.id),
        [3],
      );

      expect(
        const ExpenseFilterState(datePreset: ExpenseDatePreset.today)
            .apply(list, nowOverride: now)
            .map((e) => e.id),
        [-100, 1],
      );

      expect(
        const ExpenseFilterState(datePreset: ExpenseDatePreset.lastMonth)
            .apply(list, nowOverride: now)
            .map((e) => e.id),
        [2],
      );

      expect(
        ExpenseFilterState(
              datePreset: ExpenseDatePreset.custom,
              customDateRange: DateTimeRange(
                start: DateTime(2026, 12, 1),
                end: DateTime(2026, 12, 4),
              ),
            )
            .apply(list, nowOverride: now)
            .map((e) => e.id),
        [3],
      );
    });

    test('sorts expenses by amount and title', () {
      final list = buildSampleExpenses();

      expect(
        const ExpenseFilterState(sortOption: ExpenseSortOption.highestAmount)
            .apply(list)
            .map((e) => e.id),
        [2, 3, 1, -100],
      );
      expect(
        const ExpenseFilterState(sortOption: ExpenseSortOption.lowestAmount)
            .apply(list)
            .map((e) => e.id),
        [-100, 1, 3, 2],
      );
      expect(
        const ExpenseFilterState(sortOption: ExpenseSortOption.titleAZ)
            .apply(list)
            .map((e) => e.title),
        ['Electricity Bill', 'Milk & Bread', 'Offline Tomatoes', 'Pizza Night'],
      );
    });
  });

  group('Offline expense queueing & auto-sync', () {
    setUp(() {
      Get.reset();
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      Get.reset();
    });

    test(
      'saves expense locally when offline and uploads automatically when online',
      () async {
        var serverOnline = false;
        final serverExpenses = <Map<String, dynamic>>[];

        final apiClient = ApiClient();
        apiClient.dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
          if (!serverOnline) {
            throw DioException(
              requestOptions: options,
              type: DioExceptionType.connectionError,
              message: 'No internet',
            );
          }

          if (options.method == 'POST' && options.path == '/rooms/10/expenses') {
            final body = options.data as Map<String, dynamic>;
            final created = {
              'id': 501,
              'room_id': 10,
              'title': body['title'],
              'description': body['description'],
              'amount': body['amount'],
              'category': body['category'],
              'expense_date': body['expense_date'],
              'paid_by_id': 1,
              'paid_by': amit.toJson(),
              'created_at': DateTime(2026, 12, 5, 12).toIso8601String(),
              'splits': [
                {
                  'id': 900,
                  'user_id': 1,
                  'user': amit.toJson(),
                  'share_amount': body['amount'],
                },
              ],
            };
            serverExpenses.add(created);
            return _jsonResponse(created, 201);
          }

          if (options.method == 'GET' && options.path == '/rooms/10/expenses') {
            return _jsonResponse(serverExpenses, 200);
          }

          if (options.method == 'GET' && options.path == '/rooms/10/balances') {
            return _jsonResponse({
              'room_id': 10,
              'total_room_expenses': 150.0,
              'member_balances': [
                {
                  'user_id': 1,
                  'user': amit.toJson(),
                  'total_paid': 150.0,
                  'total_share': 150.0,
                  'net_balance': 0.0,
                },
              ],
              'suggested_settlements': [],
            }, 200);
          }

          return _jsonResponse({}, 404);
        });

        Get.put(apiClient);
        final sync = Get.put(
          OfflineSyncService(enablePlatformListeners: false),
        );
        Get.put(RoomController());
        final expCtrl = Get.put(ExpenseController());

        // Add expense while offline
        sync.markOffline();
        final saved = await expCtrl.addExpense(
          roomId: 10,
          title: 'Fresh Milk',
          amount: 150,
          category: 'Groceries',
          expenseDate: DateTime(2026, 12, 5),
          description: '2 packets',
        );

        expect(saved, isTrue);
        expect(expCtrl.lastSavedOffline.value, isTrue);
        expect(sync.pendingCount.value, 1);
        expect(expCtrl.expenses.length, 1);
        expect(expCtrl.expenses.first.isPendingSync, isTrue);
        expect(expCtrl.expenses.first.title, 'Fresh Milk');

        // Also works when editing local offline expense
        final localId = expCtrl.expenses.first.localId!;
        await expCtrl.updatePendingExpense(
          localId: localId,
          title: 'Fresh Milk & Curd',
          amount: 150,
          category: 'Groceries',
          expenseDate: DateTime(2026, 12, 5),
        );
        expect(expCtrl.expenses.first.title, 'Fresh Milk & Curd');

        // Come back online -> triggers onBecameOnline -> uploads queued expense!
        serverOnline = true;
        await expCtrl.fetchExpenses(10);

        expect(sync.pendingCount.value, 0);
        expect(serverExpenses.length, 1);
        expect(serverExpenses.first['title'], 'Fresh Milk & Curd');
        expect(expCtrl.expenses.length, 1);
        expect(expCtrl.expenses.first.isPendingSync, isFalse);
        expect(expCtrl.expenses.first.id, 501);
      },
    );

    test(
      'does not queue offline on 4xx server validation error',
      () async {
        final apiClient = ApiClient();
        apiClient.dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.badResponse,
            response: Response(
              requestOptions: options,
              statusCode: 403,
              data: {'detail': 'Not a member'},
            ),
          );
        });

        Get.put(apiClient);
        final sync = Get.put(
          OfflineSyncService(enablePlatformListeners: false),
        );
        final expCtrl = Get.put(ExpenseController());

        final saved = await expCtrl.addExpense(
          roomId: 10,
          title: 'Invalid',
          amount: 50,
          category: 'Groceries',
          expenseDate: DateTime(2026, 12, 5),
        );

        expect(saved, isFalse);
        expect(expCtrl.errorMessage, 'Not a member');
        expect(sync.pendingCount.value, 0);
      },
    );

    testWidgets('OfflineSyncBanner displays offline and pending sync status', (
      tester,
    ) async {
      final sync = Get.put(OfflineSyncService(enablePlatformListeners: false));
      await sync.refreshPendingCount();
      sync.isOnline.value = false;
      sync.pendingCount.value = 2;

      await tester.pumpWidget(
        const GetMaterialApp(
          home: Scaffold(body: OfflineSyncBanner()),
        ),
      );
      await tester.pump();

      expect(find.text('You are offline'), findsOneWidget);
      expect(
        find.text(
          '2 expenses saved locally • Will auto-upload when online',
        ),
        findsOneWidget,
      );

      sync.isOnline.value = true;
      await tester.pump();

      expect(find.text('2 offline expenses waiting to upload'), findsOneWidget);
      expect(find.text('Sync Now'), findsOneWidget);
    });

    testWidgets('RoomDetailScreen searches and filters expenses', (
      tester,
    ) async {
      final apiClient = ApiClient();
      apiClient.dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
        if (options.path == '/rooms/10') {
          return _jsonResponse({
            'id': 10,
            'name': 'Flat 402',
            'description': 'Test flat',
            'room_code': 'AB12CD34',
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
          return _jsonResponse([
            {
              'id': 1,
              'room_id': 10,
              'title': 'Milk & Bread',
              'description': 'Morning',
              'amount': 120.0,
              'category': 'Groceries',
              'expense_date': '2026-12-05',
              'paid_by_id': 1,
              'paid_by': amit.toJson(),
              'created_at': '2026-12-05T09:00:00',
              'splits': [
                {
                  'id': 1,
                  'user_id': 1,
                  'user': amit.toJson(),
                  'share_amount': 60.0,
                },
                {
                  'id': 2,
                  'user_id': 2,
                  'user': rahul.toJson(),
                  'share_amount': 60.0,
                },
              ],
            },
            {
              'id': 2,
              'room_id': 10,
              'title': 'WiFi Bill',
              'description': 'Airtel fiber',
              'amount': 999.0,
              'category': 'Utilities',
              'expense_date': '2026-12-04',
              'paid_by_id': 2,
              'paid_by': rahul.toJson(),
              'created_at': '2026-12-04T12:00:00',
              'splits': [
                {
                  'id': 3,
                  'user_id': 1,
                  'user': amit.toJson(),
                  'share_amount': 499.5,
                },
                {
                  'id': 4,
                  'user_id': 2,
                  'user': rahul.toJson(),
                  'share_amount': 499.5,
                },
              ],
            },
          ], 200);
        }
        if (options.path == '/rooms/10/balances') {
          return _jsonResponse({
            'room_id': 10,
            'total_room_expenses': 1119.0,
            'member_balances': [
              {
                'user_id': 1,
                'user': amit.toJson(),
                'total_paid': 120.0,
                'total_share': 559.5,
                'net_balance': -439.5,
              },
              {
                'user_id': 2,
                'user': rahul.toJson(),
                'total_paid': 999.0,
                'total_share': 559.5,
                'net_balance': 439.5,
              },
            ],
            'suggested_settlements': [],
          }, 200);
        }
        if (options.path == '/rooms/10/settlements') {
          return _jsonResponse([], 200);
        }
        return _jsonResponse({}, 404);
      });

      Get.put(apiClient);
      Get.put(OfflineSyncService(enablePlatformListeners: false));
      Get.put(AuthController());
      Get.put(RoomController());
      Get.put(ExpenseController());

      await tester.pumpWidget(
        const GetMaterialApp(home: RoomDetailScreen(roomId: 10)),
      );
      await tester.pumpAndSettle();

      expect(find.text('Milk & Bread'), findsOneWidget);
      expect(find.text('WiFi Bill'), findsOneWidget);

      // Search for 'WiFi'
      await tester.enterText(find.byType(TextField).first, 'WiFi');
      await tester.pump();

      expect(find.text('WiFi Bill'), findsOneWidget);
      expect(find.text('Milk & Bread'), findsNothing);
      expect(find.text('Showing 1 of 2 • ₹999'), findsOneWidget);

      // Clear search
      await tester.tap(find.text('Clear'));
      await tester.pump();

      expect(find.text('Milk & Bread'), findsOneWidget);
      expect(find.text('WiFi Bill'), findsOneWidget);

      // Verify floating slidable bottom nav: all 4 icons visible, only active tab shows text
      expect(find.text('Expenses'), findsOneWidget);
      expect(find.text('Balances'), findsNothing);
      expect(find.text('Roommates'), findsNothing);
      expect(find.text('Settlements'), findsNothing);

      // Tap Balances icon in floating nav -> switches tab & shows only Balances text
      await tester.tap(find.byIcon(Icons.calculate_outlined));
      await tester.pumpAndSettle();

      expect(find.text('Balances'), findsOneWidget);
      expect(find.text('Expenses'), findsNothing);

      // Slide horizontally on the floating bottom nav bar -> switches to Settlements
      final navFinder = find.byTooltip('Settlements');
      final navBox = tester.getRect(find.byType(BottomNavigationBar).evaluate().isNotEmpty
          ? find.byType(BottomNavigationBar)
          : find.byTooltip('Expenses'));
      expect(navFinder, findsOneWidget);
      await tester.dragFrom(
        navBox.center,
        const Offset(240, 0),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
    });

    test('RoomController filters and sorts rooms by search query and creator', () async {
      final apiClient = ApiClient();
      apiClient.dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
        if (options.path == '/rooms') {
          return _jsonResponse([
            {
              'id': 1,
              'name': 'Green Villa',
              'description': 'Near park',
              'room_code': 'GRN111',
              'created_by_id': 1,
              'total_members': 3,
              'my_status': 'ACCEPTED',
            },
            {
              'id': 2,
              'name': 'Alpha Hostel',
              'description': 'Downtown',
              'room_code': 'ALP222',
              'created_by_id': 2,
              'total_members': 5,
              'my_status': 'ACCEPTED',
            },
          ], 200);
        }
        return _jsonResponse({}, 404);
      });

      Get.put(apiClient);
      Get.put(OfflineSyncService(enablePlatformListeners: false));
      final roomCtrl = Get.put(RoomController());

      await roomCtrl.fetchRooms();
      expect(roomCtrl.rooms.length, 2);

      roomCtrl.searchQuery.value = 'alp222';
      expect(roomCtrl.filteredRooms().map((r) => r.name), ['Alpha Hostel']);

      roomCtrl.searchQuery.value = '';
      roomCtrl.onlyCreatedByMe.value = true;
      expect(roomCtrl.filteredRooms(currentUserId: 1).map((r) => r.id), [1]);

      roomCtrl.onlyCreatedByMe.value = false;
      roomCtrl.sortOption.value = RoomSortOption.mostMembers;
      expect(roomCtrl.filteredRooms().map((r) => r.id), [2, 1]);
    });

    test('markOnline triggers automatic upload of offline queued expenses', () async {
      var serverOnline = false;
      var uploadedCount = 0;

      final apiClient = ApiClient();
      apiClient.dio.httpClientAdapter = _FakeHttpClientAdapter((options) async {
        if (!serverOnline) {
          throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
          );
        }
        if (options.method == 'POST' && options.path == '/rooms/10/expenses') {
          uploadedCount++;
          final body = options.data as Map<String, dynamic>;
          return _jsonResponse({
            'id': 700 + uploadedCount,
            'room_id': 10,
            'title': body['title'],
            'amount': body['amount'],
            'category': body['category'],
            'expense_date': body['expense_date'],
            'paid_by_id': 1,
            'paid_by': amit.toJson(),
            'created_at': DateTime(2026, 12, 5, 14).toIso8601String(),
            'splits': [],
          }, 201);
        }
        return _jsonResponse({}, 404);
      });

      Get.put(apiClient);
      final sync = Get.put(OfflineSyncService(enablePlatformListeners: false));
      Get.put(RoomController());
      final expCtrl = Get.put(ExpenseController());

      sync.markOffline();
      await expCtrl.addExpense(
        roomId: 10,
        title: 'Offline Coffee',
        amount: 90,
        category: 'Snacks',
        expenseDate: DateTime(2026, 12, 5),
      );
      expect(sync.pendingCount.value, 1);
      expect(uploadedCount, 0);

      // Simulate connectivity returning online -> fires onBecameOnline callback
      serverOnline = true;
      sync.markOnline();
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(uploadedCount, 1);
      expect(sync.pendingCount.value, 0);
    });
  });
}
