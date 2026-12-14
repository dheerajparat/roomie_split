import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:roomie_split/controllers/expense_controller.dart';
import 'package:roomie_split/controllers/room_controller.dart';
import 'package:roomie_split/screens/apps/homeview.dart';
import 'package:roomie_split/screens/home/home_screen.dart';
import 'package:roomie_split/services/app_update_service.dart';
import 'package:roomie_split/services/shared_content_service.dart';
import 'package:roomie_split/widgets/app_update_dialog.dart';
import 'package:roomie_split/widgets/smart_share_expense_dialog.dart';

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  final RxInt _currentIndex = 0.obs;
  bool _isProcessingShare = false;

  // Screens ki list jo bottom navigation ke sath switch hongi
  final List<Widget> _screens = [
    const HomeScreen(),
    const HomeView(), // Apps screen ke liye alag widget
  ];

  @override
  void initState() {
    super.initState();
    if (Get.isRegistered<SharedContentService>()) {
      final shareSvc = Get.find<SharedContentService>();
      shareSvc.onItemsReceived = (_) => _processSharedQueue();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _processSharedQueue();
      });
    }
    if (Get.isRegistered<AppUpdateService>()) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final updater = Get.find<AppUpdateService>();
        final update = await updater.checkForUpdates();
        if (mounted && update != null) {
          await AppUpdateDialog.show(update);
        }
      });
    }
  }

  Future<void> _processSharedQueue() async {
    if (_isProcessingShare || !mounted) return;
    if (!Get.isRegistered<SharedContentService>()) return;

    final shareSvc = Get.find<SharedContentService>();
    if (shareSvc.pendingQueue.isEmpty) return;

    _isProcessingShare = true;
    try {
      while (mounted && shareSvc.pendingQueue.isNotEmpty) {
        final item = shareSvc.popNextItem();
        if (item == null) break;

        final targetContext = Get.overlayContext ?? Get.context ?? context;
        if (!targetContext.mounted) break;

        final currentRoomId = Get.isRegistered<RoomController>()
            ? Get.find<RoomController>().currentRoom?.id
            : null;

        final added = await SmartShareExpenseDialog.show(
          targetContext,
          item: item,
          initialRoomId: currentRoomId,
        );

        if (added == true &&
            currentRoomId != null &&
            Get.isRegistered<ExpenseController>()) {
          final expCtrl = Get.find<ExpenseController>();
          if (!expCtrl.lastSavedOffline.value) {
            await expCtrl.fetchExpenses(currentRoomId);
            await expCtrl.fetchBalances(currentRoomId);
          }
        }
      }
    } finally {
      _isProcessingShare = false;
    }
  }

  void _onDestinationSelected(int index) {
    if (_currentIndex.value == index) return;
    _currentIndex.value = index;
  }

  Widget _buildBottomNavigationBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: colorScheme.outlineVariant.withAlpha(160)),
          boxShadow: [
            BoxShadow(
              color: colorScheme.shadow.withAlpha(24),
              blurRadius: 24,
              spreadRadius: 1,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: NavigationBar(
            selectedIndex: _currentIndex.value,
            onDestinationSelected: _onDestinationSelected,
            height: 68,
            elevation: 0,
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            indicatorColor: colorScheme.primaryContainer,
            indicatorShape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.apps_outlined),
                selectedIcon: Icon(Icons.apps_rounded),
                label: 'Apps',
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(
      () => Scaffold(
        body: AnimatedSwitcher(
          duration: const Duration(milliseconds: 240),
          switchInCurve: Curves.easeOutCubic,
          switchOutCurve: Curves.easeInCubic,
          child: KeyedSubtree(
            key: ValueKey(_currentIndex.value),
            child: _screens[_currentIndex.value],
          ),
        ),
        bottomNavigationBar: _buildBottomNavigationBar(context),
      ),
    );
  }
}
