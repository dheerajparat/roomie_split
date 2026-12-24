import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../../controllers/room_controller.dart';
import '../../services/notification_service.dart';
import '../apps/app_views.dart';
import '../room/room_detail_screen.dart';

class NotificationCenterScreen extends StatelessWidget {
  const NotificationCenterScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final svc = Get.find<NotificationService>();
    final roomCtrl = Get.find<RoomController>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            tooltip: 'Send test alert',
            onPressed: () async {
              await svc.requestPermissions();
              await svc.sendTestNotification();
              if (context.mounted) {
                Get.snackbar(
                  'Test notification sent',
                  'Check your notification shade and feed.',
                  snackPosition: SnackPosition.BOTTOM,
                );
              }
            },
            icon: const Icon(Icons.notifications_active_outlined),
          ),
          Obx(
            () => svc.unreadCount > 0
                ? TextButton(
                    onPressed: svc.markAllRead,
                    child: const Text('Mark all read'),
                  )
                : const SizedBox.shrink(),
          ),
          PopupMenuButton<String>(
            onSelected: (value) async {
              if (value == 'clear') {
                await svc.clearAll();
              } else if (value == 'reminders') {
                Get.to(() => const RemindersScreen());
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'reminders',
                child: Row(
                  children: [
                    Icon(Icons.alarm_rounded, size: 19),
                    SizedBox(width: 8),
                    Text('Manage Reminders'),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'clear',
                child: Row(
                  children: [
                    Icon(Icons.delete_sweep_outlined, size: 19),
                    SizedBox(width: 8),
                    Text('Clear all'),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: Obx(() {
        final items = svc.notifications;
        final pendingInvites = roomCtrl.pendingInvitations;
        final pendingSettlements = roomCtrl.pendingSettlementNotifications;

        return RefreshIndicator(
          onRefresh: () async {
            await Future.wait([
              roomCtrl.fetchPendingInvitations(),
              roomCtrl.fetchPendingSettlementNotifications(),
            ]);
          },
          child: items.isEmpty &&
                  pendingInvites.isEmpty &&
                  pendingSettlements.isEmpty
              ? ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(24),
                  children: [
                    const SizedBox(height: 60),
                    Center(
                      child: Container(
                        width: 76,
                        height: 76,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer.withAlpha(140),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.notifications_none_rounded,
                          size: 38,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'You\'re all caught up!',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Room invitations, settlement requests, new expenses, and due bill reminders appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    Center(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await svc.requestPermissions();
                          await svc.sendTestNotification();
                        },
                        icon: const Icon(Icons.notifications_active_rounded),
                        label: const Text('Send Test Notification'),
                      ),
                    ),
                  ],
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final item = items[index];
                    final style = _styleFor(item.type, scheme);

                    return Dismissible(
                      key: ValueKey(item.id),
                      direction: DismissDirection.endToStart,
                      onDismissed: (_) => svc.removeNotification(item.id),
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        margin: const EdgeInsets.only(bottom: 10),
                        decoration: BoxDecoration(
                          color: scheme.error,
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Icon(
                          Icons.delete_outline_rounded,
                          color: scheme.onError,
                        ),
                      ),
                      child: Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        color: item.isRead
                            ? scheme.surface
                            : scheme.primaryContainer.withAlpha(55),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () async {
                            await svc.markRead(item.id);
                            if (item.roomId != null) {
                              Get.to(
                                () => RoomDetailScreen(roomId: item.roomId!),
                              );
                            } else if (item.type ==
                                AppNotificationType.reminder) {
                              Get.to(() => const RemindersScreen());
                            }
                          },
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: style.$2.withAlpha(28),
                                    borderRadius: BorderRadius.circular(13),
                                  ),
                                  child: Icon(style.$1, color: style.$2),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              item.title,
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                    fontWeight: item.isRead
                                                        ? FontWeight.w600
                                                        : FontWeight.w800,
                                                  ),
                                            ),
                                          ),
                                          if (!item.isRead)
                                            Container(
                                              width: 8,
                                              height: 8,
                                              decoration: BoxDecoration(
                                                color: scheme.primary,
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        item.body,
                                        style: theme.textTheme.bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        DateFormat(
                                          'dd MMM, hh:mm a',
                                        ).format(item.createdAt),
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: scheme.onSurfaceVariant
                                              .withAlpha(170),
                                        ),
                                      ),
                                      if (item.type ==
                                              AppNotificationType.invitation &&
                                          item.targetId != null &&
                                          pendingInvites.any(
                                            (i) =>
                                                i.membershipId == item.targetId,
                                          )) ...[
                                        const SizedBox(height: 10),
                                        Row(
                                          children: [
                                            OutlinedButton(
                                              onPressed: () async {
                                                await roomCtrl
                                                    .respondToInvitation(
                                                      item.targetId!,
                                                      'REJECT',
                                                    );
                                                await svc.markRead(item.id);
                                              },
                                              child: const Text('Decline'),
                                            ),
                                            const SizedBox(width: 8),
                                            FilledButton(
                                              onPressed: () async {
                                                await roomCtrl
                                                    .respondToInvitation(
                                                      item.targetId!,
                                                      'ACCEPT',
                                                    );
                                                await svc.markRead(item.id);
                                              },
                                              child: const Text('Accept'),
                                            ),
                                          ],
                                        ),
                                      ],
                                      if (item.type ==
                                              AppNotificationType.settlement &&
                                          item.roomId != null &&
                                          item.targetId != null &&
                                          pendingSettlements.any(
                                            (s) =>
                                                s.settlementId == item.targetId,
                                          )) ...[
                                        const SizedBox(height: 10),
                                        Wrap(
                                          spacing: 8,
                                          runSpacing: 8,
                                          children: [
                                            OutlinedButton.icon(
                                              onPressed: () async {
                                                final ok = await roomCtrl
                                                    .denySettlement(
                                                      item.roomId!,
                                                      item.targetId!,
                                                    );
                                                if (ok) {
                                                  await svc.markRead(item.id);
                                                } else if (context.mounted) {
                                                  Get.snackbar(
                                                    'Action failed',
                                                    roomCtrl.errorMessage ??
                                                        'Failed to deny settlement',
                                                    snackPosition:
                                                        SnackPosition.BOTTOM,
                                                    backgroundColor:
                                                        scheme.error,
                                                    colorText: scheme.onError,
                                                  );
                                                }
                                              },
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor: scheme.error,
                                                side: BorderSide(
                                                  color: scheme.error.withAlpha(
                                                    150,
                                                  ),
                                                ),
                                              ),
                                              icon: const Icon(
                                                Icons.close_rounded,
                                                size: 16,
                                              ),
                                              label: const Text('Deny'),
                                            ),
                                            FilledButton.tonalIcon(
                                              onPressed: () async {
                                                final ok = await roomCtrl
                                                    .approveSettlement(
                                                      item.roomId!,
                                                      item.targetId!,
                                                    );
                                                if (ok) {
                                                  await svc.markRead(item.id);
                                                } else if (context.mounted) {
                                                  Get.snackbar(
                                                    'Verification failed',
                                                    roomCtrl.errorMessage ??
                                                        'Failed to approve settlement',
                                                    snackPosition:
                                                        SnackPosition.BOTTOM,
                                                    backgroundColor:
                                                        scheme.error,
                                                    colorText: scheme.onError,
                                                  );
                                                }
                                              },
                                              icon: const Icon(
                                                Icons.check_rounded,
                                                size: 16,
                                              ),
                                              label: const Text(
                                                'Settle & Approve',
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        );
      }),
    );
  }

  (IconData, Color) _styleFor(AppNotificationType type, ColorScheme scheme) {
    return switch (type) {
      AppNotificationType.invitation => (
        Icons.mark_email_unread_rounded,
        scheme.tertiary,
      ),
      AppNotificationType.settlement => (
        Icons.payments_rounded,
        scheme.secondary,
      ),
      AppNotificationType.expense => (
        Icons.receipt_long_rounded,
        scheme.primary,
      ),
      AppNotificationType.reminder => (Icons.alarm_rounded, Colors.orange),
      AppNotificationType.sync => (Icons.cloud_done_rounded, scheme.primary),
      AppNotificationType.system => (
        Icons.notifications_active_rounded,
        scheme.primary,
      ),
    };
  }
}
