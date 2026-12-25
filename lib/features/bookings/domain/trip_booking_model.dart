import 'package:flutter/material.dart';

import '../../../core/constants/categories.dart';

/// Category/type for travel reservations stored in the PNR Vault.
enum BookingType {
  flight('flight', 'Flight', Icons.flight_rounded),
  train('train', 'Train', Icons.train_rounded),
  bus('bus', 'Bus / Cab', Icons.directions_bus_rounded),
  stay('stay', 'Stay / Hotel', Icons.hotel_rounded),
  activity('activity', 'Activity / Pass', Icons.confirmation_number_rounded),
  other('other', 'Booking', Icons.bookmark_outline_rounded);

  final String key;
  final String label;
  final IconData icon;

  const BookingType(this.key, this.label, this.icon);

  static BookingType fromKey(String raw) {
    return BookingType.values.firstWhere(
      (b) => b.key == raw,
      orElse: () => BookingType.other,
    );
  }

  String get defaultExpenseCategory => switch (this) {
        BookingType.flight ||
        BookingType.train ||
        BookingType.bus =>
          TripCategory.transport.key,
        BookingType.stay => TripCategory.stay.key,
        BookingType.activity => TripCategory.activities.key,
        BookingType.other => TripCategory.buffer.key,
      };
}

/// Reservation / ticket entry with PNR/booking code, timestamps, and attachment.
class TripBookingModel {
  final String id;
  final String tripId;
  final String title;
  final String bookingType;
  final String? confirmationCode;
  final String? providerName;
  final String? location;
  final DateTime? startAt;
  final DateTime? endAt;
  final DateTime? cancellationDeadline;
  final int amountPaise;
  final String? attachmentPath;
  final String? notes;
  final int dayNumber;
  final DateTime createdAt;

  const TripBookingModel({
    required this.id,
    required this.tripId,
    required this.title,
    this.bookingType = 'flight',
    this.confirmationCode,
    this.providerName,
    this.location,
    this.startAt,
    this.endAt,
    this.cancellationDeadline,
    this.amountPaise = 0,
    this.attachmentPath,
    this.notes,
    this.dayNumber = 1,
    required this.createdAt,
  });

  BookingType get resolvedType => BookingType.fromKey(bookingType);

  TripBookingModel copyWith({
    String? id,
    String? tripId,
    String? title,
    String? bookingType,
    String? confirmationCode,
    String? providerName,
    String? location,
    DateTime? startAt,
    DateTime? endAt,
    DateTime? cancellationDeadline,
    int? amountPaise,
    String? attachmentPath,
    String? notes,
    int? dayNumber,
    DateTime? createdAt,
  }) {
    return TripBookingModel(
      id: id ?? this.id,
      tripId: tripId ?? this.tripId,
      title: title ?? this.title,
      bookingType: bookingType ?? this.bookingType,
      confirmationCode: confirmationCode ?? this.confirmationCode,
      providerName: providerName ?? this.providerName,
      location: location ?? this.location,
      startAt: startAt ?? this.startAt,
      endAt: endAt ?? this.endAt,
      cancellationDeadline: cancellationDeadline ?? this.cancellationDeadline,
      amountPaise: amountPaise ?? this.amountPaise,
      attachmentPath: attachmentPath ?? this.attachmentPath,
      notes: notes ?? this.notes,
      dayNumber: dayNumber ?? this.dayNumber,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}
