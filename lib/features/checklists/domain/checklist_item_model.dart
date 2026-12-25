/// Section grouping for trip checklist items.
enum ChecklistSection {
  packing('packing', 'Packing List'),
  preTrip('pre_trip', 'Pre-Trip Tasks');

  final String key;
  final String label;

  const ChecklistSection(this.key, this.label);

  static ChecklistSection fromKey(String raw) {
    return ChecklistSection.values.firstWhere(
      (s) => s.key == raw,
      orElse: () => ChecklistSection.packing,
    );
  }
}

/// Packing item or pre-departure task with optional traveler assignment.
class ChecklistItemModel {
  final String id;
  final String tripId;
  final String title;
  final String section;
  final String category;
  final String? assignedTravelerId;
  final bool isShared;
  final bool isDone;
  final int sortOrder;
  final DateTime createdAt;

  const ChecklistItemModel({
    required this.id,
    required this.tripId,
    required this.title,
    this.section = 'packing',
    this.category = 'Gear',
    this.assignedTravelerId,
    this.isShared = false,
    this.isDone = false,
    this.sortOrder = 0,
    required this.createdAt,
  });

  bool get isPreTrip => section == ChecklistSection.preTrip.key;

  ChecklistItemModel copyWith({
    String? id,
    String? tripId,
    String? title,
    String? section,
    String? category,
    String? assignedTravelerId,
    bool clearAssignedTraveler = false,
    bool? isShared,
    bool? isDone,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return ChecklistItemModel(
      id: id ?? this.id,
      tripId: tripId ?? this.tripId,
      title: title ?? this.title,
      section: section ?? this.section,
      category: category ?? this.category,
      assignedTravelerId: clearAssignedTraveler
          ? null
          : (assignedTravelerId ?? this.assignedTravelerId),
      isShared: isShared ?? this.isShared,
      isDone: isDone ?? this.isDone,
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }
}

/// Starter checklist templates tailored for Indian trips.
class ChecklistTemplateItem {
  final String title;
  final String section;
  final String category;
  final bool isShared;

  const ChecklistTemplateItem({
    required this.title,
    this.section = 'packing',
    this.category = 'Gear',
    this.isShared = false,
  });
}

abstract final class ChecklistTemplates {
  static const Map<String, List<ChecklistTemplateItem>> presets = {
    'Pre-Trip Essentials': [
      ChecklistTemplateItem(
        title: 'Government Photo ID (Aadhaar / Passport)',
        section: 'pre_trip',
        category: 'Docs',
      ),
      ChecklistTemplateItem(
        title: 'Download offline maps & save tickets/PNRs',
        section: 'pre_trip',
        category: 'Docs',
      ),
      ChecklistTemplateItem(
        title: 'Confirm hotel check-in & cab pickup',
        section: 'pre_trip',
        category: 'Tasks',
        isShared: true,
      ),
      ChecklistTemplateItem(
        title: 'Carry emergency cash & enable UPI / card international usage',
        section: 'pre_trip',
        category: 'Docs',
      ),
    ],
    'Group Gear': [
      ChecklistTemplateItem(
        title: 'Power bank & Type-C / Lightning cables',
        category: 'Tech',
        isShared: true,
      ),
      ChecklistTemplateItem(
        title: 'Multi-plug extension / universal adapter',
        category: 'Tech',
        isShared: true,
      ),
      ChecklistTemplateItem(
        title: 'Basic first-aid kit, band-aids & ORS',
        category: 'Meds',
        isShared: true,
      ),
      ChecklistTemplateItem(
        title: 'Bluetooth speaker / card deck',
        category: 'Gear',
        isShared: true,
      ),
    ],
    'Beach & Goa': [
      ChecklistTemplateItem(title: 'Sunscreen SPF 50+ & sunglasses', category: 'Gear'),
      ChecklistTemplateItem(title: 'Flip-flops / beach footwear', category: 'Clothing'),
      ChecklistTemplateItem(title: 'Quick-dry towel & swimwear', category: 'Clothing'),
      ChecklistTemplateItem(title: 'Waterproof phone pouch', category: 'Tech'),
    ],
    'Hills & Trek': [
      ChecklistTemplateItem(title: 'Thermal layers & windproof jacket', category: 'Clothing'),
      ChecklistTemplateItem(title: 'Grippy trekking shoes & extra socks', category: 'Clothing'),
      ChecklistTemplateItem(title: 'Motion-sickness & altitude tablets', category: 'Meds'),
      ChecklistTemplateItem(title: 'Reusable insulated bottle & torch', category: 'Gear'),
    ],
  };
}
