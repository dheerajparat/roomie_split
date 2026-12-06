import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../screens/apps/app_views.dart';
import '../screens/apps/working_pile_screen.dart';
import '../screens/apps/ai_chat_screen.dart';
import 'expense_insights_controller.dart';
import 'working_pile_controller.dart';

class AppsController extends GetxController {
  final selectedApp = (-1).obs;

  void selectApp(int index) {
    selectedApp.value = index;
    switch (index) {
      case 0:
        Get.to(
          () => const WorkingPileScreen(),
          binding: BindingsBuilder(() {
            Get.put(WorkingPileController());
          }),
        );
      case 1:
        Get.to(() => const MonthlySummaryScreen());
      case 2:
        Get.to(
          () => const ExpenseInsightsScreen(),
          binding: BindingsBuilder(() {
            Get.put(ExpenseInsightsController());
          }),
        );
      case 3:
        Get.to(() => const ExportDataScreen());
      case 4:
        Get.to(() => const RemindersScreen());
      case 5:
        Get.to(() => const InviteRoommatesScreen());
      case 6:
        Get.to(() => const HelpCenterScreen());
      case 7:
        Get.to(() => const AiChatScreen());
    }
  }

  static const apps = _apps;
}

const _apps = <(String, String, IconData)>[
  (
    'Working Pile',
    'View attendance and work history',
    Icons.work_outline_rounded,
  ),
  (
    'Monthly summary',
    'Review the month at a glance',
    Icons.calendar_month_rounded,
  ),
  (
    'Expense insights',
    'Category totals and spending trends',
    Icons.insights_rounded,
  ),
  ('Export data', 'Copy or export room history', Icons.file_download_rounded),
  ('Reminders', 'Never miss a settlement', Icons.notifications_active_rounded),
  ('Invite roommates', 'Grow your shared space', Icons.group_add_rounded),
  ('Help centre', 'Find answers and tips', Icons.help_outline_rounded),
  (
    'AI expense chat',
    'Add expenses and ask questions in your language',
    Icons.auto_awesome_rounded,
  ),
];
