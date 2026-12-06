import 'package:get/get.dart';

import '../core/api_client.dart';

class AiExpenseDraft {
  final String? title;
  final double? amount;
  final String? category;
  final DateTime? expenseDate;
  final String? description;
  final int? paidById;
  final List<int> splitUserIds;

  const AiExpenseDraft({
    this.title,
    this.amount,
    this.category,
    this.expenseDate,
    this.description,
    this.paidById,
    this.splitUserIds = const [],
  });

  bool get isComplete =>
      title != null && title!.trim().isNotEmpty && amount != null && amount! > 0;

  factory AiExpenseDraft.fromJson(Map<String, dynamic> json) {
    final rawSplits = json['split_user_ids'];
    return AiExpenseDraft(
      title: _text(json['title']),
      amount: json['amount'] is num
          ? (json['amount'] as num).toDouble()
          : double.tryParse('${json['amount'] ?? ''}'),
      category: _text(json['category']),
      expenseDate: DateTime.tryParse('${json['expense_date'] ?? ''}'),
      description: _text(json['description']),
      paidById: json['paid_by_id'] is num
          ? (json['paid_by_id'] as num).toInt()
          : int.tryParse('${json['paid_by_id'] ?? ''}'),
      splitUserIds: rawSplits is List
          ? rawSplits
                .map((value) => value is num ? value.toInt() : int.tryParse('$value'))
                .whereType<int>()
                .toList()
          : const [],
    );
  }

  Map<String, dynamic> toJson() => {
    'title': title,
    'amount': amount,
    'category': category,
    'expense_date': expenseDate == null
        ? null
        : '${expenseDate!.year.toString().padLeft(4, '0')}-${expenseDate!.month.toString().padLeft(2, '0')}-${expenseDate!.day.toString().padLeft(2, '0')}',
    'description': description,
    'paid_by_id': paidById,
    'split_user_ids': splitUserIds,
  };

  static String? _text(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

class AiChatResult {
  final String reply;
  final String intent;
  final List<String> missingFields;
  final AiExpenseDraft? draft;
  final int? duplicateExpenseId;
  final String? duplicateMessage;
  final String provider;

  const AiChatResult({
    required this.reply,
    required this.intent,
    required this.missingFields,
    this.draft,
    this.duplicateExpenseId,
    this.duplicateMessage,
    required this.provider,
  });

  factory AiChatResult.fromJson(Map<String, dynamic> json) {
    final rawMissing = json['missing_fields'];
    return AiChatResult(
      reply: json['reply']?.toString() ?? '',
      intent: json['intent']?.toString() ?? 'answer',
      missingFields: rawMissing is List
          ? rawMissing.map((item) => item.toString()).toList()
          : const [],
      draft: json['draft'] is Map
          ? AiExpenseDraft.fromJson(Map<String, dynamic>.from(json['draft'] as Map))
          : null,
      duplicateExpenseId: json['duplicate_expense_id'] is num
          ? (json['duplicate_expense_id'] as num).toInt()
          : null,
      duplicateMessage: json['duplicate_message']?.toString(),
      provider: json['provider']?.toString() ?? 'rules',
    );
  }
}

class AiChatService {
  static Future<AiChatResult> send({
    required int roomId,
    required String message,
    String language = 'auto',
    List<Map<String, String>> history = const [],
    AiExpenseDraft? draft,
    bool confirm = false,
  }) async {
    final response = await Get.find<ApiClient>().dio.post(
      '/ai/chat',
      data: {
        'room_id': roomId,
        'message': message,
        'language': language,
        'history': history,
        'draft': draft?.toJson(),
        'confirm': confirm,
      },
    );
    return AiChatResult.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}
