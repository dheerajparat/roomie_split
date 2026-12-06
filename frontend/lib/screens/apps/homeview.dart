import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/apps_controller.dart';
import '../../widgets/animated_ui.dart';

class HomeView extends GetView<AppsController> {
  const HomeView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Apps')),
      body: Obx(() {
        final selectedApp = controller.selectedApp.value;

        return GridView.builder(
          padding: const EdgeInsets.all(16),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 280,
            mainAxisExtent: 150,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
          ),
          itemCount: AppsController.apps.length,
          itemBuilder: (context, index) {
            final app = AppsController.apps[index];
            final isSelected = selectedApp == index;

            return StaggeredEntrance(
              index: index,
              child: AnimatedTapScale(
                child: Card(
                  color: isSelected
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.surface,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => controller.selectApp(index),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        app.$3,
                        color: isSelected
                            ? theme.colorScheme.onPrimaryContainer
                            : theme.colorScheme.primary,
                        size: 28,
                      ),
                      const Spacer(),
                      Text(
                        app.$1,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        app.$2,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
                ),
              ),
            );
          },
        );
      }),
    );
  }
}
