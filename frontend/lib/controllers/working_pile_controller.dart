import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum WorkStatus { present, absent, none }

String workDateKey(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

DateTime workDateOnly(DateTime date) =>
    DateTime(date.year, date.month, date.day);

bool isWorkday(DateTime date) =>
    date.weekday >= DateTime.monday && date.weekday <= DateTime.friday;

class WorkAttendanceEntry {
  const WorkAttendanceEntry({
    required this.date,
    required this.status,
    required this.otHours,
    this.note = '',
  });

  final DateTime date;
  final WorkStatus status;
  final double otHours;
  final String note;

  Map<String, Object> toJson() => {
    'date': workDateKey(date),
    'status': status.name,
    'otHours': otHours,
    'note': note,
  };

  factory WorkAttendanceEntry.fromJson(Map<String, dynamic> json) {
    final parsedDate = DateTime.tryParse(json['date'] as String? ?? '');
    final statusValue = json['status'] as String?;
    final status = WorkStatus.values.firstWhere(
      (value) => value.name == statusValue,
      orElse: () => WorkStatus.none,
    );

    return WorkAttendanceEntry(
      date: workDateOnly(parsedDate ?? DateTime.now()),
      status: status,
      otHours: (json['otHours'] as num?)?.toDouble() ?? 0,
      note: (json['note'] as String? ?? '').trim(),
    );
  }
}

class WorkingPileStats {
  const WorkingPileStats({
    required this.present,
    required this.absent,
    required this.otHours,
  });

  final int present;
  final int absent;
  final double otHours;

  int get trackedDays => present + absent;

  double get attendanceRate =>
      trackedDays == 0 ? 0 : present / trackedDays * 100;
}

class WorkingPileController extends GetxController {
  static const _entriesStorageKey = 'working_pile_attendance_v1';
  static const _calendarStorageKey = 'working_pile_show_calendar_v1';

  final currentMonth = _monthOnly(DateTime.now()).obs;
  final activeView = 0.obs;
  final entries = <String, WorkAttendanceEntry>{}.obs;
  final revision = 0.obs;
  final showCalendarOnOverview = true.obs;
  final isLoading = true.obs;
  final isSaving = false.obs;

  SharedPreferences? _preferences;

  @override
  void onInit() {
    super.onInit();
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      _preferences = preferences;
      showCalendarOnOverview.value =
          preferences.getBool(_calendarStorageKey) ?? true;

      final rawEntries = preferences.getString(_entriesStorageKey);
      if (rawEntries != null && rawEntries.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawEntries);
          if (decoded is List) {
            for (final item in decoded) {
              if (item is Map) {
                final entry = WorkAttendanceEntry.fromJson(
                  Map<String, dynamic>.from(item),
                );
                entries[workDateKey(entry.date)] = entry;
              }
            }
          }
        } on FormatException {
          // Ignore a corrupt local snapshot and start with a clean month.
        }
      }

      await _prepareMonth(currentMonth.value);
    } finally {
      isLoading.value = false;
    }
  }

  List<WorkAttendanceEntry> get monthEntries {
    final month = currentMonth.value;
    return entries.values
        .where(
          (entry) =>
              entry.date.year == month.year && entry.date.month == month.month,
        )
        .toList()
      ..sort((a, b) => b.date.compareTo(a.date));
  }

  WorkAttendanceEntry? entryFor(DateTime date) => entries[workDateKey(date)];

  WorkStatus statusFor(DateTime date) {
    final entry = entryFor(date);
    if (entry != null) return entry.status;

    final today = workDateOnly(DateTime.now());
    if (!date.isAfter(today) && isWorkday(date)) {
      return WorkStatus.present;
    }
    return WorkStatus.none;
  }

  WorkingPileStats get stats {
    final month = currentMonth.value;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;
    var present = 0;
    var absent = 0;
    var otHours = 0.0;

    for (var day = 1; day <= daysInMonth; day++) {
      final date = DateTime(month.year, month.month, day);
      switch (statusFor(date)) {
        case WorkStatus.present:
          present++;
        case WorkStatus.absent:
          absent++;
        case WorkStatus.none:
          break;
      }
      otHours += entryFor(date)?.otHours ?? 0;
    }

    return WorkingPileStats(present: present, absent: absent, otHours: otHours);
  }

  WorkStatus get todayStatus => statusFor(workDateOnly(DateTime.now()));

  WorkAttendanceEntry? get todayEntry => entryFor(workDateOnly(DateTime.now()));

  List<WorkAttendanceEntry> get recentEntries => monthEntries
      .where(
        (entry) =>
            entry.status != WorkStatus.none ||
            entry.otHours > 0 ||
            entry.note.isNotEmpty,
      )
      .take(7)
      .toList();

  Future<void> changeMonth(int amount) async {
    currentMonth.value = DateTime(
      currentMonth.value.year,
      currentMonth.value.month + amount,
    );
    await _prepareMonth(currentMonth.value);
  }

  Future<void> goToCurrentMonth() async {
    currentMonth.value = _monthOnly(DateTime.now());
    await _prepareMonth(currentMonth.value);
  }

  Future<void> reload() async {
    isLoading.value = true;
    await _prepareMonth(currentMonth.value);
    isLoading.value = false;
  }

  void setActiveView(int value) => activeView.value = value;

  Future<void> setCalendarVisibility(bool value) async {
    showCalendarOnOverview.value = value;
    await _preferences?.setBool(_calendarStorageKey, value);
  }

  Future<bool> saveAttendance({
    required DateTime date,
    required WorkStatus status,
    required double otHours,
    String note = '',
  }) async {
    isSaving.value = true;
    try {
      final normalizedDate = workDateOnly(date);
      final key = workDateKey(normalizedDate);
      final cleanNote = note.trim();
      final today = workDateOnly(DateTime.now());
      final isAutoWorkday = !normalizedDate.isAfter(today) && isWorkday(normalizedDate);

      // Keep explicit "none" on past/today weekdays so clearing a day is
      // preserved instead of being auto-filled back as Present on reload.
      if (status == WorkStatus.none &&
          otHours == 0 &&
          cleanNote.isEmpty &&
          !isAutoWorkday) {
        entries.remove(key);
      } else {
        entries[key] = WorkAttendanceEntry(
          date: normalizedDate,
          status: status,
          otHours: otHours,
          note: cleanNote,
        );
      }
      await _persistEntries();
      entries.refresh();
      revision.value++;
      return true;
    } catch (_) {
      return false;
    } finally {
      isSaving.value = false;
    }
  }

  Future<void> _prepareMonth(DateTime month) async {
    final today = workDateOnly(DateTime.now());
    final lastDay = DateTime(month.year, month.month + 1, 0).day;
    var changed = false;

    for (var day = 1; day <= lastDay; day++) {
      final date = DateTime(month.year, month.month, day);
      if (!date.isAfter(today) && isWorkday(date)) {
        final key = workDateKey(date);
        if (!entries.containsKey(key)) {
          entries[key] = WorkAttendanceEntry(
            date: date,
            status: WorkStatus.present,
            otHours: 0,
          );
          changed = true;
        }
      }
    }

    if (changed) {
      entries.refresh();
      revision.value++;
      await _persistEntries();
    }
  }

  String buildMonthlyReportText() {
    final m = currentMonth.value;
    final monthLabel =
        '${m.year}-${m.month.toString().padLeft(2, '0')}';
    final s = stats;
    final buf = StringBuffer()
      ..writeln('Working Pile Summary ($monthLabel)')
      ..writeln(
        'Present: ${s.present} | Absent: ${s.absent} | OT: ${s.otHours.toStringAsFixed(1)}h | Rate: ${s.attendanceRate.toStringAsFixed(0)}%',
      )
      ..writeln('----------------------------------------');
    final sorted = monthEntries.toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    for (final e in sorted) {
      if (e.status == WorkStatus.none && e.otHours == 0 && e.note.isEmpty) {
        continue;
      }
      final ot = e.otHours > 0 ? ' (+${e.otHours.toStringAsFixed(1)}h OT)' : '';
      final note = e.note.isNotEmpty ? ' — ${e.note}' : '';
      buf.writeln('${workDateKey(e.date)}: ${e.status.name.toUpperCase()}$ot$note');
    }
    return buf.toString();
  }

  Future<void> _persistEntries() async {
    final preferences = _preferences;
    if (preferences == null) return;
    final payload = entries.values.map((entry) => entry.toJson()).toList();
    await preferences.setString(_entriesStorageKey, jsonEncode(payload));
  }
}

class WorkingPileEditorController extends GetxController {
  WorkingPileEditorController({
    required WorkStatus initialStatus,
    required double initialOtHours,
    required String initialNote,
  }) : selectedStatus = initialStatus.obs,
       otEnabled = (initialOtHours > 0).obs,
       otController = TextEditingController(
         text: initialOtHours > 0 ? _formatHours(initialOtHours) : '2',
       ),
       noteController = TextEditingController(text: initialNote);

  final Rx<WorkStatus> selectedStatus;
  final RxBool otEnabled;
  final RxBool isSubmitting = false.obs;
  final TextEditingController otController;
  final TextEditingController noteController;

  static String _formatHours(double hours) => hours == hours.roundToDouble()
      ? hours.toInt().toString()
      : hours.toStringAsFixed(1);

  @override
  void onClose() {
    otController.dispose();
    noteController.dispose();
    super.onClose();
  }
}

DateTime _monthOnly(DateTime date) => DateTime(date.year, date.month);
