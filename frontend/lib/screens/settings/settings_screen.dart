import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/settings_controller.dart';
import '../../services/app_update_service.dart';
import '../../services/notification_service.dart';
import '../../utils/upi_helper.dart';
import '../../widgets/app_update_dialog.dart';
import '../notifications/notification_center_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Widget _sectionLabel(BuildContext context, String label) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        label.toUpperCase(),
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w800,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final auth = Get.find<AuthController>();
      final settings = Get.find<SettingsController>();
      final user = auth.currentUser;
      final theme = Theme.of(context);

      return Scaffold(
        appBar: AppBar(title: const Text('Settings & profile'), elevation: 0),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            // Profile Section
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20.0),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 36,
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Text(
                        user?.fullName.isNotEmpty == true
                            ? user!.fullName[0].toUpperCase()
                            : 'U',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(width: 20),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user?.fullName ?? 'User Name',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '@${user?.username ?? 'username'}',
                            style: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            user?.email ?? 'email@example.com',
                            style: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),

            // UPI Payment ID Section
            _sectionLabel(context, 'UPI Settlement Profile'),
            Card(
              child: ListTile(
                leading: CircleAvatar(
                  backgroundColor: user?.upiId?.isNotEmpty == true
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surfaceContainerHighest,
                  child: Icon(
                    Icons.qr_code_2_rounded,
                    color: user?.upiId?.isNotEmpty == true
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                title: Row(
                  children: [
                    Expanded(
                      child: Text(
                        user?.upiId?.isNotEmpty == true
                            ? user!.upiId!
                            : 'Add UPI ID for QR Settlements',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (user?.upiVerified == true)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.verified_rounded,
                              size: 13,
                              color: theme.colorScheme.primary,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              'Verified',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                subtitle: Text(
                  user?.phoneNumber?.isNotEmpty == true
                      ? 'Phone: ${user!.phoneNumber} • Roommates can scan your QR to pay'
                      : 'Add your UPI ID & phone so flatmates can settle via QR scan',
                ),
                trailing: const Icon(Icons.edit_outlined),
                onTap: () => showDialog<void>(
                  context: context,
                  builder: (_) => _UpiProfileDialog(
                    initialUpiId: user?.upiId ?? '',
                    initialPhone: user?.phoneNumber ?? '',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),

            // Preferences Section
            _sectionLabel(context, 'Preferences'),
            Card(
              child: Column(
                children: [
                  SwitchListTile(
                    value: settings.pushNotifications.value,
                    onChanged: settings.setPushNotifications,
                    title: const Text('Push Notifications'),
                    subtitle: const Text(
                      'Get alerts for expenses and settlements',
                    ),
                    secondary: const Icon(Icons.notifications_active_rounded),
                  ),
                  if (Get.isRegistered<NotificationService>()) ...[
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.inbox_rounded),
                      title: const Text('Notification Center'),
                      subtitle: Obx(() {
                        final unread =
                            Get.find<NotificationService>().unreadCount;
                        return Text(
                          unread > 0
                              ? '$unread unread alert${unread == 1 ? '' : 's'}'
                              : 'View invites, settlements & bill alerts',
                        );
                      }),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () =>
                          Get.to(() => const NotificationCenterScreen()),
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.send_to_mobile_rounded),
                      title: const Text('Test Notification'),
                      subtitle: const Text(
                        'Verify alerts on this device',
                      ),
                      onTap: () async {
                        final svc = Get.find<NotificationService>();
                        await svc.requestPermissions();
                        await svc.sendTestNotification();
                        Get.snackbar(
                          'Test sent',
                          'Check your notification shade!',
                          snackPosition: SnackPosition.BOTTOM,
                        );
                      },
                    ),
                  ],
                  const Divider(height: 1),
                  SwitchListTile(
                    value: settings.darkMode.value,
                    onChanged: settings.setDarkMode,
                    title: const Text('Dark Mode'),
                    subtitle: const Text('Theme customization'),
                    secondary: const Icon(Icons.dark_mode_rounded),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),

            // About Section
            _sectionLabel(context, 'About RoomieSplit'),
            Card(
              child: Column(
                children: [
                  ListTile(
                    leading: const Icon(Icons.info_outline_rounded),
                    title: const Text('Version'),
                    trailing: const Text(
                      '1.0.3',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.code_rounded),
                    title: const Text('Developed by'),
                    subtitle: const Text(
                      'Built to simplify flatmate expenses.',
                    ),
                    trailing: Text(
                      'Parat',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  const ListTile(
                    leading: Icon(Icons.verified_user_outlined),
                    title: Text('Project status'),
                    subtitle: Text('Active • Synced with RoomieSplit Cloud'),
                  ),
                  if (Get.isRegistered<AppUpdateService>()) ...[
                    const Divider(height: 1),
                    Obx(() {
                      final updater = Get.find<AppUpdateService>();
                      final available = updater.availableUpdate.value;
                      return ListTile(
                        leading: const Icon(Icons.system_update_rounded),
                        title: const Text('App Updates'),
                        subtitle: Text(
                          available != null
                              ? 'New version ${available.tagName} ready to install'
                              : 'Installed: v${updater.currentVersion.value} (${updater.currentBuildNumber.value})',
                        ),
                        trailing: updater.isChecking.value
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.refresh_rounded),
                        onTap: updater.isChecking.value
                            ? null
                            : () async {
                                await updater.clearSkippedVersion();
                                final info = await updater.checkForUpdates(
                                  manual: true,
                                );
                                if (!context.mounted) return;
                                if (info != null) {
                                  await AppUpdateDialog.show(info);
                                } else {
                                  Get.snackbar(
                                    updater.errorMessage.value != null
                                        ? 'Update check failed'
                                        : 'Up to date',
                                    updater.errorMessage.value ??
                                        'You are already on the latest RoomieSplit release (v${updater.currentVersion.value}).',
                                    snackPosition: SnackPosition.BOTTOM,
                                  );
                                }
                              },
                      );
                    }),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 32),

            // Logout Button
            FilledButton.icon(
              onPressed: () async {
                await auth.logout();
              },
              icon: const Icon(Icons.logout_rounded),
              label: const Text('Log Out'),
              style: FilledButton.styleFrom(
                backgroundColor: theme.colorScheme.error,
                foregroundColor: theme.colorScheme.onError,
                minimumSize: const Size(double.infinity, 52),
              ),
            ),
            const SizedBox(height: 16),
          ],
        ),
      );
    });
  }
}

class _UpiProfileDialog extends StatefulWidget {
  final String initialUpiId;
  final String initialPhone;

  const _UpiProfileDialog({
    required this.initialUpiId,
    required this.initialPhone,
  });

  @override
  State<_UpiProfileDialog> createState() => _UpiProfileDialogState();
}

class _UpiProfileDialogState extends State<_UpiProfileDialog> {
  late final TextEditingController _upiCtrl;
  late final TextEditingController _phoneCtrl;
  UpiValidationResult? _validation;
  bool _saving = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _upiCtrl = TextEditingController(text: widget.initialUpiId);
    _phoneCtrl = TextEditingController(text: widget.initialPhone);
    if (widget.initialUpiId.trim().isNotEmpty) {
      _validation = UpiHelper.validateUpiId(widget.initialUpiId);
    }
  }

  @override
  void dispose() {
    _upiCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  void _checkUpi() {
    final res = UpiHelper.validateUpiId(_upiCtrl.text);
    setState(() {
      _validation = res;
      _errorText = res.valid ? null : res.message;
    });
  }

  Future<void> _save() async {
    final upiText = _upiCtrl.text.trim();
    final phoneText = _phoneCtrl.text.trim();
    if (upiText.isNotEmpty) {
      final check = UpiHelper.validateUpiId(upiText);
      if (!check.valid) {
        setState(() {
          _validation = check;
          _errorText = check.message;
        });
        return;
      }
    }
    if (phoneText.isNotEmpty && UpiHelper.normalizePhone(phoneText) == null) {
      setState(() => _errorText = 'Enter a valid 10-digit mobile number.');
      return;
    }

    setState(() {
      _saving = true;
      _errorText = null;
    });
    final auth = Get.find<AuthController>();
    final ok = await auth.updateUpiProfile(
      upiId: upiText,
      phoneNumber: phoneText,
    );
    if (!mounted) return;
    if (ok) {
      FocusScope.of(context).unfocus();
      Navigator.of(context).pop();
      Get.snackbar(
        'UPI profile updated',
        upiText.isEmpty
            ? 'UPI ID cleared.'
            : 'Saved $upiText for QR settlements.',
        snackPosition: SnackPosition.BOTTOM,
      );
    } else {
      setState(() {
        _saving = false;
        _errorText = auth.errorMessage ?? 'Could not save UPI details.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('UPI & Phone Profile'),
      content: SizedBox(
        width: 400,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _upiCtrl,
                onChanged: (v) {
                  setState(() {
                    _errorText = null;
                    _validation = v.trim().isEmpty
                        ? null
                        : UpiHelper.validateUpiId(v);
                  });
                },
                decoration: InputDecoration(
                  labelText: 'Your UPI ID',
                  hintText: 'e.g. name@okicici or 9876543210@ybl',
                  prefixIcon: const Icon(Icons.account_balance_rounded),
                  suffixIcon: TextButton(
                    onPressed: _checkUpi,
                    child: const Text('Verify'),
                  ),
                ),
              ),
              if (_validation != null) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    Icon(
                      _validation!.verified
                          ? Icons.verified_rounded
                          : (_validation!.valid
                                ? Icons.check_circle_outline_rounded
                                : Icons.error_outline_rounded),
                      size: 16,
                      color: _validation!.valid
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _validation!.message,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: _validation!.valid
                              ? theme.colorScheme.primary
                              : theme.colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: UpiHelper.quickHandles.map((handle) {
                  return ActionChip(
                    label: Text('@$handle'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final raw = _upiCtrl.text.trim();
                      final prefix = raw.contains('@')
                          ? raw.split('@').first
                          : raw;
                      final next = '${prefix.isEmpty ? 'user' : prefix}@$handle';
                      _upiCtrl.text = next;
                      _checkUpi();
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _phoneCtrl,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Mobile Number (Optional)',
                  hintText: '10-digit number for roommate lookup',
                  prefixIcon: Icon(Icons.phone_android_rounded),
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorText!,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving
              ? null
              : () {
                  FocusScope.of(context).unfocus();
                  Navigator.of(context).pop();
                },
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Save & Verify'),
        ),
      ],
    );
  }
}
