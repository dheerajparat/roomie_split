import 'package:flutter/material.dart';

import 'expense.dart';

enum ExpenseSortOption {
  newestFirst('Newest first'),
  oldestFirst('Oldest first'),
  highestAmount('Highest amount'),
  lowestAmount('Lowest amount'),
  titleAZ('Title (A-Z)');

  final String label;
  const ExpenseSortOption(this.label);
}

enum ExpenseDatePreset {
  allTime('All time'),
  today('Today'),
  last7Days('Last 7 days'),
  thisMonth('This month'),
  lastMonth('Last month'),
  custom('Custom range');

  final String label;
  const ExpenseDatePreset(this.label);
}

enum ExpenseInvolvementFilter {
  all('All'),
  paidByMe('Paid by me'),
  includesMe('Split includes me'),
  pendingSync('Offline / Pending');

  final String label;
  const ExpenseInvolvementFilter(this.label);
}

class ExpenseFilterState {
  final String searchQuery;
  final String? category;
  final int? paidById;
  final ExpenseInvolvementFilter involvement;
  final ExpenseDatePreset datePreset;
  final DateTimeRange? customDateRange;
  final double? minAmount;
  final double? maxAmount;
  final ExpenseSortOption sortOption;

  const ExpenseFilterState({
    this.searchQuery = '',
    this.category,
    this.paidById,
    this.involvement = ExpenseInvolvementFilter.all,
    this.datePreset = ExpenseDatePreset.allTime,
    this.customDateRange,
    this.minAmount,
    this.maxAmount,
    this.sortOption = ExpenseSortOption.newestFirst,
  });

  bool get hasActiveFilters =>
      searchQuery.trim().isNotEmpty ||
      category != null ||
      paidById != null ||
      involvement != ExpenseInvolvementFilter.all ||
      datePreset != ExpenseDatePreset.allTime ||
      minAmount != null ||
      maxAmount != null ||
      sortOption != ExpenseSortOption.newestFirst;

  int get activeFilterCount {
    var count = 0;
    if (category != null) count++;
    if (paidById != null) count++;
    if (involvement != ExpenseInvolvementFilter.all) count++;
    if (datePreset != ExpenseDatePreset.allTime) count++;
    if (minAmount != null || maxAmount != null) count++;
    if (sortOption != ExpenseSortOption.newestFirst) count++;
    return count;
  }

  ExpenseFilterState copyWith({
    String? searchQuery,
    String? category,
    bool clearCategory = false,
    int? paidById,
    bool clearPaidById = false,
    ExpenseInvolvementFilter? involvement,
    ExpenseDatePreset? datePreset,
    DateTimeRange? customDateRange,
    bool clearCustomDateRange = false,
    double? minAmount,
    bool clearMinAmount = false,
    double? maxAmount,
    bool clearMaxAmount = false,
    ExpenseSortOption? sortOption,
  }) {
    return ExpenseFilterState(
      searchQuery: searchQuery ?? this.searchQuery,
      category: clearCategory ? null : (category ?? this.category),
      paidById: clearPaidById ? null : (paidById ?? this.paidById),
      involvement: involvement ?? this.involvement,
      datePreset: datePreset ?? this.datePreset,
      customDateRange: clearCustomDateRange
          ? null
          : (customDateRange ?? this.customDateRange),
      minAmount: clearMinAmount ? null : (minAmount ?? this.minAmount),
      maxAmount: clearMaxAmount ? null : (maxAmount ?? this.maxAmount),
      sortOption: sortOption ?? this.sortOption,
    );
  }

  List<Expense> apply(
    List<Expense> expenses, {
    int? currentUserId,
    DateTime? nowOverride,
  }) {
    final now = nowOverride ?? DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);
    final query = searchQuery.trim().toLowerCase();

    final filtered = expenses.where((e) {
      // 1. Search query across title, description, category, payer, split members, and amount
      if (query.isNotEmpty) {
        final matchesTitle = e.title.toLowerCase().contains(query);
        final matchesDesc =
            e.description?.toLowerCase().contains(query) ?? false;
        final matchesCategory = e.category.toLowerCase().contains(query);
        final matchesPayer =
            e.paidBy.fullName.toLowerCase().contains(query) ||
            e.paidBy.username.toLowerCase().contains(query);
        final matchesSplit = e.splits.any(
          (s) =>
              s.user.fullName.toLowerCase().contains(query) ||
              s.user.username.toLowerCase().contains(query),
        );
        final matchesAmount =
            e.amount.toStringAsFixed(2).contains(query) ||
            e.amount.toStringAsFixed(0).contains(query);

        if (!matchesTitle &&
            !matchesDesc &&
            !matchesCategory &&
            !matchesPayer &&
            !matchesSplit &&
            !matchesAmount) {
          return false;
        }
      }

      // 2. Category filter
      if (category != null &&
          e.category.toLowerCase() != category!.toLowerCase()) {
        return false;
      }

      // 3. Payer filter
      if (paidById != null && e.paidById != paidById) {
        return false;
      }

      // 4. Involvement / status filter
      switch (involvement) {
        case ExpenseInvolvementFilter.all:
          break;
        case ExpenseInvolvementFilter.paidByMe:
          if (currentUserId == null || e.paidById != currentUserId) {
            return false;
          }
          break;
        case ExpenseInvolvementFilter.includesMe:
          if (currentUserId == null) return false;
          final inSplit = e.splits.any((s) => s.userId == currentUserId);
          if (!inSplit && e.paidById != currentUserId) return false;
          break;
        case ExpenseInvolvementFilter.pendingSync:
          if (!e.isPendingSync) return false;
          break;
      }

      // 5. Date preset / custom range filter
      final expDay = DateTime(
        e.expenseDate.year,
        e.expenseDate.month,
        e.expenseDate.day,
      );
      switch (datePreset) {
        case ExpenseDatePreset.allTime:
          break;
        case ExpenseDatePreset.today:
          if (expDay != todayStart) return false;
          break;
        case ExpenseDatePreset.last7Days:
          final sevenDaysAgo = todayStart.subtract(const Duration(days: 6));
          if (expDay.isBefore(sevenDaysAgo) || expDay.isAfter(todayStart)) {
            return false;
          }
          break;
        case ExpenseDatePreset.thisMonth:
          if (e.expenseDate.year != now.year ||
              e.expenseDate.month != now.month) {
            return false;
          }
          break;
        case ExpenseDatePreset.lastMonth:
          final lastMonth = DateTime(now.year, now.month - 1, 1);
          if (e.expenseDate.year != lastMonth.year ||
              e.expenseDate.month != lastMonth.month) {
            return false;
          }
          break;
        case ExpenseDatePreset.custom:
          if (customDateRange != null) {
            final start = DateTime(
              customDateRange!.start.year,
              customDateRange!.start.month,
              customDateRange!.start.day,
            );
            final end = DateTime(
              customDateRange!.end.year,
              customDateRange!.end.month,
              customDateRange!.end.day,
            );
            if (expDay.isBefore(start) || expDay.isAfter(end)) {
              return false;
            }
          }
          break;
      }

      // 6. Amount range filter
      if (minAmount != null && e.amount < minAmount!) {
        return false;
      }
      if (maxAmount != null && e.amount > maxAmount!) {
        return false;
      }

      return true;
    }).toList();

    // 7. Sort
    filtered.sort((a, b) {
      switch (sortOption) {
        case ExpenseSortOption.newestFirst:
          final dateCmp = b.expenseDate.compareTo(a.expenseDate);
          if (dateCmp != 0) return dateCmp;
          final aCreated = a.createdAt ?? a.expenseDate;
          final bCreated = b.createdAt ?? b.expenseDate;
          return bCreated.compareTo(aCreated);
        case ExpenseSortOption.oldestFirst:
          final dateCmp = a.expenseDate.compareTo(b.expenseDate);
          if (dateCmp != 0) return dateCmp;
          final aCreated = a.createdAt ?? a.expenseDate;
          final bCreated = b.createdAt ?? b.expenseDate;
          return aCreated.compareTo(bCreated);
        case ExpenseSortOption.highestAmount:
          return b.amount.compareTo(a.amount);
        case ExpenseSortOption.lowestAmount:
          return a.amount.compareTo(b.amount);
        case ExpenseSortOption.titleAZ:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
      }
    });

    return filtered;
  }
}
