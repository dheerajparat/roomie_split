import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/expense_controller.dart';
import '../../controllers/expense_insights_controller.dart';
import '../../controllers/room_controller.dart';
import '../../models/expense.dart';
import '../../models/user.dart';
import '../../services/ai_summary_service.dart';
import '../../services/local_ai_assistant.dart';
import '../../services/notification_service.dart';
import '../../utils/expense_export_formatter.dart';
import '../notifications/notification_center_screen.dart';
import '../room/room_detail_screen.dart';

class ExpenseInsightsScreen extends GetView<ExpenseInsightsController> {
  const ExpenseInsightsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Expense insights'),
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: Obx(() {
        final rooms = controller.rooms;
        final selectedRoomId = controller.selectedRoomId.value;
        final hasSelectedRoom = rooms.any((room) => room.id == selectedRoomId);

        if (rooms.isEmpty) {
          return _EmptyAppState(
            icon: Icons.meeting_room_outlined,
            title: 'Create a room first',
            message:
                'Your expense insights will appear here once you join a room.',
          );
        }

        return RefreshIndicator(
          onRefresh: () => controller.selectRoom(selectedRoomId),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              DropdownButtonFormField<int>(
                initialValue: hasSelectedRoom ? selectedRoomId : null,
                decoration: const InputDecoration(
                  labelText: 'Choose a room',
                  prefixIcon: Icon(Icons.home_work_outlined),
                ),
                items: rooms
                    .map<DropdownMenuItem<int>>(
                      (room) => DropdownMenuItem<int>(
                        value: room.id,
                        child: Text(room.name),
                      ),
                    )
                    .toList(),
                onChanged: controller.selectRoom,
              ),
              const SizedBox(height: 16),
              if (selectedRoomId == null)
                const _EmptyAppState(
                  icon: Icons.insights_outlined,
                  title: 'Select a room',
                  message: 'Choose a room to load its expense insights.',
                )
              else if (controller.isLoading.value &&
                  controller.expenses.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else ...[
                if (controller.errorMessage.value != null)
                  Card(
                    color: theme.colorScheme.errorContainer,
                    child: ListTile(
                      leading: Icon(
                        Icons.error_outline_rounded,
                        color: theme.colorScheme.onErrorContainer,
                      ),
                      title: Text(
                        controller.errorMessage.value!,
                        style: TextStyle(
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ),
                _buildStats(theme),
                const SizedBox(height: 20),
                _buildCategoryBreakdown(theme),
                const SizedBox(height: 20),
                _buildRecentExpenses(theme),
              ],
            ],
          ),
        );
      }),
    );
  }

  Widget _buildStats(ThemeData theme) {
    return Row(
      children: [
        Expanded(
          child: _StatCard(
            icon: Icons.currency_rupee_rounded,
            label: 'Total spent',
            value: '₹${controller.totalAmount.toStringAsFixed(0)}',
            color: theme.colorScheme.primary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _StatCard(
            icon: Icons.receipt_long_rounded,
            label: 'Expenses',
            value: '${controller.expenses.length}',
            color: theme.colorScheme.secondary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: _StatCard(
            icon: Icons.analytics_outlined,
            label: 'Average',
            value: '₹${controller.averageAmount.toStringAsFixed(0)}',
            color: theme.colorScheme.tertiary,
          ),
        ),
      ],
    );
  }

  Widget _buildCategoryBreakdown(ThemeData theme) {
    final categories = controller.categoryTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'By category',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 16),
            if (categories.isEmpty)
              const Text('No expenses recorded yet.')
            else
              ...categories.map((entry) {
                final ratio = controller.totalAmount == 0
                    ? 0.0
                    : entry.value / controller.totalAmount;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(entry.key),
                          Text(
                            '₹${entry.value.toStringAsFixed(0)}',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ],
                      ),
                      const SizedBox(height: 7),
                      LinearProgressIndicator(
                        value: ratio,
                        minHeight: 8,
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ],
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }

  Widget _buildRecentExpenses(ThemeData theme) {
    final expenses = controller.expenses.take(5).toList();

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Recent expenses',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            if (expenses.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: Text('No expenses recorded yet.'),
              )
            else
              ...expenses.map(
                (expense) => ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Icon(
                      Icons.receipt_long_rounded,
                      color: theme.colorScheme.onPrimaryContainer,
                    ),
                  ),
                  title: Text(expense.title),
                  subtitle: Text(
                    '${expense.category} • ${expense.paidBy.fullName}',
                  ),
                  trailing: Text(
                    '₹${expense.amount.toStringAsFixed(0)}',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class MonthlySummaryScreen extends StatefulWidget {
  const MonthlySummaryScreen({super.key});

  @override
  State<MonthlySummaryScreen> createState() => _MonthlySummaryScreenState();
}

class _MonthlySummaryScreenState extends State<MonthlySummaryScreen> {
  int? _selectedRoomId;
  String? _selectedMonthKey; // yyyy-MM
  bool _loading = false;
  bool _loadingAiSummary = false;
  AiDailySummary? _aiSummary;

  @override
  void initState() {
    super.initState();
    final roomCtrl = Get.find<RoomController>();
    final rooms = roomCtrl.rooms;
    if (rooms.isNotEmpty) {
      _selectedRoomId = roomCtrl.currentRoom?.id ?? rooms.first.id;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadRoom());
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await roomCtrl.fetchRooms();
        if (!mounted || roomCtrl.rooms.isEmpty) return;
        setState(() => _selectedRoomId = roomCtrl.rooms.first.id);
        await _loadRoom();
      });
    }
  }

  Future<void> _loadRoom() async {
    if (_selectedRoomId == null) return;
    setState(() => _loading = true);
    await Get.find<ExpenseController>().fetchExpenses(_selectedRoomId!);
    await _loadAiSummary();
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _loadAiSummary() async {
    final roomId = _selectedRoomId;
    if (roomId == null) return;
    final lang = mounted ? Localizations.localeOf(context).languageCode : 'en';
    if (mounted) setState(() => _loadingAiSummary = true);
    try {
      final result = await AiSummaryService.fetchDaily(
        roomId,
        language: lang,
      );
      if (!mounted) return;
      // Enrich empty highlights from local expenses if backend had none.
      if (result.highlights.isEmpty && result.expenseCount > 0) {
        final local = LocalAiAssistant.buildLocalDailySummary(
          roomId: roomId,
          expenses: Get.find<ExpenseController>().expenses,
          targetDate: DateTime.now(),
          language: lang,
        );
        setState(() {
          _aiSummary = AiDailySummary(
            roomId: result.roomId,
            summaryDate: result.summaryDate,
            language: result.language,
            totalAmount: result.totalAmount,
            expenseCount: result.expenseCount,
            byCategory: result.byCategory,
            summary: result.summary,
            highlights: local.highlights,
            suggestions: result.suggestions.isNotEmpty
                ? result.suggestions
                : local.suggestions,
            provider: result.provider,
            warning: null,
          );
        });
      } else {
        setState(() => _aiSummary = result);
      }
    } catch (error) {
      debugPrint('Daily AI summary failed, using local fallback: $error');
      if (!mounted) return;
      final local = LocalAiAssistant.buildLocalDailySummary(
        roomId: roomId,
        expenses: Get.find<ExpenseController>().expenses,
        targetDate: DateTime.now(),
        language: lang,
      );
      setState(() => _aiSummary = local);
    } finally {
      if (mounted) setState(() => _loadingAiSummary = false);
    }
  }

  Widget _buildAiSummaryCard(ThemeData theme) {
    final summary = _aiSummary;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [
              theme.colorScheme.primaryContainer,
              theme.colorScheme.surface,
            ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
        ),
        padding: const EdgeInsets.all(16),
        child: _loadingAiSummary && summary == null
            ? const Row(
                children: [
                  SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  SizedBox(width: 12),
                  Text('Generating today\'s AI summary...'),
                ],
              )
            : summary == null
            ? Row(
                children: [
                  Icon(Icons.auto_awesome_rounded, color: theme.colorScheme.primary),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('Daily AI summary is unavailable right now.')),
                  IconButton(onPressed: _loadAiSummary, icon: const Icon(Icons.refresh_rounded)),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.auto_awesome_rounded, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Today\'s AI summary',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Refresh summary',
                        onPressed: _loadingAiSummary ? null : _loadAiSummary,
                        icon: const Icon(Icons.refresh_rounded),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(summary.summary, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Chip(
                        avatar: const Icon(Icons.currency_rupee_rounded, size: 16),
                        label: Text('₹${summary.totalAmount.toStringAsFixed(0)} today'),
                      ),
                      Chip(
                        avatar: const Icon(Icons.receipt_long_rounded, size: 16),
                        label: Text('${summary.expenseCount} expenses'),
                      ),
                      Chip(
                        avatar: const Icon(Icons.smart_toy_rounded, size: 16),
                        label: Text(summary.provider == 'gemini' ? 'Gemini AI' : 'Local summary'),
                      ),
                    ],
                  ),
                  if (summary.highlights.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    ...summary.highlights.take(3).map(
                      (item) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text('• $item'),
                      ),
                    ),
                  ],
                ],
              ),
      ),
    );
  }

  Widget _buildCategoryPie(
    ThemeData theme,
    List<MapEntry<String, double>> categories,
    double total,
  ) {
    if (categories.isEmpty || total <= 0) return const SizedBox.shrink();
    final colors = [
      theme.colorScheme.primary,
      theme.colorScheme.secondary,
      theme.colorScheme.tertiary,
      Colors.orange,
      Colors.pink,
      Colors.indigo,
      Colors.teal,
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            SizedBox(
              width: 150,
              height: 150,
              child: CustomPaint(
                painter: _CategoryPiePainter(
                  values: categories.map((item) => item.value).toList(),
                  colors: colors,
                  holeColor: theme.colorScheme.surface,
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: categories.take(5).toList().asMap().entries.map((entry) {
                  final index = entry.key;
                  final item = entry.value;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: colors[index % colors.length],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(item.key, overflow: TextOverflow.ellipsis),
                        ),
                        Text(
                          '₹${item.value.toStringAsFixed(0)}',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roomCtrl = Get.find<RoomController>();
    final expCtrl = Get.find<ExpenseController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Monthly summary'),
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: Obx(() {
        final rooms = roomCtrl.rooms;
        if (rooms.isEmpty) {
          return const _EmptyAppState(
            icon: Icons.meeting_room_outlined,
            title: 'Create a room first',
            message: 'Join or create a room to see monthly spending summaries.',
          );
        }

        final expenses = expCtrl.expenses;
        final monthKeys = <String>{};
        for (final e in expenses) {
          monthKeys.add(DateFormat('yyyy-MM').format(e.expenseDate));
        }
        final sortedMonths = monthKeys.toList()..sort((a, b) => b.compareTo(a));

        final activeMonth =
            (_selectedMonthKey != null && sortedMonths.contains(_selectedMonthKey))
            ? _selectedMonthKey
            : (sortedMonths.isNotEmpty ? sortedMonths.first : null);

        final monthExpenses = activeMonth == null
            ? <Expense>[]
            : expenses
                  .where(
                    (e) =>
                        DateFormat('yyyy-MM').format(e.expenseDate) ==
                        activeMonth,
                  )
                  .toList();

        final total = monthExpenses.fold<double>(0, (s, e) => s + e.amount);
        final byCategory = <String, double>{};
        for (final e in monthExpenses) {
          byCategory.update(
            e.category,
            (v) => v + e.amount,
            ifAbsent: () => e.amount,
          );
        }
        final sortedCats = byCategory.entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));

        return RefreshIndicator(
          onRefresh: _loadRoom,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              DropdownButtonFormField<int>(
                initialValue: rooms.any((r) => r.id == _selectedRoomId)
                    ? _selectedRoomId
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Room',
                  prefixIcon: Icon(Icons.home_work_outlined),
                ),
                items: rooms
                    .map(
                      (r) => DropdownMenuItem<int>(
                        value: r.id,
                        child: Text(r.name),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  setState(() {
                    _selectedRoomId = val;
                    _selectedMonthKey = null;
                  });
                  _loadRoom();
                },
              ),
              const SizedBox(height: 12),
              _buildAiSummaryCard(theme),
              const SizedBox(height: 12),
              if (sortedMonths.isNotEmpty)
                SizedBox(
                  height: 42,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: sortedMonths.map((m) {
                      final dt = DateFormat('yyyy-MM').parse(m);
                      final label = DateFormat('MMM yyyy').format(dt);
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: activeMonth == m,
                          onSelected: (_) =>
                              setState(() => _selectedMonthKey = m),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              const SizedBox(height: 16),
              if (_loading && expenses.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(48),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (monthExpenses.isEmpty)
                const _EmptyAppState(
                  icon: Icons.calendar_month_outlined,
                  title: 'No expenses in this period',
                  message: 'Add expenses in this room to see monthly insights.',
                )
              else ...[
                Row(
                  children: [
                    Expanded(
                      child: _StatCard(
                        icon: Icons.currency_rupee_rounded,
                        label: 'Month total',
                        value: '₹${total.toStringAsFixed(0)}',
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _StatCard(
                        icon: Icons.receipt_long_rounded,
                        label: 'Expenses',
                        value: '${monthExpenses.length}',
                        color: theme.colorScheme.secondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                _buildCategoryPie(theme, sortedCats, total),
                const SizedBox(height: 16),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Category breakdown',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        ...sortedCats.map((entry) {
                          final ratio = total == 0 ? 0.0 : entry.value / total;
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Column(
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(entry.key),
                                    Text(
                                      '₹${entry.value.toStringAsFixed(0)} (${(ratio * 100).toStringAsFixed(0)}%)',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                LinearProgressIndicator(
                                  value: ratio,
                                  minHeight: 7,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ],
                            ),
                          );
                        }),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        );
      }),
    );
  }
}

class _CategoryPiePainter extends CustomPainter {
  final List<double> values;
  final List<Color> colors;
  final Color holeColor;

  const _CategoryPiePainter({
    required this.values,
    required this.colors,
    required this.holeColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) / 2;
    final total = values.fold<double>(0, (sum, value) => sum + value);
    if (total <= 0) return;

    var start = -math.pi / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    for (var index = 0; index < values.length; index++) {
      final sweep = (values[index] / total) * math.pi * 2;
      canvas.drawArc(
        rect,
        start,
        sweep,
        true,
        Paint()..color = colors[index % colors.length],
      );
      start += sweep;
    }

    canvas.drawCircle(center, radius * 0.58, Paint()..color = holeColor);
  }

  @override
  bool shouldRepaint(covariant _CategoryPiePainter oldDelegate) =>
      oldDelegate.values != values || oldDelegate.colors != colors;
}

class _CustomReminder {
  final String id;
  final String title;
  final double? amount;
  final DateTime dueDate;
  final bool completed;

  const _CustomReminder({
    required this.id,
    required this.title,
    this.amount,
    required this.dueDate,
    this.completed = false,
  });

  _CustomReminder copyWith({bool? completed}) => _CustomReminder(
    id: id,
    title: title,
    amount: amount,
    dueDate: dueDate,
    completed: completed ?? this.completed,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'amount': amount,
    'due_date': dueDate.toIso8601String(),
    'completed': completed,
  };

  factory _CustomReminder.fromJson(Map<String, dynamic> json) =>
      _CustomReminder(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        amount: (json['amount'] as num?)?.toDouble(),
        dueDate:
            DateTime.tryParse(json['due_date']?.toString() ?? '') ??
            DateTime.now(),
        completed: json['completed'] == true,
      );
}

class RemindersScreen extends StatefulWidget {
  const RemindersScreen({super.key});

  @override
  State<RemindersScreen> createState() => _RemindersScreenState();
}

class _RemindersScreenState extends State<RemindersScreen> {
  static const _storageKey = 'roomiesplit_custom_reminders_v1';

  final List<_CustomReminder> _reminders = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshAll());
  }

  Future<void> _refreshAll() async {
    setState(() => _loading = true);
    final roomCtrl = Get.find<RoomController>();
    await Future.wait([
      roomCtrl.fetchPendingInvitations(),
      roomCtrl.fetchPendingSettlementNotifications(),
      _loadLocalReminders(),
    ]);
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadLocalReminders() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        _reminders
          ..clear()
          ..addAll(
            decoded.map(
              (e) => _CustomReminder.fromJson(e as Map<String, dynamic>),
            ),
          );
        if (Get.isRegistered<NotificationService>()) {
          final now = DateTime.now();
          final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
          final svc = Get.find<NotificationService>();
          for (final r in _reminders) {
            if (!r.completed && !r.dueDate.isAfter(todayEnd)) {
              await svc.notifyDueReminder(
                reminderId: r.id,
                title: r.title,
                amount: r.amount,
                dueDate: r.dueDate,
              );
            }
          }
        }
      }
    } catch (_) {
      // Ignore corrupt local reminders
    }
  }

  Future<void> _saveLocalReminders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _storageKey,
      jsonEncode(_reminders.map((r) => r.toJson()).toList()),
    );
  }

  Future<void> _showAddReminderDialog() async {
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    var dueDate = DateTime.now().add(const Duration(days: 1));
    final formKey = GlobalKey<FormState>();

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Add Bill / Payment Reminder'),
          content: Form(
            key: formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: titleCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Title *',
                    hintText: 'e.g. Monthly Rent, WiFi Bill, Maid',
                  ),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Enter a title' : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: amountCtrl,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Amount (₹, optional)',
                    prefixText: '₹ ',
                  ),
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_rounded),
                  title: const Text('Due Date'),
                  subtitle: Text(DateFormat('dd MMM yyyy').format(dueDate)),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: dueDate,
                      firstDate: DateTime(2020),
                      lastDate: DateTime.now().add(const Duration(days: 730)),
                    );
                    if (picked != null) {
                      setDialogState(() => dueDate = picked);
                    }
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () {
                if (!formKey.currentState!.validate()) return;
                Navigator.of(ctx).pop(true);
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );

    if (created == true && mounted) {
      final parsedAmt = double.tryParse(amountCtrl.text.trim());
      final item = _CustomReminder(
        id: 'rem_${DateTime.now().microsecondsSinceEpoch}',
        title: titleCtrl.text.trim(),
        amount: parsedAmt != null && parsedAmt > 0 ? parsedAmt : null,
        dueDate: dueDate,
      );
      setState(() {
        _reminders.insert(0, item);
      });
      await _saveLocalReminders();
      final now = DateTime.now();
      final todayEnd = DateTime(now.year, now.month, now.day, 23, 59, 59);
      if (!dueDate.isAfter(todayEnd) &&
          Get.isRegistered<NotificationService>()) {
        await Get.find<NotificationService>().notifyDueReminder(
          reminderId: item.id,
          title: item.title,
          amount: item.amount,
          dueDate: item.dueDate,
        );
      }
    }
    titleCtrl.dispose();
    amountCtrl.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roomCtrl = Get.find<RoomController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Reminders & alerts'),
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        actions: [
          if (Get.isRegistered<NotificationService>())
            IconButton(
              onPressed: () => Get.to(() => const NotificationCenterScreen()),
              tooltip: 'Notification Center',
              icon: const Icon(Icons.notifications_rounded),
            ),
          IconButton(
            onPressed: _refreshAll,
            tooltip: 'Refresh',
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddReminderDialog,
        icon: const Icon(Icons.add_alert_rounded),
        label: const Text('New Reminder'),
      ),
      body: Obx(() {
        final settlements = roomCtrl.pendingSettlementNotifications;
        final invites = roomCtrl.pendingInvitations;

        if (_loading &&
            settlements.isEmpty &&
            invites.isEmpty &&
            _reminders.isEmpty) {
          return const Center(child: CircularProgressIndicator());
        }

        return RefreshIndicator(
          onRefresh: _refreshAll,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              Text(
                'Pending Settlement Approvals (${settlements.length})',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (settlements.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.check_circle_outline_rounded),
                    title: Text('No pending settlement approvals'),
                    subtitle: Text(
                      'When a roommate marks a payment to you, it will appear here.',
                    ),
                  ),
                )
              else
                ...settlements.map(
                  (s) => Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: theme.colorScheme.secondaryContainer,
                        child: Icon(
                          Icons.payments_rounded,
                          color: theme.colorScheme.onSecondaryContainer,
                        ),
                      ),
                      title: Text(
                        '${s.payer.fullName} paid ₹${s.amount.toStringAsFixed(2)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        '${s.roomName} • Did payment arrive? (${DateFormat('dd MMM yyyy').format(s.settledAt)})',
                      ),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          OutlinedButton(
                            onPressed: () async {
                              final ok = await roomCtrl.denySettlement(
                                s.roomId,
                                s.settlementId,
                              );
                              if (!mounted) return;
                              Get.snackbar(
                                ok ? 'Denied' : 'Error',
                                ok
                                    ? 'Payment denied!'
                                    : roomCtrl.errorMessage ?? 'Could not deny',
                                snackPosition: SnackPosition.BOTTOM,
                              );
                            },
                            style: OutlinedButton.styleFrom(
                              foregroundColor: theme.colorScheme.error,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Deny'),
                          ),
                          FilledButton(
                            onPressed: () async {
                              final ok = await roomCtrl.approveSettlement(
                                s.roomId,
                                s.settlementId,
                              );
                              if (!mounted) return;
                              Get.snackbar(
                                ok ? 'Approved' : 'Error',
                                ok
                                    ? 'Settlement approved!'
                                    : roomCtrl.errorMessage ??
                                          'Could not approve',
                                snackPosition: SnackPosition.BOTTOM,
                              );
                            },
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('Approve'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Text(
                'Pending Room Invitations (${invites.length})',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (invites.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.mark_email_read_outlined),
                    title: Text('No pending room invitations'),
                  ),
                )
              else
                ...invites.map(
                  (inv) => Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ListTile(
                      leading: const Icon(Icons.group_add_rounded),
                      title: Text(
                        inv.roomName,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text('Invited by ${inv.invitedBy.fullName}'),
                      trailing: Wrap(
                        spacing: 6,
                        children: [
                          TextButton(
                            onPressed: () => roomCtrl.respondToInvitation(
                              inv.membershipId,
                              'REJECT',
                            ),
                            child: const Text('Decline'),
                          ),
                          FilledButton(
                            onPressed: () => roomCtrl.respondToInvitation(
                              inv.membershipId,
                              'ACCEPT',
                            ),
                            child: const Text('Join'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              const SizedBox(height: 20),
              Text(
                'Bill & Rent Reminders (${_reminders.length})',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              if (_reminders.isEmpty)
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.notifications_none_rounded),
                    title: Text('No custom reminders yet'),
                    subtitle: Text(
                      'Tap "New Reminder" below to track monthly rent, WiFi, or electricity due dates.',
                    ),
                  ),
                )
              else
                ..._reminders.map((r) {
                  return Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: Checkbox(
                        value: r.completed,
                        onChanged: (val) async {
                          final idx = _reminders.indexWhere(
                            (item) => item.id == r.id,
                          );
                          if (idx != -1) {
                            setState(() {
                              _reminders[idx] = r.copyWith(
                                completed: val == true,
                              );
                            });
                            await _saveLocalReminders();
                          }
                        },
                      ),
                      title: Text(
                        r.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          decoration: r.completed
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                      ),
                      subtitle: Text(
                        'Due ${DateFormat('dd MMM yyyy').format(r.dueDate)}'
                        '${r.amount != null ? ' • ₹${r.amount!.toStringAsFixed(0)}' : ''}',
                      ),
                      trailing: IconButton(
                        icon: Icon(
                          Icons.delete_outline_rounded,
                          color: theme.colorScheme.error,
                        ),
                        onPressed: () async {
                          setState(() {
                            _reminders.removeWhere((item) => item.id == r.id);
                          });
                          await _saveLocalReminders();
                        },
                      ),
                    ),
                  );
                }),
            ],
          ),
        );
      }),
    );
  }
}

class ExportDataScreen extends StatefulWidget {
  const ExportDataScreen({super.key});

  @override
  State<ExportDataScreen> createState() => _ExportDataScreenState();
}

class _ExportDataScreenState extends State<ExportDataScreen> {
  int? _selectedRoomId;
  bool _asCsv = false;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    final roomCtrl = Get.find<RoomController>();
    final rooms = roomCtrl.rooms;
    if (rooms.isNotEmpty) {
      _selectedRoomId = roomCtrl.currentRoom?.id ?? rooms.first.id;
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadRoom());
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await roomCtrl.fetchRooms();
        if (!mounted || roomCtrl.rooms.isEmpty) return;
        setState(() => _selectedRoomId = roomCtrl.rooms.first.id);
        await _loadRoom();
      });
    }
  }

  Future<void> _loadRoom() async {
    if (_selectedRoomId == null) return;
    setState(() => _loading = true);
    await Get.find<ExpenseController>().fetchExpenses(_selectedRoomId!);
    if (!mounted) return;
    setState(() => _loading = false);
  }

  String _buildExportText(String roomName, List<Expense> expenses) {
    if (_asCsv) {
      return ExpenseExportFormatter.formatCsv(expenses);
    }
    return ExpenseExportFormatter.formatSummary(
      expenses,
      roomName: roomName,
      heading: 'Expenses Export',
    );
  }

  @override
  Widget build(BuildContext context) {
    final roomCtrl = Get.find<RoomController>();
    final expCtrl = Get.find<ExpenseController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Export data'),
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: Obx(() {
        final rooms = roomCtrl.rooms;
        if (rooms.isEmpty) {
          return const _EmptyAppState(
            icon: Icons.meeting_room_outlined,
            title: 'Create a room first',
            message: 'Join or create a room to export its expense history.',
          );
        }

        final selectedRoom = rooms.firstWhereOrNull(
          (r) => r.id == _selectedRoomId,
        );
        final expenses = expCtrl.expenses;
        final exportText = _buildExportText(
          selectedRoom?.name ?? 'Room',
          expenses,
        );

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: selectedRoom?.id,
              decoration: const InputDecoration(
                labelText: 'Room',
                prefixIcon: Icon(Icons.home_work_outlined),
              ),
              items: rooms
                  .map(
                    (r) => DropdownMenuItem<int>(
                      value: r.id,
                      child: Text(r.name),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                setState(() => _selectedRoomId = val);
                _loadRoom();
              },
            ),
            const SizedBox(height: 12),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment<bool>(
                  value: false,
                  icon: Icon(Icons.notes_rounded),
                  label: Text('Summary'),
                ),
                ButtonSegment<bool>(
                  value: true,
                  icon: Icon(Icons.table_chart_outlined),
                  label: Text('CSV Format'),
                ),
              ],
              selected: {_asCsv},
              onSelectionChanged: (s) => setState(() => _asCsv = s.first),
            ),
            const SizedBox(height: 16),
            if (_loading && expenses.isEmpty)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (expenses.isEmpty)
              const _EmptyAppState(
                icon: Icons.file_download_off_outlined,
                title: 'No expenses to export',
                message: 'Once this room has expenses, you can copy or export them here.',
              )
            else ...[
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: SelectableText(
                    exportText,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: exportText));
                  if (!mounted) return;
                  Get.snackbar(
                    'Copied to clipboard',
                    '${expenses.length} expense(s) copied as ${_asCsv ? 'CSV' : 'summary'}.',
                    snackPosition: SnackPosition.BOTTOM,
                  );
                },
                icon: const Icon(Icons.copy_all_rounded),
                label: Text(_asCsv ? 'Copy CSV' : 'Copy Summary'),
              ),
            ],
          ],
        );
      }),
    );
  }
}

class InviteRoommatesScreen extends StatefulWidget {
  const InviteRoommatesScreen({super.key});

  @override
  State<InviteRoommatesScreen> createState() => _InviteRoommatesScreenState();
}

class _InviteRoommatesScreenState extends State<InviteRoommatesScreen> {
  final _searchCtrl = TextEditingController();
  int? _selectedRoomId;
  List<User> _searchResults = [];
  bool _searching = false;
  bool _inviting = false;

  @override
  void initState() {
    super.initState();
    final roomCtrl = Get.find<RoomController>();
    if (roomCtrl.rooms.isNotEmpty) {
      _selectedRoomId = roomCtrl.currentRoom?.id ?? roomCtrl.rooms.first.id;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_selectedRoomId != null) {
          roomCtrl.fetchRoomDetails(_selectedRoomId!);
        }
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await roomCtrl.fetchRooms();
        if (!mounted || roomCtrl.rooms.isEmpty) return;
        setState(() => _selectedRoomId = roomCtrl.rooms.first.id);
        await roomCtrl.fetchRoomDetails(_selectedRoomId!);
      });
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _onSearchChanged(String query) async {
    if (query.trim().length < 2) {
      setState(() {
        _searchResults = [];
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    final results = await Get.find<RoomController>().searchUsers(query);
    if (!mounted) return;
    setState(() {
      _searchResults = results;
      _searching = false;
    });
  }

  Future<void> _inviteIdentifier(String usernameOrEmail) async {
    if (_selectedRoomId == null || usernameOrEmail.trim().isEmpty) return;
    setState(() => _inviting = true);
    final roomCtrl = Get.find<RoomController>();
    final ok = await roomCtrl.inviteUser(_selectedRoomId!, usernameOrEmail);
    if (!mounted) return;
    setState(() => _inviting = false);

    Get.snackbar(
      ok ? 'Invitation sent' : 'Invite failed',
      ok
          ? 'Sent room invitation to ${usernameOrEmail.trim()}.'
          : roomCtrl.errorMessage ?? 'Could not invite user',
      snackPosition: SnackPosition.BOTTOM,
    );
    if (ok) {
      _searchCtrl.clear();
      setState(() => _searchResults = []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final roomCtrl = Get.find<RoomController>();
    final currentUserId = Get.find<AuthController>().currentUser?.id;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Invite roommates'),
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: Obx(() {
        final rooms = roomCtrl.rooms;
        if (rooms.isEmpty) {
          return const _EmptyAppState(
            icon: Icons.meeting_room_outlined,
            title: 'Create a room first',
            message: 'Create a flat or room before inviting roommates.',
          );
        }

        final selectedRoom = rooms.firstWhereOrNull(
          (r) => r.id == _selectedRoomId,
        );
        final detailRoom = roomCtrl.currentRoom?.id == _selectedRoomId
            ? roomCtrl.currentRoom
            : selectedRoom;
        final memberships = detailRoom?.memberships ?? [];
        final existingUserIds = memberships.map((m) => m.userId).toSet();

        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: selectedRoom?.id,
              decoration: const InputDecoration(
                labelText: 'Select Room',
                prefixIcon: Icon(Icons.home_work_outlined),
              ),
              items: rooms
                  .map(
                    (r) => DropdownMenuItem<int>(
                      value: r.id,
                      child: Text(r.name),
                    ),
                  )
                  .toList(),
              onChanged: (val) {
                setState(() => _selectedRoomId = val);
                if (val != null) {
                  roomCtrl.fetchRoomDetails(val);
                }
              },
            ),
            if (detailRoom?.roomCode != null) ...[
              const SizedBox(height: 12),
              Card(
                color: theme.colorScheme.primaryContainer.withAlpha(90),
                child: ListTile(
                  leading: const Icon(Icons.tag_rounded),
                  title: Text('Room Code: ${detailRoom!.roomCode}'),
                  subtitle: const Text('Share this code with your flatmates'),
                  trailing: IconButton(
                    tooltip: 'Copy room code',
                    icon: const Icon(Icons.copy_rounded),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: detailRoom.roomCode!),
                      );
                      if (!mounted) return;
                      Get.snackbar(
                        'Copied',
                        'Room code "${detailRoom.roomCode}" copied.',
                        snackPosition: SnackPosition.BOTTOM,
                      );
                    },
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _searchCtrl,
              onChanged: _onSearchChanged,
              decoration: InputDecoration(
                labelText: 'Search by name, @username, or email',
                hintText: 'Type at least 2 characters or full email',
                prefixIcon: const Icon(Icons.person_search_rounded),
                suffixIcon: _searchCtrl.text.trim().isNotEmpty
                    ? IconButton(
                        tooltip: 'Invite directly',
                        icon: const Icon(Icons.send_rounded),
                        onPressed: _inviting
                            ? null
                            : () => _inviteIdentifier(_searchCtrl.text),
                      )
                    : null,
              ),
              onSubmitted: (v) {
                if (!_inviting && v.trim().isNotEmpty) {
                  _inviteIdentifier(v);
                }
              },
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: _inviting || _searchCtrl.text.trim().isEmpty
                  ? null
                  : () => _inviteIdentifier(_searchCtrl.text),
              icon: _inviting
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Send Invitation'),
            ),
            if (_searching)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_searchResults.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text(
                'Matching Users',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 8),
              ..._searchResults.map((user) {
                final alreadyIn = existingUserIds.contains(user.id);
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        user.fullName.isNotEmpty
                            ? user.fullName[0].toUpperCase()
                            : 'U',
                      ),
                    ),
                    title: Text(user.fullName),
                    subtitle: Text('@${user.username} • ${user.email}'),
                    trailing: alreadyIn
                        ? const Chip(label: Text('In room'))
                        : FilledButton.tonal(
                            onPressed: _inviting
                                ? null
                                : () => _inviteIdentifier(user.username),
                            child: const Text('Invite'),
                          ),
                  ),
                );
              }),
            ],
            if (memberships.isNotEmpty) ...[
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Current Members (${memberships.length})',
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (_selectedRoomId != null)
                    TextButton(
                      onPressed: () => Get.to(
                        () => RoomDetailScreen(roomId: _selectedRoomId!),
                      ),
                      child: const Text('Open Room'),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              ...memberships.map(
                (m) => Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      child: Text(
                        m.user.fullName.isNotEmpty
                            ? m.user.fullName[0].toUpperCase()
                            : 'U',
                      ),
                    ),
                    title: Text(
                      m.userId == currentUserId
                          ? '${m.user.fullName} (You)'
                          : m.user.fullName,
                    ),
                    subtitle: Text('@${m.user.username}'),
                    trailing: Chip(
                      label: Text(
                        m.status == 'ACCEPTED' ? 'Active' : m.status,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ],
        );
      }),
    );
  }
}

class HelpCenterScreen extends StatefulWidget {
  const HelpCenterScreen({super.key});

  @override
  State<HelpCenterScreen> createState() => _HelpCenterScreenState();
}

class _HelpCenterScreenState extends State<HelpCenterScreen> {
  final _queryCtrl = TextEditingController();
  String _query = '';

  static const _faqs = <(String, String, IconData)>[
    (
      'How do rooms and roommate invites work?',
      'Create a room from the Home tab, then tap Invite Roommate (or use Apps → Invite roommates) with your flatmate\'s username or email. They receive an invitation card on their dashboard and must Approve it before expenses are split with them.',
      Icons.group_add_rounded,
    ),
    (
      'How do equal and custom expense splits work?',
      'By default, every expense is split equally among all active members in the room. Toggle off "Split with Roommates" on the Add Expense screen to select only the specific flatmates who shared that purchase.',
      Icons.call_split_rounded,
    ),
    (
      'How do I scan receipts, UPI screenshots, or PDF bills?',
      'Tap the scanner icon in the top bar (or share a photo, PDF, or UPI SMS directly into RoomieSplit from another app on Android). RoomieSplit auto-extracts merchant title, total amount, date, and category so you can review and save in one tap.',
      Icons.document_scanner_rounded,
    ),
    (
      'What happens when I add an expense offline?',
      'If your device is offline or the server is unreachable, the expense is queued locally in your device storage and shown with an "Offline • Pending" badge. As soon as internet returns, RoomieSplit uploads it automatically.',
      Icons.cloud_off_rounded,
    ),
    (
      'How are balances and "Settle Up" verified?',
      'RoomieSplit uses a greedy debt minimization engine to compute the fewest transfers needed to settle all balances. When a debtor records a payment ("Settle up"), the receiver gets an approval request and must tap "Approve" before balances update.',
      Icons.verified_rounded,
    ),
    (
      'How do I reset a forgotten password?',
      'On the Sign In screen, tap "Forgot password?" and enter your registered email. Open the reset link sent to your email (or paste the reset token into "Already have a reset token?") to choose a new password.',
      Icons.lock_reset_rounded,
    ),
  ];

  @override
  void dispose() {
    _queryCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.trim().toLowerCase();
    final filtered = _faqs
        .where(
          (item) =>
              q.isEmpty ||
              item.$1.toLowerCase().contains(q) ||
              item.$2.toLowerCase().contains(q),
        )
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Help centre'),
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _queryCtrl,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(
              hintText: 'Search guides and FAQs...',
              prefixIcon: const Icon(Icons.search_rounded),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () {
                        _queryCtrl.clear();
                        setState(() => _query = '');
                      },
                    )
                  : null,
            ),
          ),
          const SizedBox(height: 16),
          if (filtered.isEmpty)
            const _EmptyAppState(
              icon: Icons.search_off_rounded,
              title: 'No matching help topics',
              message: 'Try searching for split, offline, scan, or settle.',
            )
          else
            ...filtered.map(
              (item) => Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: ExpansionTile(
                  leading: Icon(item.$3, color: theme.colorScheme.primary),
                  title: Text(
                    item.$1,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  children: [
                    Text(
                      item.$2,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final Color color;

  const _StatCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      color: color.withAlpha(22),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 12),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyAppState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _EmptyAppState({
    required this.icon,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 64, color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
