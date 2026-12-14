import 'package:intl/intl.dart';

import '../models/expense.dart';

/// Shared formatter for copying and exporting expense records with full payer
/// and split-participant details.
class ExpenseExportFormatter {
  const ExpenseExportFormatter._();

  static String _csvCell(String raw) {
    final escaped = raw.replaceAll('"', '""');
    return '"$escaped"';
  }

  /// Formats split participants cleanly (e.g. `Rahul (₹150.00), Amit (₹150.00)`).
  static String formatSplitParticipants(
    Expense expense, {
    bool includeAmounts = true,
  }) {
    if (expense.splits.isEmpty) {
      return 'Not specified';
    }
    return expense.splits
        .map((s) {
          final name = s.user.fullName.trim().isNotEmpty
              ? s.user.fullName.trim()
              : s.user.username;
          return includeAmounts
              ? '$name (₹${s.shareAmount.toStringAsFixed(2)})'
              : name;
        })
        .join(', ');
  }

  /// Tooltip/summary text for the split badge on expense cards.
  static String splitSummaryBadge(Expense expense) {
    final splits = expense.splits;
    if (splits.isEmpty) {
      return 'No split details';
    }
    if (splits.length == 1) {
      final only = splits.first;
      return 'Only ${only.user.fullName} (₹${only.shareAmount.toStringAsFixed(2)})';
    }
    final amounts = splits.map((s) => s.shareAmount).toList();
    final minShare = amounts.reduce((a, b) => a < b ? a : b);
    final maxShare = amounts.reduce((a, b) => a > b ? a : b);
    final names = formatSplitParticipants(expense, includeAmounts: false);
    if ((maxShare - minShare).abs() <= 0.02) {
      return 'Split among ${splits.length} ($names) • ₹${(expense.amount / splits.length).toStringAsFixed(2)} each';
    }
    return 'Custom split (${splits.length}): ${formatSplitParticipants(expense)}';
  }

  /// Formats a single expense record with full payer, split, and note details.
  static String formatSingleExpense(Expense expense) {
    final dateStr = DateFormat('dd MMM yyyy').format(expense.expenseDate);
    final statusTag = expense.isPendingSync ? ' [OFFLINE]' : '';
    final splitText = formatSplitParticipants(expense);
    final buffer = StringBuffer()
      ..writeln('${expense.title} (${expense.category})$statusTag')
      ..writeln('Date: $dateStr')
      ..writeln('Amount: ₹${expense.amount.toStringAsFixed(2)}')
      ..writeln('Paid by: ${expense.paidBy.fullName}')
      ..writeln('Split among (${expense.splits.length}): $splitText');
    final notes = expense.description?.trim() ?? '';
    if (notes.isNotEmpty) {
      buffer.writeln('Notes: $notes');
    }
    return buffer.toString().trimRight();
  }

  /// Formats a multi-expense human-readable summary including split details.
  static String formatSummary(
    List<Expense> expenses, {
    required String roomName,
    String heading = 'Expense Summary',
  }) {
    final total = expenses.fold<double>(0, (sum, e) => sum + e.amount);
    final buffer = StringBuffer()
      ..writeln('$roomName — $heading')
      ..writeln('Items: ${expenses.length} | Total: ₹${total.toStringAsFixed(2)}')
      ..writeln('----------------------------------------');
    for (final e in expenses) {
      final dateStr = DateFormat('dd MMM yyyy').format(e.expenseDate);
      final statusTag = e.isPendingSync ? ' [OFFLINE]' : '';
      final splitText = formatSplitParticipants(e);
      final notes = e.description?.trim() ?? '';
      final notePart = notes.isNotEmpty ? ' | Note: $notes' : '';
      buffer.writeln(
        '• $dateStr | ${e.title} (${e.category}) — ₹${e.amount.toStringAsFixed(2)} | Paid by ${e.paidBy.fullName} | Split among (${e.splits.length}): $splitText$notePart$statusTag',
      );
    }
    return buffer.toString();
  }

  /// Formats expenses as CSV including payer, split count, and split breakdown.
  static String formatCsv(
    List<Expense> expenses, {
    bool includeId = false,
  }) {
    final buffer = StringBuffer()
      ..writeln(
        includeId
            ? 'ID,Date,Title,Category,Amount,Paid By,Split Count,Split Among,Status,Description'
            : 'Date,Title,Category,Amount,PaidBy,SplitCount,SplitAmong,Status,Notes',
      );
    for (final e in expenses) {
      final date = DateFormat('yyyy-MM-dd').format(e.expenseDate);
      final status = e.isPendingSync ? 'Offline' : 'Synced';
      final splitAmong = formatSplitParticipants(e);
      final notes = e.description ?? '';
      final row = <String>[
        if (includeId) '${e.id}',
        date,
        _csvCell(e.title),
        _csvCell(e.category),
        e.amount.toStringAsFixed(2),
        _csvCell(e.paidBy.fullName),
        '${e.splits.length}',
        _csvCell(splitAmong),
        status,
        _csvCell(notes),
      ];
      buffer.writeln(row.join(','));
    }
    return buffer.toString();
  }
}
