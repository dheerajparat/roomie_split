import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/apps_controller.dart';
import '../../services/notification_service.dart';
import '../../widgets/animated_ui.dart';
import '../notifications/notification_center_screen.dart';

class HomeView extends GetView<AppsController> {
  const HomeView({super.key});

  static const _tileAccents = <Color>[
    Color(0xFF0D9488), // Working Pile
    Color(0xFF6366F1), // Monthly summary
    Color(0xFF0284C7), // Expense insights
    Color(0xFF059669), // Export data
    Color(0xFFD97706), // Reminders
    Color(0xFF7C3AED), // Invite roommates
    Color(0xFF475569), // Help centre
    Color(0xFFEC4899), // AI expense chat
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Apps & Tools'),
        actions: [
          if (Get.isRegistered<NotificationService>())
            Obx(() {
              final unread = Get.find<NotificationService>().unreadCount;
              return IconButton(
                tooltip: 'Notifications',
                onPressed: () => Get.to(() => const NotificationCenterScreen()),
                icon: Badge(
                  isLabelVisible: unread > 0,
                  label: Text('$unread'),
                  child: const Icon(Icons.notifications_outlined),
                ),
              );
            }),
          const SizedBox(width: 6),
        ],
      ),
      body: Obx(() {
        final selectedApp = controller.selectedApp.value;

        return CustomScrollView(
          slivers: [
            // AI Spotlight Banner
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                child: StaggeredEntrance(
                  index: 0,
                  child: AnimatedTapScale(
                    onTap: () => controller.selectApp(7),
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        gradient: LinearGradient(
                          colors: [
                            scheme.primary,
                            Color.alphaBlend(
                              scheme.tertiary.withAlpha(110),
                              scheme.primary,
                            ),
                          ],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: scheme.primary.withAlpha(50),
                            blurRadius: 20,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(
                              color: Colors.white.withAlpha(36),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Icon(
                              Icons.auto_awesome_rounded,
                              color: scheme.onPrimary,
                              size: 28,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'AI Expense Assistant',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    color: scheme.onPrimary,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Ask balances, get insights, or add bills in English, Hinglish & Hindi.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onPrimary.withAlpha(220),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.arrow_forward_rounded,
                            color: scheme.onPrimary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // Grid of mini-apps
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 28),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 260,
                  mainAxisExtent: 158,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final app = AppsController.apps[index];
                  final isSelected = selectedApp == index;
                  final accent = _tileAccents[index % _tileAccents.length];

                  return StaggeredEntrance(
                    index: index + 1,
                    child: AnimatedTapScale(
                      child: Card(
                        color: isSelected
                            ? scheme.primaryContainer
                            : theme.cardTheme.color,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(22),
                          onTap: () => controller.selectApp(index),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 44,
                                  height: 44,
                                  decoration: BoxDecoration(
                                    color: accent.withAlpha(28),
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                  child: Icon(
                                    app.$3,
                                    color: accent,
                                    size: 24,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  app.$1,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  app.$2,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                }, childCount: AppsController.apps.length),
              ),
            ),
          ],
        );
      }),
    );
  }
}
