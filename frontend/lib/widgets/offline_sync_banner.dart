import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/expense_controller.dart';
import '../services/offline_sync_service.dart';

class OfflineSyncBanner extends StatelessWidget {
  final VoidCallback? onSyncPressed;

  const OfflineSyncBanner({super.key, this.onSyncPressed});

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<OfflineSyncService>()) {
      return const SizedBox.shrink();
    }

    final sync = Get.find<OfflineSyncService>();
    final theme = Theme.of(context);

    return Obx(() {
      final online = sync.isOnline.value;
      final syncing = sync.isSyncing.value;
      final pending = sync.pendingCount.value;

      if (online && !syncing && pending == 0) {
        return const SizedBox.shrink();
      }

      final Color bgColor;
      final Color fgColor;
      final IconData icon;
      final String title;
      final String subtitle;

      if (!online) {
        bgColor = theme.colorScheme.surfaceContainerHighest;
        fgColor = theme.colorScheme.onSurface;
        icon = Icons.cloud_off_rounded;
        title = 'You are offline';
        subtitle = pending > 0
            ? '$pending expense${pending == 1 ? '' : 's'} saved locally • Will auto-upload when online'
            : 'Showing cached data • New expenses will be saved locally';
      } else if (syncing) {
        bgColor = theme.colorScheme.primaryContainer;
        fgColor = theme.colorScheme.onPrimaryContainer;
        icon = Icons.cloud_upload_rounded;
        title = 'Syncing offline expenses...';
        subtitle = 'Uploading $pending queued item${pending == 1 ? '' : 's'}';
      } else {
        bgColor = theme.colorScheme.tertiaryContainer;
        fgColor = theme.colorScheme.onTertiaryContainer;
        icon = Icons.cloud_upload_outlined;
        title =
            '$pending offline expense${pending == 1 ? '' : 's'} waiting to upload';
        subtitle = 'Tap Sync Now to upload to the room';
      }

      return Material(
        color: bgColor,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              if (syncing)
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: fgColor,
                  ),
                )
              else
                Icon(icon, size: 20, color: fgColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: fgColor.withValues(alpha: 0.85),
                      ),
                    ),
                  ],
                ),
              ),
              if (online && !syncing && pending > 0) ...[
                const SizedBox(width: 8),
                FilledButton.tonal(
                  onPressed:
                      onSyncPressed ??
                      () {
                        if (Get.isRegistered<ExpenseController>()) {
                          Get.find<ExpenseController>().syncPendingExpenses(
                            showFeedback: true,
                            includeFailed: true,
                          );
                        }
                      },
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text('Sync Now'),
                ),
              ],
            ],
          ),
        ),
      );
    });
  }
}
