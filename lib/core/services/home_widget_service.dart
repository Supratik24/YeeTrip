import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/trips/domain/trip_model.dart';
import '../money.dart';

/// Serializable payload rendered inside the native Android home screen widget.
class HomeWidgetSnapshot {
  final String tripId;
  final String tripName;
  final String destination;
  final String spentFormatted;
  final String budgetFormatted;
  final String remainingFormatted;
  final int percentUsed;
  final String daysLeftLabel;
  final String statusLabel;

  const HomeWidgetSnapshot({
    required this.tripId,
    required this.tripName,
    required this.destination,
    required this.spentFormatted,
    required this.budgetFormatted,
    required this.remainingFormatted,
    required this.percentUsed,
    required this.daysLeftLabel,
    required this.statusLabel,
  });

  factory HomeWidgetSnapshot.fromTrip(
    TripWithDetails trip, {
    DateTime? now,
  }) {
    final pct = trip.totalBudgetPaise > 0
        ? ((trip.totalSpentPaise * 100) / trip.totalBudgetPaise)
            .round()
            .clamp(0, 999)
        : 0;
    final status = pct < 50
        ? 'Chill'
        : pct <= 80
            ? 'Careful'
            : pct <= 100
                ? 'Slightly cooked'
                : 'Over budget!';

    final ref = now ?? DateTime.now();
    final String daysLeftLabel;
    if (trip.isCompleted) {
      daysLeftLabel = 'Completed';
    } else if (trip.endDate != null) {
      final today = DateTime(ref.year, ref.month, ref.day);
      final endDay = DateTime(
        trip.endDate!.year,
        trip.endDate!.month,
        trip.endDate!.day,
      );
      final diff = endDay.difference(today).inDays;
      if (diff < 0) {
        daysLeftLabel = 'Trip ended';
      } else if (diff == 0) {
        daysLeftLabel = 'Last day';
      } else {
        daysLeftLabel = '$diff day${diff == 1 ? "" : "s"} left';
      }
    } else {
      final anchor = trip.startDate ?? trip.createdAt;
      final anchorDay = DateTime(anchor.year, anchor.month, anchor.day);
      final today = DateTime(ref.year, ref.month, ref.day);
      final elapsed = max(1, today.difference(anchorDay).inDays + 1);
      final rem = max(0, trip.days - elapsed + 1);
      daysLeftLabel = rem == 0
          ? 'Ended'
          : '$rem day${rem == 1 ? "" : "s"} left';
    }

    final isOver = trip.remainingBudgetPaise < 0;
    final remainingFormatted = isOver
        ? 'Over ${Money.formatAmount(trip.remainingBudgetPaise.abs(), currencyCode: trip.currency)}'
        : '${Money.formatAmount(trip.remainingBudgetPaise, currencyCode: trip.currency)} left';

    return HomeWidgetSnapshot(
      tripId: trip.id,
      tripName: trip.name,
      destination: trip.destination?.trim().isNotEmpty == true
          ? trip.destination!.trim()
          : '${trip.days}D • ${trip.travelers.length}P',
      spentFormatted:
          Money.formatAmount(trip.totalSpentPaise, currencyCode: trip.currency),
      budgetFormatted: Money.formatAmount(
        trip.totalBudgetPaise,
        currencyCode: trip.currency,
      ),
      remainingFormatted: remainingFormatted,
      percentUsed: pct,
      daysLeftLabel: daysLeftLabel,
      statusLabel: status,
    );
  }

  Map<String, dynamic> toMap() => {
        'tripId': tripId,
        'tripName': tripName,
        'destination': destination,
        'spentFormatted': spentFormatted,
        'budgetFormatted': budgetFormatted,
        'remainingFormatted': remainingFormatted,
        'percentUsed': percentUsed,
        'daysLeftLabel': daysLeftLabel,
        'statusLabel': statusLabel,
      };
}

/// Client bridge updating Android's native AppWidgetProvider via MethodChannel.
abstract class HomeWidgetClient {
  Future<bool> updateWidget(HomeWidgetSnapshot snapshot);
  Future<bool> requestPinWidget();
}

class MethodChannelHomeWidgetClient implements HomeWidgetClient {
  static const _channel = MethodChannel('com.yeetrip.yeetrip/home_widget');

  @override
  Future<bool> updateWidget(HomeWidgetSnapshot snapshot) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final res =
          await _channel.invokeMethod<bool>('updateWidget', snapshot.toMap());
      return res ?? true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> requestPinWidget() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      final res = await _channel.invokeMethod<bool>('requestPinWidget');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }
}

final homeWidgetClientProvider = Provider<HomeWidgetClient>((ref) {
  return MethodChannelHomeWidgetClient();
});
