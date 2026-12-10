import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/auth/auth_models.dart';
import '../../../../core/auth/auth_providers.dart';
import '../../../../core/constants/budget_templates.dart';
import '../../../../core/constants/currencies.dart';
import '../../../../core/money.dart';
import '../../../../core/notifications/notification_providers.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../core/widgets/traveler_avatar.dart';
import '../../../../data/providers.dart';
import '../../../auth/presentation/widgets/auth_modal.dart';
import '../widgets/ai_budget_suggester_sheet.dart';
import '../widgets/contact_picker_sheet.dart';
import '../widgets/trip_cover_picker.dart';

/// Helper to manage controller and focus node for a traveler field.
class _TravelerField {
  final TextEditingController controller;
  final FocusNode focusNode;

  _TravelerField({String text = ''})
      : controller = TextEditingController(text: text),
        focusNode = FocusNode();

  void dispose() {
    controller.dispose();
    focusNode.dispose();
  }
}

/// Screen to create and set up a new trip.
class TripSetupScreen extends ConsumerStatefulWidget {
  const TripSetupScreen({super.key});

  @override
  ConsumerState<TripSetupScreen> createState() => _TripSetupScreenState();
}

class _TripSetupScreenState extends ConsumerState<TripSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  final _scrollController = ScrollController();

  final _nameController = TextEditingController();
  final _destinationController = TextEditingController();
  final _budgetController = TextEditingController();
  final _daysController = TextEditingController(text: '1');

  final _nameFocusNode = FocusNode();
  final _destinationFocusNode = FocusNode();
  final _budgetFocusNode = FocusNode();
  final _daysFocusNode = FocusNode();

  final List<_TravelerField> _travelers = [];
  final Map<String, String> _travelerPhones = {};

  String? _coverPhotoPath;
  DateTime? _startDate;
  DateTime? _endDate;
  String _selectedCurrency = 'INR';
  String _selectedTemplateId = 'balanced';
  Map<String, int>? _suggestedAllocations;
  String? _travelersError;
  bool _isSubmitting = false;

  @override
  void initState() {
    super.initState();
    final currentUser = ref.read(currentUserProvider);
    final initialName = (currentUser != null && currentUser.displayName.trim().isNotEmpty)
        ? currentUser.displayName.trim()
        : 'You';
    _travelers.add(_TravelerField(text: initialName));
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _nameController.dispose();
    _destinationController.dispose();
    _budgetController.dispose();
    _daysController.dispose();
    _nameFocusNode.dispose();
    _destinationFocusNode.dispose();
    _budgetFocusNode.dispose();
    _daysFocusNode.dispose();
    for (final t in _travelers) {
      t.dispose();
    }
    super.dispose();
  }

  void _addTraveler({bool requestFocus = true, String initialText = ''}) {
    final newField = _TravelerField(text: initialText);
    setState(() {
      _travelers.add(newField);
      _travelersError = null;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (requestFocus) {
        newField.focusNode.requestFocus();
      }
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 120,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _importFromContacts() async {
    final existingNames = _travelers
        .map((t) => t.controller.text.trim())
        .where((n) => n.isNotEmpty)
        .toList();

    final results = await showContactPicker(
      context: context,
      existingNames: existingNames,
    );

    if (results == null || results.isEmpty) return;

    int addedCount = 0;
    setState(() {
      for (final contact in results) {
        final name = contact.name.trim();
        if (name.isEmpty) continue;
        final phone = contact.phoneNumber?.trim();
        if (phone != null && phone.isNotEmpty) {
          _travelerPhones[name] = phone;
        }

        // If the first traveler is still default 'You' and not modified, replace it
        if (_travelers.length == 1 && _travelers[0].controller.text.trim() == 'You') {
          _travelers[0].controller.text = name;
          addedCount++;
          continue;
        }

        // Avoid adding duplicate name
        final alreadyExists = _travelers.any(
          (t) => t.controller.text.trim().toLowerCase() == name.toLowerCase(),
        );
        if (!alreadyExists) {
          _travelers.add(_TravelerField(text: name));
          addedCount++;
        }
      }
      _travelersError = null;
    });

    if (addedCount > 0 && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scrollController.hasClients) {
          _scrollController.animateTo(
            _scrollController.position.maxScrollExtent + 120,
            duration: const Duration(milliseconds: 350),
            curve: Curves.easeOut,
          );
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Added $addedCount traveler${addedCount > 1 ? "s" : ""} from contacts'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _removeTraveler(int index) {
    if (_travelers.length <= 1) return;
    setState(() {
      final removed = _travelers.removeAt(index);
      removed.dispose();
      _validateTravelers();
    });
  }

  bool _validateTravelers() {
    final names = _travelers
        .map((c) => c.controller.text.trim())
        .where((n) => n.isNotEmpty)
        .toList();

    if (names.isEmpty) {
      setState(() => _travelersError = 'Add at least one traveler');
      return false;
    }

    if (names.length < _travelers.length) {
      setState(() => _travelersError = 'Traveler names cannot be blank');
      return false;
    }

    final lowerNames = names.map((n) => n.toLowerCase()).toSet();
    if (lowerNames.length < names.length) {
      setState(() => _travelersError = 'Traveler names must be unique');
      return false;
    }

    if (_travelersError != null) {
      setState(() => _travelersError = null);
    }
    return true;
  }

  Future<void> _submit() async {
    final isFormValid = _formKey.currentState?.validate() ?? false;
    final areTravelersValid = _validateTravelers();

    if (!isFormValid || !areTravelersValid) return;

    // Check mandatory authentication for trip creation
    final auth = ref.read(authServiceProvider);
    if (auth.currentState.isGuest) {
      final user = await showModalBottomSheet<UserProfile>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const AuthModal(
          reason: 'Sign in or create an account to save this trip',
        ),
      );
      if (user == null) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Sign-in is required to create a trip'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        return;
      }
      // If traveler 0 was still default 'You', update it to the user's name
      if (_travelers.isNotEmpty && _travelers[0].controller.text == 'You') {
        _travelers[0].controller.text = user.displayName;
      }
    }

    setState(() => _isSubmitting = true);

    try {
      final name = _nameController.text.trim();
      final totalBudgetPaise =
          Money.decimalStringToPaise(_budgetController.text);
      final days = int.parse(_daysController.text.trim());
      final travelerNames =
          _travelers.map((c) => c.controller.text.trim()).toList();

      final tripRepo = ref.read(tripRepositoryProvider);
      final destination = _destinationController.text.trim();
      final tripId = await tripRepo.createTrip(
        name: name,
        totalBudgetPaise: totalBudgetPaise,
        days: days,
        travelerNames: travelerNames,
        destination: destination.isNotEmpty ? destination : null,
        coverPhotoPath: _coverPhotoPath,
        startDate: _startDate,
        endDate: _endDate,
        travelerPhones:
            _travelerPhones.isNotEmpty ? _travelerPhones : null,
        currency: _selectedCurrency,
        allocations: _suggestedAllocations ??
            BudgetTemplate.byId(_selectedTemplateId).allocations,
      );

      if (_startDate != null) {
        final created = await tripRepo.getTripById(tripId);
        if (created != null) {
          await ref
              .read(tripNotificationServiceProvider)
              .scheduleTripStartReminder(created);
        }
      }

      // Auto-link traveler profile and default UPI to the new trip
      final currentUser = ref.read(currentUserProvider);
      if (currentUser != null) {
        final migration = ref.read(profileMigrationServiceProvider);
        await migration.linkProfileToLocalTrips(currentUser);
      }

      if (mounted) {
        context.go('/trips/$tripId');
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error creating trip: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isSubmitting = false);
      }
    }
  }

  Future<void> _openBudgetSuggester() async {
    final days = int.tryParse(_daysController.text.trim()) ?? 4;
    final travelerCount = _travelers.isEmpty ? 1 : _travelers.length;
    final applied = await AiBudgetSuggesterSheet.show(
      context,
      initialDestination: _destinationController.text.trim(),
      initialDays: days < 1 ? 1 : days,
      initialTravelerCount: travelerCount,
      currencyCode: _selectedCurrency,
    );
    if (applied != null && mounted) {
      setState(() {
        _budgetController.text =
            Money.paiseToDecimalString(applied.totalBudgetMinor);
        _suggestedAllocations = applied.categoryAllocations;
        if (_destinationController.text.trim().isEmpty &&
            applied.updatedDestination != null) {
          _destinationController.text = applied.updatedDestination!;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Applied suggested budget (${Money.formatAmount(applied.totalBudgetMinor, currencyCode: _selectedCurrency)}) & category split',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final authState = ref.watch(authStateProvider).value ?? ref.watch(authServiceProvider).currentState;
    final isGuest = authState.isGuest;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Plan new trip'),
      ),
      body: SafeArea(
        child: ResponsiveCenter(
          child: Form(
            key: _formKey,
            child: SingleChildScrollView(
              controller: _scrollController,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                if (isGuest) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: theme.colorScheme.primary.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline, color: theme.colorScheme.primary, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Sign-in required: You will be asked to sign in or create an account to save this trip.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => showModalBottomSheet<void>(
                            context: context,
                            isScrollControlled: true,
                            backgroundColor: Colors.transparent,
                            builder: (_) => const AuthModal(
                              reason: 'Sign in or create an account to plan a trip',
                            ),
                          ),
                          child: const Text('Sign in'),
                        ),
                      ],
                    ),
                  ),
                ],
                // Trip name
                TextFormField(
                  key: const Key('trip_name_field'),
                  controller: _nameController,
                  focusNode: _nameFocusNode,
                  textInputAction: TextInputAction.next,
                  onFieldSubmitted: (_) => _budgetFocusNode.requestFocus(),
                  decoration: const InputDecoration(
                    labelText: 'Trip name',
                    hintText: 'e.g. Goa with friends',
                  ),
                  textCapitalization: TextCapitalization.words,
                  validator: (val) {
                    if (val == null || val.trim().isEmpty) {
                      return 'Trip name is required';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 14),

                // Destination field (optional)
                TextFormField(
                  key: const Key('trip_destination_field'),
                  controller: _destinationController,
                  focusNode: _destinationFocusNode,
                  textInputAction: TextInputAction.next,
                  onFieldSubmitted: (_) => _budgetFocusNode.requestFocus(),
                  decoration: const InputDecoration(
                    labelText: 'Destination (optional)',
                    hintText: 'e.g. Goa, Manali, Kerala',
                    prefixIcon: Icon(Icons.location_on_outlined, size: 20),
                  ),
                  textCapitalization: TextCapitalization.words,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 14),

                // Cover Photo & Travel Dates (optional)
                TripCoverAndDatesPicker(
                  coverPhotoPath: _coverPhotoPath,
                  destinationPreview: _destinationController.text,
                  startDate: _startDate,
                  endDate: _endDate,
                  onCoverChanged: (path) =>
                      setState(() => _coverPhotoPath = path),
                  onDatesChanged: (start, end) {
                    setState(() {
                      _startDate = start;
                      _endDate = end;
                      if (start != null && end != null) {
                        final computed = end.difference(start).inDays + 1;
                        if (computed >= 1) {
                          _daysController.text = computed.toString();
                        }
                      }
                    });
                  },
                ),
                const SizedBox(height: 16),

                // Trip currency selector
                DropdownButtonFormField<String>(
                  key: const Key('trip_currency_dropdown'),
                  initialValue: _selectedCurrency,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Trip currency',
                    prefixIcon: Icon(Icons.currency_exchange, size: 20),
                  ),
                  items: TripCurrency.all
                      .map(
                        (c) => DropdownMenuItem<String>(
                          value: c.code,
                          child: Text(
                            '${c.flag} ${c.code} (${c.symbol.trim()}) — ${c.name}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      setState(() => _selectedCurrency = val);
                    }
                  },
                ),
                const SizedBox(height: 12),

                // Smart / AI Budget Suggester trigger & Budget Templates
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    key: const Key('ai_budget_suggester_btn'),
                    avatar: Icon(
                      Icons.auto_awesome,
                      size: 16,
                      color: theme.colorScheme.primary,
                    ),
                    label: Text(
                      _suggestedAllocations != null
                          ? 'AI Budget Applied • Recalculate'
                          : 'Suggest Smart Budget with AI',
                    ),
                    onPressed: _openBudgetSuggester,
                  ),
                ),
                const SizedBox(height: 12),

                Text(
                  'Budget template preset',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: BudgetTemplate.all.map((tpl) {
                      final selected = _suggestedAllocations == null &&
                          _selectedTemplateId == tpl.id;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          key: Key('budget_template_chip_${tpl.id}'),
                          label: Text(tpl.name),
                          selected: selected,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) {
                            setState(() {
                              _selectedTemplateId = tpl.id;
                              _suggestedAllocations = null;
                            });
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 12),

                // Total budget & Days in a responsive row
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 3,
                      child: TextFormField(
                        key: const Key('total_budget_field'),
                        controller: _budgetController,
                        focusNode: _budgetFocusNode,
                        textInputAction: TextInputAction.next,
                        onFieldSubmitted: (_) => _daysFocusNode.requestFocus(),
                        decoration: InputDecoration(
                          labelText:
                              'Total budget (${Money.symbolFor(_selectedCurrency).trim()})',
                          hintText: 'e.g. 50,000',
                          prefixText: '${Money.symbolFor(_selectedCurrency).trim()} ',
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Budget is required';
                          }
                          try {
                            final paise = Money.decimalStringToPaise(val);
                            if (paise <= 0) {
                              return 'Budget must be greater than zero';
                            }
                          } catch (_) {
                            return 'Enter a valid amount';
                          }
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        key: const Key('days_field'),
                        controller: _daysController,
                        focusNode: _daysFocusNode,
                        textInputAction: TextInputAction.next,
                        onFieldSubmitted: (_) {
                          if (_travelers.isNotEmpty) {
                            _travelers.first.focusNode.requestFocus();
                          }
                        },
                        decoration: const InputDecoration(
                          labelText: 'Days',
                          hintText: 'e.g. 4',
                        ),
                        keyboardType: TextInputType.number,
                        validator: (val) {
                          if (val == null || val.trim().isEmpty) {
                            return 'Required';
                          }
                          final d = int.tryParse(val.trim());
                          if (d == null || d < 1) {
                            return 'Min 1 day';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),

                // Travelers section Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Travelers',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '${_travelers.length} companion${_travelers.length == 1 ? "" : "s"}',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    // Contact import button
                    IconButton.outlined(
                      key: const Key('import_contacts_button'),
                      onPressed: _importFromContacts,
                      icon: const Icon(Icons.perm_contact_calendar_outlined, size: 18),
                      tooltip: 'Import from contacts',
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 4),
                    // Add person button
                    TextButton.icon(
                      key: const Key('add_traveler_button'),
                      onPressed: () => _addTraveler(requestFocus: true),
                      icon: const Icon(Icons.add, size: 18),
                      label: const Text('Add person'),
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 0),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                if (_travelersError != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      _travelersError!,
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ),

                // Dynamic list of travelers
                ...List.generate(_travelers.length, (index) {
                  final traveler = _travelers[index];
                  final isLast = index == _travelers.length - 1;

                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        TravelerAvatar(
                          name: traveler.controller.text.trim().isNotEmpty
                              ? traveler.controller.text.trim()
                              : '${index + 1}',
                          radius: 16,
                          fontSize: 11,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            key: Key('traveler_field_$index'),
                            controller: traveler.controller,
                            focusNode: traveler.focusNode,
                            textInputAction: isLast ? TextInputAction.done : TextInputAction.next,
                            onFieldSubmitted: (_) {
                              if (isLast) {
                                _addTraveler(requestFocus: true);
                              } else {
                                _travelers[index + 1].focusNode.requestFocus();
                              }
                            },
                            decoration: InputDecoration(
                              hintText: 'Traveler ${index + 1} name',
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                            ),
                            textCapitalization: TextCapitalization.words,
                            onChanged: (_) {
                              if (_travelersError != null) {
                                _validateTravelers();
                              }
                            },
                          ),
                        ),
                        if (_travelers.length > 1) ...[
                          const SizedBox(width: 6),
                          IconButton(
                            icon: const Icon(Icons.remove_circle_outline),
                            color: Colors.grey.shade600,
                            onPressed: () => _removeTraveler(index),
                            tooltip: 'Remove',
                          ),
                        ],
                      ],
                    ),
                  );
                }),

                const SizedBox(height: 24),

                // Create trip submit button
                FilledButton(
                  key: const Key('create_trip_button'),
                  onPressed: _isSubmitting ? null : _submit,
                  child: _isSubmitting
                      ? const SizedBox(
                          height: 20,
                          width: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Create trip'),
                ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
