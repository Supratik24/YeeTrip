import '../../../../core/ml/smart_categorizer.dart';
import '../../../../core/money.dart';

/// Structured expense suggestion parsed from a payment app or bank notification/SMS.
class DetectedPaymentEvent {
  final String id;
  final String appName;
  final String merchant;
  final int amountPaise;
  final String currencyCode;
  final String suggestedCategory;
  final DateTime timestamp;
  final String rawText;

  const DetectedPaymentEvent({
    required this.id,
    required this.appName,
    required this.merchant,
    required this.amountPaise,
    this.currencyCode = 'INR',
    required this.suggestedCategory,
    required this.timestamp,
    required this.rawText,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'appName': appName,
        'merchant': merchant,
        'amountPaise': amountPaise,
        'currencyCode': currencyCode,
        'suggestedCategory': suggestedCategory,
        'timestamp': timestamp.toUtc().toIso8601String(),
        'rawText': rawText,
      };

  factory DetectedPaymentEvent.fromJson(Map<String, dynamic> map) {
    return DetectedPaymentEvent(
      id: (map['id'] ?? '').toString(),
      appName: (map['appName'] ?? 'Payment Alert').toString(),
      merchant: (map['merchant'] ?? 'Merchant').toString(),
      amountPaise: (map['amountPaise'] as num?)?.toInt() ?? 0,
      currencyCode: (map['currencyCode'] ?? 'INR').toString(),
      suggestedCategory: (map['suggestedCategory'] ?? 'Food').toString(),
      timestamp: DateTime.tryParse((map['timestamp'] ?? '').toString()) ??
          DateTime.now(),
      rawText: (map['rawText'] ?? '').toString(),
    );
  }
}

/// Pure Dart parser extracting outgoing payments from GPay, PhonePe, Paytm, Apple Pay,
/// iCloud Pay, UPI, and bank SMS/notification strings.
class PaymentNotificationParser {
  PaymentNotificationParser._();

  static const _categorizer = SmartCategorizer();

  static const _ignoreKeywords = [
    'credited',
    'received from',
    'refund',
    'cashback',
    'otp',
    'verification code',
    'requested money',
    'collect request',
    'failed',
    'declined',
  ];

  static const _debitKeywords = [
    'paid',
    'sent',
    'debited',
    'spent',
    'payment of',
    'purchased',
    'transferred',
    'upi',
    'gpay',
    'apple pay',
    'google pay',
    'phonepe',
    'paytm',
  ];

  /// Attempts to parse an outgoing payment notification. Returns `null` if the text
  /// is not a valid debit/payment alert.
  static DetectedPaymentEvent? parse({
    String title = '',
    required String body,
    String? packageName,
    DateTime? timestamp,
    String? id,
  }) {
    final combined = '$title $body'.trim();
    if (combined.isEmpty) return null;
    final lower = combined.toLowerCase();

    if (_ignoreKeywords.any((kw) => lower.contains(kw))) {
      return null;
    }

    final hasDebitCue = _debitKeywords.any((kw) => lower.contains(kw));
    if (!hasDebitCue && (packageName == null || packageName.isEmpty)) {
      return null;
    }

    // Extract currency + amount
    String currency = 'INR';
    int? amountPaise;

    final inrMatch = RegExp(
      r'(?:₹|Rs\.?|INR)\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      caseSensitive: false,
    ).firstMatch(combined);
    if (inrMatch != null) {
      amountPaise = _safePaise(inrMatch.group(1)!);
    } else {
      final usdMatch = RegExp(
        r'\$\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
      ).firstMatch(combined);
      if (usdMatch != null) {
        currency = 'USD';
        amountPaise = _safePaise(usdMatch.group(1)!);
      } else {
        final eurMatch = RegExp(
          r'€\s*([0-9][0-9,]*(?:\.[0-9]{1,2})?)',
        ).firstMatch(combined);
        if (eurMatch != null) {
          currency = 'EUR';
          amountPaise = _safePaise(eurMatch.group(1)!);
        }
      }
    }

    if (amountPaise == null || amountPaise <= 0) return null;

    final appName = _detectAppName(packageName, lower);
    final merchant = _extractMerchant(combined, title);
    final predictedCat = _categorizer.predict(merchant).categoryKey;

    return DetectedPaymentEvent(
      id: id ??
          'pay_${(timestamp ?? DateTime.now()).millisecondsSinceEpoch}_$amountPaise',
      appName: appName,
      merchant: merchant,
      amountPaise: amountPaise,
      currencyCode: currency,
      suggestedCategory: predictedCat,
      timestamp: timestamp ?? DateTime.now(),
      rawText: combined,
    );
  }

  static int? _safePaise(String raw) {
    try {
      return Money.decimalStringToPaise(raw);
    } catch (_) {
      return null;
    }
  }

  static String _detectAppName(String? pkg, String lower) {
    final p = (pkg ?? '').toLowerCase();
    if (p.contains('nbu.paisa') || lower.contains('gpay') || lower.contains('google pay')) {
      return 'Google Pay';
    }
    if (p.contains('phonepe') || lower.contains('phonepe')) {
      return 'PhonePe';
    }
    if (p.contains('paytm') || lower.contains('paytm')) {
      return 'Paytm';
    }
    if (lower.contains('apple pay') || lower.contains('wallet')) {
      return 'Apple / Wallet Pay';
    }
    if (lower.contains('upi')) {
      return 'UPI';
    }
    return 'Bank / Wallet Alert';
  }

  static String _extractMerchant(String combined, String title) {
    // Pattern: "to <Merchant> via/using/on/at/..." or "at <Merchant>"
    final toMatch = RegExp(
      r'\b(?:to|at)\s+([A-Za-z0-9&\.\-\s]{2,40}?)(?=\s+(?:via|using|from|on|ref|txn|with|a\/c|card|bank|\.\.)|[,.!;\n]|$)',
      caseSensitive: false,
    ).firstMatch(combined);
    if (toMatch != null) {
      final candidate = toMatch.group(1)?.trim() ?? '';
      if (candidate.isNotEmpty &&
          !candidate.toLowerCase().startsWith('your ')) {
        return candidate;
      }
    }

    final cleanTitle = title
        .replaceAll(RegExp(r'(?:Google Pay|PhonePe|Paytm|Apple Pay|UPI)', caseSensitive: false), '')
        .trim();
    if (cleanTitle.length >= 2) return cleanTitle;
    return 'UPI Payment';
  }
}
