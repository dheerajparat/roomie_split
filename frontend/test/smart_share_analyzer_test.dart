import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide FormData, Response;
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

    test('reconstructs 2-column OCR bounding boxes into horizontal receipt rows', () {
      final reconstructed = ReceiptAnalyzerService.reconstructLinesFromBoxes([
        (text: 'DMart Supermarket', box: const Rect.fromLTWH(20, 20, 200, 24)),
        (text: '05-Dec-2026', box: const Rect.fromLTWH(20, 52, 120, 20)),
        (text: 'Subtotal', box: const Rect.fromLTWH(20, 100, 90, 20)),
        (text: 'Grand Total', box: const Rect.fromLTWH(20, 140, 120, 24)),
        // Right column came after left column in raw block order:
        (text: '320.00', box: const Rect.fromLTWH(260, 101, 70, 20)),
        (text: '₹495.50', box: const Rect.fromLTWH(255, 141, 80, 24)),
      ]);

      final result = ReceiptAnalyzerService.parseReceiptText(reconstructed);
      expect(result.title, 'DMart');
      expect(result.amount, 495.50);
      expect(result.category, 'Groceries');
      expect(result.expenseDate, DateTime(2026, 12, 5));
    });

    test('extracts UPI screenshot details when OCR drops rupee symbol and wraps payee', () {
      const text = '''
Transaction Successful
Paid to
Sharma Vegetables
450
6 Dec, 5:42 pm
UTR: 432198765432
''';
      final result = ReceiptAnalyzerService.parseReceiptText(text);
      expect(result.title, 'Sharma Vegetables');
      expect(result.amount, 450.0);
      expect(result.category, 'Vegetables');
      expect(result.expenseDate?.month, 12);
      expect(result.expenseDate?.day, 6);
    });

    test('extracts GPay screenshot with phone number, 24h time, and generic filename', () {
      const text = '''
9:41
Paid to
Ramesh Kumar
+91 98765 43210
450
Pay again
Completed
6 Dec, 20:15
State Bank of India 1234
UPI transaction ID
434012345678
To: RAMESH KUMAR
ramesh@okicici
Google Pay • UPI
''';
      final result = ReceiptAnalyzerService.parseReceiptText(
        text,
        fileName: 'Screenshot_20261206-201500_Google_Pay.png',
      );
      expect(result.title, 'Ramesh Kumar');
      expect(result.amount, 450.0);
      expect(result.expenseDate?.year, isNot(2020));
      expect(result.expenseDate?.month, 12);
      expect(result.expenseDate?.day, 6);
      expect(result.description, contains('434012345678'));
    });

    test('extracts PhonePe 2-column screenshot with UPI ID first and Banking Name', () {
      const text = '''
Transaction Successful
08:45 pm on 06 Dec 2026
Paid to
9876543210@ybl  240
Banking Name: SHARMA VEGETABLES
Debited from
State Bank of India - 1234  240
UTR: 634012345678
''';
      final result = ReceiptAnalyzerService.parseReceiptText(text);
      expect(result.title, 'SHARMA VEGETABLES');
      expect(result.amount, 240.0);
      expect(result.category, 'Vegetables');
      expect(result.expenseDate, DateTime(2026, 12, 6));
    });

    test('extracts Paytm screenshot with To: label and short year date', () {
      const text = '''
Paytm
Paid Successfully
350
To: Ramesh Dairy
UPI ID: 9876543210@paytm
From: HDFC Bank - 4321
06 Dec '26, 09:45 PM
UPI Ref No: 634098765432
''';
      final result = ReceiptAnalyzerService.parseReceiptText(
        text,
        fileName: 'Screenshot_20261206-214500_Paytm.png',
      );
      expect(result.title, 'Ramesh Dairy');
      expect(result.amount, 350.0);
      expect(result.expenseDate, DateTime(2026, 12, 6));
      expect(result.description, contains('634098765432'));
    });

    test('ignores generic screenshot filenames when text has no merchant', () {
      const text = '''
Completed
6 Dec 2026
''';
      final result = ReceiptAnalyzerService.parseReceiptText(
        text,
        fileName: 'Screenshot_20261206-201500_Google_Pay.png',
      );
      expect(result.title, isNull);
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

    test('analyzeSharedItem falls back to backend Vision AI and normalizes wildcard mime', () async {
      final apiClient = ApiClient();
      String? uploadedContentType;
      apiClient.dio.httpClientAdapter = _FakeAdapter((options) async {
        if (options.path == '/ai/receipt/analyze') {
          final form = options.data as FormData;
          uploadedContentType = form.files.first.value.contentType?.mimeType;
          return _json({
            'title': 'Sharma Kirana',
            'amount': 450.0,
            'category': 'Groceries',
            'expense_date': '2026-12-06',
            'description': 'Ref: 434012345678',
            'provider': 'gemini',
          }, 200);
        }
        return _json({}, 404);
      });
      Get.put(apiClient);

      final result = await ReceiptAnalyzerService.analyzeSharedItem(
        SharedItem(
          kind: SharedItemKind.image,
          fileBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]),
          fileName: 'Screenshot_20261206_GPay.png',
          mimeType: 'image/*',
        ),
      );

      expect(uploadedContentType, 'image/png');
      expect(result.provider, 'gemini');
      expect(result.title, 'Sharma Kirana');
      expect(result.amount, 450.0);
      expect(result.category, 'Groceries');
      expect(result.expenseDate, DateTime(2026, 12, 6));
    });

    test('analyzeSharedItem uses multipart/form-data and survives unreadable local PDF', () async {
      final apiClient = ApiClient();
      String? requestContentType;
      String? uploadedPdfMime;
      apiClient.dio.httpClientAdapter = _FakeAdapter((options) async {
        if (options.path == '/ai/receipt/analyze') {
          requestContentType = options.contentType;
          final form = options.data as FormData;
          uploadedPdfMime = form.files.first.value.contentType?.mimeType;
          return _json({
            'title': 'Electricity Bill',
            'amount': 1850.0,
            'category': 'Utilities',
            'expense_date': '2026-12-09',
            'provider': 'gemini',
          }, 200);
        }
        return _json({}, 404);
      });
      Get.put(apiClient);

      final result = await ReceiptAnalyzerService.analyzeSharedItem(
        SharedItem(
          kind: SharedItemKind.pdf,
          fileBytes: Uint8List.fromList(utf8.encode('%PDF-1.4\n%%EOF')),
          fileName: 'bescom_dec.pdf',
          mimeType: 'application/pdf',
        ),
      );

      expect(requestContentType, contains('multipart/form-data'));
      expect(uploadedPdfMime, 'application/pdf');
      expect(result.provider, 'gemini');
      expect(result.title, 'Electricity Bill');
      expect(result.amount, 1850.0);
      expect(result.category, 'Utilities');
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
        expect(find.text('Enter manually'), findsOneWidget);
        expect(find.text('Manual'), findsNWidgets(2));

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
