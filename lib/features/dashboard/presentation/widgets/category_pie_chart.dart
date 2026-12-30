import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../../../../core/constants/categories.dart';
import '../../../../core/money.dart';
import '../../../../core/widgets/motion.dart';
import '../../../budget/domain/rebalance.dart';
import '../../../trips/domain/trip_model.dart';

/// Pie chart visualizing the planned budget allocation across categories.
class CategoryPieChart extends StatefulWidget {
  final TripWithDetails trip;

  const CategoryPieChart({
    super.key,
    required this.trip,
  });

  @override
  State<CategoryPieChart> createState() => _CategoryPieChartState();
}

class _CategoryPieChartState extends State<CategoryPieChart> {
  String? _selectedCategoryKey;

  Color _categoryColor(String key) {
    switch (key.toLowerCase()) {
      case 'stay':
        return Colors.blue.shade600;
      case 'food':
        return Colors.orange.shade600;
      case 'transport':
        return Colors.green.shade600;
      case 'activities':
        return Colors.purple.shade600;
      case 'shopping':
        return Colors.pink.shade500;
      case 'buffer':
      default:
        return Colors.teal.shade600;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reduced = Motion.reduced(context);
    final allocations =
        BudgetRebalancer.normalizeAllocations(widget.trip.categoryAllocations);

    final activeCategories = TripCategory.all
        .where((cat) => (allocations[cat.key] ?? 0) > 0)
        .toList();

    final selectedCat = _selectedCategoryKey != null
        ? activeCategories.cast<TripCategory?>().firstWhere(
              (c) => c?.key == _selectedCategoryKey,
              orElse: () => null,
            )
        : null;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Planned budget split',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (activeCategories.isNotEmpty)
                  Text(
                    'Tap slice',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 185,
              child: activeCategories.isEmpty
                  ? const Center(child: Text('No allocations defined'))
                  : TweenAnimationBuilder<double>(
                      tween: Tween<double>(begin: 0.0, end: 1.0),
                      duration: reduced
                          ? Duration.zero
                          : const Duration(milliseconds: 650),
                      curve: Motion.emphasized,
                      builder: (context, reveal, _) {
                        final sections = activeCategories.map((cat) {
                          final percent = allocations[cat.key] ?? 0;
                          final color = _categoryColor(cat.key);
                          final isSelected = cat.key == _selectedCategoryKey;
                          final targetRadius = isSelected ? 56.0 : 48.0;

                          return PieChartSectionData(
                            color: color,
                            value: percent.toDouble(),
                            title: reveal > 0.45 ? '$percent%' : '',
                            radius: (targetRadius * reveal).clamp(4.0, 60.0),
                            titleStyle: TextStyle(
                              fontSize: isSelected ? 13 : 11.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          );
                        }).toList();

                        return Stack(
                          alignment: Alignment.center,
                          children: [
                            PieChart(
                              duration: reduced ? Duration.zero : Motion.medium,
                              curve: Motion.emphasized,
                              PieChartData(
                                sections: sections,
                                centerSpaceRadius: 40,
                                sectionsSpace: 2,
                                startDegreeOffset: -90 - (1.0 - reveal) * 45,
                                pieTouchData: PieTouchData(
                                  touchCallback: (event, response) {
                                    if (event is! FlTapUpEvent) return;
                                    final idx = response
                                            ?.touchedSection
                                            ?.touchedSectionIndex ??
                                        -1;
                                    if (idx < 0 ||
                                        idx >= activeCategories.length) {
                                      if (_selectedCategoryKey != null) {
                                        setState(
                                          () => _selectedCategoryKey = null,
                                        );
                                      }
                                      return;
                                    }
                                    final tappedKey = activeCategories[idx].key;
                                    setState(() {
                                      _selectedCategoryKey =
                                          _selectedCategoryKey == tappedKey
                                              ? null
                                              : tappedKey;
                                    });
                                  },
                                ),
                              ),
                            ),
                            AnimatedSwitcher(
                              duration: reduced ? Duration.zero : Motion.short,
                              child: selectedCat == null
                                  ? const SizedBox.shrink()
                                  : Column(
                                      key: ValueKey<String>(selectedCat.key),
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          selectedCat.displayName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: theme.textTheme.labelSmall
                                              ?.copyWith(
                                            fontWeight: FontWeight.w700,
                                            color:
                                                _categoryColor(selectedCat.key),
                                          ),
                                        ),
                                        Text(
                                          Money.formatCompact(
                                            (widget.trip.totalBudgetPaise *
                                                    (allocations[
                                                            selectedCat.key] ??
                                                        0)) ~/
                                                100,
                                            currencyCode: widget.trip.currency,
                                          ),
                                          style: theme.textTheme.labelMedium
                                              ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                            ),
                          ],
                        );
                      },
                    ),
            ),
            const SizedBox(height: 16),
            // Legend
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: TripCategory.all.map((cat) {
                final percent = allocations[cat.key] ?? 0;
                final catPaise = (widget.trip.totalBudgetPaise * percent) ~/ 100;
                final color = _categoryColor(cat.key);
                final isSelected = cat.key == _selectedCategoryKey;

                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: percent > 0
                      ? () => setState(() {
                            _selectedCategoryKey =
                                isSelected ? null : cat.key;
                          })
                      : null,
                  child: AnimatedContainer(
                    duration: reduced ? Duration.zero : Motion.short,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? color.withValues(alpha: 0.12)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected
                            ? color.withValues(alpha: 0.45)
                            : Colors.transparent,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${cat.displayName} ($percent% • ${Money.formatAmount(catPaise, currencyCode: widget.trip.currency)})',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight:
                                isSelected ? FontWeight.w700 : FontWeight.w400,
                            color: isSelected
                                ? theme.colorScheme.onSurface
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }
}
