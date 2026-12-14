import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../services/app_update_service.dart';

/// Modal dialog showing release notes, live APK download progress, and install CTA.
class AppUpdateDialog extends StatelessWidget {
  final AppUpdateInfo info;

  const AppUpdateDialog({super.key, required this.info});

  static Future<void> show(AppUpdateInfo info) async {
    if (Get.isDialogOpen == true) return;
    await Get.dialog<void>(
      AppUpdateDialog(info: info),
      barrierDismissible: false,
    );
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final updater = Get.find<AppUpdateService>();
    final theme = Theme.of(context);

    return Obx(() {
      final downloading = updater.isDownloading.value;
      final progress = updater.downloadProgress.value;
      final downloaded = updater.downloadedBytes.value;
      final total = updater.totalBytes.value;
      final needsPerm = updater.needsInstallPermission.value;
      final hasApkReady = updater.downloadedApkPath.value != null;
      final err = updater.errorMessage.value;

      return AlertDialog(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.system_update_rounded,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Update Available',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'v${updater.currentVersion.value} → ${info.tagName}${info.formattedSize.isNotEmpty ? ' • ${info.formattedSize}' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (info.title.isNotEmpty && info.title != info.tagName) ...[
                Text(
                  info.title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Text(
                info.releaseNotes.isNotEmpty
                    ? info.releaseNotes
                    : 'A newer version of RoomieSplit is ready to download and install.',
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.4),
              ),
              if (downloading) ...[
                const SizedBox(height: 18),
                LinearProgressIndicator(
                  value: progress > 0 ? progress : null,
                  minHeight: 8,
                  borderRadius: BorderRadius.circular(8),
                ),
                const SizedBox(height: 8),
                Text(
                  total > 0
                      ? '${(progress * 100).toStringAsFixed(0)}% • ${_formatBytes(downloaded)} / ${_formatBytes(total)}'
                      : 'Downloading update...',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
              if (needsPerm) ...[
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.tertiaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    'Allow "Install unknown apps" for RoomieSplit in Android Settings, then return and tap Install Now.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: theme.colorScheme.onTertiaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
              if (err != null && err.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  err,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          if (downloading)
            TextButton(
              onPressed: updater.cancelDownload,
              child: const Text('Cancel Download'),
            )
          else ...[
            TextButton(
              onPressed: () async {
                await updater.skipVersion(info.tagName);
                Get.back();
              },
              child: const Text('Skip'),
            ),
            TextButton(
              onPressed: () => Get.back(),
              child: const Text('Later'),
            ),
            if (needsPerm)
              FilledButton.icon(
                onPressed: () async {
                  await updater.openInstallPermissionSettings();
                },
                icon: const Icon(Icons.settings_rounded, size: 18),
                label: const Text('Allow Permission'),
              ),
            if (hasApkReady && !needsPerm)
              FilledButton.icon(
                onPressed: () async {
                  await updater.triggerDownloadedApkInstall();
                },
                icon: const Icon(Icons.install_mobile_rounded, size: 18),
                label: const Text('Install Now'),
              )
            else if (!needsPerm)
              FilledButton.icon(
                onPressed: () async {
                  final started = await updater.downloadAndInstall(info);
                  if (started && Get.isDialogOpen == true) {
                    Get.back();
                  }
                },
                icon: const Icon(Icons.download_rounded, size: 18),
                label: Text(
                  info.apkDownloadUrl != null ? 'Update & Install' : 'Download',
                ),
              )
            else
              OutlinedButton.icon(
                onPressed: () async {
                  final started = await updater.triggerDownloadedApkInstall();
                  if (started && Get.isDialogOpen == true) {
                    Get.back();
                  }
                },
                icon: const Icon(Icons.install_mobile_rounded, size: 18),
                label: const Text('Install Now'),
              ),
          ],
        ],
      );
    });
  }
}
