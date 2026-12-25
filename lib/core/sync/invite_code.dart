import 'dart:math';

/// Generates and validates YeeTrip room invite codes.
///
/// Codes look like `GOA-7K2M-9XQ4-HT3P`: a 3-letter trip-name prefix (for
/// readability only) followed by 12 random characters drawn from a 31-symbol
/// unambiguous alphabet (no 0/O, 1/I/L). That is ~59 bits of entropy, so codes
/// cannot be guessed or brute-forced, and two trips never collide in practice.
///
/// The invite code doubles as the cloud room path, so its secrecy is what
/// protects a room: anyone holding the code can join (like a share link).
class InviteCode {
  InviteCode._();

  static const String alphabet = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  static const int groupCount = 3;
  static const int groupLength = 4;

  static final RegExp _secure = RegExp(r'^[A-Z]{3}(-[2-9A-HJ-KMNP-Z]{4}){3}$');
  static final RegExp _secureCompact = RegExp(
    r'^[A-Z]{3}[2-9A-HJ-KMNP-Z]{12}$',
  );
  static final RegExp _legacy = RegExp(r'^[A-Z0-9]{3}-[A-Z0-9]{3}$');
  static final RegExp _legacyCompact = RegExp(r'^[A-Z0-9]{6}$');

  /// Pattern for finding a code inside free text (e.g. a WhatsApp message).
  static const String textPattern =
      r'[A-Z0-9]{3}(?:-?[A-Z0-9]{4}){3}|[A-Z0-9]{3}-?[A-Z0-9]{3}';

  static String generate(String tripName, Random random) {
    final cleanName = tripName
        .replaceAll(RegExp(r'[^a-zA-Z]'), '')
        .toUpperCase();
    final prefix = cleanName.length >= 3
        ? cleanName.substring(0, 3)
        : cleanName.padRight(3, 'X');
    final groups = List.generate(groupCount, (_) {
      return List.generate(
        groupLength,
        (_) => alphabet[random.nextInt(alphabet.length)],
      ).join();
    });
    return '$prefix-${groups.join('-')}';
  }

  /// True for codes created by [generate].
  static bool isSecure(String code) => _secure.hasMatch(code);

  /// True for old short codes like `GOA-782` (still joinable, never created).
  static bool isLegacy(String code) => _legacy.hasMatch(code);

  /// Normalizes user input into canonical form, or returns `null` if invalid.
  static String? normalize(String input) {
    final clean = input.trim().toUpperCase().replaceAll(RegExp(r'\s'), '');
    if (_secure.hasMatch(clean) || _legacy.hasMatch(clean)) return clean;
    if (_secureCompact.hasMatch(clean)) {
      return '${clean.substring(0, 3)}-${clean.substring(3, 7)}-'
          '${clean.substring(7, 11)}-${clean.substring(11)}';
    }
    final noDash = clean.replaceAll('-', '');
    if (_secureCompact.hasMatch(noDash)) return normalize(noDash);
    if (_legacyCompact.hasMatch(clean)) {
      return '${clean.substring(0, 3)}-${clean.substring(3)}';
    }
    return null;
  }
}
