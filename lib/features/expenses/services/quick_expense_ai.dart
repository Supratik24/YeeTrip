import 'dart:async';
import 'dart:convert';

import 'package:firebase_ai/firebase_ai.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../../core/app_logger.dart';
import '../../../core/constants/categories.dart';
import '../../../core/gemini_receipt_scanner_service.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/quick_expense_parser.dart';

/// Optional Gemini pass that understands free-form English/Hindi/Hinglish
/// expense sentences. Always falls back to [QuickExpenseParser] offline.
abstract final class QuickExpenseAi {
  static bool get isAvailable => Firebase.apps.isNotEmpty;

  static Future<QuickExpenseDraft> parse(
    String input,
    List<Traveler> travelers, {
    Duration timeout = const Duration(seconds: 6),
  }) async {
    final offline = QuickExpenseParser.parse(input, travelers);
    if (!isAvailable || input.trim().isEmpty) return offline;
    try {
      final model = FirebaseAI.googleAI().generativeModel(
        model: GeminiReceiptScannerService.defaultModelName,
        generationConfig: GenerationConfig(
          responseMimeType: 'application/json',
          temperature: 0,
        ),
      );
      final names = travelers.map((t) => t.name).toList();
      final categories = TripCategory.all.map((c) => c.key).toList();
      final prompt =
          '''
You convert one spoken/typed group-trip expense (English, Hindi or Hinglish) into JSON.
Group members: ${jsonEncode(names)}
Allowed categories: ${jsonEncode(categories)}
Rules:
- "amount" is a number in rupees (1.5k = 1500). null if missing.
- "payer" is one member name exactly as listed, or null if the speaker ("I", "maine") paid or it is unclear.
- "participants" lists member names who share the cost; [] means everyone.
- "personal" is true if only the payer should bear it.
- "description" is a short title (2-5 words) in English, no amount or names.
Return only: {"description":string,"amount":number|null,"payer":string|null,"participants":[string],"personal":bool,"category":string}
Input: ${jsonEncode(input.trim())}
''';
      final response = await model
          .generateContent([Content.text(prompt)])
          .timeout(timeout);
      final raw = response.text?.trim();
      if (raw == null || raw.isEmpty) return offline;
      final json = jsonDecode(raw);
      if (json is! Map) return offline;

      String? idFor(Object? name) {
        if (name is! String) return null;
        final n = name.trim().toLowerCase();
        for (final t in travelers) {
          if (t.name.trim().toLowerCase() == n) return t.id;
        }
        return null;
      }

      final amount = json['amount'];
      final amountPaise = amount is num && amount > 0
          ? (amount * 100).round()
          : offline.amountPaise;
      final payerId = idFor(json['payer']) ?? offline.payerId;
      final personal = json['personal'] == true;
      final listed = (json['participants'] is List)
          ? (json['participants'] as List)
                .map(idFor)
                .whereType<String>()
                .toSet()
          : <String>{};
      final participants = personal
          ? {?payerId}
          : (listed.isEmpty
                ? travelers.map((t) => t.id).toSet()
                : {...listed, ?payerId});
      final category = json['category'];
      final desc = (json['description'] as String?)?.trim();

      return QuickExpenseDraft(
        description: (desc != null && desc.isNotEmpty)
            ? desc
            : offline.description,
        amountPaise: amountPaise,
        payerId: payerId,
        participantIds: participants,
        isPersonal: personal,
        categoryKey:
            category is String && TripCategory.all.any((c) => c.key == category)
            ? category
            : null,
      );
    } catch (e, st) {
      AppLogger.logError('Quick expense AI parse failed; using offline', e, st);
      return offline;
    }
  }
}
