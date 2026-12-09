import 'dart:io';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yeetrip/core/constants/categories.dart';
import 'package:yeetrip/core/gemini_receipt_scanner_service.dart';

void main() {
  group('GeminiReceiptScannerService Tests', () {
    test('parses clean Gemini JSON response accurately', () {
      const jsonStr = '''
{
  "merchantName": "Cafe Alchemia",
  "totalAmount": 945.50,
  "date": "2026-11-20",
  "category": "Food",
  "candidateAmounts": [945.50, 800.00, 145.50],
  "items": ["Cold Brew Coffee - 180.00", "Avocado Toast - 350.00", "Pasta Primavera - 415.50"],
  "rawTextSummary": "Cafe Alchemia Tax Invoice Total: 945.50"
}
''';

      final result = GeminiReceiptScannerService.parseGeminiJsonResponse(jsonStr);

      expect(result.merchantName, equals('Cafe Alchemia'));
      expect(result.amountPaise, equals(94550));
      expect(result.date, equals(DateTime(2026, 11, 20)));
      expect(result.suggestedCategory, equals(TripCategory.food.key));
      expect(result.candidateAmountsPaise, containsAll([94550, 80000, 14550]));
      expect(result.items.length, equals(3));
      expect(result.confidence, equals(0.95));
      expect(result.notes, contains('Gemini Vision AI'));
    });

    test('strips markdown ```json code blocks from Gemini response', () {
      const markdownJson = '''
```json
{
  "merchantName": "Indian Oil Fuel Station",
  "totalAmount": 2000.00,
  "date": "15/11/2026",
  "category": "Transport",
  "candidateAmounts": [2000.00],
  "items": ["Petrol 19.14L"],
  "rawTextSummary": "Indian Oil Fuel Station Total 2000"
}
```
''';

      final result = GeminiReceiptScannerService.parseGeminiJsonResponse(markdownJson);

      expect(result.merchantName, equals('Indian Oil Fuel Station'));
      expect(result.amountPaise, equals(200000));
      expect(result.suggestedCategory, equals(TripCategory.transport.key));
      expect(result.date, equals(DateTime(2026, 11, 15)));
    });

    test('throws GeminiReceiptException on malformed JSON', () {
      expect(
        () => GeminiReceiptScannerService.parseGeminiJsonResponse('Not valid JSON'),
        throwsA(isA<GeminiReceiptException>()),
      );
    });

    test('handles missing or null fields gracefully', () {
      const sparseJson = '''
{
  "merchantName": null,
  "totalAmount": null,
  "date": null,
  "category": null
}
''';

      final result = GeminiReceiptScannerService.parseGeminiJsonResponse(sparseJson);

      expect(result.merchantName, isNull);
      expect(result.amountPaise, isNull);
      expect(result.date, isNull);
      expect(result.suggestedCategory, equals(TripCategory.food.key));
      expect(result.confidence, equals(0.60));
    });

    test('defaults model name to gemini-3.5-flash-lite unless overridden', () {
      expect(GeminiReceiptScannerService.defaultModelName, equals('gemini-3.5-flash-lite'));
    });

    test('throws GeminiReceiptException when receipt image file is missing or empty', () async {
      final tempDir = await Directory.systemTemp.createTemp('yeetrip_gemini_test_');
      addTearDown(() => tempDir.delete(recursive: true));

      final emptyFile = File('${tempDir.path}/empty.jpg');
      await emptyFile.writeAsBytes(const []);

      const service = GeminiReceiptScannerService();

      await expectLater(
        service.scanReceiptImage('${tempDir.path}/does_not_exist.jpg'),
        throwsA(
          isA<GeminiReceiptException>().having(
            (e) => e.message,
            'message',
            contains('not found'),
          ),
        ),
      );

      await expectLater(
        service.scanReceiptImage(emptyFile.path),
        throwsA(
          isA<GeminiReceiptException>().having(
            (e) => e.message,
            'message',
            contains('empty'),
          ),
        ),
      );
    });

    test('throws GeminiReceiptException when Firebase is not initialized', () async {
      final tempDir = await Directory.systemTemp.createTemp('yeetrip_gemini_uninit_');
      addTearDown(() => tempDir.delete(recursive: true));

      final imageFile = File('${tempDir.path}/bill.jpg');
      await imageFile.writeAsBytes([1, 2, 3, 4]);

      const service = GeminiReceiptScannerService();
      expect(service.isAvailable, isFalse);

      await expectLater(
        service.scanReceiptImage(imageFile.path),
        throwsA(
          isA<GeminiReceiptException>().having(
            (e) => e.message,
            'message',
            contains('Firebase is not initialized'),
          ),
        ),
      );
    });

    test('scanReceiptImage uses configured model, detects MIME type, and parses response', () async {
      final tempDir = await Directory.systemTemp.createTemp('yeetrip_gemini_scan_');
      addTearDown(() => tempDir.delete(recursive: true));

      final pngFile = File('${tempDir.path}/invoice.png');
      await pngFile.writeAsBytes([137, 80, 78, 71]);

      String? capturedModel;
      String? capturedMimeType;
      String? capturedPrompt;
      int? capturedByteLength;

      final service = GeminiReceiptScannerService(
        visionCallerOverride: ({
          required String modelName,
          required String promptText,
          required String mimeType,
          required imageBytes,
        }) async {
          capturedModel = modelName;
          capturedPrompt = promptText;
          capturedMimeType = mimeType;
          capturedByteLength = imageBytes.length;
          return '''
{
  "merchantName": "Swiggy Instamart",
  "totalAmount": 612.75,
  "date": "2026-12-01",
  "category": "Food",
  "candidateAmounts": [612.75, 580.00],
  "items": ["Coffee - 580.00"],
  "rawTextSummary": "Swiggy Instamart Total 612.75"
}
''';
        },
      );

      final result = await service.scanReceiptImage(pngFile.path);

      expect(capturedModel, equals(GeminiReceiptScannerService.defaultModelName));
      expect(capturedMimeType, equals('image/png'));
      expect(capturedByteLength, equals(4));
      expect(capturedPrompt, contains('Net Payable / Grand Total'));
      expect(result.merchantName, equals('Swiggy Instamart'));
      expect(result.amountPaise, equals(61275));
      expect(result.imagePath, equals(pngFile.path));

      await service.scanReceiptImage(pngFile.path, modelName: 'gemini-3.5-flash');
      expect(capturedModel, equals('gemini-3.5-flash'));
    });

    test('maps Firebase AI quota and network errors to GeminiReceiptException', () async {
      final tempDir = await Directory.systemTemp.createTemp('yeetrip_gemini_err_');
      addTearDown(() => tempDir.delete(recursive: true));

      final webpFile = File('${tempDir.path}/receipt.webp');
      await webpFile.writeAsBytes([82, 73, 70, 70]);

      final quotaService = GeminiReceiptScannerService(
        visionCallerOverride: ({
          required String modelName,
          required String promptText,
          required String mimeType,
          required imageBytes,
        }) async {
          throw QuotaExceeded('quota exceeded');
        },
      );

      await expectLater(
        quotaService.scanReceiptImage(webpFile.path),
        throwsA(
          isA<GeminiReceiptException>().having(
            (e) => e.message,
            'message',
            contains('quota exceeded'),
          ),
        ),
      );

      final emptyService = GeminiReceiptScannerService(
        visionCallerOverride: ({
          required String modelName,
          required String promptText,
          required String mimeType,
          required imageBytes,
        }) async =>
            '   ',
      );

      await expectLater(
        emptyService.scanReceiptImage(webpFile.path),
        throwsA(
          isA<GeminiReceiptException>().having(
            (e) => e.message,
            'message',
            contains('did not return any response'),
          ),
        ),
      );
    });
  });
}
