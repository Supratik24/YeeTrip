import 'categories.dart';

/// Curated trip category allocation preset for common travel styles.
class BudgetTemplate {
  final String id;
  final String name;
  final String tagline;
  final Map<String, int> allocations;

  const BudgetTemplate({
    required this.id,
    required this.name,
    required this.tagline,
    required this.allocations,
  });

  static final List<BudgetTemplate> all = [
    BudgetTemplate(
      id: 'balanced',
      name: 'Balanced',
      tagline: 'Classic all-round split',
      allocations: TripCategory.defaultPercentages,
    ),
    const BudgetTemplate(
      id: 'goa_beach',
      name: 'Goa Beach Trip',
      tagline: 'More food, stays & water sports',
      allocations: {
        'Stay': 28,
        'Food': 32,
        'Transport': 14,
        'Activities': 16,
        'Shopping': 5,
        'Buffer': 5,
      },
    ),
    const BudgetTemplate(
      id: 'himalayan_trek',
      name: 'Himalayan Trek',
      tagline: 'Higher transit, guides & safety buffer',
      allocations: {
        'Stay': 20,
        'Food': 20,
        'Transport': 30,
        'Activities': 20,
        'Shopping': 0,
        'Buffer': 10,
      },
    ),
    const BudgetTemplate(
      id: 'city_break',
      name: 'City & Shopping',
      tagline: 'Urban hotels, cafes & shopping',
      allocations: {
        'Stay': 34,
        'Food': 26,
        'Transport': 14,
        'Activities': 10,
        'Shopping': 12,
        'Buffer': 4,
      },
    ),
    const BudgetTemplate(
      id: 'road_trip',
      name: 'Highway Road Trip',
      tagline: 'Fuel, tolls & highway dhabas',
      allocations: {
        'Stay': 25,
        'Food': 25,
        'Transport': 34,
        'Activities': 8,
        'Shopping': 2,
        'Buffer': 6,
      },
    ),
    const BudgetTemplate(
      id: 'luxury_resort',
      name: 'Luxury Retreat',
      tagline: 'Resort-heavy comfort stay',
      allocations: {
        'Stay': 42,
        'Food': 24,
        'Transport': 10,
        'Activities': 14,
        'Shopping': 5,
        'Buffer': 5,
      },
    ),
  ];

  static BudgetTemplate byId(String id) {
    return all.firstWhere(
      (t) => t.id == id,
      orElse: () => all.first,
    );
  }
}
