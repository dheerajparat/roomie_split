import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show Rect;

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
  static Future<AnalyzedReceiptResult> analyzeSharedItem(
    SharedItem item,
  ) async {
    File? tempImageFile;
    try {
      String rawText = '';
      String? warning;

      switch (item.kind) {
        case SharedItemKind.text:
          rawText = item.text ?? '';
          break;
        case SharedItemKind.image:
          if (!kIsWeb) {
            var scanPath = item.filePath;
            if (scanPath == null ||
                scanPath.isEmpty ||
                !await File(scanPath).exists()) {
              if (item.fileBytes != null && item.fileBytes!.isNotEmpty) {
                final ext = _extensionForImage(item.fileName);
                tempImageFile = File(
                  '${Directory.systemTemp.path}/roomiesplit_scan_${DateTime.now().microsecondsSinceEpoch}.$ext',
                );
                await tempImageFile.writeAsBytes(item.fileBytes!, flush: true);
                scanPath = tempImageFile.path;
              }
            }
            if (scanPath != null && scanPath.isNotEmpty) {
              try {
                rawText = await _extractTextFromImage(scanPath);
              } catch (ocrError) {
                debugPrint('On-device image OCR failed: $ocrError');
                rawText = '';
              }
              if (rawText.trim().isEmpty &&
                  item.text != null &&
                  item.text!.trim().isNotEmpty) {
                rawText = item.text!.trim();
              }
              if (rawText.trim().isEmpty) {
                warning =
                    'Could not detect clear text from this photo. Try brighter lighting or enter missing details manually.';
              }
            } else if (item.text != null && item.text!.trim().isNotEmpty) {
              rawText = item.text!.trim();
            } else {
              warning = 'Image file could not be accessed on this device.';
            }
          } else {
            warning =
                'Automatic image OCR is available on mobile devices. Please enter details manually.';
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

      // Fast on-device path when local OCR/PDF extraction read substantial
      // text AND found at least 3 fields including Title and Amount.
      // Otherwise also consult backend (/ai/receipt/analyze -> Gemini Vision + pypdf)
      // so scanned PDFs, handwritten bills, or sparse receipts still extract!
      final localEnough =
          !kIsWeb &&
          rawText.trim().length >= 20 &&
          parsed.hasAmount &&
          parsed.hasTitle &&
          parsed.detectedCount >= 3;
      if (localEnough) {
        return AnalyzedReceiptResult(
          title: parsed.title,
          amount: parsed.amount,
          category: parsed.category,
          expenseDate: parsed.expenseDate,
          description: parsed.description,
          rawText: parsed.rawText,
          warningMessage: warning ?? parsed.warningMessage,
          detectedItems: parsed.detectedItems,
          provider: 'on_device_ocr',
          confidence: parsed.detectedCount / 4.0,
          language: parsed.language,
          paidByName: parsed.paidByName,
          splitWithNames: parsed.splitWithNames,
        );
      }

      final backend = await _analyzeWithBackend(item, rawText: rawText);
      if (backend != null) {
        return _mergeResults(backend, parsed, warningOverride: warning);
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
          provider: !kIsWeb && rawText.trim().isNotEmpty
              ? 'on_device_ocr'
              : parsed.provider,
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
    } finally {
      if (tempImageFile != null) {
        try {
          if (await tempImageFile.exists()) {
            await tempImageFile.delete();
          }
        } catch (_) {}
      }
    }
  }

  static String _extensionForImage(String? fileName) {
    final lower = (fileName ?? '').toLowerCase();
    if (lower.endsWith('.png')) return 'png';
    if (lower.endsWith('.webp')) return 'webp';
    return 'jpg';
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
      final inferredMime = _inferMimeType(item);
      final mediaType = inferredMime != null
          ? dio.DioMediaType.parse(inferredMime)
          : null;
      if (bytes != null && bytes.isNotEmpty) {
        fields['file'] = dio.MultipartFile.fromBytes(
          bytes,
          filename:
              item.fileName ??
              (item.kind == SharedItemKind.pdf ? 'receipt.pdf' : 'receipt.jpg'),
          contentType: mediaType,
        );
      } else if (!kIsWeb &&
          item.filePath != null &&
          item.filePath!.isNotEmpty) {
        fields['file'] = await dio.MultipartFile.fromFile(
          item.filePath!,
          filename: item.fileName,
          contentType: mediaType,
        );
      }
      if (fields.isEmpty) return null;

      final response = await api.dio.post<Map<String, dynamic>>(
        '/ai/receipt/analyze',
        data: dio.FormData.fromMap(fields),
        options: dio.Options(
          contentType: dio.Headers.multipartFormDataContentType,
          receiveTimeout: const Duration(seconds: 45),
          sendTimeout: const Duration(seconds: 30),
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

  static AnalyzedReceiptResult _fromBackendResponse(Map<String, dynamic> data) {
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
      title: _cleanTitle(data['title']),
      amount: amount,
      category: _normalizeCategory(_nonEmpty(data['category'])),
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

  static String? _cleanTitle(dynamic value) {
    final text = _nonEmpty(value);
    if (text == null ||
        RegExp(
          r'^(name|item|description|particulars|qty|quantity|rate|price|unit|remarks?)$',
          caseSensitive: false,
        ).hasMatch(text)) {
      return null;
    }
    return text;
  }

  static String? _inferMimeType(SharedItem item) {
    final explicit = item.mimeType?.trim().toLowerCase();
    if (explicit != null &&
        explicit.isNotEmpty &&
        !explicit.contains('*') &&
        explicit != 'application/octet-stream') {
      return explicit;
    }
    if (item.kind == SharedItemKind.pdf) return 'application/pdf';
    if (item.kind == SharedItemKind.image) {
      final name = (item.fileName ?? item.filePath ?? '').toLowerCase();
      if (name.endsWith('.png')) return 'image/png';
      if (name.endsWith('.webp')) return 'image/webp';
      return 'image/jpeg';
    }
    return null;
  }

  static String? _normalizeCategory(String? raw) {
    if (raw == null) return null;
    final lower = raw.trim().toLowerCase();
    const valid = {
      'groceries': 'Groceries',
      'grocery': 'Groceries',
      'vegetables': 'Vegetables',
      'vegetable': 'Vegetables',
      'food & dining': 'Food & Dining',
      'food': 'Food & Dining',
      'dining': 'Food & Dining',
      'utilities': 'Utilities',
      'utility': 'Utilities',
      'rent': 'Rent',
      'household': 'Household',
      'snacks': 'Snacks',
      'snack': 'Snacks',
      'other': 'Other',
    };
    return valid[lower] ?? 'Other';
  }

  static AnalyzedReceiptResult _mergeResults(
    AnalyzedReceiptResult backend,
    AnalyzedReceiptResult local, {
    String? warningOverride,
  }) {
    final backendIsVisionAi =
        backend.provider == 'gemini' || backend.provider == 'ollama';
    final mergedTitle = backendIsVisionAi
        ? (backend.hasTitle ? backend.title : local.title)
        : (local.hasTitle ? local.title : backend.title);
    final mergedAmount = backendIsVisionAi
        ? (backend.hasAmount ? backend.amount : local.amount)
        : (local.hasAmount ? local.amount : backend.amount);
    final backendCategoryUseful =
        backend.hasCategory &&
        (backend.category != 'Other' || !local.hasCategory);
    final mergedCategory = backendIsVisionAi
        ? (backendCategoryUseful
              ? backend.category
              : (local.hasCategory ? local.category : backend.category))
        : ((local.hasCategory && local.category != 'Other')
              ? local.category
              : (backendCategoryUseful ? backend.category : local.category));
    final mergedDate = backendIsVisionAi
        ? (backend.hasDate ? backend.expenseDate : local.expenseDate)
        : (local.hasDate ? local.expenseDate : backend.expenseDate);
    final totalDetected =
        (mergedTitle != null ? 1 : 0) +
        (mergedAmount != null ? 1 : 0) +
        (mergedCategory != null ? 1 : 0) +
        (mergedDate != null ? 1 : 0);

    // Clear stale local OCR warnings when combined analysis parsed fields.
    final resolvedWarning = totalDetected >= 2
        ? backend.warningMessage
        : (backend.warningMessage ??
              warningOverride ??
              (local.warningMessage ==
                      'No readable text found. Please enter missing values manually.'
                  ? local.warningMessage
                  : null));

    return AnalyzedReceiptResult(
      title: mergedTitle,
      amount: mergedAmount,
      category: mergedCategory,
      expenseDate: mergedDate,
      description: backend.description ?? local.description,
      rawText: backend.rawText.isNotEmpty ? backend.rawText : local.rawText,
      warningMessage: resolvedWarning,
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

  /// Reconstructs horizontal reading rows from OCR bounding boxes so 2-column
  /// thermal bills and UPI screenshots keep labels and amounts on the same line.
  static String reconstructLinesFromBoxes(
    List<({String text, Rect box})> ocrLines,
  ) {
    final cleaned = ocrLines
        .where((l) => l.text.trim().isNotEmpty)
        .toList(growable: false);
    if (cleaned.isEmpty) return '';

    final sorted = [...cleaned]
      ..sort((a, b) {
        final ay = a.box.top + a.box.height / 2;
        final by = b.box.top + b.box.height / 2;
        final cmp = ay.compareTo(by);
        return cmp != 0 ? cmp : a.box.left.compareTo(b.box.left);
      });

    final rows = <List<({String text, Rect box})>>[];
    for (final item in sorted) {
      final itemCenterY = item.box.top + item.box.height / 2;
      if (rows.isEmpty) {
        rows.add([item]);
        continue;
      }
      final currentRow = rows.last;
      final avgY =
          currentRow
              .map((e) => e.box.top + e.box.height / 2)
              .reduce((a, b) => a + b) /
          currentRow.length;
      final avgH =
          currentRow.map((e) => e.box.height).reduce((a, b) => a + b) /
          currentRow.length;
      final tolerance = math.max(10.0, math.min(avgH, item.box.height) * 0.58);
      if ((itemCenterY - avgY).abs() <= tolerance) {
        currentRow.add(item);
      } else {
        rows.add([item]);
      }
    }

    return rows
        .map((row) {
          row.sort((a, b) => a.box.left.compareTo(b.box.left));
          return row.map((e) => e.text.trim()).join('  ');
        })
        .join('\n');
  }

  static String _formatRecognizedText(RecognizedText recognized) {
    final boxed = <({String text, Rect box})>[];
    for (final block in recognized.blocks) {
      for (final line in block.lines) {
        final t = line.text.trim();
        if (t.isNotEmpty) {
          boxed.add((text: t, box: line.boundingBox));
        }
      }
    }
    final reconstructed = reconstructLinesFromBoxes(boxed);
    return reconstructed.isNotEmpty ? reconstructed : recognized.text.trim();
  }

  static Future<String> _extractTextFromImage(String filePath) async {
    if (kIsWeb) return '';
    final inputImage = InputImage.fromFilePath(filePath);
    final latinRecognizer = TextRecognizer(script: TextRecognitionScript.latin);
    var bestText = '';
    try {
      final recognized = await latinRecognizer.processImage(inputImage);
      bestText = _formatRecognizedText(recognized);
    } finally {
      await latinRecognizer.close();
    }

    // Fallback to Devanagari script OCR when Latin returns very sparse text.
    final compactLen = bestText.replaceAll(RegExp(r'\s+'), '').length;
    if (compactLen < 12) {
      final devRecognizer = TextRecognizer(
        script: TextRecognitionScript.devanagiri,
      );
      try {
        final devRecognized = await devRecognizer.processImage(inputImage);
        final devText = _formatRecognizedText(devRecognized);
        if (devText.replaceAll(RegExp(r'\s+'), '').length > compactLen) {
          bestText = bestText.isEmpty ? devText : '$bestText\n$devText';
        }
      } catch (_) {
        // Ignore if Devanagari model isn't downloaded yet on device.
      } finally {
        await devRecognizer.close();
      }
    }
    return bestText;
  }

  static Future<String> _extractTextFromPdf(String filePath) async {
    if (kIsWeb) return '';
    try {
      final file = File(filePath);
      if (!await file.exists()) return '';
      final bytes = await file.readAsBytes();
      return await _extractTextFromPdfBytes(bytes);
    } catch (e) {
      debugPrint('Local PDF read failed: $e');
      return '';
    }
  }

  static Future<String> _extractTextFromPdfBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return '';
    PdfDocument? document;
    try {
      document = PdfDocument(inputBytes: bytes);
      final extractor = PdfTextExtractor(document);
      final raw = extractor.extractText();
      return raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
    } catch (e) {
      debugPrint('Local PDF text extraction failed: $e');
      return '';
    } finally {
      document?.dispose();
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
    final base = fileName
        .replaceAll(RegExp(r'\.[^.]+$'), '')
        .replaceAll(RegExp(r'[_-]+'), ' ')
        .trim();
    if (RegExp(
      r'^(?:screenshot|screen\s*shot|img|pxl|dsc|mvimg|photo|image|scaled|image\s*picker|whatsapp\s*image|wa\d+|shared|doc|scan|pdf)\b',
      caseSensitive: false,
    ).hasMatch(base)) {
      final stripped = base
          .replaceAll(
            RegExp(
              r'^(?:screenshot|screen\s*shot|img|pxl|dsc|mvimg|photo|image|scaled|image\s*picker|whatsapp\s*image|wa|shared|doc|scan|pdf)\b',
              caseSensitive: false,
            ),
            '',
          )
          .replaceAll(RegExp(r'\b\d{4,}\b'), ' ')
          .replaceAll(
            RegExp(
              r'\b(?:google\s*pay|gpay|phonepe|paytm|bhim|upi|amazon|com\.\S+|in\.\S+)\b',
              caseSensitive: false,
            ),
            ' ',
          )
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (stripped.length < 3 || RegExp(r'^[\d\s]+$').hasMatch(stripped)) {
        return null;
      }
      return stripped;
    }
    if (base.length < 3 || RegExp(r'^[\d\s]+$').hasMatch(base)) {
      return null;
    }
    return base;
  }

  static final RegExp _upiContextPattern = RegExp(
    r'(?:\b(?:paid\s+to|payment\s+to|sent\s+to|transferred\s+to|payment\s+successful|paid\s+successfully|transaction\s+successful|money\s+sent|sent\s+successfully|payment\s+completed|payment\s+done|debited\s+from|debited|banking\s+name|upi\s+transaction\s+id|upi\s+ref|upi\s+id|utr|pay\s+again|gpay|g\s*pay|google\s*pay|phonepe|paytm|bhim|cred|amazon\s*pay|fampay|whatsapp\s*pay)\b|@(?:ok[a-z]+|ybl|ibl|axl|paytm|ptsbi|pthdfc|ptaxis|ptys|sbi|icici|hdfcbank|upi|axisbank|kotak)\b)',
    caseSensitive: false,
  );

  static bool _isMetadataOrBankLine(String line) {
    return RegExp(
      r'(?:\b(?:utr|ref(?:\s*no)?|txn\s*id|transaction\s*id|order\s*id|upi\s*(?:id|ref|transaction\s*id)|a/c|account|avl\.?\s*bal|available\s*bal(?:ance)?|balance|cashback|reward|gstin|state\s+bank|hdfc\s+bank|icici\s+bank|axis\s+bank|kotak|punjab\s+national|bank\s+of|canara\s+bank|union\s+bank|yes\s+bank|indusind|idfc)\b|xxxx|\+91|\d{1,2}:\d{2}\s*(?:am|pm)?\b|\d{1,2}[/-]\d{1,2}[/-]\d{2,4})',
      caseSensitive: false,
    ).hasMatch(line);
  }

  static bool _isLikelyNonAmountNumber(double val, String rawToken) {
    final digitsOnly = rawToken.replaceAll(RegExp(r'[^0-9]'), '');
    if (digitsOnly.length >= 7) return true; // phone / UTR / reference ID
    if (val >= 2018 && val <= 2035 && !rawToken.contains('.')) return true;
    return false;
  }

  static double? _extractAmount(List<String> lines, String fullText) {
    final strongTotalKeywords = RegExp(
      r'(grand\s*total|total\s*amount|net\s*payable|net\s*amt|amount\s*paid|bill\s*total|total\s*payable|payable\s*amount|balance\s*due|to\s*pay|you\s*paid|amount\s*debited|debited\s*amount|paid\s*amount|payment\s*of|invoice\s*total|final\s*amount|total\s*due)',
      caseSensitive: false,
    );
    final weakTotalKeywords = RegExp(r'\btotal\b', caseSensitive: false);
    final ignoreTotalKeywords = RegExp(
      r'(sub\s*-?\s*total|subtotal|total\s*items|total\s*qty|total\s*quantity|total\s*savings|total\s*discount|taxable|gstin|available\s*balance|avl\.?\s*bal|cashback|reward)',
      caseSensitive: false,
    );

    final currencyAmountPattern = RegExp(
      r'(?:₹|rs\.?|inr)\s*([0-9]{1,3}(?:,[0-9]{2,3})+(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    );
    final plainNumberPattern = RegExp(
      r'([0-9]{1,3}(?:,[0-9]{2,3})+(?:\.[0-9]{1,2})?|[0-9]+\.[0-9]{1,2}|[0-9]{1,6})',
    );

    double? parseCandidate(String raw) {
      final cleaned = raw.replaceAll(',', '').trim();
      final val = double.tryParse(cleaned);
      if (val == null || val <= 0 || val > 500000) return null;
      return val;
    }

    // 1. Check strong total keyword lines (look ahead up to 2 lines when label wraps)
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (!strongTotalKeywords.hasMatch(line)) continue;
      if (ignoreTotalKeywords.hasMatch(line)) continue;

      final lookAhead = [
        line,
        if (i + 1 < lines.length) lines[i + 1],
        if (i + 2 < lines.length) lines[i + 2],
      ].join(' ');
      final currencyMatches = currencyAmountPattern
          .allMatches(lookAhead)
          .toList();
      if (currencyMatches.isNotEmpty) {
        final val = parseCandidate(currencyMatches.last.group(1)!);
        if (val != null) return val;
      }

      final afterKeyword = line.split(strongTotalKeywords).last;
      if (!_isMetadataOrBankLine(afterKeyword)) {
        final numMatches = plainNumberPattern.allMatches(afterKeyword).toList();
        if (numMatches.isNotEmpty) {
          final rawToken = numMatches.last.group(1)!;
          final val = parseCandidate(rawToken);
          if (val != null && !_isLikelyNonAmountNumber(val, rawToken)) {
            return val;
          }
        }
      }
      for (var offset = 1; offset <= 2 && i + offset < lines.length; offset++) {
        final candidateLine = lines[i + offset].trim();
        if (_isMetadataOrBankLine(candidateLine)) continue;
        final standalone = RegExp(
          r'^(?:₹|\?|f|r|t|र|rs\.?|inr)?\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]{1,6}(?:\.[0-9]{1,2})?)\s*(?:/-)?$',
          caseSensitive: false,
        ).firstMatch(candidateLine);
        if (standalone != null) {
          final rawToken = standalone.group(1)!;
          final val = parseCandidate(rawToken);
          if (val != null && !_isLikelyNonAmountNumber(val, rawToken)) {
            return val;
          }
        }
      }
    }

    // 2. Check weak "Total" lines (prefer bottom-most real Total on receipts)
    for (var i = lines.length - 1; i >= 0; i--) {
      final line = lines[i];
      if (!weakTotalKeywords.hasMatch(line) ||
          ignoreTotalKeywords.hasMatch(line)) {
        continue;
      }
      final combined = i + 1 < lines.length ? '$line ${lines[i + 1]}' : line;
      final currencyMatches = currencyAmountPattern.allMatches(combined).toList();
      if (currencyMatches.isNotEmpty) {
        final val = parseCandidate(currencyMatches.last.group(1)!);
        if (val != null) return val;
      }
      if (!_isMetadataOrBankLine(line)) {
        final numMatches = plainNumberPattern.allMatches(line).toList();
        if (numMatches.isNotEmpty) {
          final rawToken = numMatches.last.group(1)!;
          final val = parseCandidate(rawToken);
          if (val != null && !_isLikelyNonAmountNumber(val, rawToken)) {
            return val;
          }
        }
      }
      if (i + 1 < lines.length && !_isMetadataOrBankLine(lines[i + 1])) {
        final nextNums = plainNumberPattern.allMatches(lines[i + 1]).toList();
        if (nextNums.isNotEmpty) {
          final rawToken = nextNums.first.group(1)!;
          final val = parseCandidate(rawToken);
          if (val != null && !_isLikelyNonAmountNumber(val, rawToken)) {
            return val;
          }
        }
      }
    }

    // 3. Look for explicit currency symbol amounts (e.g. ₹450, Rs. 1,200)
    // Skip cashback/reward/balance lines when picking from currency candidates.
    final allCurrency = <double>[];
    for (final line in lines) {
      if (ignoreTotalKeywords.hasMatch(line)) continue;
      for (final m in currencyAmountPattern.allMatches(line)) {
        final val = parseCandidate(m.group(1)!);
        if (val != null) allCurrency.add(val);
      }
    }
    if (allCurrency.isNotEmpty) {
      allCurrency.sort();
      return allCurrency.last;
    }

    // 3b. UPI / payment screenshot amount fallback when ML Kit drops/misreads ₹
    if (_upiContextPattern.hasMatch(fullText)) {
      final upiAmount = _extractUpiFallbackAmount(lines, parseCandidate);
      if (upiAmount != null) return upiAmount;
    }

    // 4. Conversational / Hinglish expense text without ₹ symbol:
    // "I paid 450 to Blinkit", "Blinkit 450 today", "sabzi 120", "450 ka milk"
    final commandAmount = RegExp(
      r'\b(?:add|record|save|log|paid|pay|spent|spend|cost|amount|for|ka|ki|ke)\s*(?:is|of|was|rs\.?|inr)?\s*([0-9]{1,6}(?:\.[0-9]{1,2})?)\b',
      caseSensitive: false,
    ).firstMatch(fullText);
    if (commandAmount != null) {
      final val = parseCandidate(commandAmount.group(1)!);
      if (val != null) return val;
    }

    if (lines.length <= 2) {
      final hinglishAmt = RegExp(
        r'\b([0-9]{1,6}(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr|rupees?|rupaye|rupaiye|ka|ki|ke|wala|wali)\b',
        caseSensitive: false,
      ).firstMatch(fullText);
      if (hinglishAmt != null) {
        final val = parseCandidate(hinglishAmt.group(1)!);
        if (val != null) return val;
      }
    }

    if (lines.length <= 2 && fullText.length <= 120) {
      final trailing = RegExp(
        r'(?:^|\s)([0-9]{1,6}(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr|rupees?|rupaye)?(?:\s+(?:today|yesterday|aaj|kal|paid|by|split)\b.*)?$',
        caseSensitive: false,
      ).firstMatch(fullText.trim());
      if (trailing != null) {
        final val = parseCandidate(trailing.group(1)!);
        if (val != null) return val;
      }
      final leading = RegExp(
        r'^\s*([0-9]{1,6}(?:\.[0-9]{1,2})?)\s*(?:rs\.?|inr|rupees?|rupaye)?\s+(?:ka|ki|ke|for|to|on)\s+',
        caseSensitive: false,
      ).firstMatch(fullText.trim());
      if (leading != null) {
        final val = parseCandidate(leading.group(1)!);
        if (val != null) return val;
      }
    }

    return null;
  }

  static double? _extractUpiFallbackAmount(
    List<String> lines,
    double? Function(String) parseCandidate,
  ) {
    final standaloneAmount = RegExp(
      r'^(?:₹|\?|f|r|t|र|rs\.?|inr)?\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]{1,6}(?:\.[0-9]{1,2})?)\s*(?:/-)?$',
      caseSensitive: false,
    );

    // 1. Check explicit payment phrases without ₹ (e.g., "Payment of 450", "Paid 240 to ...")
    for (final line in lines.take(20)) {
      if (_isMetadataOrBankLine(line)) continue;
      final phrase = RegExp(
        r'\b(?:payment\s+of|you\s+paid|paid|sent|debited|amount)\s*(?:is|of)?\s*(?:₹|\?|f|r|rs\.?|inr)?\s*([0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?|[0-9]{1,6}(?:\.[0-9]{1,2})?)\b',
        caseSensitive: false,
      ).firstMatch(line);
      if (phrase != null) {
        final rawNum = phrase.group(1)!;
        final val = parseCandidate(rawNum);
        if (val != null && !_isLikelyNonAmountNumber(val, rawNum)) {
          return val;
        }
      }
    }

    // 2. Check standalone amount lines & right-hand columns from 2-column OCR rows ("Name  240")
    for (final line in lines.take(20)) {
      final trimmed = line.trim();
      final parts = trimmed.split(RegExp(r'\s{2,}'));
      if (parts.length >= 2) {
        final rightCol = parts.last.trim();
        final colMatch = standaloneAmount.firstMatch(rightCol);
        if (colMatch != null) {
          final rawNum = colMatch.group(1)!;
          final val = parseCandidate(rawNum);
          if (val != null && !_isLikelyNonAmountNumber(val, rawNum)) {
            return val;
          }
        }
      }

      if (_isMetadataOrBankLine(trimmed) ||
          trimmed.contains(':') ||
          trimmed.contains('@') ||
          trimmed.contains('%')) {
        continue;
      }
      final m = standaloneAmount.firstMatch(trimmed);
      if (m != null) {
        final rawNum = m.group(1)!;
        final val = parseCandidate(rawNum);
        if (val != null && !_isLikelyNonAmountNumber(val, rawNum)) {
          return val;
        }
      }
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
      if (y != null &&
          m != null &&
          d != null &&
          m >= 1 &&
          m <= 12 &&
          d >= 1 &&
          d <= 31) {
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
      if (y != null &&
          m != null &&
          d != null &&
          m >= 1 &&
          m <= 12 &&
          d >= 1 &&
          d <= 31) {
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

    // DD MMM YYYY or DD-MMM-YYYY or DD MMM 'YY (e.g. 05 Dec 2026, 05-Dec-2026, 6 Dec '26)
    // Negative lookahead (?!\s*:) prevents "6 Dec, 20:15" from matching "20" as year 2020.
    for (final m1 in RegExp(
      r"\b(\d{1,2})[ \t-]+([A-Za-z]{3,9})(?:,?[ \t]+|['-])(20\d{2}|\d{2})(?!\s*:)\b",
    ).allMatches(fullText)) {
      final d = int.tryParse(m1.group(1)!);
      final m = months[m1.group(2)!.toLowerCase()];
      var y = int.tryParse(m1.group(3)!);
      if (y != null && y < 100) y += 2000;
      if (y != null && m != null && d != null && d >= 1 && d <= 31) {
        final dt = DateTime(y, m, d);
        if (isReasonable(dt)) return dt;
      }
    }

    // MMM DD, YYYY (e.g. Dec 05, 2026)
    for (final m2 in RegExp(
      r'\b([A-Za-z]{3,9})[ \t]+(\d{1,2})[, \t]+(20\d{2})\b',
    ).allMatches(fullText)) {
      final m = months[m2.group(1)!.toLowerCase()];
      final d = int.tryParse(m2.group(2)!);
      final y = int.tryParse(m2.group(3)!);
      if (y != null && m != null && d != null && d >= 1 && d <= 31) {
        final dt = DateTime(y, m, d);
        if (isReasonable(dt)) return dt;
      }
    }

    // DD MMM or MMM DD without year (common on GPay/PhonePe screenshots, e.g. "6 Dec, 5:42 pm")
    for (final m3 in RegExp(
      r'\b(\d{1,2})[ \t]+([A-Za-z]{3,9})\b',
    ).allMatches(fullText)) {
      final d = int.tryParse(m3.group(1)!);
      final m = months[m3.group(2)!.toLowerCase()];
      if (m != null && d != null && d >= 1 && d <= 31) {
        var dt = DateTime(now.year, m, d);
        if (dt.isAfter(now.add(const Duration(days: 7)))) {
          dt = DateTime(now.year - 1, m, d);
        }
        return dt;
      }
    }
    for (final m4 in RegExp(
      r'\b([A-Za-z]{3,9})[ \t]+(\d{1,2})\b',
    ).allMatches(fullText)) {
      final m = months[m4.group(1)!.toLowerCase()];
      final d = int.tryParse(m4.group(2)!);
      if (m != null && d != null && d >= 1 && d <= 31) {
        var dt = DateTime(now.year, m, d);
        if (dt.isAfter(now.add(const Duration(days: 7)))) {
          dt = DateTime(now.year - 1, m, d);
        }
        return dt;
      }
    }

    if (RegExp(r'\b(?:parso|day\s+before\s+yesterday)\b|परसों', caseSensitive: false)
        .hasMatch(fullText)) {
      final p = now.subtract(const Duration(days: 2));
      return DateTime(p.year, p.month, p.day);
    }
    if (RegExp(r'\byesterday\b|कल', caseSensitive: false).hasMatch(fullText)) {
      final y = now.subtract(const Duration(days: 1));
      return DateTime(y.year, y.month, y.day);
    }
    if (RegExp(r'\b(?:today|aaj|kal\s+nahi)\b|आज', caseSensitive: false).hasMatch(fullText)) {
      return DateTime(now.year, now.month, now.day);
    }
    if (RegExp(r'\bkal\b', caseSensitive: false).hasMatch(fullText)) {
      final y = now.subtract(const Duration(days: 1));
      return DateTime(y.year, y.month, y.day);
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
        'doodh',
        'curd',
        'dahi',
        'bread',
        'atta',
        'rice',
        'chawal',
        'paneer',
        'eggs',
        'ande',
      ],
      'Vegetables': [
        'vegetable',
        'vegetables',
        'sabzi',
        'sabji',
        'fruits',
        'tomato',
        'tamatar',
        'onion',
        'pyaz',
        'potato',
        'aloo',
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
        'khana',
        'dinner',
        'lunch',
      ],
      'Utilities': [
        'electricity',
        'bijli',
        'power bill',
        'bescom',
        'tata power',
        'adani electricity',
        'msedcl',
        'water bill',
        'pani',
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
        'cylinder',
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
        'kiraya',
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
        'safai',
        'maid',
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
        'samosa',
        'momo',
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
    final noiseCandidatePattern = RegExp(
      r'^(?:completed|successful|success|failed|pending|payment\s*(?:successful|completed|done|failed|details)|transaction\s*(?:successful|completed|details|id)|paid\s*successfully|money\s*sent(?:\s*successfully)?|sent\s*successfully|transfer\s*details|paid\s*to|payment\s*to|sent\s*to|transferred\s*to|pay\s*to|debited\s*from|paid\s*from|credited\s*to|pay\s*again|split\s*expense|share\s*receipt|view\s*details|check\s*balance|banking\s*name|upi(?:\s*(?:id|ref|transaction\s*id|pin))?|powered\s*by\s*upi|bhim\s*upi|google\s*pay|g\s*pay|gpay|phonepe|paytm|bhim|cred|amazon\s*pay|bank|debited|credited|rs\.?|inr|today|yesterday|\d{1,2}:\d{2}(?:\s*[ap]m)?|\d+%)$',
      caseSensitive: false,
    );

    bool isNoiseCandidate(String s) {
      final lower = s.trim().toLowerCase();
      if (lower.length < 2) return true;
      if (RegExp(r'^[\d\s₹.,:/+()-]+$').hasMatch(lower)) return true;
      if (RegExp(r'^\+?\d[\d\s-]{6,}$').hasMatch(lower)) return true;
      if (lower.contains('@')) return true;
      if (noiseCandidatePattern.hasMatch(lower)) return true;
      if (_isMetadataOrBankLine(lower)) return true;
      return false;
    }

    String cleanPayee(String raw) {
      var cleaned = raw.trim();
      // Strip trailing amounts from 2-column OCR rows like "Sharma Vegetables  ₹240" or "Sharma  240"
      cleaned = cleaned.replaceAll(
        RegExp(
          r'\s*(?:₹|rs\.?|inr)\s*[0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?\s*(?:/-)?$',
          caseSensitive: false,
        ),
        '',
      );
      cleaned = cleaned.replaceAll(
        RegExp(
          r'\s{2,}(?:₹|\?|f|r|t|र)?\s*[0-9]{1,3}(?:,[0-9]{2,3})*(?:\.[0-9]{1,2})?\s*(?:/-)?$',
          caseSensitive: false,
        ),
        '',
      );
      cleaned = cleaned.replaceAll(
        RegExp(r'\s+(?:at|on)\s+\d.*$', caseSensitive: false),
        '',
      );
      cleaned = cleaned.replaceAll(
        RegExp(r'\s+(?:is\s+)?successful\b.*$', caseSensitive: false),
        '',
      );
      return cleaned.replaceAll(RegExp(r'^[:\-\s]+|[:\-\s]+$'), '').trim();
    }

    // 1. Check UPI / payment app phrases: "Paid to <Merchant>", "To: <Merchant>", "Banking Name: <Merchant>"
    final labeledPayeeLine = RegExp(
      r'^(?:paid\s+to|payment\s+to|sent\s+to|transferred\s+to|pay\s+to|banking\s+name|payee\s+name|merchant\s+name|beneficiary|receiver|to)\s*[:\-]\s*(.+)$',
      caseSensitive: false,
    );
    final spacePayeeLine = RegExp(
      r'^(?:paid\s+to|payment\s+to|sent\s+to|transferred\s+to|pay\s+to)\s+(.+)$',
      caseSensitive: false,
    );
    final headerOnlyLine = RegExp(
      r'^(?:paid\s+to|payment\s+to|sent\s+to|transferred\s+to|pay\s+to|banking\s+name|payee\s+name|merchant\s+name|to)\s*[:\-]?$',
      caseSensitive: false,
    );

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];

      final labeled = labeledPayeeLine.firstMatch(line);
      if (labeled != null) {
        final candidate = cleanPayee(labeled.group(1)!);
        if (!isNoiseCandidate(candidate)) {
          return candidate;
        }
      }

      final spaced = spacePayeeLine.firstMatch(line);
      if (spaced != null) {
        final candidate = cleanPayee(spaced.group(1)!);
        if (!isNoiseCandidate(candidate)) {
          return candidate;
        }
      }

      if (headerOnlyLine.hasMatch(line)) {
        for (var offset = 1; offset <= 3 && i + offset < lines.length; offset++) {
          final nextLine = lines[i + offset].trim();
          final bankingMatch = RegExp(
            r'^(?:banking\s+name|payee\s+name|merchant\s+name)\s*[:\-]\s*(.+)$',
            caseSensitive: false,
          ).firstMatch(nextLine);
          final rawCandidate = bankingMatch != null
              ? bankingMatch.group(1)!
              : nextLine;
          final candidate = cleanPayee(rawCandidate);
          if (!isNoiseCandidate(candidate)) {
            return candidate;
          }
        }
      }
    }

    // Also handle "Banking Name: SHARMA VEGETABLES" anywhere on UPI screenshots
    for (final line in lines) {
      final bankingMatch = RegExp(
        r'^(?:banking\s+name|payee\s+name|merchant\s+name)\s*[:\-]\s*(.+)$',
        caseSensitive: false,
      ).firstMatch(line);
      if (bankingMatch != null) {
        final candidate = cleanPayee(bankingMatch.group(1)!);
        if (!isNoiseCandidate(candidate)) {
          return candidate;
        }
      }
    }

    final upiInline = RegExp(
      r'(?:paid[ \t]+(?:₹?[ \t]*[0-9,.]+[ \t]+)?to|payment[ \t]+(?:of[ \t]+₹?[ \t]*[0-9,.]+[ \t]+)?to|sent[ \t]+(?:₹?[ \t]*[0-9,.]+[ \t]+)?to|transferred[ \t]+to)[ \t]+([A-Za-z][A-Za-z0-9 &._-]{1,38})',
      caseSensitive: false,
    ).firstMatch(fullText);
    if (upiInline != null) {
      final rawInline = upiInline.group(1)!.replaceAll(
        RegExp(
          r'\s+(?:today|yesterday|aaj|kal|for|via|using|from|on|dated)\b.*$',
          caseSensitive: false,
        ),
        '',
      );
      final candidate = cleanPayee(rawInline);
      if (!isNoiseCandidate(candidate)) {
        return candidate;
      }
    }

    // 2. Known brand / merchant detection
    const knownBrands = [
      'Blinkit',
      'Zepto',
      'BigBasket',
      'Instamart',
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
      'Rapido',
    ];
    final lower = fullText.toLowerCase();
    for (final brand in knownBrands) {
      if (lower.contains(brand.toLowerCase())) {
        return brand;
      }
    }

    const utilityTitles = [
      ('electricity bill', 'Electricity Bill'),
      ('bescom', 'Electricity Bill'),
      ('tata power', 'Electricity Bill'),
      ('mseb', 'Electricity Bill'),
      ('adani electricity', 'Electricity Bill'),
      ('broadband', 'Broadband / WiFi Bill'),
      ('wifi bill', 'WiFi Bill'),
      ('gas bill', 'Gas Bill'),
      ('lpg', 'Gas Cylinder'),
      ('rent receipt', 'Monthly Rent'),
      ('house rent', 'Monthly Rent'),
    ];
    for (final entry in utilityTitles) {
      if (lower.contains(entry.$1)) {
        return entry.$2;
      }
    }

    // 3. First meaningful non-boilerplate line on receipt
    final boilerplate = RegExp(
      r'^(?:tax\s*invoice|invoice|receipt|bill\s*of\s*supply|cash\s*memo|welcome|thank\s*you|duplicate|original|gstin|gst\s*no|fssai|cin|phone|tel|mob|date|time|order\s*id|upi|upi\s*id|upi\s*ref|upi\s*transaction|transaction|transfer\s*details|payment\s*details|completed|successful|success|failed|pending|payment\s*successful|paid\s*successfully|transaction\s*successful|money\s*sent|sent\s*successfully|payment\s*completed|paid\s*to|payment\s*to|sent\s*to|transferred\s*to|debited\s*from|from\s*:|pay\s*again|split\s*expense|share\s*receipt|view\s*details|check\s*balance|banking\s*name|phonepe|google\s*pay|g\s*pay|gpay|paytm|bhim|cred|amazon\s*pay|fampay|powered\s*by|name|item|description|particulars|qty|quantity|rate|price|unit|remarks?|4g|5g|lte|volte)\b.*$',
      caseSensitive: false,
    );
    for (final line in lines.take(10)) {
      final cleaned = cleanPayee(line);
      if (cleaned.length < 3 || cleaned.length > 48) continue;
      if (boilerplate.hasMatch(cleaned) || isNoiseCandidate(cleaned)) continue;
      if (RegExp(r'^\d{1,2}:\d{2}').hasMatch(cleaned)) continue;
      if (RegExp(
        r'^\d{1,2}[\s./-]+(?:[A-Za-z]{3,9}|\d{1,2})(?:[\s./-]+\d{2,4})?',
      ).hasMatch(cleaned)) {
        continue;
      }
      return cleaned;
    }

    // 3b. Conversational Hinglish/English natural sentences (1-2 lines)
    if (lines.length <= 2) {
      final conv = lines.join(' ');
      final strippedConv = conv
          .replaceAll(
            RegExp(
              r'\b(?:sabke\s+liye|sab\s+ke\s+liye|except\s+.*|excluding\s+.*|exclude\s+.*|'
              r"(?:and\s+)?(?:not\s+includ(?:e|ing)|don'?t\s+include|do\s+not\s+include)\s+.*|"
              r'without\s+.*|split\s+(?:with|between|among)\s+.*|share\s+with\s+.*|'
              r'ko\s+\d+\s*(?:logon|log|people|roommates|members).*|'
              r'(?:bas|sirf|only|just)\s+.*?(?:ke\s+liye|chhor\s*ke|chhod\s*ke|chhodkar|ke\s+bina|ke\s+alawa).*|'
              r'paid\s+by\s+.*|maine\s+(?:diya|pay\s+kiya|bhar\s+diya).*)\s*$',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      final convSource = strippedConv.isNotEmpty ? strippedConv : conv;
      final convPatterns = [
        RegExp(
          r'(?:₹|rs\.?|inr)?\s*[0-9,]+(?:\.[0-9]+)?\s*(?:rs\.?|inr|rupees?|rupaye|rupaiye)?\s*(?:ka|ki|ke|for|to)\s+([A-Za-z\u0900-\u097F][A-Za-z0-9\u0900-\u097F &.\x27-]{1,45}?)(?=\s+(?:expense|mangwaya|order\s*kiya|laya|liya|kharida|bhar\s*diya|pay\s*kiya|diya|kiya|add\s+karo|record\s+karo|save\s+karo|karo|jodo|today|yesterday|aaj|kal|parso|tha|thi|the|hai|hoon|hu|paid|by|split|ko)\b|$)',
          caseSensitive: false,
        ),
        RegExp(
          r'(?:(?:₹|rs\.?|inr)\s*[0-9,]+(?:\.[0-9]+)?|[0-9,]+(?:\.[0-9]+)?\s*(?:rs\.?|inr|rupees?|rupaye|rupaiye))\s+([A-Za-z\u0900-\u097F][A-Za-z0-9\u0900-\u097F &.\x27-]{1,45}?)(?=\s+(?:expense|mangwaya|order\s*kiya|laya|liya|kharida|bhar\s*diya|pay\s*kiya|diya|kiya|add\s+karo|record\s+karo|save\s+karo|karo|jodo|today|yesterday|aaj|kal|parso|tha|thi|the|hai|hoon|hu|paid|by|split|ko)\b|$)',
          caseSensitive: false,
        ),
        RegExp(
          r'^\s*(?:bhai|yaar|dosto|aaj|kal|parso|subah|raat|sham|maine|humne|mere|mera|meri|\s)*([A-Za-z\u0900-\u097F][A-Za-z0-9\u0900-\u097F &.\x27-]{1,45}?)\s+(?:laya|liya|mangwaya|kharida|ka|ki|ke|for)?\s*(?:₹|rs\.?|inr)?\s*[0-9,]+(?:\.[0-9]+)?\b',
          caseSensitive: false,
        ),
      ];
      const stopWords = {'karo', 'mere', 'mera', 'meri', 'aaj', 'kal', 'parso', 'expense', 'bill', 'record', 'add', 'save', 'split'};
      for (final pat in convPatterns) {
        final m = pat.firstMatch(convSource);
        if (m != null) {
          var cand = m
              .group(1)!
              .replaceAll(
                RegExp(
                  r'^(?:bhai|yaar|dosto|aaj|kal|parso|subah|raat|sham|maine|humne|mere|mera|meri|se)\s+',
                  caseSensitive: false,
                ),
                '',
              )
              .replaceAll(
                RegExp(
                  r'\s+(?:expense|mangwaya|order\s*kiya|laya|liya|kharida|bhar\s*diya|pay\s*kiya|diya|kiya|add\s+karo|record\s+karo|save\s+karo|karo|tha|thi|the|hai|hoon|hu)$',
                  caseSensitive: false,
                ),
                '',
              )
              .trim();
          if (cand.length >= 2 &&
              cand.length <= 48 &&
              !stopWords.contains(cand.toLowerCase()) &&
              !isNoiseCandidate(cand) &&
              !boilerplate.hasMatch(cand)) {
            return cand;
          }
        }
      }
    }

    // 4. Named UPI ID fallback (e.g. sharma.vegetables@okicici -> "Sharma Vegetables")
    for (final line in lines) {
      if (RegExp(r'^from\s*[:\-]', caseSensitive: false).hasMatch(line)) {
        continue;
      }
      final vpaMatch = RegExp(
        r'\b([A-Za-z][A-Za-z0-9._-]{2,30})@(?:ok[a-z]+|ybl|ibl|axl|paytm|ptsbi|pthdfc|ptaxis|ptys|sbi|icici|hdfcbank|upi|axisbank|kotak)\b',
        caseSensitive: false,
      ).firstMatch(line);
      if (vpaMatch != null) {
        final handle = vpaMatch
            .group(1)!
            .replaceAll(RegExp(r'[._-]+'), ' ')
            .replaceAll(RegExp(r'\b\d{4,}\b'), '')
            .trim();
        if (handle.length >= 3 && RegExp(r'[A-Za-z]{2,}').hasMatch(handle)) {
          return handle
              .split(RegExp(r'\s+'))
              .where((w) => w.isNotEmpty)
              .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
              .join(' ');
        }
      }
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
      r'(?:upi\s*(?:ref(?:\s*no)?|transaction\s*id)|utr|txn\s*id|transaction\s*id|order\s*(?:id|no)|invoice\s*(?:id|no))[:#\s\n-]*([A-Za-z0-9-]{4,28})',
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
