import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../../controllers/working_pile_controller.dart';

class WorkingPileScreen extends GetView<WorkingPileController> {
  const WorkingPileScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          onPressed: Get.back,
          icon: const Icon(Icons.arrow_back_rounded),
        ),
        title: const Text('Working Pile'),
        actions: [
          Obx(
            () => IconButton(
              tooltip: controller.showCalendarOnOverview.value
                  ? 'Hide overview calendar'
                  : 'Show overview calendar',
              onPressed: () => controller.setCalendarVisibility(
                !controller.showCalendarOnOverview.value,
              ),
              icon: Icon(
                controller.showCalendarOnOverview.value
                    ? Icons.calendar_month_rounded
                    : Icons.calendar_month_outlined,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copy monthly report',
            onPressed: () async {
              final report = controller.buildMonthlyReportText();
              await Clipboard.setData(ClipboardData(text: report));
              Get.snackbar(
                'Report copied',
                'Monthly attendance & OT summary copied to clipboard.',
                snackPosition: SnackPosition.BOTTOM,
              );
            },
            icon: const Icon(Icons.copy_all_rounded),
          ),
          IconButton(
            tooltip: 'Refresh attendance',
            onPressed: controller.reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Obx(() {
        if (controller.isLoading.value) {
          return const Center(child: CircularProgressIndicator());
        }
        final activeView = controller.activeView.value;
        final showCalendarOnOverview = controller.showCalendarOnOverview.value;
        // Subscribe to revision + entries so existing-day edits also rebuild.
        final _ = controller.revision.value + controller.entries.length;
        return LayoutBuilder(
          builder: (context, constraints) {
            final horizontal = constraints.maxWidth >= 900 ? 28.0 : 16.0;
            return SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(horizontal, 12, horizontal, 32),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _WorkingPileHeader(controller: controller),
                      const SizedBox(height: 18),
                      _ViewSwitcher(controller: controller),
                      const SizedBox(height: 18),
                      _MonthToolbar(controller: controller),
                      const SizedBox(height: 18),
                      if (activeView == 0)
                        _Overview(
                          controller: controller,
                          showCalendarOnOverview: showCalendarOnOverview,
                        )
                      else
                        _CalendarView(controller: controller),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      }),
    );
  }

  Future<void> _openEditor(DateTime date) async {
    final entry = controller.entryFor(date);
    final tag = 'working-pile-editor-${DateTime.now().microsecondsSinceEpoch}';
    Get.put(
      WorkingPileEditorController(
        initialStatus: controller.statusFor(date),
        initialOtHours: entry?.otHours ?? 0,
        initialNote: entry?.note ?? '',
      ),
      tag: tag,
    );

    await Get.dialog<void>(
      _AttendanceEditorDialog(
        date: date,
        tag: tag,
        onSave: (status, otHours, note) async {
          final saved = await controller.saveAttendance(
            date: date,
            status: status,
            otHours: otHours,
            note: note,
          );
          if (!saved) {
            Get.snackbar(
              'Could not save',
              'Please try again.',
              snackPosition: SnackPosition.BOTTOM,
            );
          }
          return saved;
        },
      ),
      barrierDismissible: false,
    );

    if (Get.isRegistered<WorkingPileEditorController>(tag: tag)) {
      Get.delete<WorkingPileEditorController>(tag: tag, force: true);
    }
  }
}

class _WorkingPileHeader extends StatelessWidget {
  const _WorkingPileHeader({required this.controller});

  final WorkingPileController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stats = controller.stats;
    final todayStatus = controller.todayStatus;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(26),
        gradient: LinearGradient(
          colors: theme.brightness == Brightness.dark
              ? const [Color(0xFF0F766E), Color(0xFF134E4A)]
              : [
                  scheme.primary,
                  Color.alphaBlend(
                    scheme.tertiary.withAlpha(90),
                    scheme.primary,
                  ),
                ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: scheme.primary.withAlpha(45),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 580;
          final brandRow = Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white.withAlpha(34),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Icon(
                  Icons.work_history_rounded,
                  color: Colors.white,
                ),
              ),
              const SizedBox(width: 12),
              const Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Working Pile',
                    maxLines: 1,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ),
            ],
          );

          final headline = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Your month, in motion.',
                style: TextStyle(
                  color: Colors.white.withAlpha(235),
                  fontSize: compact ? 25 : 30,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -1,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Attendance, overtime and work notes — all in one calm view.',
                style: TextStyle(
                  color: Colors.white.withAlpha(190),
                  height: 1.4,
                  fontSize: 13,
                ),
              ),
            ],
          );

          final title = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              brandRow,
              const SizedBox(height: 20),
              headline,
            ],
          );

          final statusPill = Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withAlpha(28),
              borderRadius: BorderRadius.circular(30),
              border: Border.all(color: Colors.white.withAlpha(40)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(_statusIcon(todayStatus), color: Colors.white, size: 16),
                const SizedBox(width: 7),
                Text(
                  'Today: ${_statusLabel(todayStatus)}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          );

          final compactScore = Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                '${stats.attendanceRate.toStringAsFixed(0)}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -1,
                ),
              ),
              const SizedBox(width: 5),
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  'score',
                  style: TextStyle(
                    color: Colors.white.withAlpha(190),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          );

          final score = Column(
            crossAxisAlignment: compact
                ? CrossAxisAlignment.start
                : CrossAxisAlignment.end,
            children: [
              Text(
                '${stats.attendanceRate.toStringAsFixed(0)}%',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 42,
                  fontWeight: FontWeight.w900,
                  letterSpacing: -2,
                ),
              ),
              Text(
                'attendance score',
                style: TextStyle(
                  color: Colors.white.withAlpha(190),
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 18),
              statusPill,
            ],
          );

          return compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(child: brandRow),
                        const SizedBox(width: 8),
                        compactScore,
                      ],
                    ),
                    const SizedBox(height: 14),
                    headline,
                    const SizedBox(height: 14),
                    statusPill,
                  ],
                )
              : Row(
                  children: [
                    Expanded(child: title),
                    const SizedBox(width: 24),
                    score,
                  ],
                );
        },
      ),
    );
  }
}

class _ViewSwitcher extends StatelessWidget {
  const _ViewSwitcher({required this.controller});

  final WorkingPileController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(
      () => SegmentedButton<int>(
        segments: const [
          ButtonSegment<int>(
            value: 0,
            icon: Icon(Icons.insights_rounded),
            label: Text('Overview'),
          ),
          ButtonSegment<int>(
            value: 1,
            icon: Icon(Icons.calendar_view_month_rounded),
            label: Text('Calendar'),
          ),
        ],
        selected: {controller.activeView.value},
        onSelectionChanged: (selection) {
          controller.setActiveView(selection.first);
        },
      ),
    );
  }
}

class _MonthToolbar extends StatelessWidget {
  const _MonthToolbar({required this.controller});

  final WorkingPileController controller;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final month = controller.currentMonth.value;
      final isCurrent =
          month.year == DateTime.now().year &&
          month.month == DateTime.now().month;
      return LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 520;
          if (compact) {
            return Row(
              children: [
                Icon(
                  Icons.date_range_rounded,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    DateFormat('MMM yyyy').format(month),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Previous month',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => controller.changeMonth(-1),
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                IconButton(
                  tooltip: 'Next month',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => controller.changeMonth(1),
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
                if (!isCurrent)
                  IconButton(
                    tooltip: 'Go to current month',
                    visualDensity: VisualDensity.compact,
                    onPressed: controller.goToCurrentMonth,
                    icon: const Icon(Icons.today_rounded),
                  ),
              ],
            );
          }

          return Row(
            children: [
              Icon(
                Icons.date_range_rounded,
                color: Theme.of(context).colorScheme.primary,
              ),
              const SizedBox(width: 10),
              Text(
                DateFormat('MMMM yyyy').format(month),
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const Spacer(),
              IconButton.outlined(
                tooltip: 'Previous month',
                onPressed: () => controller.changeMonth(-1),
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'Next month',
                onPressed: () => controller.changeMonth(1),
                icon: const Icon(Icons.chevron_right_rounded),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: isCurrent ? null : controller.goToCurrentMonth,
                child: const Text('Today'),
              ),
            ],
          );
        },
      );
    });
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.controller,
    required this.showCalendarOnOverview,
  });

  final WorkingPileController controller;
  final bool showCalendarOnOverview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final stats = controller.stats;
    final today = workDateOnly(DateTime.now());
    final todayEntry = controller.todayEntry;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _StatsGrid(stats: stats),
        const SizedBox(height: 18),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 560;
                final content = Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: _statusColor(
                          controller.todayStatus,
                          scheme,
                        ).withAlpha(24),
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Icon(
                        _statusIcon(controller.todayStatus),
                        color: _statusColor(controller.todayStatus, scheme),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            DateFormat('EEEE, d MMMM').format(today),
                            style: TextStyle(
                              color: scheme.onSurfaceVariant,
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _statusLabel(controller.todayStatus),
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if ((todayEntry?.otHours ?? 0) > 0)
                            Text(
                              '${_formatHours(todayEntry!.otHours)} overtime attached',
                              style: TextStyle(
                                color: scheme.tertiary,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                );
                final action = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (controller.todayStatus != WorkStatus.present)
                      OutlinedButton.icon(
                        onPressed: () => controller.saveAttendance(
                          date: today,
                          status: WorkStatus.present,
                          otHours: todayEntry?.otHours ?? 0,
                          note: todayEntry?.note ?? '',
                        ),
                        icon: const Icon(Icons.check_rounded, size: 16),
                        label: const Text('Present'),
                      ),
                    if (controller.todayStatus != WorkStatus.absent)
                      OutlinedButton.icon(
                        onPressed: () => controller.saveAttendance(
                          date: today,
                          status: WorkStatus.absent,
                          otHours: 0,
                          note: todayEntry?.note ?? '',
                        ),
                        icon: const Icon(Icons.close_rounded, size: 16),
                        label: const Text('Absent'),
                      ),
                    FilledButton.icon(
                      onPressed: () => _openEditorFromContext(context, today),
                      icon: const Icon(Icons.edit_calendar_rounded, size: 18),
                      label: const Text('Update today'),
                    ),
                  ],
                );
                return compact
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [content, const SizedBox(height: 16), action],
                      )
                    : Row(
                        children: [
                          Expanded(child: content),
                          action,
                        ],
                      );
              },
            ),
          ),
        ),
        const SizedBox(height: 22),
        if (showCalendarOnOverview) ...[
          _SectionTitle(
            title: 'Month at a glance',
            subtitle: 'Tap any date to update attendance or add overtime.',
            action: TextButton(
              onPressed: () => controller.setActiveView(1),
              child: const Text('Open calendar'),
            ),
          ),
          const SizedBox(height: 12),
          _CalendarCard(controller: controller, compact: true),
          const SizedBox(height: 22),
        ],
        _RecentActivity(controller: controller),
      ],
    );
  }

  void _openEditorFromContext(BuildContext context, DateTime date) {
    final screen = context.findAncestorWidgetOfExactType<WorkingPileScreen>();
    screen?._openEditor(date);
  }
}

class _CalendarView extends StatelessWidget {
  const _CalendarView({required this.controller});

  final WorkingPileController controller;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _CalendarCard(controller: controller),
        const SizedBox(height: 14),
        const _CalendarLegend(),
        const SizedBox(height: 22),
        _RecentActivity(controller: controller),
      ],
    );
  }
}

class _StatsGrid extends StatelessWidget {
  const _StatsGrid({required this.stats});

  final WorkingPileStats stats;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 760
            ? 4
            : constraints.maxWidth >= 320
            ? 2
            : 1;
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        final cards = [
          _MetricCard(
            width: width,
            label: 'Present days',
            value: '${stats.present}',
            helper: 'this month',
            icon: Icons.check_circle_rounded,
            color: scheme.primary,
          ),
          _MetricCard(
            width: width,
            label: 'Absent days',
            value: '${stats.absent}',
            helper: 'manual',
            icon: Icons.cancel_rounded,
            color: scheme.error,
          ),
          _MetricCard(
            width: width,
            label: 'OT hours',
            value: _formatHours(stats.otHours),
            helper: 'extra time',
            icon: Icons.bolt_rounded,
            color: scheme.tertiary,
          ),
          _MetricCard(
            width: width,
            label: 'Tracked',
            value: '${stats.trackedDays}',
            helper: '${stats.attendanceRate.toStringAsFixed(0)}% rate',
            icon: Icons.insights_rounded,
            color: scheme.secondary,
          ),
        ];
        return Wrap(spacing: gap, runSpacing: gap, children: cards);
      },
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.width,
    required this.label,
    required this.value,
    required this.helper,
    required this.icon,
    required this.color,
  });

  final double width;
  final String label;
  final String value;
  final String helper;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: color.withAlpha(24),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, color: color, size: 21),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      value,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    Text(
                      helper,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        fontSize: 10,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CalendarCard extends StatelessWidget {
  const _CalendarCard({required this.controller, this.compact = false});

  final WorkingPileController controller;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: EdgeInsets.all(compact ? 14 : 18),
        child: _MonthCalendar(
          controller: controller,
          compact: compact,
          onMonthChange: controller.changeMonth,
          onDateTap: (date) => _openEditor(context, date),
        ),
      ),
    );
  }

  void _openEditor(BuildContext context, DateTime date) {
    final screen = context.findAncestorWidgetOfExactType<WorkingPileScreen>();
    screen?._openEditor(date);
  }
}

class _MonthCalendar extends StatelessWidget {
  const _MonthCalendar({
    required this.controller,
    required this.onDateTap,
    required this.onMonthChange,
    this.compact = false,
  });

  final WorkingPileController controller;
  final ValueChanged<DateTime> onDateTap;
  final ValueChanged<int> onMonthChange;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dense = compact || MediaQuery.sizeOf(context).width < 600;
    final month = controller.currentMonth.value;
    final firstDay = DateTime(month.year, month.month, 1);
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    final leading = firstDay.weekday - 1;
    final cellCount = ((leading + daysInMonth + 6) ~/ 7) * 7;
    const weekdays = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                dense ? 'Calendar' : 'Attendance calendar',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              onPressed: () => onMonthChange(-1),
              icon: const Icon(Icons.chevron_left_rounded),
            ),
            Text(
              DateFormat(dense ? 'MMM yy' : 'MMM yyyy').format(month),
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
              padding: EdgeInsets.zero,
              onPressed: () => onMonthChange(1),
              icon: const Icon(Icons.chevron_right_rounded),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (var i = 0; i < weekdays.length; i++)
              Expanded(
                child: Center(
                  child: Text(
                    weekdays[i],
                    style: TextStyle(
                      color: i >= 5
                          ? scheme.onSurface.withAlpha(95)
                          : scheme.onSurfaceVariant,
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 8),
        GridView.builder(
          itemCount: cellCount,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            crossAxisSpacing: dense ? 5 : 8,
            mainAxisSpacing: dense ? 5 : 8,
            mainAxisExtent: dense ? 64 : 88,
          ),
          itemBuilder: (context, index) {
            if (index < leading || index >= leading + daysInMonth) {
              return const SizedBox.shrink();
            }
            final day = index - leading + 1;
            final date = DateTime(month.year, month.month, day);
            final entry = controller.entryFor(date);
            final status = controller.statusFor(date);
            final today = workDateKey(date) == workDateKey(DateTime.now());
            final weekend = date.weekday >= DateTime.saturday;
            final color = _statusColor(status, scheme);

            return Material(
              color: weekend
                  ? scheme.surfaceContainerHighest.withAlpha(85)
                  : scheme.surface,
              borderRadius: BorderRadius.circular(13),
              child: InkWell(
                onTap: () => onDateTap(date),
                borderRadius: BorderRadius.circular(13),
                child: Container(
                  padding: EdgeInsets.all(dense ? 4 : 8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: today ? scheme.primary : scheme.outlineVariant,
                      width: today ? 1.6 : 0.8,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '$day',
                              style: TextStyle(
                                color: weekend
                                    ? scheme.onSurfaceVariant
                                    : scheme.onSurface,
                                fontSize: dense ? 12 : 13,
                                fontWeight: today
                                    ? FontWeight.w900
                                    : FontWeight.w700,
                              ),
                            ),
                          ),
                          if (today)
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: scheme.primary,
                              ),
                            ),
                        ],
                      ),
                      const Spacer(),
                      Center(
                        child: Container(
                          width: dense ? 9 : 11,
                          height: dense ? 9 : 11,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                      if ((entry?.otHours ?? 0) > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Center(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'OT ${_formatHours(entry!.otHours)}',
                                maxLines: 1,
                                style: TextStyle(
                                  color: scheme.tertiary,
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _CalendarLegend extends StatelessWidget {
  const _CalendarLegend();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 16,
      runSpacing: 8,
      children: [
        _LegendItem(color: scheme.primary, label: 'Present'),
        _LegendItem(color: scheme.error, label: 'Absent'),
        _LegendItem(color: scheme.outline, label: 'No entry'),
        _LegendItem(color: scheme.tertiary, label: 'OT attached'),
      ],
    );
  }
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _RecentActivity extends StatelessWidget {
  const _RecentActivity({required this.controller});

  final WorkingPileController controller;

  @override
  Widget build(BuildContext context) {
    final items = controller.recentEntries;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle(
          title: 'Recent activity',
          subtitle: 'Latest attendance changes in this month.',
        ),
        const SizedBox(height: 12),
        Card(
          child: items.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text('No entries yet. Tap a calendar date to begin.'),
                )
              : Column(
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      _ActivityTile(
                        entry: items[i],
                        onTap: () => _openEditor(context, items[i].date),
                      ),
                      if (i != items.length - 1)
                        const Divider(height: 1, indent: 68, endIndent: 18),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  void _openEditor(BuildContext context, DateTime date) {
    final screen = context.findAncestorWidgetOfExactType<WorkingPileScreen>();
    screen?._openEditor(date);
  }
}

class _ActivityTile extends StatelessWidget {
  const _ActivityTile({required this.entry, required this.onTap});

  final WorkAttendanceEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = _statusColor(entry.status, scheme);
    final status = _statusLabel(entry.status);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: color.withAlpha(22),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(_statusIcon(entry.status), color: color, size: 19),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    DateFormat('EEE, d MMM yyyy').format(entry.date),
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    [
                      status,
                      if (entry.otHours > 0)
                        '${_formatHours(entry.otHours)} OT',
                      if (entry.note.isNotEmpty) entry.note,
                    ].join('  •  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: color,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: scheme.outline),
          ],
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({
    required this.title,
    required this.subtitle,
    this.action,
  });

  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: Theme.of(
                  context,
                ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        ?action,
      ],
    );
  }
}

class _AttendanceEditorDialog extends StatelessWidget {
  const _AttendanceEditorDialog({
    required this.date,
    required this.tag,
    required this.onSave,
  });

  final DateTime date;
  final String tag;
  final Future<bool> Function(WorkStatus status, double otHours, String note)
  onSave;

  @override
  Widget build(BuildContext context) {
    final editor = Get.find<WorkingPileEditorController>(tag: tag);
    final scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 12, 4),
      contentPadding: const EdgeInsets.fromLTRB(22, 8, 22, 4),
      actionsPadding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      title: Row(
        children: [
          Expanded(
            child: Text(
              'Update workday',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
          ),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: Obx(
          () => SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  DateFormat('EEEE, d MMMM yyyy').format(date),
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'Day status',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _StatusChoice(
                      label: 'Present',
                      icon: Icons.check_rounded,
                      value: WorkStatus.present,
                      selected: editor.selectedStatus.value,
                      color: scheme.primary,
                      onTap: () =>
                          editor.selectedStatus.value = WorkStatus.present,
                    ),
                    _StatusChoice(
                      label: 'Absent',
                      icon: Icons.close_rounded,
                      value: WorkStatus.absent,
                      selected: editor.selectedStatus.value,
                      color: scheme.error,
                      onTap: () =>
                          editor.selectedStatus.value = WorkStatus.absent,
                    ),
                    _StatusChoice(
                      label: 'Clear',
                      icon: Icons.remove_rounded,
                      value: WorkStatus.none,
                      selected: editor.selectedStatus.value,
                      color: scheme.outline,
                      onTap: () =>
                          editor.selectedStatus.value = WorkStatus.none,
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Overtime',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                  subtitle: const Text('Add extra hours for this workday.'),
                  value: editor.otEnabled.value,
                  onChanged: (value) {
                    editor.otEnabled.value = value;
                    if (value && editor.otController.text.trim().isEmpty) {
                      editor.otController.text = '2';
                    }
                  },
                ),
                if (editor.otEnabled.value) ...[
                  const SizedBox(height: 4),
                  TextField(
                    controller: editor.otController,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      labelText: 'OT hours',
                      suffixText: 'hours',
                      prefixIcon: Icon(Icons.bolt_rounded),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: editor.noteController,
                  maxLines: 2,
                  maxLength: 120,
                  decoration: const InputDecoration(
                    labelText: 'Work note (optional)',
                    hintText: 'e.g. Client review, deployment…',
                    prefixIcon: Icon(Icons.notes_rounded),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        Obx(
          () => TextButton(
            onPressed: editor.isSubmitting.value
                ? null
                : () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        Obx(
          () => FilledButton.icon(
            onPressed: editor.isSubmitting.value
                ? null
                : () => _submit(context, editor),
            icon: editor.isSubmitting.value
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_rounded, size: 18),
            label: Text(editor.isSubmitting.value ? 'Saving…' : 'Save entry'),
          ),
        ),
      ],
    );
  }

  Future<void> _submit(
    BuildContext context,
    WorkingPileEditorController editor,
  ) async {
    final double? parsedOtHours = editor.otEnabled.value
        ? double.tryParse(editor.otController.text.trim())
        : 0;
    if (parsedOtHours == null || parsedOtHours < 0 || parsedOtHours > 24) {
      Get.snackbar(
        'Invalid overtime',
        'Enter OT between 0 and 24 hours.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }
    final otHours = parsedOtHours;

    editor.isSubmitting.value = true;
    final saved = await onSave(
      editor.selectedStatus.value,
      otHours,
      editor.noteController.text,
    );
    editor.isSubmitting.value = false;
    if (saved && context.mounted) Navigator.of(context).pop();
  }
}

class _StatusChoice extends StatelessWidget {
  const _StatusChoice({
    required this.label,
    required this.icon,
    required this.value,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final WorkStatus value;
  final WorkStatus selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isSelected = value == selected;
    return ChoiceChip(
      selected: isSelected,
      onSelected: (_) => onTap(),
      avatar: Icon(icon, size: 17, color: isSelected ? color : null),
      label: Text(label),
      labelStyle: TextStyle(
        color: isSelected ? color : null,
        fontWeight: FontWeight.w700,
      ),
      side: BorderSide(
        color: isSelected
            ? color
            : Theme.of(context).colorScheme.outlineVariant,
      ),
    );
  }
}

String _formatHours(double hours) {
  if (hours == hours.roundToDouble()) return '${hours.toInt()}h';
  return '${hours.toStringAsFixed(1)}h';
}

String _statusLabel(WorkStatus status) {
  switch (status) {
    case WorkStatus.present:
      return 'Present';
    case WorkStatus.absent:
      return 'Absent';
    case WorkStatus.none:
      return 'No entry';
  }
}

IconData _statusIcon(WorkStatus status) {
  switch (status) {
    case WorkStatus.present:
      return Icons.check_rounded;
    case WorkStatus.absent:
      return Icons.close_rounded;
    case WorkStatus.none:
      return Icons.remove_rounded;
  }
}

Color _statusColor(WorkStatus status, ColorScheme scheme) {
  switch (status) {
    case WorkStatus.present:
      return scheme.primary;
    case WorkStatus.absent:
      return scheme.error;
    case WorkStatus.none:
      return scheme.outline;
  }
}
