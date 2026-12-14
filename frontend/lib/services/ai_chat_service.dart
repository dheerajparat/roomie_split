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
  final String? paidByName;
  final List<String> splitWithNames;

  const AiExpenseDraft({
    this.title,
    this.amount,
    this.category,
    this.expenseDate,
    this.description,
    this.paidById,
    this.splitUserIds = const [],
    this.paidByName,
    this.splitWithNames = const [],
  });

  bool get isComplete =>
      title != null && title!.trim().isNotEmpty && amount != null && amount! > 0;

  AiExpenseDraft copyWith({
    String? title,
    double? amount,
    String? category,
    DateTime? expenseDate,
    String? description,
    int? paidById,
    List<int>? splitUserIds,
    String? paidByName,
    List<String>? splitWithNames,
  }) {
    return AiExpenseDraft(
      title: title ?? this.title,
      amount: amount ?? this.amount,
      category: category ?? this.category,
      expenseDate: expenseDate ?? this.expenseDate,
      description: description ?? this.description,
      paidById: paidById ?? this.paidById,
      splitUserIds: splitUserIds ?? this.splitUserIds,
      paidByName: paidByName ?? this.paidByName,
      splitWithNames: splitWithNames ?? this.splitWithNames,
    );
  }

  factory AiExpenseDraft.fromJson(Map<String, dynamic> json) {
    final rawSplits = json['split_user_ids'];
    final rawSplitNames = json['split_with_names'];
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
      paidByName: _text(json['paid_by_name']),
      splitWithNames: rawSplitNames is List
          ? rawSplitNames
                .map((value) => value.toString().trim())
                .where((value) => value.isNotEmpty)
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
    'paid_by_name': paidByName,
    'split_with_names': splitWithNames,
  };

  static String? _text(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }
}

class AiPendingAction {
  final String actionType;
  final int? targetId;
  final String summary;
  final Map<String, dynamic> payload;

  const AiPendingAction({
    required this.actionType,
    this.targetId,
    required this.summary,
    this.payload = const {},
  });

  factory AiPendingAction.fromJson(Map<String, dynamic> json) {
    return AiPendingAction(
      actionType: json['action_type']?.toString() ?? '',
      targetId: json['target_id'] is num
          ? (json['target_id'] as num).toInt()
          : int.tryParse('${json['target_id'] ?? ''}'),
      summary: json['summary']?.toString() ?? '',
      payload: json['payload'] is Map
          ? Map<String, dynamic>.from(json['payload'] as Map)
          : const {},
    );
  }

  Map<String, dynamic> toJson() => {
    'action_type': actionType,
    'target_id': targetId,
    'summary': summary,
    'payload': payload,
  };
}

class AiChatResult {
  final String reply;
  final String intent;
  final List<String> missingFields;
  final AiExpenseDraft? draft;
  final AiPendingAction? pendingAction;
  final int? duplicateExpenseId;
  final String? duplicateMessage;
  final String? exportData;
  final String? shareText;
  final String provider;

  const AiChatResult({
    required this.reply,
    required this.intent,
    required this.missingFields,
    this.draft,
    this.pendingAction,
    this.duplicateExpenseId,
    this.duplicateMessage,
    this.exportData,
    this.shareText,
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
      pendingAction: json['pending_action'] is Map
          ? AiPendingAction.fromJson(
              Map<String, dynamic>.from(json['pending_action'] as Map),
            )
          : null,
      duplicateExpenseId: json['duplicate_expense_id'] is num
          ? (json['duplicate_expense_id'] as num).toInt()
          : null,
      duplicateMessage: json['duplicate_message']?.toString(),
      exportData: json['export_data']?.toString(),
      shareText: json['share_text']?.toString(),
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
    AiPendingAction? pendingAction,
    bool confirm = false,
  }) async {
    final sanitizedHistory = history
        .where((item) => (item['content'] ?? '').trim().isNotEmpty)
        .map(
          (item) => {
            'role': item['role'] == 'assistant' ? 'assistant' : 'user',
            'content': (item['content'] ?? '').trim(),
          },
        )
        .toList();
    final boundedHistory = sanitizedHistory.length > 10
        ? sanitizedHistory.sublist(sanitizedHistory.length - 10)
        : sanitizedHistory;

    final response = await Get.find<ApiClient>().dio.post(
      '/ai/chat',
      data: {
        'room_id': roomId,
        'message': message,
        'language': language,
        'history': boundedHistory,
        'draft': draft?.toJson(),
        'pending_action': pendingAction?.toJson(),
        'confirm': confirm,
      },
    );
    return AiChatResult.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}
