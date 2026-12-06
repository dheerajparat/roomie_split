import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../../core/constants.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/room_controller.dart';
import '../../controllers/expense_controller.dart';
import '../../models/expense.dart';
import '../../models/expense_filter.dart';
import '../../models/balance.dart';
import '../../services/offline_sync_service.dart';
import '../../widgets/animated_ui.dart';
import '../../widgets/expense_filter_sheet.dart';
import '../../widgets/offline_sync_banner.dart';
import '../../widgets/smart_share_expense_dialog.dart';
import 'add_expense_screen.dart';
import '../apps/ai_chat_screen.dart';

class RoomDetailScreen extends StatefulWidget {
  final int roomId;
  const RoomDetailScreen({super.key, required this.roomId});

  @override
  State<RoomDetailScreen> createState() => _RoomDetailScreenState();
}

class _RoomDetailScreenState extends State<RoomDetailScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final _inviteController = TextEditingController();
  final _expenseSearchController = TextEditingController();
  final _settlementSearchController = TextEditingController();
  final _roommateSearchController = TextEditingController();
  final RxString _roommateSearchQuery = ''.obs;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final expProv = Get.find<ExpenseController>();
      expProv.clearFilters();
      expProv.settlementSearchQuery.value = '';
      expProv.settlementFilter.value = SettlementFilter.all;
      _loadData();
    });
  }

  @override
  void dispose() {
    _tabController.dispose();
    _inviteController.dispose();
    _expenseSearchController.dispose();
    _settlementSearchController.dispose();
    _roommateSearchController.dispose();
    super.dispose();
  }

  Future<void> _copyRoomCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    Get.snackbar(
      'Room code copied',
      'Code "$code" copied to clipboard.',
      snackPosition: SnackPosition.BOTTOM,
    );
  }

  Future<void> _copyExpenseSummary(
    List<Expense> list,
    String roomName,
  ) async {
    final total = list.fold<double>(0, (sum, e) => sum + e.amount);
    final buffer = StringBuffer()
      ..writeln('$roomName — Expense Summary')
      ..writeln('Items: ${list.length} | Total: ₹${total.toStringAsFixed(2)}')
      ..writeln('----------------------------------------');
    for (final e in list) {
      final dateStr = DateFormat('dd MMM yyyy').format(e.expenseDate);
      final statusTag = e.isPendingSync ? ' [OFFLINE]' : '';
      buffer.writeln(
        '• $dateStr | ${e.title} (${e.category}) — ₹${e.amount.toStringAsFixed(2)} (Paid by ${e.paidBy.fullName})$statusTag',
      );
    }
    await Clipboard.setData(ClipboardData(text: buffer.toString()));
    if (!mounted) return;
    Get.snackbar(
      'Summary copied',
      '${list.length} expense(s) copied to clipboard.',
      snackPosition: SnackPosition.BOTTOM,
    );
  }

  Future<void> _loadData() async {
    final roomProv = Get.find<RoomController>();
    final expProv = Get.find<ExpenseController>();
    await Future.wait([
      roomProv.fetchRoomDetails(widget.roomId),
      expProv.fetchExpenses(widget.roomId),
      expProv.fetchBalances(widget.roomId),
      expProv.fetchSettlements(widget.roomId),
    ]);
  }

  // ──────────────────────────── DIALOGS ────────────────────────────

  void _showInviteDialog() {
    _inviteController.clear();
    final roomProv = Get.find<RoomController>();
    Get.dialog(
      AlertDialog(
        title: const Text('Invite Roommate'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Enter the username or email of your flatmate. They will receive an invitation to approve joining this room.',
              style: TextStyle(
                fontSize: 13,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _inviteController,
              decoration: InputDecoration(
                labelText: 'Username or Email',
                prefixIcon: const Icon(Icons.person_add_alt_1_rounded),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('Cancel')),
          Obx(
            () => FilledButton(
              onPressed: roomProv.isLoading
                  ? null
                  : () async {
                      if (_inviteController.text.trim().isEmpty) return;
                      final success = await roomProv.inviteUser(
                        widget.roomId,
                        _inviteController.text,
                      );
                      Get.back();
                      if (!mounted) return;
                      if (success) {
                        Get.snackbar(
                          'Invitation sent',
                          'Waiting for their approval.',
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: Get.theme.colorScheme.primary,
                          colorText: Get.theme.colorScheme.onPrimary,
                        );
                      } else if (roomProv.errorMessage != null) {
                        Get.snackbar(
                          'Invite failed',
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
                  : const Text('Send Invite'),
            ),
          ),
        ],
      ),
    );
  }

  void _showSettleUpDialog(
    int receiverId,
    String receiverName,
    double defaultAmount,
  ) {
    final amountController = TextEditingController(
      text: defaultAmount.toStringAsFixed(2),
    );
    final noteController = TextEditingController(text: 'Settled via UPI');
    final expProv = Get.find<ExpenseController>();

    Get.dialog(
      AlertDialog(
        title: Text('Settle with $receiverName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: InputDecoration(
                labelText: 'Amount (₹)',
                prefixText: '₹ ',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteController,
              decoration: InputDecoration(
                labelText: 'Payment Note',
                hintText: 'e.g. UPI, Cash, Bank transfer',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('Cancel')),
          Obx(
            () => FilledButton(
              onPressed: expProv.isLoading
                  ? null
                  : () async {
                      final amt = double.tryParse(amountController.text);
                      if (amt == null || amt <= 0) return;
                      final success = await expProv.recordSettlement(
                        roomId: widget.roomId,
                        receiverId: receiverId,
                        amount: amt,
                        notes: noteController.text,
                      );
                      Get.back();
                      if (!mounted) return;
                      if (success) {
                        Get.snackbar(
                          'Settlement recorded',
                          '₹$amt recorded successfully.',
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: Get.theme.colorScheme.primary,
                          colorText: Get.theme.colorScheme.onPrimary,
                        );
                      } else if (expProv.errorMessage != null) {
                        Get.snackbar(
                          'Settlement failed',
                          expProv.errorMessage!,
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: Get.theme.colorScheme.error,
                          colorText: Get.theme.colorScheme.onError,
                        );
                      }
                    },
              child: expProv.isLoading
                  ? SizedBox(
                      height: 18,
                      width: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    )
                  : const Text('Confirm Settlement'),
            ),
          ),
        ],
      ),
    );
  }

  void _showDeleteRoomDialog() {
    final roomProv = Get.find<RoomController>();
    Get.dialog(
      AlertDialog(
        title: Row(
          children: [
            Icon(
              Icons.warning_amber_rounded,
              color: Theme.of(context).colorScheme.error,
            ),
            SizedBox(width: 8),
            Text('Delete Room'),
          ],
        ),
        content: const Text(
          'This will permanently delete the room along with ALL expenses, '
          'splits, settlements, and memberships. This cannot be undone.',
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('Cancel')),
          Obx(
            () => FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
              ),
              onPressed: roomProv.isLoading
                  ? null
                  : () async {
                      final success = await roomProv.deleteRoom(widget.roomId);
                      Get.back();
                      if (!mounted) return;
                      if (success) {
                        Get.back(); // go back to home
                        Get.snackbar(
                          'Room deleted',
                          'The room and its data were removed.',
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: Get.theme.colorScheme.error,
                          colorText: Get.theme.colorScheme.onError,
                        );
                      } else {
                        Get.snackbar(
                          'Delete failed',
                          roomProv.errorMessage ?? 'Failed to delete room',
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
                  : const Text('Delete Room'),
            ),
          ),
        ],
      ),
    );
  }

  void _showRemoveMemberDialog(int userId, String userName, bool isSelf) {
    final roomProv = Get.find<RoomController>();
    Get.dialog(
      AlertDialog(
        title: Text(isSelf ? 'Leave Room' : 'Remove $userName'),
        content: Text(
          isSelf
              ? 'Are you sure you want to leave this room?'
              : 'Remove $userName from this room? They will no longer have access.',
        ),
        actions: [
          TextButton(onPressed: Get.back, child: const Text('Cancel')),
          Obx(
            () => FilledButton(
              style: isSelf
                  ? null
                  : FilledButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.error,
                    ),
              onPressed: roomProv.isLoading
                  ? null
                  : () async {
                      final success = await roomProv.removeRoommate(
                        widget.roomId,
                        userId,
                        isSelf: isSelf,
                      );
                      Get.back();
                      if (!mounted) return;
                      if (success) {
                        if (isSelf) {
                          Get.back(); // go back to home if self-left
                        }
                        Get.snackbar(
                          isSelf ? 'Room left' : 'Roommate removed',
                          isSelf ? 'You left the room.' : '$userName removed.',
                          snackPosition: SnackPosition.BOTTOM,
                          backgroundColor: Get.theme.colorScheme.primary,
                          colorText: Get.theme.colorScheme.onPrimary,
                        );
                      } else {
                        Get.snackbar(
                          'Action failed',
                          roomProv.errorMessage ?? 'Failed to remove member',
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
                  : Text(isSelf ? 'Leave' : 'Remove'),
            ),
          ),
        ],
      ),
    );
  }

  void _showExpenseDetails(Expense expense, int? currentUserId) {
    final cat = AppConstants.getCategory(expense.category);
    final theme = Theme.of(context);
    final expProv = Get.find<ExpenseController>();
    final canDelete = expense.isPendingSync || expense.paidById == currentUserId;

    Get.bottomSheet(
      SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: (cat["color"] as Color).withAlpha(40),
                  child: Icon(
                    cat["icon"] as IconData,
                    color: cat["color"] as Color,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        expense.title,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                        ),
                      ),
                      Text(
                        '${expense.category} • ${DateFormat('dd MMM yyyy').format(expense.expenseDate)}',
                        style: TextStyle(color: Colors.grey[600], fontSize: 13),
                      ),
                    ],
                  ),
                ),
                Text(
                  '₹${expense.amount.toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            if (expense.isPendingSync) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: expense.syncError != null
                      ? theme.colorScheme.errorContainer
                      : theme.colorScheme.tertiaryContainer,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      expense.syncError != null
                          ? Icons.error_outline_rounded
                          : Icons.cloud_upload_outlined,
                      size: 18,
                      color: expense.syncError != null
                          ? theme.colorScheme.onErrorContainer
                          : theme.colorScheme.onTertiaryContainer,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        expense.syncError != null
                            ? 'Sync failed: ${expense.syncError}'
                            : 'Saved offline • Waiting for internet to upload automatically.',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: expense.syncError != null
                              ? theme.colorScheme.onErrorContainer
                              : theme.colorScheme.onTertiaryContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const Divider(height: 28),
            Text(
              'Paid by ${expense.paidBy.fullName}',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
            ),
            if (expense.description != null &&
                expense.description!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                expense.description!,
                style: TextStyle(color: Colors.grey[700]),
              ),
            ],
            const SizedBox(height: 16),
            const Text(
              'Split Details:',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),
            ...expense.splits.map(
              (s) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 4.0),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(s.user.fullName, style: const TextStyle(fontSize: 14)),
                    Text(
                      '₹${s.shareAmount.toStringAsFixed(2)}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (expense.isPendingSync) ...[
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      Get.back();
                      final uploaded = await expProv.syncPendingExpenses(
                        roomId: widget.roomId,
                        showFeedback: true,
                        includeFailed: true,
                      );
                      if (uploaded == 0 && mounted) {
                        Get.snackbar(
                          'Could not sync yet',
                          'Check your internet connection and try again.',
                          snackPosition: SnackPosition.BOTTOM,
                        );
                      }
                    },
                    icon: const Icon(Icons.sync_rounded, size: 18),
                    label: const Text('Sync Now'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      Get.back();
                      await Get.to(
                        () => AddExpenseScreen(
                          roomId: widget.roomId,
                          initialExpense: expense,
                          isEditingPending: true,
                        ),
                      );
                    },
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Edit'),
                  ),
                ] else
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      Get.back();
                      final added = await Get.to(
                        () => AddExpenseScreen(
                          roomId: widget.roomId,
                          initialExpense: expense,
                        ),
                      );
                      if (added == true && !expProv.lastSavedOffline.value) {
                        _loadData();
                      }
                    },
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    label: const Text('Add Again'),
                  ),
                if (canDelete)
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: theme.colorScheme.error,
                      side: BorderSide(color: theme.colorScheme.error),
                    ),
                    onPressed: () async {
                      Get.back();
                      final confirmed =
                          await Get.dialog<bool>(
                            AlertDialog(
                              title: const Text('Delete Expense'),
                              content: Text(
                                'Delete "${expense.title}" (₹${expense.amount.toStringAsFixed(2)})?',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Get.back(result: false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: theme.colorScheme.error,
                                  ),
                                  onPressed: () => Get.back(result: true),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          ) ??
                          false;
                      if (confirmed) {
                        await expProv.deleteExpense(
                          widget.roomId,
                          expense.id,
                          localId: expense.localId,
                        );
                      }
                    },
                    icon: const Icon(Icons.delete_outline_rounded, size: 18),
                    label: const Text('Delete'),
                  ),
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
      isScrollControlled: true,
      backgroundColor: Get.theme.colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
    );
  }

  // ──────────────────────────── BUILD ────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final roomProv = Get.find<RoomController>();
      final expProv = Get.find<ExpenseController>();
      final auth = Get.find<AuthController>();
      final room = roomProv.currentRoom;
      final theme = Theme.of(context);
      final currentUserId = auth.currentUser?.id;
      final isCreator = room?.createdById == currentUserId;
      final pendingTotal = Get.isRegistered<OfflineSyncService>()
          ? Get.find<OfflineSyncService>().pendingCount.value
          : 0;

      return Scaffold(
        appBar: AppBar(
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                room?.name ?? 'Room Details',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (room?.roomCode != null)
                GestureDetector(
                  onTap: () => _copyRoomCode(room.roomCode!),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Code: ${room!.roomCode}',
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(
                        Icons.copy_rounded,
                        size: 12,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ],
                  ),
                ),
            ],
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.search_rounded),
              tooltip: 'Search expenses',
              onPressed: () => _showExpenseSearchDialog(expProv),
            ),
            Badge(
              isLabelVisible: expProv.filterState.value.activeFilterCount > 0,
              label: Text('${expProv.filterState.value.activeFilterCount}'),
              child: IconButton(
                icon: const Icon(Icons.tune_rounded),
                tooltip: 'Filter expenses',
                onPressed: room == null ? null : () => _openFilterSheet(expProv, room),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.auto_awesome_rounded),
              tooltip: 'AI expense chat',
              onPressed: () => Get.to(() => const AiChatScreen()),
            ),
            IconButton(
              icon: const Icon(Icons.document_scanner_rounded),
              tooltip: 'Scan Receipt / PDF',
              onPressed: () async {
                final added = await SmartImportSheet.show(
                  context,
                  roomId: widget.roomId,
                );
                if (added == true && !expProv.lastSavedOffline.value) {
                  _loadData();
                }
              },
            ),
            IconButton(
              icon: const Icon(Icons.refresh_rounded),
              onPressed: _loadData,
            ),
            IconButton(
              icon: const Icon(Icons.person_add_alt_1_rounded),
              tooltip: 'Invite Roommate',
              onPressed: _showInviteDialog,
            ),
            // Overflow menu for room actions
            PopupMenuButton<String>(
              onSelected: (value) {
                if (value == 'delete_room') {
                  _showDeleteRoomDialog();
                } else if (value == 'copy_summary') {
                  _copyExpenseSummary(
                    expProv.filteredExpenses,
                    room?.name ?? 'Room',
                  );
                } else if (value == 'sync_pending') {
                  expProv.syncPendingExpenses(
                    roomId: widget.roomId,
                    showFeedback: true,
                    includeFailed: true,
                  );
                }
              },
              itemBuilder: (ctx) => [
                const PopupMenuItem(
                  value: 'copy_summary',
                  child: Row(
                    children: [
                      Icon(Icons.content_copy_rounded, size: 20),
                      SizedBox(width: 8),
                      Text('Copy Expense Summary'),
                    ],
                  ),
                ),
                if (pendingTotal > 0)
                  PopupMenuItem(
                    value: 'sync_pending',
                    child: Row(
                      children: [
                        Icon(
                          Icons.cloud_upload_rounded,
                          size: 20,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Text('Sync Offline ($pendingTotal)'),
                      ],
                    ),
                  ),
                if (isCreator)
                  const PopupMenuItem(
                    value: 'delete_room',
                    child: Row(
                      children: [
                        Icon(Icons.delete_forever_rounded, color: Colors.red),
                        SizedBox(width: 8),
                        Text(
                          'Delete Room',
                          style: TextStyle(color: Colors.red),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          bottom: TabBar(
            controller: _tabController,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(icon: Icon(Icons.receipt_long_rounded), text: 'Expenses'),
              Tab(icon: Icon(Icons.calculate_rounded), text: 'Balances'),
              Tab(icon: Icon(Icons.people_alt_rounded), text: 'Roommates'),
              Tab(icon: Icon(Icons.handshake_rounded), text: 'Settlements'),
            ],
          ),
        ),
        body: Column(
          children: [
            const OfflineSyncBanner(),
            Expanded(
              child: room == null || room.id != widget.roomId
                  ? (roomProv.errorMessage != null
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.error_outline_rounded,
                                    size: 56,
                                    color: theme.colorScheme.error,
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    roomProv.errorMessage!,
                                    textAlign: TextAlign.center,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  const SizedBox(height: 16),
                                  FilledButton.icon(
                                    onPressed: _loadData,
                                    icon: const Icon(Icons.refresh_rounded),
                                    label: const Text('Retry'),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : const Center(child: CircularProgressIndicator()))
                  : TabBarView(
                      controller: _tabController,
                      children: [
                        // TAB 1: EXPENSES FEED
                        _buildExpensesTab(expProv, room, currentUserId, theme),

                        // TAB 2: BALANCES & CALCULATIONS
                        _buildBalancesTab(expProv, currentUserId, theme),

                        // TAB 3: ROOMMATES & INVITES
                        _buildRoommatesTab(
                          room,
                          currentUserId,
                          isCreator,
                          theme,
                        ),

                        // TAB 4: SETTLEMENTS HISTORY
                        _buildSettlementsTab(expProv, currentUserId, theme),
                      ],
                    ),
            ),
          ],
        ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: () async {
            final added = await Get.to(
              () => AddExpenseScreen(roomId: widget.roomId),
            );
            if (added == true && !expProv.lastSavedOffline.value) {
              _loadData();
            }
          },
          icon: const Icon(Icons.add_shopping_cart_rounded),
          label: const Text('Add Expense'),
        ),
      );
    });
  }

  // ──────────────────────────── TAB 1: EXPENSES ────────────────────────────

  void _openFilterSheet(ExpenseController expProv, dynamic room) {
    final memberships = (room.memberships as List?) ?? [];
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => ExpenseFilterSheet(
        initialFilter: expProv.filterState.value,
        members: List.from(memberships),
        onApply: (next) => expProv.applyFilterState(next),
      ),
    );
  }

  Future<void> _showExpenseSearchDialog(ExpenseController expProv) async {
    final searchController = TextEditingController(
      text: expProv.filterState.value.searchQuery,
    );
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Search expenses'),
        content: TextField(
          controller: searchController,
          autofocus: true,
          onChanged: expProv.setSearchQuery,
          onSubmitted: (_) => Navigator.of(dialogContext).pop(),
          decoration: InputDecoration(
            hintText: 'Item, notes, person, amount…',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: IconButton(
              tooltip: 'Clear search',
              icon: const Icon(Icons.close_rounded),
              onPressed: () {
                searchController.clear();
                expProv.setSearchQuery('');
              },
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Done'),
          ),
        ],
      ),
    );
    searchController.dispose();
  }

  Widget _buildExpensesTab(
    ExpenseController expProv,
    dynamic room,
    int? currentUserId,
    ThemeData theme,
  ) {
    final allExpenses = expProv.expenses;
    if (expProv.isLoading && allExpenses.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    final filter = expProv.filterState.value;
    final filtered = expProv.filteredExpenses;
    final pendingInRoom = expProv.pendingExpensesInCurrentRoom;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: Column(
        children: [
          // Compact inline search remains available; the app bar also exposes
          // the same search/filter actions for quick access on small screens.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _expenseSearchController,
                    onChanged: expProv.setSearchQuery,
                    decoration: InputDecoration(
                      hintText: 'Search expenses…',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: filter.searchQuery.isNotEmpty
                          ? IconButton(
                              tooltip: 'Clear search',
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _expenseSearchController.clear();
                                expProv.setSearchQuery('');
                              },
                            )
                          : null,
                      isDense: true,
                    ),
                  ),
                ),
                PopupMenuButton<ExpenseSortOption>(
                  tooltip: 'Sort expenses',
                  icon: const Icon(Icons.sort_rounded),
                  initialValue: filter.sortOption,
                  onSelected: expProv.setSortOption,
                  itemBuilder: (ctx) => ExpenseSortOption.values
                      .map(
                        (opt) => PopupMenuItem<ExpenseSortOption>(
                          value: opt,
                          child: Row(
                            children: [
                              Icon(
                                filter.sortOption == opt
                                    ? Icons.radio_button_checked
                                    : Icons.radio_button_unchecked,
                                size: 18,
                                color: filter.sortOption == opt
                                    ? theme.colorScheme.primary
                                    : null,
                              ),
                              const SizedBox(width: 8),
                              Text(opt.label),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
            ),
          ),

          // Quick Horizontal Filter Chips
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: const Text('All'),
                    selected:
                        filter.category == null &&
                        filter.involvement == ExpenseInvolvementFilter.all,
                    onSelected: (_) {
                      expProv.applyFilterState(
                        filter.copyWith(
                          clearCategory: true,
                          involvement: ExpenseInvolvementFilter.all,
                        ),
                      );
                    },
                  ),
                ),
                if (pendingInRoom > 0 ||
                    filter.involvement == ExpenseInvolvementFilter.pendingSync)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      avatar: const Icon(Icons.cloud_off_rounded, size: 16),
                      label: Text('Offline ($pendingInRoom)'),
                      selected:
                          filter.involvement ==
                          ExpenseInvolvementFilter.pendingSync,
                      onSelected: (selected) {
                        expProv.setInvolvementFilter(
                          selected
                              ? ExpenseInvolvementFilter.pendingSync
                              : ExpenseInvolvementFilter.all,
                        );
                      },
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: FilterChip(
                    label: const Text('Paid by me'),
                    selected:
                        filter.involvement == ExpenseInvolvementFilter.paidByMe,
                    onSelected: (selected) {
                      expProv.setInvolvementFilter(
                        selected
                            ? ExpenseInvolvementFilter.paidByMe
                            : ExpenseInvolvementFilter.all,
                      );
                    },
                  ),
                ),
                ...AppConstants.categories.map((cat) {
                  final name = cat['name'] as String;
                  final selected = filter.category == name;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: FilterChip(
                      avatar: Icon(
                        cat['icon'] as IconData,
                        size: 16,
                        color: selected
                            ? theme.colorScheme.onSecondaryContainer
                            : (cat['color'] as Color),
                      ),
                      label: Text(name),
                      selected: selected,
                      onSelected: (_) => expProv.setCategoryFilter(name),
                    ),
                  );
                }),
              ],
            ),
          ),

          // Summary Strip
          if (allExpenses.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      filter.hasActiveFilters
                          ? 'Showing ${filtered.length} of ${allExpenses.length} • ₹${expProv.filteredTotalAmount.toStringAsFixed(0)}'
                          : '${allExpenses.length} expense${allExpenses.length == 1 ? '' : 's'} • Total ₹${expProv.filteredTotalAmount.toStringAsFixed(0)}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (filter.hasActiveFilters)
                    TextButton(
                      onPressed: () {
                        _expenseSearchController.clear();
                        expProv.clearFilters();
                      },
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                      ),
                      child: const Text('Clear'),
                    ),
                  IconButton(
                    tooltip: 'Copy filtered summary',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.copy_all_rounded, size: 18),
                    onPressed: filtered.isEmpty
                        ? null
                        : () => _copyExpenseSummary(
                              filtered,
                              room?.name ?? 'Room',
                            ),
                  ),
                ],
              ),
            ),

          // Expenses List or Empty States
          Expanded(
            child: allExpenses.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(32.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 48),
                            Icon(
                              Icons.receipt_long_outlined,
                              size: 72,
                              color: Colors.grey[400],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No expenses recorded yet',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Tap "Add Expense" below to record groceries, bills, or items bought for the flat.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey[600]),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : filtered.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(32.0),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const SizedBox(height: 40),
                            Icon(
                              Icons.search_off_rounded,
                              size: 64,
                              color: Colors.grey[400],
                            ),
                            const SizedBox(height: 16),
                            Text(
                              'No matching expenses',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Try adjusting your search or filter criteria.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey[600]),
                            ),
                            const SizedBox(height: 16),
                            FilledButton.tonalIcon(
                              onPressed: () {
                                _expenseSearchController.clear();
                                expProv.clearFilters();
                              },
                              icon: const Icon(Icons.filter_alt_off_rounded),
                              label: const Text('Clear Filters'),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, index) {
                      final expense = filtered[index];
                      final cat = AppConstants.getCategory(expense.category);
                      final isPayer = expense.paidById == currentUserId;
                      final canDelete = expense.isPendingSync || isPayer;

                      return StaggeredEntrance(
                        index: index,
                        child: AnimatedTapScale(
                          child: Dismissible(
                            key: ValueKey(expense.localId ?? expense.id),
                        direction: canDelete
                            ? DismissDirection.endToStart
                            : DismissDirection.none,
                        background: Container(
                          alignment: Alignment.centerRight,
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.error,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: const Icon(
                            Icons.delete_rounded,
                            color: Colors.white,
                          ),
                        ),
                        confirmDismiss: (_) async {
                          if (!canDelete) {
                            Get.snackbar(
                              'Cannot delete expense',
                              'Only the person who paid can delete this expense.',
                              snackPosition: SnackPosition.BOTTOM,
                              backgroundColor: Colors.red,
                              colorText: Colors.white,
                            );
                            return false;
                          }
                          final confirmed =
                              await Get.dialog<bool>(
                                AlertDialog(
                                  title: const Text('Delete Expense'),
                                  content: Text(
                                    'Delete "${expense.title}" (₹${expense.amount.toStringAsFixed(2)})?',
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Get.back(result: false),
                                      child: const Text('Cancel'),
                                    ),
                                    FilledButton(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: Colors.red,
                                      ),
                                      onPressed: () => Get.back(result: true),
                                      child: const Text('Delete'),
                                    ),
                                  ],
                                ),
                              ) ??
                              false;
                          if (!confirmed) return false;
                          final success = await expProv.deleteExpense(
                            widget.roomId,
                            expense.id,
                            localId: expense.localId,
                          );
                          if (!success && mounted) {
                            Get.snackbar(
                              'Delete failed',
                              expProv.errorMessage ?? 'Failed to delete',
                              snackPosition: SnackPosition.BOTTOM,
                              backgroundColor: Colors.red,
                              colorText: Colors.white,
                            );
                          }
                          return success;
                        },
                        child: Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          elevation: 1.5,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: expense.isPendingSync
                                ? BorderSide(
                                    color: expense.syncError != null
                                        ? theme.colorScheme.error
                                        : theme.colorScheme.tertiary,
                                    width: 1.2,
                                  )
                                : BorderSide.none,
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(16),
                            onTap: () =>
                                _showExpenseDetails(expense, currentUserId),
                            child: Padding(
                              padding: const EdgeInsets.all(16.0),
                              child: Row(
                                children: [
                                  Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: (cat["color"] as Color).withAlpha(
                                        30,
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Icon(
                                      cat["icon"] as IconData,
                                      color: cat["color"] as Color,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                expense.title,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 16,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Row(
                                          children: [
                                            Icon(
                                              Icons.person_outline_rounded,
                                              size: 14,
                                              color: Colors.grey[600],
                                            ),
                                            const SizedBox(width: 4),
                                            Flexible(
                                              child: Text(
                                                expense.paidBy.fullName,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: Colors.grey[600],
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              DateFormat('dd MMM').format(expense.expenseDate),
                                              style: TextStyle(
                                                color: Colors.grey[600],
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Wrap(
                                          spacing: 6,
                                          runSpacing: 4,
                                          children: [
                                            if (expense.splits.isNotEmpty)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: theme
                                                      .colorScheme
                                                      .surfaceContainerHighest,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Tooltip(
                                                  message:
                                                      'Split with ${expense.splits.length} ${expense.splits.length == 1 ? 'person' : 'people'} • ₹${(expense.amount / expense.splits.length).toStringAsFixed(1)} each',
                                                  child: Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.group_outlined,
                                                        size: 14,
                                                        color: theme.colorScheme.onSurfaceVariant,
                                                      ),
                                                      const SizedBox(width: 3),
                                                      Text(
                                                        '${expense.splits.length}',
                                                        style: TextStyle(
                                                          color: theme.colorScheme.onSurfaceVariant,
                                                          fontSize: 11,
                                                          fontWeight: FontWeight.w700,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            if (expense.isPendingSync)
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 7,
                                                      vertical: 2,
                                                    ),
                                                decoration: BoxDecoration(
                                                  color: expense.syncError != null
                                                      ? theme
                                                            .colorScheme
                                                            .errorContainer
                                                      : theme
                                                            .colorScheme
                                                            .tertiaryContainer,
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                ),
                                                child: Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Icon(
                                                      expense.syncError != null
                                                          ? Icons
                                                                .error_outline_rounded
                                                          : Icons
                                                                .cloud_upload_outlined,
                                                      size: 12,
                                                      color: expense.syncError !=
                                                              null
                                                          ? theme
                                                                .colorScheme
                                                                .onErrorContainer
                                                          : theme
                                                                .colorScheme
                                                                .onTertiaryContainer,
                                                    ),
                                                    const SizedBox(width: 4),
                                                    Text(
                                                      expense.syncError != null
                                                          ? 'Sync failed'
                                                          : 'Offline • Pending',
                                                      style: TextStyle(
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color:
                                                            expense.syncError !=
                                                                null
                                                            ? theme
                                                                  .colorScheme
                                                                  .onErrorContainer
                                                            : theme
                                                                  .colorScheme
                                                                  .onTertiaryContainer,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        '₹${expense.amount.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      if (canDelete)
                                        Icon(
                                          Icons.swipe_left_rounded,
                                          size: 14,
                                          color: Colors.grey[400],
                                        )
                                      else
                                        Icon(
                                          Icons.info_outline,
                                          size: 16,
                                          color: Colors.grey[400],
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // ──────────────────────────── TAB 2: BALANCES ────────────────────────────

  Widget _buildBalancesTab(
    ExpenseController expProv,
    int? currentUserId,
    ThemeData theme,
  ) {
    final summary = expProv.balanceSummary;
    if (summary == null) {
      final isOffline =
          Get.isRegistered<OfflineSyncService>() &&
          !Get.find<OfflineSyncService>().isOnline.value;
      if (isOffline) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.cloud_off_rounded,
                  size: 56,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(height: 12),
                Text(
                  'Balances unavailable offline',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Connect to the internet and pull to refresh to view updated balances.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    if (summary.memberBalances.isEmpty) {
      return const Center(child: Text('No balance data yet.'));
    }

    final myBalance = summary.memberBalances.firstWhere(
      (m) => m.userId == currentUserId,
      orElse: () => summary.memberBalances.first,
    );
    final isPositive = myBalance.netBalance >= 0;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Overall summary banner
              StaggeredEntrance(
                index: 0,
                child: Card(
                  elevation: 0,
                  color: isPositive
                      ? theme.colorScheme.primaryContainer
                      : theme.colorScheme.errorContainer,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(
                      color: isPositive
                          ? theme.colorScheme.primary
                          : theme.colorScheme.error,
                      width: 1,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(20.0),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 26,
                          backgroundColor: isPositive
                              ? theme.colorScheme.primary.withValues(alpha: 0.2)
                              : theme.colorScheme.error.withValues(alpha: 0.2),
                          child: Icon(
                            myBalance.netBalance == 0
                                ? Icons.check_circle_rounded
                                : (isPositive
                                      ? Icons.arrow_downward_rounded
                                      : Icons.arrow_upward_rounded),
                            color: isPositive
                                ? theme.colorScheme.primary
                                : theme.colorScheme.error,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                myBalance.netBalance == 0
                                    ? 'All clear'
                                    : (isPositive ? 'You are owed' : 'You owe'),
                                style: TextStyle(
                                  fontSize: 13,
                                  color: isPositive
                                      ? theme.colorScheme.onPrimaryContainer
                                      : theme.colorScheme.onErrorContainer,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              AnimatedAmountText(
                                amount: myBalance.netBalance.abs(),
                                fractionDigits: 2,
                                style: TextStyle(
                                  fontSize: 26,
                                  fontWeight: FontWeight.bold,
                                  color: isPositive
                                      ? theme.colorScheme.onPrimaryContainer
                                      : theme.colorScheme.onErrorContainer,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              'Total Spent',
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.6,
                                ),
                              ),
                            ),
                            AnimatedAmountText(
                              amount: summary.totalRoomExpenses,
                              fractionDigits: 0,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),

              // Who Owes Whom
              Text(
                'Simplified Settlements',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              if (summary.suggestedSettlements.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer.withValues(
                      alpha: 0.5,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.check_circle_rounded,
                        color: theme.colorScheme.primary,
                      ),
                      const SizedBox(width: 10),
                      const Text(
                        'All settled up! No pending debts in this room.',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                )
              else
                ...summary.suggestedSettlements.map((trans) {
                  final isMeOwing = trans.fromUser.id == currentUserId;
                  return _buildSettlementCard(trans, isMeOwing, theme);
                }),
              const SizedBox(height: 24),

              // Per Roommate Breakdown
              Text(
                'Per Roommate Breakdown',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              ...summary.memberBalances.map((mb) {
                final net = mb.netBalance;
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  elevation: 0.5,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Text(
                        mb.user.fullName.isNotEmpty
                            ? mb.user.fullName[0].toUpperCase()
                            : 'U',
                        style: TextStyle(
                          color: theme.colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    title: Text(
                      mb.user.fullName,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      'Paid ₹${mb.totalPaid.toStringAsFixed(0)} • Share ₹${mb.totalShare.toStringAsFixed(0)}',
                    ),
                    trailing: Text(
                      '${net >= 0 ? '+' : ''}₹${net.toStringAsFixed(2)}',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                        color: net >= 0
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error,
                      ),
                    ),
                  ),
                );
              }),
            ],
          ),
        ),
      ),
    );
  }

  /// The new compact settlement card design (as specified in the request).
  Widget _buildSettlementCard(
    DebtTransaction trans,
    bool originalIsMeOwing,
    ThemeData theme,
  ) {
    final currentUserId = Get.find<AuthController>().currentUser?.id;
    final bool meOwing = trans.fromUser.id == currentUserId;
    final bool owedToMe = trans.toUser.id == currentUserId;

    String title;
    if (meOwing) {
      title = 'You owe ${trans.toUser.fullName}';
    } else if (owedToMe) {
      title = '${trans.fromUser.fullName} owes you';
    } else {
      title = '${trans.fromUser.fullName} owes ${trans.toUser.fullName}';
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Transaction Icon
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                Icons.swap_horiz_rounded,
                color: theme.colorScheme.primary,
                size: 22,
              ),
            ),

            const SizedBox(width: 12),

            // Transaction Details
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurface,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Suggested settlement',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '₹${trans.amount.toStringAsFixed(2)}',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: meOwing
                          ? theme.colorScheme.error
                          : theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),

            // Settle Button (only shown if current user owes)
            if (meOwing) ...[
              const SizedBox(width: 10),
              FilledButton.tonalIcon(
                onPressed: () => _showSettleUpDialog(
                  trans.toUser.id,
                  trans.toUser.fullName,
                  trans.amount,
                ),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                icon: const Icon(Icons.payments_outlined, size: 17),
                label: const Text(
                  'Settle up',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // ──────────────────────────── TAB 3: ROOMMATES ────────────────────────────

  Widget _buildRoommatesTab(
    dynamic room,
    int? currentUserId,
    bool isCreator,
    ThemeData theme,
  ) {
    final memberships = room.memberships as List;
    final query = _roommateSearchQuery.value.trim().toLowerCase();
    final active = memberships
        .where((m) => m.status == 'ACCEPTED')
        .where(
          (m) =>
              query.isEmpty ||
              m.user.fullName.toLowerCase().contains(query) ||
              m.user.username.toLowerCase().contains(query) ||
              m.user.email.toLowerCase().contains(query),
        )
        .toList();
    final pending = memberships
        .where((m) => m.status == 'PENDING')
        .where(
          (m) =>
              query.isEmpty ||
              m.user.fullName.toLowerCase().contains(query) ||
              m.user.username.toLowerCase().contains(query) ||
              m.user.email.toLowerCase().contains(query),
        )
        .toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 800),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _roommateSearchController,
                onChanged: (v) => _roommateSearchQuery.value = v,
                decoration: InputDecoration(
                  hintText: 'Search roommates by name, @username, email...',
                  prefixIcon: const Icon(Icons.search_rounded),
                  suffixIcon: query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () {
                            _roommateSearchController.clear();
                            _roommateSearchQuery.value = '';
                          },
                        )
                      : null,
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Card(
                elevation: 0,
                color: theme.colorScheme.primaryContainer.withAlpha(75),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      const Icon(Icons.info_outline_rounded),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'Anyone you invite must accept the notification before expenses are divided with them.',
                          style: TextStyle(
                            color: theme.colorScheme.onSurface.withValues(
                              alpha: 0.7,
                            ),
                            fontSize: 13,
                          ),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _showInviteDialog,
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),

              Text(
                'Active Roommates (${active.length})',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              ...active.map((m) {
                final isSelf = m.userId == currentUserId;
                final isMemberCreator = m.userId == room.createdById;
                final canRemove = isCreator && !isMemberCreator;
                final canLeave = isSelf && !isMemberCreator;

                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  child: ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primaryContainer,
                      child: Text(
                        m.user.fullName[0].toUpperCase(),
                        style: TextStyle(
                          color: theme.colorScheme.onPrimaryContainer,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    title: Row(
                      children: [
                        Text(
                          m.user.fullName,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (isMemberCreator) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.secondaryContainer,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Creator',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onSecondaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text('@${m.user.username} • ${m.user.email}'),
                    trailing: (canRemove || canLeave)
                        ? TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: canLeave
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.error,
                            ),
                            onPressed: () => _showRemoveMemberDialog(
                              m.userId,
                              m.user.fullName,
                              isSelf,
                            ),
                            child: Text(canLeave ? 'Leave' : 'Remove'),
                          )
                        : Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              'Active',
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                  ),
                );
              }),

              if (pending.isNotEmpty) ...[
                const SizedBox(height: 24),
                Text(
                  'Pending Approvals (${pending.length})',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                ...pending.map(
                  (m) => Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: Colors.amber.shade100,
                        child: Text(
                          m.user.fullName[0].toUpperCase(),
                          style: TextStyle(color: Colors.amber.shade900),
                        ),
                      ),
                      title: Text(
                        m.user.fullName,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '@${m.user.username} • Waiting for approval',
                      ),
                      trailing: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.amber.shade400),
                        ),
                        child: const Text(
                          'Pending',
                          style: TextStyle(
                            color: Colors.amber,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ──────────────────────────── TAB 4: SETTLEMENTS ────────────────────────────

  Widget _buildSettlementsTab(
    ExpenseController expProv,
    int? currentUserId,
    ThemeData theme,
  ) {
    if (expProv.isLoading && expProv.settlements.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }

    if (expProv.settlements.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.handshake_outlined, size: 72, color: Colors.grey[400]),
              const SizedBox(height: 16),
              Text(
                'No settlements yet',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                'Settlements and approval requests will appear here.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.grey[600]),
              ),
            ],
          ),
        ),
      );
    }

    final filtered = expProv.filteredSettlements;
    final query = expProv.settlementSearchQuery.value;
    final statusFilter = expProv.settlementFilter.value;

    return RefreshIndicator(
      onRefresh: _loadData,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: TextField(
              controller: _settlementSearchController,
              onChanged: (v) => expProv.settlementSearchQuery.value = v,
              decoration: InputDecoration(
                hintText: 'Search person, notes, ₹amount...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: query.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          _settlementSearchController.clear();
                          expProv.settlementSearchQuery.value = '';
                        },
                      )
                    : null,
                isDense: true,
              ),
            ),
          ),
          SizedBox(
            height: 42,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: SettlementFilter.values.map((opt) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(opt.label),
                    selected: statusFilter == opt,
                    onSelected: (_) => expProv.settlementFilter.value = opt,
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          children: [
                            const SizedBox(height: 40),
                            Icon(
                              Icons.search_off_rounded,
                              size: 56,
                              color: Colors.grey[400],
                            ),
                            const SizedBox(height: 12),
                            Text(
                              'No matching settlements',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  )
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                    itemCount: filtered.length,
                    itemBuilder: (ctx, index) {
                      final s = filtered[index];
          final canVerify = s.receiverId == currentUserId && !s.isVerified;

          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  // Icon
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: s.isVerified
                          ? theme.colorScheme.primaryContainer
                          : theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      s.isVerified
                          ? Icons.verified_rounded
                          : Icons.payment_rounded,
                      color: s.isVerified
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurfaceVariant,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),

                  // Details
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          s.payerId == currentUserId
                              ? 'You marked a payment to ${s.receiver.fullName}'
                              : '${s.payer.fullName} marked a payment to you',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: theme.colorScheme.onSurface,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '₹${s.amount.toStringAsFixed(2)} • ${DateFormat('dd MMM yyyy').format(s.settledAt)}',
                          style: TextStyle(
                            fontSize: 13,
                            color: theme.colorScheme.onSurfaceVariant,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        if (s.notes != null && s.notes!.isNotEmpty)
                          Text(
                            s.notes!,
                            style: TextStyle(
                              fontSize: 12,
                              color: theme.colorScheme.onSurface.withValues(
                                alpha: 0.55,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                  const SizedBox(width: 8),

                  // Verify chip or verified badge
                  if (s.isVerified)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_circle_rounded,
                            size: 14,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Approved',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (canVerify)
                    FilledButton.tonal(
                      onPressed: () async {
                        final success = await expProv.verifySettlement(
                          widget.roomId,
                          s.id,
                        );
                        if (!success && mounted) {
                          Get.snackbar(
                            'Verification failed',
                            expProv.errorMessage ?? 'Failed to verify',
                            snackPosition: SnackPosition.BOTTOM,
                            backgroundColor: Colors.red,
                            colorText: Colors.white,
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
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                      child: const Text(
                        'Approve',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    )
                  else
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer.withValues(
                          alpha: 0.4,
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'Awaiting approval',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
