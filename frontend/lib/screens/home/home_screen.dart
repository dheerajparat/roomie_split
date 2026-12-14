import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/expense_controller.dart';
import '../../controllers/room_controller.dart';
import '../../services/notification_service.dart';
import '../../widgets/animated_ui.dart';
import '../../widgets/offline_sync_banner.dart';
import '../../widgets/smart_share_expense_dialog.dart';
import '../apps/ai_chat_screen.dart';
import '../notifications/notification_center_screen.dart';
import '../room/room_detail_screen.dart';
import '../settings/settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _roomSearchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshData();
    });
  }

  @override
  void dispose() {
    _roomSearchController.dispose();
    super.dispose();
  }

  Future<void> _refreshData() async {
    final roomProv = Get.find<RoomController>();
    final expProv = Get.find<ExpenseController>();
    await Future.wait([
      expProv.syncPendingExpenses(showFeedback: true),
      roomProv.fetchRooms(),
      roomProv.fetchPendingInvitations(),
      roomProv.fetchPendingSettlementNotifications(),
    ]);
  }

  Widget _buildSettlementNotifications(
    RoomController roomProv,
    ThemeData theme,
  ) {
    return Card(
      elevation: 0,
      color: theme.colorScheme.secondaryContainer,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: theme.colorScheme.secondary.withAlpha(90)),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  Icons.notifications_active_rounded,
                  color: theme.colorScheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Settlement approvals (${roomProv.pendingSettlementNotifications.length})',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Review payments marked as settled by your roommates.',
              style: TextStyle(
                color: theme.colorScheme.onSecondaryContainer.withAlpha(190),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 12),
            ...roomProv.pendingSettlementNotifications.map((settlement) {
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      backgroundColor: theme.colorScheme.secondaryContainer,
                      child: Icon(
                        Icons.payments_rounded,
                        color: theme.colorScheme.onSecondaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${settlement.payer.fullName} marked a payment',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            '${settlement.roomName} • ₹${settlement.amount.toStringAsFixed(2)}',
                            style: TextStyle(
                              color: theme.colorScheme.onSurfaceVariant,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        OutlinedButton(
                          onPressed: () async {
                            final ok = await roomProv.denySettlement(
                              settlement.roomId,
                              settlement.settlementId,
                            );
                            if (!mounted) return;
                            Get.snackbar(
                              ok ? 'Payment denied' : 'Action failed',
                              ok
                                  ? 'Marked as not received.'
                                  : roomProv.errorMessage ??
                                        'Could not deny settlement',
                              snackPosition: SnackPosition.BOTTOM,
                            );
                          },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: theme.colorScheme.error,
                            side: BorderSide(
                              color: theme.colorScheme.error.withAlpha(150),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          child: const Text('Deny'),
                        ),
                        FilledButton.icon(
                          onPressed: () async {
                            final success = await roomProv.approveSettlement(
                              settlement.roomId,
                              settlement.settlementId,
                            );
                            if (!mounted) return;
                            Get.snackbar(
                              success
                                  ? 'Settlement approved'
                                  : 'Approval failed',
                              success
                                  ? 'Settlement approved successfully.'
                                  : roomProv.errorMessage ??
                                        'Could not approve settlement',
                              snackPosition: SnackPosition.BOTTOM,
                              backgroundColor: success
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.error,
                              colorText: success
                                  ? theme.colorScheme.onPrimary
                                  : theme.colorScheme.onError,
                            );
                          },
                          icon: const Icon(Icons.check_rounded, size: 16),
                          label: const Text('Approve'),
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  void _showCreateRoomDialog() {
    final nameController = TextEditingController();
    final descController = TextEditingController();
    final formKey = GlobalKey<FormState>();
    final roomProv = Get.find<RoomController>();

    Get.dialog(
      AlertDialog(
        title: const Text('Create New Room'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: nameController,
                decoration: InputDecoration(
                  labelText: 'Room / Flat Name *',
                  hintText: 'e.g. Flat 402 - 3BHK, Green Villa',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Please enter room name'
                    : null,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: descController,
                decoration: InputDecoration(
                  labelText: 'Description (Optional)',
                  hintText: 'e.g. Near Tech Park',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                maxLines: 2,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('Cancel')),
          Obx(
            () => FilledButton(
              onPressed: roomProv.isLoading
                  ? null
                  : () async {
                      if (!formKey.currentState!.validate()) return;
                      final success = await roomProv.createRoom(
                        nameController.text,
                        descController.text,
                      );
                      Get.back();
                      if (!mounted) return;
                      if (success && roomProv.currentRoom != null) {
                        Get.to(
                          () => RoomDetailScreen(
                            roomId: roomProv.currentRoom!.id,
                          ),
                        );
                      } else if (roomProv.errorMessage != null) {
                        Get.snackbar(
                          'Could not create room',
                          roomProv.errorMessage!,
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: Get.theme.colorScheme.error,
                          colorText: Get.theme.colorScheme.onError,
                        );
                      }
                    },
              child: roomProv.isLoading
                  ? SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    )
                  : const Text('Create'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final roomProv = Get.find<RoomController>();
      final auth = Get.find<AuthController>();
      final theme = Theme.of(context);

      return Scaffold(
        appBar: AppBar(
          titleSpacing: 12,
          title: Row(
            children: [
              Icon(Icons.home_work_rounded, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'RoomieSplit',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),

          actions: [
            if (Get.isRegistered<NotificationService>())
              Obx(() {
                final unread = Get.find<NotificationService>().unreadCount;
                return IconButton(
                  tooltip: 'Notifications',
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    Get.to(() => const NotificationCenterScreen());
                  },
                  icon: Badge(
                    isLabelVisible: unread > 0,
                    label: Text('$unread'),
                    child: const Icon(Icons.notifications_outlined),
                  ),
                );
              }),
            IconButton(
              icon: const Icon(Icons.document_scanner_rounded),
              tooltip: 'Scan Receipt or PDF',
              visualDensity: VisualDensity.compact,
              onPressed: () async {
                final added = await SmartImportSheet.show(context);
                if (added == true) {
                  _refreshData();
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              tooltip: 'Refresh',
              visualDensity: VisualDensity.compact,
              onPressed: _refreshData,
            ),
            IconButton(
              icon: CircleAvatar(
                radius: 15,
                backgroundColor: theme.colorScheme.primaryContainer,
                child: Text(
                  auth.currentUser?.fullName.isNotEmpty == true
                      ? auth.currentUser!.fullName[0].toUpperCase()
                      : 'U',
                  style: TextStyle(
                    color: theme.colorScheme.onPrimaryContainer,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
              ),
              tooltip: 'Settings',
              visualDensity: VisualDensity.compact,
              onPressed: () {
                Get.to(() => const SettingsScreen());
              },
            ),
            const SizedBox(width: 4),
          ],
        ),
        body: Column(
          children: [
            const OfflineSyncBanner(),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refreshData,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16.0),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 800),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Modern Animated Hero Banner
                          StaggeredEntrance(
                            index: 0,
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: theme.brightness == Brightness.dark
                                      ? const [
                                          Color(0xFF0F766E),
                                          Color(0xFF134E4A),
                                        ]
                                      : [
                                          theme.colorScheme.primary,
                                          theme.colorScheme.tertiary,
                                        ],
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                ),
                                borderRadius: BorderRadius.circular(24),
                                boxShadow: [
                                  BoxShadow(
                                    color: theme.colorScheme.primary.withValues(
                                      alpha: 0.25,
                                    ),
                                    blurRadius: 18,
                                    offset: const Offset(0, 8),
                                  ),
                                ],
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Hey ${auth.currentUser?.fullName.split(' ').first ?? 'Roomie'} 👋',
                                              style: theme
                                                  .textTheme
                                                  .titleLarge
                                                  ?.copyWith(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              '${roomProv.rooms.length} active ${roomProv.rooms.length == 1 ? 'room' : 'rooms'} • Share any photo or PDF to split instantly',
                                              style: theme
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: Colors.white
                                                        .withValues(alpha: 0.9),
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 14),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 8,
                                    children: [
                                      FilledButton.tonalIcon(
                                        onPressed: () async {
                                          final added =
                                              await SmartImportSheet.show(
                                                context,
                                              );
                                          if (added == true) {
                                            _refreshData();
                                          }
                                        },
                                        style: FilledButton.styleFrom(
                                          backgroundColor: Colors.white,
                                          foregroundColor: const Color(
                                            0xFF0F766E,
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.document_scanner_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('Scan Bill / PDF'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: () {
                                          Get.to(() => const AiChatScreen());
                                        },
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: BorderSide(
                                            color: Colors.white.withValues(
                                              alpha: 0.65,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.auto_awesome_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('AI Chat'),
                                      ),
                                      OutlinedButton.icon(
                                        onPressed: _showCreateRoomDialog,
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: Colors.white,
                                          side: BorderSide(
                                            color: Colors.white.withValues(
                                              alpha: 0.65,
                                            ),
                                          ),
                                        ),
                                        icon: const Icon(
                                          Icons.add_home_work_rounded,
                                          size: 18,
                                        ),
                                        label: const Text('New Room'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 20),
                    // Pending Invitations Section (Approval Workflow)
                    if (roomProv.pendingInvitations.isNotEmpty) ...[
                      Card(
                        elevation: 0,
                        color: theme.colorScheme.tertiaryContainer,
                        shape: RoundedRectangleBorder(
                          side: BorderSide(
                            color: theme.colorScheme.tertiary.withAlpha(110),
                            width: 1.5,
                          ),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(16.0),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.mark_email_unread_rounded,
                                    color:
                                        theme.colorScheme.onTertiaryContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Room Invitations (${roomProv.pendingInvitations.length})',
                                    style: theme.textTheme.titleMedium
                                        ?.copyWith(
                                          fontWeight: FontWeight.bold,
                                          color: theme
                                              .colorScheme
                                              .onTertiaryContainer,
                                        ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              ...roomProv.pendingInvitations.map((inv) {
                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.surface,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: theme.colorScheme.outlineVariant,
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        inv.roomName,
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w700,
                                            ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'Invited by ${inv.invitedBy.fullName} (@${inv.invitedBy.username})',
                                        style: TextStyle(
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
                                          fontSize: 13,
                                        ),
                                      ),
                                      if (inv.roomDescription != null &&
                                          inv.roomDescription!.isNotEmpty)
                                        Text(
                                          inv.roomDescription!,
                                          style: TextStyle(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            fontSize: 12,
                                          ),
                                        ),
                                      const SizedBox(height: 12),
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: Wrap(
                                          spacing: 8,
                                          children: [
                                            OutlinedButton(
                                              style: OutlinedButton.styleFrom(
                                                foregroundColor:
                                                    theme.colorScheme.error,
                                                side: BorderSide(
                                                  color:
                                                      theme.colorScheme.error,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 8,
                                                    ),
                                                minimumSize: Size.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              onPressed: roomProv.isLoading
                                                  ? null
                                                  : () async {
                                                      await roomProv
                                                          .respondToInvitation(
                                                            inv.membershipId,
                                                            "REJECT",
                                                          );
                                                    },
                                              child: roomProv.isLoading
                                                  ? SizedBox(
                                                      height: 16,
                                                      width: 16,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: theme
                                                                .colorScheme
                                                                .error,
                                                          ),
                                                    )
                                                  : const Text('Decline'),
                                            ),
                                            FilledButton(
                                              style: FilledButton.styleFrom(
                                                backgroundColor:
                                                    theme.colorScheme.primary,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 16,
                                                      vertical: 8,
                                                    ),
                                                minimumSize: Size.zero,
                                                tapTargetSize:
                                                    MaterialTapTargetSize
                                                        .shrinkWrap,
                                              ),
                                              onPressed: roomProv.isLoading
                                                  ? null
                                                  : () async {
                                                      final success = await roomProv
                                                          .respondToInvitation(
                                                            inv.membershipId,
                                                            "ACCEPT",
                                                          );
                                                      if (success && mounted) {
                                                        Get.snackbar(
                                                          'Room joined',
                                                          'Joined ${inv.roomName}!',
                                                          snackPosition:
                                                              SnackPosition
                                                                  .BOTTOM,
                                                          backgroundColor: theme
                                                              .colorScheme
                                                              .primary,
                                                          colorText: theme
                                                              .colorScheme
                                                              .onPrimary,
                                                        );
                                                      }
                                                    },
                                              child: roomProv.isLoading
                                                  ? SizedBox(
                                                      height: 16,
                                                      width: 16,
                                                      child:
                                                          CircularProgressIndicator(
                                                            strokeWidth: 2,
                                                            color: theme
                                                                .colorScheme
                                                                .onPrimary,
                                                          ),
                                                    )
                                                  : const Text('Approve'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],

                    if (roomProv.pendingSettlementNotifications.isNotEmpty) ...[
                      _buildSettlementNotifications(roomProv, theme),
                      const SizedBox(height: 24),
                    ],

                    // Rooms Header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Your Rooms',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: _showCreateRoomDialog,
                          icon: const Icon(Icons.add_rounded),
                          label: const Text('Create Room'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    if (roomProv.rooms.isNotEmpty) ...[
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: _roomSearchController,
                              onChanged: (v) =>
                                  roomProv.searchQuery.value = v,
                              decoration: InputDecoration(
                                hintText:
                                    'Search rooms by name or code...',
                                prefixIcon: const Icon(Icons.search_rounded),
                                suffixIcon:
                                    roomProv.searchQuery.value.isNotEmpty
                                    ? IconButton(
                                        icon: const Icon(Icons.close_rounded),
                                        onPressed: () {
                                          _roomSearchController.clear();
                                          roomProv.searchQuery.value = '';
                                        },
                                      )
                                    : null,
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          PopupMenuButton<RoomSortOption>(
                            tooltip: 'Sort rooms',
                            icon: const Icon(Icons.sort_rounded),
                            initialValue: roomProv.sortOption.value,
                            onSelected: (opt) =>
                                roomProv.sortOption.value = opt,
                            itemBuilder: (ctx) => RoomSortOption.values
                                .map(
                                  (opt) => PopupMenuItem<RoomSortOption>(
                                    value: opt,
                                    child: Text(opt.label),
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilterChip(
                            label: const Text('All'),
                            selected: !roomProv.onlyCreatedByMe.value,
                            onSelected: (_) =>
                                roomProv.onlyCreatedByMe.value = false,
                          ),
                          FilterChip(
                            label: const Text('Created by me'),
                            selected: roomProv.onlyCreatedByMe.value,
                            onSelected: (selected) =>
                                roomProv.onlyCreatedByMe.value = selected,
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ] else
                      const SizedBox(height: 4),

                    if (roomProv.isLoading && roomProv.rooms.isEmpty)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(32),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else if (roomProv.rooms.isEmpty)
                      Card(
                        elevation: 0,
                        color: theme.colorScheme.surfaceContainerHighest
                            .withAlpha(100),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            vertical: 48,
                            horizontal: 24,
                          ),
                          child: Center(
                            child: Column(
                              children: [
                                Icon(
                                  Icons.meeting_room_outlined,
                                  size: 64,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  'No rooms yet!',
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'Create a room for your flat or wait for an invitation from your roommates.',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 20),
                                FilledButton.icon(
                                  onPressed: _showCreateRoomDialog,
                                  icon: const Icon(Icons.add_rounded),
                                  label: const Text('Create Room Now'),
                                ),
                              ],
                            ),
                          ),
                        ),
                      )
                    else ...[
                      Builder(
                        builder: (context) {
                          final visibleRooms = roomProv.filteredRooms(
                            currentUserId: auth.currentUser?.id,
                          );
                          if (visibleRooms.isEmpty) {
                            return Card(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Center(
                                  child: Column(
                                    children: [
                                      Icon(
                                        Icons.search_off_rounded,
                                        size: 48,
                                        color: theme
                                            .colorScheme
                                            .onSurfaceVariant,
                                      ),
                                      const SizedBox(height: 10),
                                      const Text(
                                        'No matching rooms found',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextButton(
                                        onPressed: () {
                                          _roomSearchController.clear();
                                          roomProv.searchQuery.value = '';
                                          roomProv.onlyCreatedByMe.value =
                                              false;
                                        },
                                        child: const Text('Clear filters'),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }
                          return ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: visibleRooms.length,
                            itemBuilder: (ctx, index) {
                              final room = visibleRooms[index];
                              return StaggeredEntrance(
                                index: index + 1,
                                child: AnimatedTapScale(
                                  child: Card(
                                    margin: const EdgeInsets.only(bottom: 12),
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(20),
                                      side: BorderSide(
                                        color: theme.colorScheme.outlineVariant
                                            .withAlpha(140),
                                      ),
                                    ),
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: () {
                                        Get.to(
                                          () => RoomDetailScreen(roomId: room.id),
                                        );
                                      },
                                  child: Padding(
                                    padding: const EdgeInsets.all(20.0),
                                    child: Row(
                                      children: [
                                        Container(
                                          width: 52,
                                          height: 52,
                                          decoration: BoxDecoration(
                                            color: theme
                                                .colorScheme
                                                .primaryContainer,
                                            borderRadius: BorderRadius.circular(
                                              14,
                                            ),
                                          ),
                                          child: Icon(
                                            Icons.group_rounded,
                                            color: theme.colorScheme.primary,
                                            size: 28,
                                          ),
                                        ),
                                        const SizedBox(width: 16),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                room.name,
                                                style: theme
                                                    .textTheme
                                                    .titleMedium
                                                    ?.copyWith(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                              ),
                                              if (room.description != null &&
                                                  room
                                                      .description!
                                                      .isNotEmpty) ...[
                                                const SizedBox(height: 4),
                                                Text(
                                                  room.description!,
                                                  style: TextStyle(
                                                    color: theme
                                                        .colorScheme
                                                        .onSurfaceVariant,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ],
                                              const SizedBox(height: 8),
                                              Wrap(
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                spacing: 10,
                                                runSpacing: 4,
                                                children: [
                                                  Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.people_outline,
                                                        size: 16,
                                                        color: theme
                                                            .colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                      const SizedBox(width: 4),
                                                      Text(
                                                        '${room.totalMembers} active',
                                                        style: TextStyle(
                                                          color: theme
                                                              .colorScheme
                                                              .onSurfaceVariant,
                                                          fontSize: 12,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  if (room.roomCode != null)
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 2,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: theme
                                                            .colorScheme
                                                            .outlineVariant,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              6,
                                                            ),
                                                      ),
                                                      child: Text(
                                                        '${room.roomCode}',
                                                        style: const TextStyle(
                                                          fontSize: 10,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ],
                                          ),
                                        ),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          color: theme
                                              .colorScheme
                                              .onSurfaceVariant,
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
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _showCreateRoomDialog,
          icon: const Icon(Icons.add_rounded),
          label: const Text('New Room'),
        ),
      );
    });
  }
}
