import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/money.dart';
import '../../trips/domain/trip_model.dart';
import '../domain/settle_calculator.dart';
import 'upi_payment_launcher.dart';

/// Builds and sends friendly settlement reminders over WhatsApp (or the
/// system share sheet when the debtor has no phone number saved).
abstract final class SettleReminderService {
  /// Converts a stored phone number into WhatsApp's international digits
  /// format (10-digit Indian numbers get the `91` prefix).
  static String? whatsAppDigits(String? phone) {
    if (phone == null) return null;
    var digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    if (digits.length == 10) digits = '91$digits';
    return digits.length >= 11 ? digits : null;
  }

  static String buildMessage({
    required TripWithDetails trip,
    required SettlementPayment payment,
    required String fromName,
    required String toName,
    String? toVpa,
  }) {
    final amount = Money.formatAmount(
      payment.amountPaise,
      currencyCode: trip.currency,
    );
    final buffer = StringBuffer()
      ..writeln('Hey $fromName 👋')
      ..writeln()
      ..writeln('Quick settle-up reminder for *${trip.name}*:')
      ..writeln('You owe *$toName* $amount.');
    if (trip.currency == 'INR' && toVpa != null && toVpa.trim().isNotEmpty) {
      final upi = UpiPaymentLauncher.buildUpiUri(
        payeeVpa: toVpa,
        payeeName: toName,
        amountPaise: payment.amountPaise,
        note: 'YeeTrip • ${trip.name}',
      );
      buffer
        ..writeln()
        ..writeln('Pay by UPI: ${toVpa.trim()}')
        ..writeln(upi.toString());
    }
    buffer
      ..writeln()
      ..write('Sent from YeeTrip ✈️');
    return buffer.toString();
  }

  /// Opens WhatsApp chat with the debtor pre-filled, or falls back to the
  /// share sheet. Returns `true` if something was opened.
  static Future<bool> send({
    required TripWithDetails trip,
    required SettlementPayment payment,
  }) async {
    Traveler? find(String id) {
      for (final t in trip.travelers) {
        if (t.id == id) return t;
      }
      return null;
    }

    final from = find(payment.fromTravelerId);
    final to = find(payment.toTravelerId);
    final message = buildMessage(
      trip: trip,
      payment: payment,
      fromName: from?.name ?? 'there',
      toName: to?.name ?? 'your friend',
      toVpa: to?.upiVpa,
    );

    final digits = whatsAppDigits(from?.phone);
    if (digits != null) {
      final uri = Uri.https('wa.me', '/$digits', {'text': message});
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {
        // Fall through to share sheet.
      }
    }
    final result = await SharePlus.instance.share(ShareParams(text: message));
    return result.status != ShareResultStatus.unavailable;
  }

  /// One message for the whole group listing every pending payment.
  static String buildGroupSummary({
    required TripWithDetails trip,
    required List<SettlementPayment> settlements,
  }) {
    String name(String id) => trip.travelers
        .firstWhere(
          (t) => t.id == id,
          orElse: () => Traveler(id: id, tripId: trip.id, name: 'Someone'),
        )
        .name;
    final buffer = StringBuffer()
      ..writeln('💸 *${trip.name}* — settle-up time!')
      ..writeln();
    for (final p in settlements) {
      final to = trip.travelers.where((t) => t.id == p.toTravelerId);
      final vpa = to.isNotEmpty ? to.first.upiVpa : null;
      buffer.writeln(
        '• ${name(p.fromTravelerId)} → ${name(p.toTravelerId)}: '
        '${Money.formatAmount(p.amountPaise, currencyCode: trip.currency)}'
        '${vpa != null && vpa.trim().isNotEmpty ? ' (UPI: ${vpa.trim()})' : ''}',
      );
    }
    buffer
      ..writeln()
      ..write('Sent from YeeTrip ✈️');
    return buffer.toString();
  }

  static Future<void> shareGroupSummary({
    required TripWithDetails trip,
    required List<SettlementPayment> settlements,
  }) async {
    await SharePlus.instance.share(
      ShareParams(
        text: buildGroupSummary(trip: trip, settlements: settlements),
      ),
    );
  }
}
