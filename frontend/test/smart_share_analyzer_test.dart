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
import 'package:roomie_split/models/user.dart';
import 'package:roomie_split/services/offline_sync_service.dart';
import 'package:roomie_split/services/receipt_analyzer_service.dart';
import 'package:roomie_split/services/shared_content_service.dart';
import 'package:roomie_split/widgets/smart_share_expense_dialog.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _FakeAdapter(this.handler);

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

  group('ReceiptAnalyzerService.parseReceiptText', () {
    test('extracts merchant, total, date, category, and items from grocery bill', () {
      const text = '''
Blinkit Instant Delivery
Tax Invoice
Order ID: BLK998812
Date: 05 Dec 2026
Milk 60.00
Bread 45.00
Subtotal 460.50
Delivery Fee 25.00
Grand Total: ₹485.50
''';

      final result = ReceiptAnalyzerService.parseReceiptText(text);
      expect(result.title, 'Blinkit');
      expect(result.amount, 485.50);
      expect(result.category, 'Groceries');
      expect(result.expenseDate, DateTime(2026, 12, 5));
      expect(result.missingFields, isEmpty);
      expect(result.description, contains('BLK998812'));
    });

    test('extracts UPI payment screenshot details', () {
      const text = '''
Payment Successful
Paid to Sharma Vegetables
₹240
04/12/2026
UPI Ref: 432198765432
''';

      final result = ReceiptAnalyzerService.parseReceiptText(text);
      expect(result.title, 'Sharma Vegetables');
      expect(result.amount, 240.0);
      expect(result.category, 'Vegetables');
      expect(result.expenseDate, DateTime(2026, 12, 4));
      expect(result.description, contains('432198765432'));
    });

    test('extracts WiFi PDF invoice details', () {
      const text = '''
Airtel Fibernet
Monthly Broadband Bill
Bill Date: 2026-12-01
Net Payable: Rs. 1,199.00
''';

      final result = ReceiptAnalyzerService.parseReceiptText(text);
      expect(result.title, 'Airtel');
      expect(result.amount, 1199.0);
      expect(result.category, 'Utilities');
      expect(result.expenseDate, DateTime(2026, 12, 1));
    });

    test('reports missing fields when values cannot be detected', () {
      const text = 'Swiggy Order Delivered';
      final result = ReceiptAnalyzerService.parseReceiptText(text);

      expect(result.title, 'Swiggy');
      expect(result.category, 'Food & Dining');
      expect(result.amount, isNull);
      expect(result.expenseDate, isNull);
      expect(result.missingFields, containsAll(['Amount', 'Date']));
    });
  });

  group('SharedContentService & SmartShareExpenseDialog', () {
    setUp(() {
      Get.reset();
      SharedPreferences.setMockInitialValues({});
    });

    tearDown(() {
      Get.reset();
    });

    test('SharedContentService queues and pops shared items in order', () {
      final svc = SharedContentService(enablePlatformChannels: false);
      final received = <SharedItem>[];
      svc.onItemsReceived = received.addAll;

      svc.enqueueItems([
        const SharedItem(kind: SharedItemKind.image, fileName: 'bill1.jpg'),
        const SharedItem(kind: SharedItemKind.pdf, fileName: 'bill2.pdf'),
      ]);

      expect(received.length, 2);
      expect(svc.pendingQueue.length, 2);
      expect(svc.popNextItem()?.fileName, 'bill1.jpg');
      expect(svc.popNextItem()?.fileName, 'bill2.pdf');
      expect(svc.popNextItem(), isNull);
    });

    testWidgets(
      'SmartShareExpenseDialog asks missing values manually, saves, and auto-closes',
      (tester) async {
        final amit = User(
          id: 1,
          email: 'amit@example.com',
          username: 'amit',
          fullName: 'Amit Sharma',
        );
        Map<String, dynamic>? postedPayload;

        final apiClient = ApiClient();
        apiClient.dio.httpClientAdapter = _FakeAdapter((options) async {
          if (options.path == '/rooms') {
            return _json([
              {
                'id': 10,
                'name': 'Flat 402',
                'created_by_id': 1,
                'total_members': 1,
                'my_status': 'ACCEPTED',
              },
            ], 200);
          }
          if (options.path == '/rooms/10') {
            return _json({
              'id': 10,
              'name': 'Flat 402',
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
          if (options.method == 'POST' && options.path == '/rooms/10/expenses') {
            postedPayload = options.data as Map<String, dynamic>;
            return _json({
              'id': 888,
              'room_id': 10,
              'title': postedPayload!['title'],
              'amount': postedPayload!['amount'],
              'category': postedPayload!['category'],
              'expense_date': postedPayload!['expense_date'],
              'paid_by_id': 1,
              'paid_by': amit.toJson(),
              'created_at': DateTime(2026, 12, 5, 16).toIso8601String(),
              'splits': [
                {
                  'id': 1,
                  'user_id': 1,
                  'user': amit.toJson(),
                  'share_amount': postedPayload!['amount'],
                },
              ],
            }, 201);
          }
          if (options.path == '/rooms/10/balances') {
            return _json({
              'room_id': 10,
              'total_room_expenses': 320.0,
              'member_balances': [
                {
                  'user_id': 1,
                  'user': amit.toJson(),
                  'total_paid': 320.0,
                  'total_share': 320.0,
                  'net_balance': 0.0,
                },
              ],
              'suggested_settlements': [],
            }, 200);
          }
          return _json({}, 404);
        });

        Get.put(apiClient);
        Get.put(OfflineSyncService(enablePlatformListeners: false));
        Get.put(AuthController());
        Get.put(RoomController());
        Get.put(ExpenseController());

        bool? dialogResult;
        await tester.pumpWidget(
          GetMaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () async {
                      dialogResult = await SmartShareExpenseDialog.show(
                        context,
                        item: const SharedItem(
                          kind: SharedItemKind.pdf,
                          fileName: 'receipt.pdf',
                        ),
                        analyzerOverride: (_) async =>
                            const AnalyzedReceiptResult(
                              title: 'Local Kirana',
                              rawText: 'Local Kirana Store',
                            ),
                      );
                    },
                    child: const Text('Open Share Popup'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open Share Popup'));
        await tester.pump();
        expect(find.text('Analyzing shared file...'), findsOneWidget);

        await tester.pumpAndSettle();

        // Title auto-detected, while Amount, Date, Category show "Enter manually"
        expect(find.text('Add Shared Expense'), findsOneWidget);
        expect(find.text('Auto-detected'), findsWidgets);
        expect(find.text('Enter manually'), findsNWidgets(3));

        // Fill missing amount
        await tester.enterText(find.widgetWithText(TextFormField, '0.00'), '320');
        // Tap "Use Today" for missing date
        await tester.ensureVisible(find.text('Use Today'));
        await tester.tap(find.text('Use Today'));
        await tester.pump();

        // Pick missing category "Groceries"
        await tester.ensureVisible(find.text('Groceries'));
        await tester.tap(find.text('Groceries'));
        await tester.pump();

        // Submit and verify popup saves & closes automatically
        await tester.tap(find.text('Add Expense'));
        await tester.pumpAndSettle();

        expect(postedPayload, isNotNull);
        expect(postedPayload!['title'], 'Local Kirana');
        expect(postedPayload!['amount'], 320.0);
        expect(postedPayload!['category'], 'Groceries');
        expect(dialogResult, isTrue);
        expect(find.text('Add Shared Expense'), findsNothing);

        // Allow Get.snackbar auto-dismiss timer to complete cleanly.
        await tester.pump(const Duration(seconds: 4));
        await tester.pumpAndSettle();
      },
    );
  });
}
