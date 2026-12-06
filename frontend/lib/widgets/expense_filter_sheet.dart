import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../core/constants.dart';
import '../models/expense_filter.dart';
import '../models/room.dart';

class ExpenseFilterSheet extends StatefulWidget {
  final ExpenseFilterState initialFilter;
  final List<RoomMembership> members;
  final ValueChanged<ExpenseFilterState> onApply;

  const ExpenseFilterSheet({
    super.key,
    required this.initialFilter,
    required this.members,
    required this.onApply,
  });

  @override
  State<ExpenseFilterSheet> createState() => _ExpenseFilterSheetState();
}

class _ExpenseFilterSheetState extends State<ExpenseFilterSheet> {
  late ExpenseFilterState _draft;
  late TextEditingController _minCtrl;
  late TextEditingController _maxCtrl;

  @override
  void initState() {
    super.initState();
    _draft = widget.initialFilter;
    _minCtrl = TextEditingController(
      text: _draft.minAmount != null ? _draft.minAmount!.toStringAsFixed(0) : '',
    );
    _maxCtrl = TextEditingController(
      text: _draft.maxAmount != null ? _draft.maxAmount!.toStringAsFixed(0) : '',
    );
  }

  @override
  void dispose() {
    _minCtrl.dispose();
    _maxCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickCustomDateRange() async {
    final now = DateTime.now();
    final picked = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange:
          _draft.customDateRange ??
          DateTimeRange(
            start: now.subtract(const Duration(days: 7)),
            end: now,
          ),
    );
    if (picked != null) {
      setState(() {
        _draft = _draft.copyWith(
          datePreset: ExpenseDatePreset.custom,
          customDateRange: picked,
        );
      });
    }
  }

  void _setAmountPreset(double? min, double? max) {
    setState(() {
      _minCtrl.text = min != null ? min.toStringAsFixed(0) : '';
      _maxCtrl.text = max != null ? max.toStringAsFixed(0) : '';
      _draft = _draft.copyWith(
        minAmount: min,
        clearMinAmount: min == null,
        maxAmount: max,
        clearMaxAmount: max == null,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final activeMembers = widget.members
        .where((m) => m.status == 'ACCEPTED')
        .toList();

    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.82,
          minChildSize: 0.5,
          maxChildSize: 0.94,
          builder: (ctx, scrollController) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 12, 8),
                  child: Row(
                    children: [
                      const Icon(Icons.tune_rounded),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Filter & Sort Expenses',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          setState(() {
                            _draft = ExpenseFilterState(
                              searchQuery: _draft.searchQuery,
                            );
                            _minCtrl.clear();
                            _maxCtrl.clear();
                          });
                        },
                        child: const Text('Reset'),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                const Divider(),
                Expanded(
                  child: ListView(
                    controller: scrollController,
                    padding: const EdgeInsets.all(20),
                    children: [
                      // Sort By
                      Text(
                        'Sort By',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: ExpenseSortOption.values.map((opt) {
                          return ChoiceChip(
                            label: Text(opt.label),
                            selected: _draft.sortOption == opt,
                            onSelected: (_) => setState(() {
                              _draft = _draft.copyWith(sortOption: opt);
                            }),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),

                      // Involvement / Status
                      Text(
                        'Involvement & Sync Status',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: ExpenseInvolvementFilter.values.map((inv) {
                          return ChoiceChip(
                            label: Text(inv.label),
                            selected: _draft.involvement == inv,
                            onSelected: (_) => setState(() {
                              _draft = _draft.copyWith(involvement: inv);
                            }),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),

                      // Category
                      Text(
                        'Category',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('All'),
                            selected: _draft.category == null,
                            onSelected: (_) => setState(() {
                              _draft = _draft.copyWith(clearCategory: true);
                            }),
                          ),
                          ...AppConstants.categories.map((cat) {
                            final name = cat['name'] as String;
                            final isSelected = _draft.category == name;
                            return ChoiceChip(
                              avatar: Icon(
                                cat['icon'] as IconData,
                                size: 16,
                                color: isSelected
                                    ? theme.colorScheme.onPrimaryContainer
                                    : (cat['color'] as Color),
                              ),
                              label: Text(name),
                              selected: isSelected,
                              onSelected: (_) => setState(() {
                                _draft = isSelected
                                    ? _draft.copyWith(clearCategory: true)
                                    : _draft.copyWith(category: name);
                              }),
                            );
                          }),
                        ],
                      ),
                      const SizedBox(height: 20),

                      // Paid By
                      if (activeMembers.isNotEmpty) ...[
                        Text(
                          'Paid By',
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            ChoiceChip(
                              label: const Text('Anyone'),
                              selected: _draft.paidById == null,
                              onSelected: (_) => setState(() {
                                _draft = _draft.copyWith(clearPaidById: true);
                              }),
                            ),
                            ...activeMembers.map((m) {
                              final selected = _draft.paidById == m.userId;
                              return ChoiceChip(
                                label: Text(m.user.fullName),
                                selected: selected,
                                onSelected: (_) => setState(() {
                                  _draft = selected
                                      ? _draft.copyWith(clearPaidById: true)
                                      : _draft.copyWith(paidById: m.userId);
                                }),
                              );
                            }),
                          ],
                        ),
                        const SizedBox(height: 20),
                      ],

                      // Date Range
                      Text(
                        'Date Range',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: ExpenseDatePreset.values.map((preset) {
                          final selected = _draft.datePreset == preset;
                          var label = preset.label;
                          if (preset == ExpenseDatePreset.custom &&
                              _draft.customDateRange != null) {
                            final fmt = DateFormat('dd MMM');
                            label =
                                '${fmt.format(_draft.customDateRange!.start)} - ${fmt.format(_draft.customDateRange!.end)}';
                          }
                          return ChoiceChip(
                            label: Text(label),
                            selected: selected,
                            onSelected: (_) {
                              if (preset == ExpenseDatePreset.custom) {
                                _pickCustomDateRange();
                              } else {
                                setState(() {
                                  _draft = _draft.copyWith(
                                    datePreset: preset,
                                    clearCustomDateRange: true,
                                  );
                                });
                              }
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 20),

                      // Amount Range
                      Text(
                        'Amount Range (₹)',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ActionChip(
                            label: const Text('Under ₹100'),
                            onPressed: () => _setAmountPreset(null, 100),
                          ),
                          ActionChip(
                            label: const Text('₹100 - ₹500'),
                            onPressed: () => _setAmountPreset(100, 500),
                          ),
                          ActionChip(
                            label: const Text('₹500+'),
                            onPressed: () => _setAmountPreset(500, null),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _minCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Min (₹)',
                                prefixText: '₹ ',
                              ),
                              onChanged: (v) {
                                final parsed = double.tryParse(v.trim());
                                _draft = _draft.copyWith(
                                  minAmount: parsed,
                                  clearMinAmount: parsed == null,
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: _maxCtrl,
                              keyboardType: const TextInputType.numberWithOptions(
                                decimal: true,
                              ),
                              decoration: const InputDecoration(
                                labelText: 'Max (₹)',
                                prefixText: '₹ ',
                              ),
                              onChanged: (v) {
                                final parsed = double.tryParse(v.trim());
                                _draft = _draft.copyWith(
                                  maxAmount: parsed,
                                  clearMaxAmount: parsed == null,
                                );
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
                const Divider(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('Cancel'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: FilledButton.icon(
                          onPressed: () {
                            widget.onApply(_draft);
                            Navigator.of(context).pop();
                          },
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Apply Filters'),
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
    );
  }
}
