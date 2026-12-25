import '../../../core/money.dart';
import '../../trips/domain/trip_model.dart';

/// Result of parsing a one-line, natural-language expense such as
/// "Paid 1200 for dinner, split with Rahul and Priya".
class QuickExpenseDraft {
  final String description;
  final int? amountPaise;
  final String? payerId;
  final Set<String> participantIds;
  final bool isPersonal;
  final String? categoryKey;

  const QuickExpenseDraft({
    required this.description,
    this.amountPaise,
    this.payerId,
    this.participantIds = const {},
    this.isPersonal = false,
    this.categoryKey,
  });

  bool get isUsable => amountPaise != null && amountPaise! > 0;

  QuickExpenseDraft copyWith({String? categoryKey}) => QuickExpenseDraft(
    description: description,
    amountPaise: amountPaise,
    payerId: payerId,
    participantIds: participantIds,
    isPersonal: isPersonal,
    categoryKey: categoryKey ?? this.categoryKey,
  );
}

/// Offline, rule-based parser for quick expense entry (English + common
/// Hinglish words). Works with no network; an AI pass can refine it.
abstract final class QuickExpenseParser {
  static final RegExp _amount = RegExp(
    r'(?:(?:₹|rs\.?|inr)\s*)?(\d{1,3}(?:,\d{2,3})+|\d+)(?:\.(\d{1,2}))?\s*(k|thousand|hazaar|hazar)?\b(?:\s*(?:rs|rupees?|rupaye|inr|/-))?',
    caseSensitive: false,
  );

  static final RegExp _personal = RegExp(
    r'\b(personal|just me|only me|for myself|myself|khud|sirf mera|mera hi)\b',
    caseSensitive: false,
  );

  static final RegExp _everyone = RegExp(
    r'\b(everyone|everybody|all of us|whole group|all|sab|sabka|sabke|group)\b',
    caseSensitive: false,
  );

  static final RegExp _fillers = RegExp(
    r'\b(paid|pay|spent|spend|gave|for|on|of|the|a|an|and|with|split|between|among|by|me|i|we|us|ne|diya|diye|kiya|kharcha|ka|ki|ke|rs|rupees?|rupaye|inr|equally|each|to|liye|lie|wala|wale|wali)\b',
    caseSensitive: false,
  );

  static QuickExpenseDraft parse(String input, List<Traveler> travelers) {
    var text = input.trim();
    if (text.isEmpty) return const QuickExpenseDraft(description: '');

    // Amount: prefer the first number that looks like money.
    int? amountPaise;
    final amountMatch = _amount.firstMatch(text);
    if (amountMatch != null) {
      final whole = amountMatch.group(1)!.replaceAll(',', '');
      final frac = amountMatch.group(2);
      final multiplier = amountMatch.group(3) != null ? 1000 : 1;
      final decimal = frac == null ? whole : '$whole.$frac';
      try {
        amountPaise = Money.decimalStringToPaise(decimal) * multiplier;
      } catch (_) {
        amountPaise = null;
      }
      text = text.replaceRange(amountMatch.start, amountMatch.end, ' ');
    }

    final lower = text.toLowerCase();

    // Payer: "paid by Rahul", "Rahul paid", "Rahul ne diya".
    String? payerId;
    final payerSpans = <(int, int)>[];
    for (final t in travelers) {
      for (final alias in _aliases(t)) {
        final a = RegExp.escape(alias);
        final patterns = [
          RegExp('\\bpaid\\s+by\\s+$a\\b', caseSensitive: false),
          RegExp(
            '\\b$a\\s+(?:paid|ne\\s+(?:diya|diye|pay\\s+kiya))\\b',
            caseSensitive: false,
          ),
        ];
        for (final p in patterns) {
          final m = p.firstMatch(lower);
          if (m != null) {
            payerId ??= t.id;
            payerSpans.add((m.start, m.end));
          }
        }
      }
    }

    // Participants: every traveler named outside the payer clause.
    final participants = <String>{};
    for (final t in travelers) {
      for (final alias in _aliases(t)) {
        final re = RegExp(
          '\\b${RegExp.escape(alias)}\\b',
          caseSensitive: false,
        );
        for (final m in re.allMatches(lower)) {
          final inPayer = payerSpans.any(
            (s) => m.start >= s.$1 && m.end <= s.$2,
          );
          if (!inPayer) participants.add(t.id);
        }
      }
    }

    final isPersonal = _personal.hasMatch(lower);
    final everyone = _everyone.hasMatch(lower);

    Set<String> participantIds;
    if (isPersonal) {
      participantIds = {?payerId};
    } else if (everyone || participants.isEmpty) {
      participantIds = travelers.map((t) => t.id).toSet();
    } else {
      participantIds = {...participants, ?payerId};
    }

    // Description: strip names, filler words, punctuation.
    var desc = text;
    for (final t in travelers) {
      for (final alias in _aliases(t)) {
        desc = desc.replaceAll(
          RegExp('\\b${RegExp.escape(alias)}\\b', caseSensitive: false),
          ' ',
        );
      }
    }
    desc = desc
        .replaceAll(_personal, ' ')
        .replaceAll(_everyone, ' ')
        .replaceAll(_fillers, ' ')
        .replaceAll(RegExp(r'[₹,;:!&+]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (desc.isEmpty) desc = 'Expense';
    desc = desc[0].toUpperCase() + desc.substring(1);

    return QuickExpenseDraft(
      description: desc,
      amountPaise: amountPaise,
      payerId: payerId,
      participantIds: participantIds,
      isPersonal: isPersonal,
    );
  }

  /// Full name plus first name (so "Rahul" matches "Rahul Sharma").
  static List<String> _aliases(Traveler t) {
    final full = t.name.trim().toLowerCase();
    if (full.isEmpty) return const [];
    final first = full.split(RegExp(r'\s+')).first;
    return {full, if (first.length >= 2) first}.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
  }
}
