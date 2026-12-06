import 'package:get/get.dart';

import '../core/api_client.dart';

class AiDailySummary {
  final int roomId;
  final DateTime summaryDate;
  final String language;
  final double totalAmount;
  final int expenseCount;
  final Map<String, double> byCategory;
  final String summary;
  final List<String> highlights;
  final List<String> suggestions;
  final String provider;
  final String? warning;

  const AiDailySummary({
    required this.roomId,
    required this.summaryDate,
    required this.language,
    required this.totalAmount,
    required this.expenseCount,
    required this.byCategory,
    required this.summary,
    required this.highlights,
    required this.suggestions,
    required this.provider,
    this.warning,
  });

  factory AiDailySummary.fromJson(Map<String, dynamic> json) {
    final rawCategories = json['by_category'];
    final byCategory = <String, double>{};
    if (rawCategories is Map) {
      rawCategories.forEach((key, value) {
        final amount = value is num ? value.toDouble() : double.tryParse('$value');
        if (amount != null) byCategory[key.toString()] = amount;
      });
    }
    List<String> stringList(dynamic value) => value is List
        ? value.map((item) => item.toString()).where((item) => item.trim().isNotEmpty).toList()
        : const <String>[];

    return AiDailySummary(
      roomId: (json['room_id'] as num?)?.toInt() ?? 0,
      summaryDate: DateTime.tryParse(json['summary_date']?.toString() ?? '') ?? DateTime.now(),
      language: json['language']?.toString() ?? 'en',
      totalAmount: (json['total_amount'] as num?)?.toDouble() ?? 0,
      expenseCount: (json['expense_count'] as num?)?.toInt() ?? 0,
      byCategory: byCategory,
      summary: json['summary']?.toString() ?? '',
      highlights: stringList(json['highlights']),
      suggestions: stringList(json['suggestions']),
      provider: json['provider']?.toString() ?? 'rules',
      warning: json['warning']?.toString(),
    );
  }
}

class AiSummaryService {
  static Future<AiDailySummary> fetchDaily(
    int roomId, {
    DateTime? date,
    String language = 'en',
  }) async {
    final target = date ?? DateTime.now();
    final response = await Get.find<ApiClient>().dio.get(
      '/ai/rooms/$roomId/daily-summary',
      queryParameters: {
        'summary_date':
            '${target.year.toString().padLeft(4, '0')}-${target.month.toString().padLeft(2, '0')}-${target.day.toString().padLeft(2, '0')}',
        'language': language,
      },
    );
    return AiDailySummary.fromJson(
      Map<String, dynamic>.from(response.data as Map),
    );
  }
}
