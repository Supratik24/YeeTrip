import 'dart:convert';
import 'dart:io';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_logger.dart';
import 'constants/categories.dart';
import 'money.dart';
import 'receipt_parser.dart';

/// Exception thrown when Gemini Vision receipt extraction fails.
class GeminiReceiptException implements Exception {
  final String message;
  const GeminiReceiptException(this.message);

  @override
  String toString() => message;
}

/// Signature for injecting a custom Gemini Vision call in unit tests.
typedef GeminiVisionCaller = Future<String?> Function({
  required String modelName,
  required String promptText,
  required String mimeType,
  required Uint8List imageBytes,
});

/// Service that leverages Firebase AI Logic (Gemini Developer API)
/// to analyze, transcribe, and structure physical receipts & tax invoices.
class GeminiReceiptScannerService {
  final GeminiVisionCaller? visionCallerOverride;

  const GeminiReceiptScannerService({
    @visibleForTesting this.visionCallerOverride,
  });

  static const String _envModelName = String.fromEnvironment(
    'GEMINI_MODEL',
    defaultValue: 'gemini-3.5-flash-lite',
  );

  /// Default model identifier, configurable via `--dart-define GEMINI_MODEL`.
  static const String defaultModelName =
      _envModelName == '' ? 'gemini-3.5-flash-lite' : _envModelName;

  /// Whether Firebase is initialized (or a test caller is injected) for AI requests.
  bool get isAvailable =>
      visionCallerOverride != null || Firebase.apps.isNotEmpty;

  /// Scans a receipt image file using the Gemini Multimodal Vision API.
  Future<ReceiptData> scanReceiptImage(String imagePath, {String? modelName}) async {
    final file = File(imagePath);
    if (!await file.exists()) {
      throw const GeminiReceiptException('Receipt image file not found on device.');
    }

    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      throw const GeminiReceiptException('Receipt image file is empty.');
    }

    // Determine mime type from extension
    final pathLower = imagePath.toLowerCase();
    String mimeType = 'image/jpeg';
    if (pathLower.endsWith('.png')) {
      mimeType = 'image/png';
    } else if (pathLower.endsWith('.webp')) {
      mimeType = 'image/webp';
    }

    try {
      final resolvedModel =
          (modelName != null && modelName.trim().isNotEmpty)
              ? modelName.trim()
              : defaultModelName;

      if (visionCallerOverride == null && Firebase.apps.isEmpty) {
        throw const GeminiReceiptException(
          'Firebase is not initialized. Please complete Firebase setup and restart the app.',
        );
      }

      final promptText = '''
You are an expert Indian physical receipt and tax invoice transcription engine.
Analyze this receipt image carefully. Read all text, totals, taxes, dates, and item lines.
Extract and return a single valid JSON object strictly matching this schema:
{
  "merchantName": "Store/Restaurant/Business name, or null",
  "totalAmount": 1845.50 (final grand total / net payable amount as a number, or null),
  "date": "YYYY-MM-DD or DD/MM/YYYY string, or null",
  "category": "Food" | "Transport" | "Stay" | "Activities" | "Shopping" | "Buffer",
  "candidateAmounts": [1845.50, 1450.00, 72.50, 36.25],
  "items": ["Item name and price"],
  "lineItems": [
    {"name": "King Fish Rava Fry", "qty": 1, "amount": 450.00, "isTaxOrFee": false},
    {"name": "CGST 2.5%", "qty": 1, "amount": 36.25, "isTaxOrFee": true}
  ],
  "rawTextSummary": "Plain text summary of the receipt lines"
}

Important Rules:
- The "totalAmount" MUST be the final Net Payable / Grand Total (do not confuse with Subtotal or tax amounts).
- Collect all valid monetary amounts visible on the receipt in "candidateAmounts" in descending order.
- "category" MUST be one of: Food, Transport, Stay, Activities, Shopping, Buffer.
- Return ONLY the raw JSON object.
''';

      final String? rawResponseText;
      if (visionCallerOverride != null) {
        rawResponseText = await visionCallerOverride!(
          modelName: resolvedModel,
          promptText: promptText,
          mimeType: mimeType,
          imageBytes: bytes,
        );
      } else {
        final model = FirebaseAI.googleAI().generativeModel(
          model: resolvedModel,
          generationConfig: GenerationConfig(
            responseMimeType: 'application/json',
            temperature: 0.1,
          ),
        );

        final response = await model.generateContent([
          Content.multi([
            TextPart(promptText),
            InlineDataPart(mimeType, bytes),
          ]),
        ]);
        rawResponseText = response.text;
      }

      final responseText = rawResponseText?.trim();
      if (responseText == null || responseText.isEmpty) {
        throw const GeminiReceiptException('Gemini did not return any response for this image.');
      }

      return parseGeminiJsonResponse(responseText).copyWith(imagePath: imagePath);
    } on GeminiReceiptException {
      rethrow;
    } on InvalidApiKey {
      throw const GeminiReceiptException('Invalid Gemini API key. Please check your Firebase configuration.');
    } on QuotaExceeded {
      throw const GeminiReceiptException('Gemini API quota exceeded. Please try again later.');
    } on ServiceApiNotEnabled catch (e) {
      throw GeminiReceiptException(e.message);
    } on UnsupportedUserLocation catch (e) {
      throw GeminiReceiptException(e.message);
    } catch (e) {
      debugPrint('Gemini Vision OCR API Error: $e');
      final errorStr = e.toString();
      if (errorStr.contains('API_KEY_INVALID') || errorStr.contains('API key not valid')) {
        throw const GeminiReceiptException('Invalid Gemini API key. Please check your Firebase configuration.');
      } else if (errorStr.contains('QUOTA_EXCEEDED') || errorStr.contains('Resource has been exhausted')) {
        throw const GeminiReceiptException('Gemini API quota exceeded. Please try again later.');
      } else if (errorStr.contains('SocketException') || errorStr.contains('Network is unreachable')) {
        throw const GeminiReceiptException('Network error. Please check your internet connection.');
      }
      throw GeminiReceiptException('Failed to scan bill with Gemini: $e');
    }
  }

  /// Parses the JSON output from Gemini into a structured [ReceiptData].
  static ReceiptData parseGeminiJsonResponse(String jsonString) {
    var cleaned = jsonString.trim();
    // Strip markdown code fences if present
    if (cleaned.startsWith('```json')) {
      cleaned = cleaned.substring(7);
    } else if (cleaned.startsWith('```')) {
      cleaned = cleaned.substring(3);
    }
    if (cleaned.endsWith('```')) {
      cleaned = cleaned.substring(0, cleaned.length - 3);
    }
    cleaned = cleaned.trim();

    try {
      final map = jsonDecode(cleaned) as Map<String, dynamic>;

      // Merchant
      final merchantName = map['merchantName'] as String?;

      // Total Amount
      int? amountPaise;
      final rawTotal = map['totalAmount'];
      if (rawTotal != null) {
        try {
          amountPaise = Money.decimalStringToPaise(rawTotal.toString());
        } catch (e, st) {
          AppLogger.logError('Failed to parse Gemini totalAmount', e, st);
        }
      }

      // Date
      DateTime? date;
      final rawDate = map['date'] as String?;
      if (rawDate != null && rawDate.isNotEmpty) {
        date = _tryParseDateString(rawDate);
      }

      // Category
      final rawCat = map['category'] as String?;
      final category = _mapCategory(rawCat);

      // Candidate amounts
      final candidateAmounts = <int>[];
      final rawCandidates = map['candidateAmounts'];
      if (rawCandidates is List) {
        for (final item in rawCandidates) {
          try {
            final paise = Money.decimalStringToPaise(item.toString());
            if (paise >= 100 && !candidateAmounts.contains(paise)) {
              candidateAmounts.add(paise);
            }
          } catch (e, st) {
            AppLogger.logError('Failed to parse Gemini candidateAmount', e, st);
          }
        }
      }
      if (amountPaise != null && !candidateAmounts.contains(amountPaise)) {
        candidateAmounts.insert(0, amountPaise);
      }
      candidateAmounts.sort((a, b) => b.compareTo(a));

      // Items & structured line items
      final items = <String>[];
      final rawItems = map['items'];
      if (rawItems is List) {
        for (final item in rawItems) {
          final str = item.toString().trim();
          if (str.isNotEmpty) items.add(str);
        }
      }

      final lineItems = <ReceiptLineItem>[];
      final rawLineItems = map['lineItems'];
      if (rawLineItems is List) {
        var idx = 0;
        for (final rawLi in rawLineItems) {
          if (rawLi is! Map) continue;
          final name = (rawLi['name'] ?? '').toString().trim();
          final rawAmt = rawLi['amount'];
          if (name.isEmpty || rawAmt == null) continue;
          try {
            final paise = Money.decimalStringToPaise(rawAmt.toString());
            if (paise <= 0) continue;
            final qtyVal = rawLi['qty'];
            final qty = qtyVal is num ? qtyVal.round().clamp(1, 999) : 1;
            final isFee = rawLi['isTaxOrFee'] == true;
            idx++;
            lineItems.add(
              ReceiptLineItem(
                id: 'gemini_item_$idx',
                name: name,
                quantity: qty,
                amountPaise: paise,
                isTaxOrFee: isFee,
              ),
            );
          } catch (e, st) {
            AppLogger.logError('Failed to parse Gemini lineItem', e, st);
          }
        }
      } else if (items.isNotEmpty) {
        lineItems.addAll(ReceiptParser.extractLineItems(items));
      }

      final summary = (map['rawTextSummary'] as String?) ?? cleaned;

      return ReceiptData(
        amountPaise: amountPaise,
        merchantName: merchantName,
        date: date,
        suggestedCategory: category,
        confidence: amountPaise != null ? 0.95 : 0.60,
        rawText: summary,
        candidateAmountsPaise: candidateAmounts,
        items: items,
        lineItems: lineItems,
        notes: 'Scanned with Gemini Vision AI model',
      );
    } catch (e) {
      throw GeminiReceiptException('Failed to parse Gemini response JSON: $e');
    }
  }

  static DateTime? _tryParseDateString(String str) {
    final parsed = DateTime.tryParse(str);
    if (parsed != null) return parsed;

    // Check DD/MM/YYYY
    final parts = str.split(RegExp(r'[\/\-\.]'));
    if (parts.length == 3) {
      try {
        if (parts[0].length == 4) {
          return DateTime(int.parse(parts[0]), int.parse(parts[1]), int.parse(parts[2]));
        } else {
          var y = int.parse(parts[2]);
          if (y < 100) y += 2000;
          return DateTime(y, int.parse(parts[1]), int.parse(parts[0]));
        }
      } catch (e, st) {
        AppLogger.logError('Failed to parse Gemini receipt date string', e, st);
      }
    }
    return null;
  }

  static String _mapCategory(String? cat) {
    if (cat == null) return TripCategory.food.key;
    final lower = cat.toLowerCase();
    for (final c in TripCategory.all) {
      if (c.key.toLowerCase() == lower) return c.key;
    }
    return TripCategory.food.key;
  }
}

/// Riverpod provider for [GeminiReceiptScannerService].
final geminiReceiptScannerServiceProvider = Provider<GeminiReceiptScannerService>((ref) {
  return const GeminiReceiptScannerService();
});
