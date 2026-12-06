import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/settings_controller.dart';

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
                      '1.0.2',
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
