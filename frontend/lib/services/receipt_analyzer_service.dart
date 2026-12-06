import 'dart:io';

import 'package:dio/dio.dart' as dio;
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:get/get.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';

import '../core/api_client.dart';
import 'shared_content_service.dart';

class AnalyzedReceiptResult {
  final String? title;
  final double? amount;
  final String? category;
  final DateTime? expenseDate;
  final String? description;
  final String rawText;
  final String? warningMessage;
  final List<String> detectedItems;
  final String? provider;
  final double? confidence;
  final String? language;
  final String? paidByName;
  final List<String> splitWithNames;

  const AnalyzedReceiptResult({
    this.title,
    this.amount,
    this.category,
    this.expenseDate,
    this.description,
    required this.rawText,
    this.warningMessage,
    this.detectedItems = const [],
    this.provider,
    this.confidence,
    this.language,
    this.paidByName,
    this.splitWithNames = const [],
  });

  bool get hasTitle => title != null && title!.trim().isNotEmpty;
  bool get hasAmount => amount != null && amount! > 0;
  bool get hasCategory => category != null && category!.trim().isNotEmpty;
  bool get hasDate => expenseDate != null;

  List<String> get missingFields {
    final missing = <String>[];
    if (!hasTitle) missing.add('Title');
    if (!hasAmount) missing.add('Amount');
    if (!hasCategory) missing.add('Category');
    if (!hasDate) missing.add('Date');
    return missing;
  }

  int get detectedCount => 4 - missingFields.length;
}

class ReceiptAnalyzerService {
  static Future<AnalyzedReceiptResult> analyzeSharedItem(SharedItem item) async {
    try {
      String rawText = '';
      String? warning;

      switch (item.kind) {
        case SharedItemKind.text:
          rawText = item.text ?? '';
          break;
        case SharedItemKind.image:
          if (item.filePath != null && item.filePath!.isNotEmpty) {
            rawText = await _extractTextFromImage(item.filePath!);
            if (rawText.trim().isEmpty) {
              warning = kIsWeb
                  ? 'Automatic image OCR is available on mobile devices. Please enter details manually.'
                  : 'Could not detect clear text from this image. Please fill the missing details manually.';
            }
          } else {
            warning = item.fileBytes != null && kIsWeb
                ? 'Automatic image OCR is available on mobile devices. Please enter details manually.'
                : 'Image file could not be accessed.';
          }
          break;
        case SharedItemKind.pdf:
          if (item.fileBytes != null && item.fileBytes!.isNotEmpty) {
            rawText = await _extractTextFromPdfBytes(item.fileBytes!);
          } else if (item.filePath != null && item.filePath!.isNotEmpty) {
            rawText = await _extractTextFromPdf(item.filePath!);
          } else {
            warning = 'PDF file could not be accessed.';
          }
          if (warning == null && rawText.trim().isEmpty) {
            warning =
                'This PDF appears to be a scanned image without selectable text. Please enter missing details manually (or share a screenshot).';
          }
          break;
      }

      final parsed = parseReceiptText(rawText, fileName: item.fileName);
      final backend = await _analyzeWithBackend(item, rawText: rawText);
      if (backend != null) {
        return _mergeResults(
          backend,
          parsed,
          warningOverride: warning,
        );
      }
      if (warning != null && parsed.warningMessage == null) {
        return AnalyzedReceiptResult(
          title: parsed.title,
          amount: parsed.amount,
          category: parsed.category,
          expenseDate: parsed.expenseDate,
          description: parsed.description,
          rawText: parsed.rawText,
          warningMessage: warning,
          detectedItems: parsed.detectedItems,
          provider: parsed.provider,
          confidence: parsed.confidence,
          language: parsed.language,
          paidByName: parsed.paidByName,
          splitWithNames: parsed.splitWithNames,
        );
      }
      return parsed;
    } catch (e) {
      debugPrint('Receipt analysis failed: $e');
      return AnalyzedReceiptResult(
        rawText: '',
        warningMessage:
            'Could not read the file automatically. You can fill the expense fields manually.',
      );
    }
  }

  static Future<AnalyzedReceiptResult?> _analyzeWithBackend(
    SharedItem item, {
    required String rawText,
  }) async {
    try {
      final api = Get.find<ApiClient>();
      Uint8List? bytes = item.fileBytes;
      if ((bytes == null || bytes.isEmpty) &&
          !kIsWeb &&
          item.filePath != null &&
          item.filePath!.isNotEmpty) {
        final localFile = File(item.filePath!);
        if (await localFile.exists()) {
          bytes = await localFile.readAsBytes();
        }
      }

      final fields = <String, dynamic>{};
      if (rawText.trim().isNotEmpty || item.kind == SharedItemKind.text) {
        fields['text'] = item.kind == SharedItemKind.text
            ? (item.text ?? rawText)
            : rawText;
      }
      if (bytes != null && bytes.isNotEmpty) {
        fields['file'] = dio.MultipartFile.fromBytes(
          bytes,
          filename: item.fileName ??
              (item.kind == SharedItemKind.pdf ? 'receipt.pdf' : 'receipt.jpg'),
        );
      } else if (!kIsWeb && item.filePath != null && item.filePath!.isNotEmpty) {
        fields['file'] = await dio.MultipartFile.fromFile(
          item.filePath!,
          filename: item.fileName,
        );
      }
      if (fields.isEmpty) return null;

      final response = await api.dio.post<Map<String, dynamic>>(
        '/ai/receipt/analyze',
        data: dio.FormData.fromMap(fields),
        options: dio.Options(
          contentType: 'multipart/form-data',
          receiveTimeout: const Duration(seconds: 60),
          sendTimeout: const Duration(seconds: 60),
        ),
      );
      final data = response.data;
      if (data == null) return null;
      return _fromBackendResponse(data);
    } on dio.DioException catch (error) {
      debugPrint('Receipt AI endpoint unavailable: ${error.message}');
      return null;
    } catch (error) {
      debugPrint('Receipt AI integration failed: $error');
      return null;
    }
  }

  static AnalyzedReceiptResult _fromBackendResponse(
    Map<String, dynamic> data,
  ) {
    final rawItems = data['detected_items'];
    final items = rawItems is List
        ? rawItems.map((value) => value.toString()).toList()
        : const <String>[];
    final rawAmount = data['amount'];
    final amount = rawAmount is num
        ? rawAmount.toDouble()
        : double.tryParse('${rawAmount ?? ''}');
    final rawConfidence = data['confidence'];
    final confidence = rawConfidence is num
        ? rawConfidence.toDouble()
        : double.tryParse('${rawConfidence ?? ''}');
    final rawDate = data['expense_date']?.toString();
    return AnalyzedReceiptResult(
      title: _nonEmpty(data['title']),
      amount: amount,
      category: _nonEmpty(data['category']),
      expenseDate: rawDate == null ? null : DateTime.tryParse(rawDate),
      description: _nonEmpty(data['description']),
      rawText: data['raw_text']?.toString() ?? '',
      warningMessage: _nonEmpty(data['warning']),
      detectedItems: items,
      provider: _nonEmpty(data['provider']),
      confidence: confidence,
      language: _nonEmpty(data['language']),
      paidByName: _nonEmpty(data['paid_by_name']),
      splitWithNames: data['split_with_names'] is List
          ? (data['split_with_names'] as List)
                .map((value) => value.toString())
                .where((value) => value.trim().isNotEmpty)
                .toList()
          : const <String>[],
    );
  }

  static String? _nonEmpty(dynamic value) {
    final text = value?.toString().trim() ?? '';
    return text.isEmpty ? null : text;
  }

  static AnalyzedReceiptResult _mergeResults(
    AnalyzedReceiptResult backend,
    AnalyzedReceiptResult local, {
    String? warningOverride,
  }) {
    return AnalyzedReceiptResult(
      title: backend.hasTitle ? backend.title : local.title,
      amount: backend.hasAmount ? backend.amount : local.amount,
      category: backend.hasCategory ? backend.category : local.category,
      expenseDate: backend.hasDate ? backend.expenseDate : local.expenseDate,
      description: backend.description ?? local.description,
      rawText: backend.rawText.isNotEmpty ? backend.rawText : local.rawText,
      warningMessage: backend.warningMessage ??
          warningOverride ??
          (local.warningMessage == 'No readable text found. Please enter missing values manually.'
              ? local.warningMessage
              : null),
      detectedItems: backend.detectedItems.isNotEmpty
          ? backend.detectedItems
          : local.detectedItems,
      provider: backend.provider ?? 'backend',
      confidence: backend.confidence,
      language: backend.language,
      paidByName: backend.paidByName ?? local.paidByName,
      splitWithNames: backend.splitWithNames.isNotEmpty
          ? backend.splitWithNames
          : local.splitWithNames,
    );
  }

  static Future<String> _extractTextFromImage(String filePath) async {
    if (kIsWeb) return '';
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final inputImage = InputImage.fromFilePath(filePath);
      final recognized = await recognizer.processImage(inputImage);
      return recognized.text;
    } finally {
      await recognizer.close();
    }
  }

  static Future<String> _extractTextFromPdf(String filePath) async {
    if (kIsWeb) return '';
    final file = File(filePath);
    if (!await file.exists()) return '';
    final bytes = await file.readAsBytes();
    return _extractTextFromPdfBytes(bytes);
  }

  static Future<String> _extractTextFromPdfBytes(Uint8List bytes) async {
    final document = PdfDocument(inputBytes: bytes);
    try {
      final extractor = PdfTextExtractor(document);
      return extractor.extractText();
    } finally {
      document.dispose();
    }
  }

  static AnalyzedReceiptResult parseReceiptText(
    String rawText, {
    String? fileName,
  }) {
    final normalized = rawText.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      final fallbackTitle = _titleFromFileName(fileName);
      return AnalyzedReceiptResult(
        title: fallbackTitle,
        rawText: '',
        warningMessage:
            'No readable text found. Please enter missing values manually.',
      );
    }

    final lines = normalized
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    final amount = _extractAmount(lines, normalized);
    final date = _extractDate(normalized);
    final category = _classifyCategory(normalized);
    final title = _extractTitle(lines, normalized, fileName: fileName);
    final items = _extractLineItems(lines);
    final description = _buildDescription(
      lines: lines,
      items: items,
      rawText: normalized,
      title: title,
    );

    return AnalyzedReceiptResult(
      title: title,
      amount: amount,
      category: category,
      expenseDate: date,
      description: description,
      rawText: normalized,
      detectedItems: items,
    );
  }

  static String? _titleFromFileName(String? fileName) {
    if (fileName == null || fileName.trim().isEmpty) return null;
    final base = fileName.replaceAll(RegExp(r'\.[^.]+$'), '');
    final cleaned = base
        .replaceAll(RegExp(r'^(shared_|img_|doc_|scan_|pdf_)\d*[_-]*', caseSensitive: false), '')
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .trim();
    if (cleaned.length < 3 || RegExp(r'^\d+$').hasMatch(cleaned)) {
      return null;
    }
    return cleaned;
  }

  static double? _extractAmount(List<String> lines, String fullText) {
    final strongTotalKeywords = RegExp(
      r'(grand\s*total|total\s*amount|net\s*payable|amount\s*paid|bill\s*total|total\s*payable|to\s*pay|paid\s*to|you\s*paid|amount\s*debited|invoice\s*total|final\s*amount|total\s*due)',
      caseSensitive: false,
    );
    final weakTotalKeywords = RegExp(r'\btotal\b', caseSensitive: false);
    final ignoreTotalKeywords = RegExp(
      r'(sub\s*-?\s*total|subtotal|total\s*items|total\s*qty|total\s*quantity|total\s*savings|total\s*discount|taxable|gstin)',
      caseSensitive: false,
    );

    final currencyAmountPattern = RegExp(
      r'(?:₹|rs\.?|inr)\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    final plainNumberPattern = RegExp(
      r'([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]+\.[0-9]{1,2}|[0-9]{1,6})',
    );

    double? parseCandidate(String raw) {
      final cleaned = raw.replaceAll(',', '').trim();
      final val = double.tryParse(cleaned);
      if (val == null || val <= 0 || val > 500000) return null;
      return val;
    }

    // 1. Check strong total keyword lines (also check next line if value wraps)
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!strongTotalKeywords.hasMatch(line)) continue;
      if (ignoreTotalKeywords.hasMatch(line)) continue;

      final combined = i + 1 < lines.length ? '$line ${lines[i + 1]}' : line;
      final currencyMatches = currencyAmountPattern.allMatches(combined).toList();
      if (currencyMatches.isNotEmpty) {
        final val = parseCandidate(currencyMatches.last.group(1)!);
        if (val != null) return val;
      }

      final afterKeyword = line.split(strongTotalKeywords).last;
      final numMatches = plainNumberPattern.allMatches(afterKeyword).toList();
      if (numMatches.isNotEmpty) {
        final val = parseCandidate(numMatches.last.group(1)!);
        if (val != null) return val;
      }
      if (i + 1 < lines.length) {
        final nextMatches = plainNumberPattern
            .allMatches(lines[i + 1])
            .toList();
        if (nextMatches.isNotEmpty) {
          final val = parseCandidate(nextMatches.first.group(1)!);
          if (val != null) return val;
        }
      }
    }

    // 2. Check weak "Total" lines (prefer bottom-most real Total on receipts)
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = lines[i];
      if (!weakTotalKeywords.hasMatch(line) || ignoreTotalKeywords.hasMatch(line)) {
        continue;
      }
      final currencyMatches = currencyAmountPattern.allMatches(line).toList();
      if (currencyMatches.isNotEmpty) {
        final val = parseCandidate(currencyMatches.last.group(1)!);
        if (val != null) return val;
      }
      final numMatches = plainNumberPattern.allMatches(line).toList();
      if (numMatches.isNotEmpty) {
        final val = parseCandidate(numMatches.last.group(1)!);
        if (val != null) return val;
      }
    }

    // 3. Look for explicit currency symbol amounts (e.g. ₹450, Rs. 1,200)
    final allCurrency = <double>[];
    for (final m in currencyAmountPattern.allMatches(fullText)) {
      final val = parseCandidate(m.group(1)!);
      if (val != null) allCurrency.add(val);
    }
    if (allCurrency.isNotEmpty) {
      allCurrency.sort();
      return allCurrency.last;
    }

    return null;
  }

  static DateTime? _extractDate(String fullText) {
    final now = DateTime.now();

    bool isReasonable(DateTime d) {
      return d.year >= 2018 && d.year <= now.year + 1;
    }

    // YYYY-MM-DD or YYYY/MM/DD
    final isoMatch = RegExp(
      r'\b(20\d{2})[-/](\d{1,2})[-/](\d{1,2})\b',
    ).firstMatch(fullText);
    if (isoMatch != null) {
      final y = int.tryParse(isoMatch.group(1)!);
      final m = int.tryParse(isoMatch.group(2)!);
      final d = int.tryParse(isoMatch.group(3)!);
      if (y != null && m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        final dt = DateTime(y, m, d);
        if (isReasonable(dt)) return dt;
      }
    }

    // DD/MM/YYYY or DD-MM-YYYY or DD.MM.YYYY or DD/MM/YY
    final dmyMatch = RegExp(
      r'\b(\d{1,2})[/.\-](\d{1,2})[/.\-](\d{2,4})\b',
    ).firstMatch(fullText);
    if (dmyMatch != null) {
      final d = int.tryParse(dmyMatch.group(1)!);
      final m = int.tryParse(dmyMatch.group(2)!);
      var y = int.tryParse(dmyMatch.group(3)!);
      if (y != null && y < 100) y += 2000;
      if (y != null && m != null && d != null && m >= 1 && m <= 12 && d >= 1 && d <= 31) {
        final dt = DateTime(y, m, d);
        if (isReasonable(dt)) return dt;
      }
    }

    const months = {
      'jan': 1,
      'january': 1,
      'feb': 2,
      'february': 2,
      'mar': 3,
      'march': 3,
      'apr': 4,
      'april': 4,
      'may': 5,
      'jun': 6,
      'june': 6,
      'jul': 7,
      'july': 7,
      'aug': 8,
      'august': 8,
      'sep': 9,
      'sept': 9,
      'september': 9,
      'oct': 10,
      'october': 10,
      'nov': 11,
      'november': 11,
      'dec': 12,
      'december': 12,
    };

    // DD MMM YYYY (e.g. 05 Dec 2026)
    final textDate1 = RegExp(
      r'\b(\d{1,2})\s+([A-Za-z]{3,9})[,\s]+(20\d{2})\b',
    ).firstMatch(fullText);
    if (textDate1 != null) {
      final d = int.tryParse(textDate1.group(1)!);
      final m = months[textDate1.group(2)!.toLowerCase()];
      final y = int.tryParse(textDate1.group(3)!);
      if (y != null && m != null && d != null && d >= 1 && d <= 31) {
        final dt = DateTime(y, m, d);
        if (isReasonable(dt)) return dt;
      }
    }

    // MMM DD, YYYY (e.g. Dec 05, 2026)
    final textDate2 = RegExp(
      r'\b([A-Za-z]{3,9})\s+(\d{1,2})[,\s]+(20\d{2})\b',
    ).firstMatch(fullText);
    if (textDate2 != null) {
      final m = months[textDate2.group(1)!.toLowerCase()];
      final d = int.tryParse(textDate2.group(2)!);
      final y = int.tryParse(textDate2.group(3)!);
      if (y != null && m != null && d != null && d >= 1 && d <= 31) {
        final dt = DateTime(y, m, d);
        if (isReasonable(dt)) return dt;
      }
    }

    return null;
  }

  static String? _classifyCategory(String fullText) {
    final lower = fullText.toLowerCase();
    const rules = <String, List<String>>{
      'Groceries': [
        'blinkit',
        'zepto',
        'bigbasket',
        'instamart',
        'dmart',
        'd-mart',
        'reliance fresh',
        'more megastore',
        'kirana',
        'supermarket',
        'grocery',
        'groceries',
        'milk',
        'curd',
        'bread',
        'atta',
        'rice',
        'paneer',
        'eggs',
      ],
      'Vegetables': [
        'vegetable',
        'vegetables',
        'sabzi',
        'fruits',
        'tomato',
        'onion',
        'potato',
        'greens',
        'coriander',
        'fresh produce',
      ],
      'Food & Dining': [
        'swiggy',
        'zomato',
        'restaurant',
        'cafe',
        'pizza',
        'dominos',
        'biryani',
        'burger',
        'mcdonald',
        'kfc',
        'starbucks',
        'dining',
        'kitchen',
        'dhaba',
        'food',
      ],
      'Utilities': [
        'electricity',
        'power bill',
        'bescom',
        'tata power',
        'adani electricity',
        'msedcl',
        'water bill',
        'wifi',
        'broadband',
        'fiber',
        'fibernet',
        'airtel',
        'jio',
        'vi ',
        'vodafone',
        'internet',
        'gas bill',
        'indane',
        'hp gas',
        'bharatgas',
        'recharge',
        'utility',
      ],
      'Rent': [
        'house rent',
        'flat rent',
        'monthly rent',
        'rent receipt',
        'maintenance',
        'society',
        'nobroker',
        'landlord',
        'rent',
      ],
      'Household': [
        'detergent',
        'surf',
        'vim',
        'harpic',
        'phenyl',
        'cleaner',
        'cleaning',
        'broom',
        'mop',
        'household',
        'urban company',
        'plumbing',
        'electrician',
        'hardware',
      ],
      'Snacks': [
        'snack',
        'snacks',
        'chips',
        'lays',
        'biscuit',
        'chocolate',
        'ice cream',
        'cold drink',
        'bakery',
        'cake',
        'coffee',
        'chai',
        'tea',
      ],
    };

    var bestCategory = '';
    var bestScore = 0;

    for (final entry in rules.entries) {
      var score = 0;
      for (final kw in entry.value) {
        if (lower.contains(kw)) score++;
      }
      if (score > bestScore) {
        bestScore = score;
        bestCategory = entry.key;
      }
    }

    return bestScore > 0 ? bestCategory : null;
  }

  static String? _extractTitle(
    List<String> lines,
    String fullText, {
    String? fileName,
  }) {
    // 1. Check UPI / payment app phrases: "Paid to <Merchant>" / "To <Merchant>"
    final upiPaidTo = RegExp(
      r'(?:paid\s+to|payment\s+to|sent\s+to|transferred\s+to)\s+([A-Za-z0-9 &._-]{2,40})',
      caseSensitive: false,
    ).firstMatch(fullText);
    if (upiPaidTo != null) {
      final candidate = upiPaidTo.group(1)!.trim();
      if (candidate.isNotEmpty && !RegExp(r'^\d+$').hasMatch(candidate)) {
        return candidate;
      }
    }

    // 2. Known brand / merchant detection
    const knownBrands = [
      'Blinkit',
      'Zepto',
      'BigBasket',
      'Swiggy',
      'Zomato',
      'DMart',
      'Amazon',
      'Flipkart',
      'Airtel',
      'JioFiber',
      'Jio',
      'ACT Fibernet',
      'BESCOM',
      'Tata Power',
      'Dominos',
      'Reliance Fresh',
      'Apollo Pharmacy',
      'Uber',
      'Ola',
    ];
    final lower = fullText.toLowerCase();
    for (final brand in knownBrands) {
      if (lower.contains(brand.toLowerCase())) {
        return brand;
      }
    }

    // 3. First meaningful non-boilerplate line on receipt
    final boilerplate = RegExp(
      r'^(tax\s*invoice|invoice|receipt|bill\s*of\s*supply|cash\s*memo|duplicate|original|gstin|gst\s*no|phone|tel|mob|date|time|order\s*id|upi|transaction|completed|payment\s*successful)',
      caseSensitive: false,
    );
    for (final line in lines.take(6)) {
      if (line.length < 3 || line.length > 48) continue;
      if (boilerplate.hasMatch(line)) continue;
      if (RegExp(r'^[\d\s₹.,:/-]+$').hasMatch(line)) continue;
      return line;
    }

    return _titleFromFileName(fileName);
  }

  static List<String> _extractLineItems(List<String> lines) {
    final itemPattern = RegExp(
      r'^([A-Za-z][A-Za-z0-9 &()./-]{2,32})\s+(?:\d+\s*x\s*)?(?:₹|rs\.?)?\s*(\d+(?:\.\d{1,2})?)$',
      caseSensitive: false,
    );
    final ignore = RegExp(
      r'(total|subtotal|tax|gst|cgst|sgst|discount|delivery|round|change|cash|upi|balance|amount)',
      caseSensitive: false,
    );
    final items = <String>[];
    for (final line in lines) {
      if (ignore.hasMatch(line)) continue;
      final m = itemPattern.firstMatch(line);
      if (m != null) {
        items.add('${m.group(1)!.trim()} (₹${m.group(2)})');
        if (items.length >= 5) break;
      }
    }
    return items;
  }

  static String? _buildDescription({
    required List<String> lines,
    required List<String> items,
    required String rawText,
    String? title,
  }) {
    final parts = <String>[];
    if (items.isNotEmpty) {
      parts.add('Items: ${items.join(', ')}');
    }
    final refMatch = RegExp(
      r'(?:upi\s*ref|utr|txn\s*id|order\s*(?:id|no)|invoice\s*(?:id|no))[:#\s-]*([A-Za-z0-9-]{4,24})',
      caseSensitive: false,
    ).firstMatch(rawText);
    if (refMatch != null) {
      parts.add('Ref: ${refMatch.group(1)}');
    }
    if (parts.isNotEmpty) {
      return parts.join(' • ');
    }
    return null;
  }
}
