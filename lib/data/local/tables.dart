import 'package:drift/drift.dart';

/// Trips table
/// All budget numbers are in integer minor units (e.g. paise/cents).
class Trips extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  IntColumn get totalBudgetPaise => integer()();
  IntColumn get days => integer()();
  TextColumn get currency => text().withDefault(const Constant('INR'))();
  DateTimeColumn get createdAt => dateTime()();

  // Modern 2026 trip enhancements
  TextColumn get destination => text().nullable()();
  TextColumn get coverPhotoPath => text().nullable()();
  TextColumn get status => text().withDefault(const Constant('active'))();
  DateTimeColumn get startDate => dateTime().nullable()();
  DateTimeColumn get endDate => dateTime().nullable()();
  TextColumn get emergencyNotes => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// Travelers table
/// Belongs to a trip with cascade delete.
class Travelers extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()();
  TextColumn get upiVpa => text().nullable()();
  TextColumn get avatarPath => text().nullable()();
  TextColumn get phone => text().nullable()();

  @override
  Set<Column> get primaryKey => {id};
}

/// CategoryAllocations table
/// Percentage allocations per category for a trip.
class CategoryAllocations extends Table {
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get category => text()();
  IntColumn get percent => integer()();

  @override
  Set<Column> get primaryKey => {tripId, category};
}

/// Expenses table
/// Represents an expense incurred within a trip.
class Expenses extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get description => text()();
  IntColumn get amountPaise => integer()();
  TextColumn get category => text()();
  TextColumn get paidBy =>
      text().references(Travelers, #id, onDelete: KeyAction.cascade)();
  TextColumn get source => text().withDefault(const Constant('manual'))();
  TextColumn get upiTxnId => text().nullable()();
  BoolColumn get confirmed => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get receiptImagePath => text().nullable()();

  // P0 enhancements: tags, notes, and foreign currency origin
  TextColumn get notes => text().nullable()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  TextColumn get originalCurrency => text().nullable()();
  IntColumn get originalAmountPaise => integer().nullable()();
  RealColumn get exchangeRate => real().nullable()();
  BoolColumn get isPersonal => boolean().withDefault(const Constant(false))();

  @override
  Set<Column> get primaryKey => {id};
}

/// ExpenseSplits table
/// Breakdown of each traveler's share for an expense.
class ExpenseSplits extends Table {
  TextColumn get expenseId =>
      text().references(Expenses, #id, onDelete: KeyAction.cascade)();
  TextColumn get travelerId =>
      text().references(Travelers, #id, onDelete: KeyAction.cascade)();
  IntColumn get sharePaise => integer()();

  @override
  Set<Column> get primaryKey => {expenseId, travelerId};
}

/// ItineraryItems table
/// Day-by-day trip planner activities and reservations.
class ItineraryItems extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  IntColumn get dayNumber => integer()();
  TextColumn get title => text()();
  TextColumn get location => text().nullable()();
  TextColumn get timeSlot => text().nullable()();
  IntColumn get startTimeMinutes => integer().nullable()();
  TextColumn get category =>
      text().withDefault(const Constant('Activities'))();
  IntColumn get estimatedCostPaise =>
      integer().withDefault(const Constant(0))();
  TextColumn get notes => text().nullable()();
  BoolColumn get isCompleted =>
      boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// ExpenseComments table
/// Group discussion and dispute flags attached to an expense.
class ExpenseComments extends Table {
  TextColumn get id => text()();
  TextColumn get expenseId =>
      text().references(Expenses, #id, onDelete: KeyAction.cascade)();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get authorTravelerId => text().nullable()();
  TextColumn get authorName => text()();
  TextColumn get body => text()();
  BoolColumn get isDispute => boolean().withDefault(const Constant(false))();
  BoolColumn get isResolved =>
      boolean().withDefault(const Constant(false))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// TripPhotos table
/// Shared photo gallery memories contributed by travelers on a trip.
class TripPhotos extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get imagePath => text()();
  TextColumn get caption => text().nullable()();
  IntColumn get dayNumber => integer().withDefault(const Constant(1))();
  TextColumn get uploadedByTravelerId => text().nullable()();
  TextColumn get uploadedByName => text().withDefault(const Constant('You'))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// RecurringExpenses table
/// Schedules daily auto-logged expenses (e.g. hotel room ₹X/night for N days).
class RecurringExpenses extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get description => text()();
  IntColumn get amountPaise => integer()();
  TextColumn get category => text()();
  TextColumn get paidBy =>
      text().references(Travelers, #id, onDelete: KeyAction.cascade)();
  TextColumn get splitsJson => text()();
  IntColumn get totalDays => integer()();
  IntColumn get generatedDaysCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get startDate => dateTime()();
  TextColumn get notes => text().nullable()();
  TextColumn get tagsJson => text().withDefault(const Constant('[]'))();
  BoolColumn get isActive => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// TripPlaces table
/// Offline place pins ("Places we visited") with lat/lng coordinates.
class TripPlaces extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()();
  TextColumn get category => text().withDefault(const Constant('Spot'))();
  RealColumn get latitude => real()();
  RealColumn get longitude => real()();
  TextColumn get addressNote => text().nullable()();
  IntColumn get dayNumber => integer().withDefault(const Constant(1))();
  BoolColumn get visited => boolean().withDefault(const Constant(true))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// TripChecklistItems table
/// Stores packing lists and pre-trip checklists with optional traveler ownership.
class TripChecklistItems extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get section => text().withDefault(const Constant('packing'))();
  TextColumn get category => text().withDefault(const Constant('Gear'))();
  TextColumn get assignedTravelerId => text().nullable()();
  BoolColumn get isShared => boolean().withDefault(const Constant(false))();
  BoolColumn get isDone => boolean().withDefault(const Constant(false))();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}

/// TripBookings table
/// Stores flights, trains, buses, hotels, activity passes, PNRs, and ticket files.
class TripBookings extends Table {
  TextColumn get id => text()();
  TextColumn get tripId =>
      text().references(Trips, #id, onDelete: KeyAction.cascade)();
  TextColumn get title => text()();
  TextColumn get bookingType => text().withDefault(const Constant('flight'))();
  TextColumn get confirmationCode => text().nullable()();
  TextColumn get providerName => text().nullable()();
  TextColumn get location => text().nullable()();
  DateTimeColumn get startAt => dateTime().nullable()();
  DateTimeColumn get endAt => dateTime().nullable()();
  DateTimeColumn get cancellationDeadline => dateTime().nullable()();
  IntColumn get amountPaise => integer().withDefault(const Constant(0))();
  TextColumn get attachmentPath => text().nullable()();
  TextColumn get notes => text().nullable()();
  IntColumn get dayNumber => integer().withDefault(const Constant(1))();
  DateTimeColumn get createdAt => dateTime()();

  @override
  Set<Column> get primaryKey => {id};
}
