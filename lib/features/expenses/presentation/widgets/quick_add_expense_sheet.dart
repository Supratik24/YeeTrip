import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/ml/ml_providers.dart';
import '../../../../core/money.dart';
import '../../../../core/widgets/motion.dart';
import '../../../../core/widgets/traveler_avatar.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/quick_expense_parser.dart';
import '../../services/quick_expense_ai.dart';

/// Bottom sheet for logging an expense in one sentence, e.g.
/// "Paid 1200 for dinner, split with Rahul and Priya". Use the keyboard's
/// mic button to dictate in English or Hindi.
class QuickAddExpenseSheet extends ConsumerStatefulWidget {
  final TripWithDetails trip;

  const QuickAddExpenseSheet({super.key, required this.trip});

  static Future<void> show(BuildContext context, TripWithDetails trip) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => QuickAddExpenseSheet(trip: trip),
    );
  }

  @override
  ConsumerState<QuickAddExpenseSheet> createState() =>
      _QuickAddExpenseSheetState();
}

class _QuickAddExpenseSheetState extends ConsumerState<QuickAddExpenseSheet> {
  final _controller = TextEditingController();
  QuickExpenseDraft? _draft;
  bool _busy = false;

  static const _examples = [
    'Paid 1200 for dinner, split with everyone',
    'Cab to airport 650 paid by Rahul',
    'Priya ne 800 diya lunch ke liye',
    'Sunglasses 499 personal',
  ];

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  QuickExpenseDraft _withCategory(QuickExpenseDraft d) {
    if (d.categoryKey != null) return d;
    final p = ref.read(smartCategorizerProvider).predict(d.description);
    return d.copyWith(categoryKey: p.categoryKey);
  }

  void _onChanged(String text) {
    setState(() {
      _draft = text.trim().isEmpty
          ? null
          : _withCategory(
              QuickExpenseParser.parse(text, widget.trip.travelers),
            );
    });
  }

  Future<void> _continue() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    setState(() => _busy = true);
    final draft = _withCategory(
      await QuickExpenseAi.parse(text, widget.trip.travelers),
    );
    if (!mounted) return;
    setState(() => _busy = false);

    final payer =
        draft.payerId ??
        (widget.trip.travelers.isNotEmpty
            ? widget.trip.travelers.first.id
            : null);
    final participants = {
      ...draft.participantIds,
      if (!draft.isPersonal && payer != null && draft.participantIds.isNotEmpty)
        payer,
    };
    final uri = Uri(
      path: '/trips/${widget.trip.id}/expenses/new',
      queryParameters: {
        'desc': draft.description,
        if (draft.amountPaise != null)
          'amt': Money.paiseToDecimalString(draft.amountPaise!),
        'cat': ?draft.categoryKey,
        'payer': ?payer,
        if (participants.isNotEmpty) 'with': participants.join(','),
        if (draft.isPersonal) 'personal': '1',
      },
    );
    final router = GoRouter.of(context);
    Navigator.of(context).pop();
    await router.push(uri.toString());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final draft = _draft;
    final names = {for (final t in widget.trip.travelers) t.id: t.name};

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Text(
                'Quick add',
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const Spacer(),
              if (QuickExpenseAi.isAvailable)
                Chip(
                  visualDensity: VisualDensity.compact,
                  avatar: const Icon(Icons.bolt_rounded, size: 16),
                  label: const Text('AI'),
                  backgroundColor: scheme.tertiaryContainer,
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Type or dictate (🎤 on your keyboard) in English or Hindi.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          TextField(
            key: const Key('quick_add_input'),
            controller: _controller,
            autofocus: true,
            minLines: 1,
            maxLines: 3,
            textInputAction: TextInputAction.done,
            onChanged: _onChanged,
            onSubmitted: (_) => _continue(),
            decoration: InputDecoration(
              hintText: 'Paid 1200 for dinner with Rahul and Priya',
              prefixIcon: const Icon(Icons.edit_note_rounded),
              filled: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: Motion.medium,
            switchInCurve: Motion.emphasized,
            transitionBuilder: (c, a) => FadeTransition(
              opacity: a,
              child: SizeTransition(sizeFactor: a, child: c),
            ),
            child: draft == null
                ? Wrap(
                    key: const ValueKey('examples'),
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final e in _examples)
                        ActionChip(
                          label: Text(e, style: theme.textTheme.bodySmall),
                          onPressed: () {
                            _controller.text = e;
                            _onChanged(e);
                          },
                        ),
                    ],
                  )
                : Card(
                    key: const ValueKey('preview'),
                    margin: EdgeInsets.zero,
                    color: scheme.primaryContainer.withValues(alpha: 0.55),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  draft.description,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              AnimatedMoney(
                                paise: draft.amountPaise ?? 0,
                                currencyCode: widget.trip.currency,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: scheme.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (draft.categoryKey != null)
                                _Pill(
                                  icon: Icons.category_rounded,
                                  text: draft.categoryKey!,
                                ),
                              if (draft.payerId != null)
                                _Pill(
                                  icon: Icons.account_balance_wallet_rounded,
                                  text: 'Paid by ${names[draft.payerId]}',
                                ),
                              _Pill(
                                icon: draft.isPersonal
                                    ? Icons.person_rounded
                                    : Icons.groups_rounded,
                                text: draft.isPersonal
                                    ? 'Personal'
                                    : (draft.participantIds.length ==
                                              widget.trip.travelers.length
                                          ? 'Split with everyone'
                                          : 'Split ${draft.participantIds.length} ways'),
                              ),
                              for (final id in draft.participantIds.take(5))
                                TravelerAvatar(
                                  name: names[id] ?? '?',
                                  radius: 11,
                                  fontSize: 8,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const Key('quick_add_continue'),
            onPressed: _busy || draft == null ? null : _continue,
            icon: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.arrow_forward_rounded),
            label: Text(_busy ? 'Understanding…' : 'Review & save'),
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Pill({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: scheme.surface.withValues(alpha: 0.8),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: scheme.primary),
          const SizedBox(width: 4),
          Text(text, style: Theme.of(context).textTheme.labelMedium),
        ],
      ),
    );
  }
}
