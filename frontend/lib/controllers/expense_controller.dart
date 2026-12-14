import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../core/api_client.dart';
import '../models/balance.dart';
import '../models/expense.dart';
import '../models/expense_filter.dart';
import '../models/user.dart';
import '../services/notification_service.dart';
import '../services/offline_sync_service.dart';
import 'auth_controller.dart';
import 'room_controller.dart';

enum SettlementFilter {
  all('All'),
  pending('Awaiting approval'),
  approved('Approved'),
  denied('Denied');

  final String label;
  const SettlementFilter(this.label);
}

class ExpenseController extends GetxController {
  final RxList<Expense> _expenses = <Expense>[].obs;
  final Rxn<BalanceSummary> _balanceSummary = Rxn<BalanceSummary>();
  final RxList<Settlement> _settlements = <Settlement>[].obs;
  final RxBool _isLoading = false.obs;
  final RxnString _errorMessage = RxnString();
  final RxBool lastSavedOffline = false.obs;
  final RxnInt _currentRoomId = RxnInt();

  // Search & Filter state for expenses
  final Rx<ExpenseFilterState> filterState = const ExpenseFilterState().obs;

  // Search & Filter state for settlements
  final RxString settlementSearchQuery = ''.obs;
  final Rx<SettlementFilter> settlementFilter = SettlementFilter.all.obs;

  bool _isSyncingLock = false;

  List<Expense> get expenses => _expenses.toList();
  BalanceSummary? get balanceSummary => _balanceSummary.value;
  List<Settlement> get settlements => _settlements.toList();
  bool get isLoading => _isLoading.value;
  String? get errorMessage => _errorMessage.value;
  int? get currentRoomId => _currentRoomId.value;

  ApiClient get _api => Get.find<ApiClient>();

  OfflineSyncService get _sync {
    if (Get.isRegistered<OfflineSyncService>()) {
      return Get.find<OfflineSyncService>();
    }
    return Get.put(OfflineSyncService(enablePlatformListeners: false));
  }

  int? get _currentUserId => Get.isRegistered<AuthController>()
      ? Get.find<AuthController>().currentUser?.id
      : null;

  User _fallbackUser(int? paidById) {
    if (Get.isRegistered<AuthController>()) {
      final current = Get.find<AuthController>().currentUser;
      if (current != null && (paidById == null || current.id == paidById)) {
        return current;
      }
    }
    return User(
      id: paidById ?? 0,
      email: '',
      username: 'roommate',
      fullName: 'You',
    );
  }

  User? _resolveRoomUser(int userId) {
    if (Get.isRegistered<RoomController>()) {
      final room = Get.find<RoomController>().currentRoom;
      if (room != null) {
        for (final m in room.memberships) {
          if (m.userId == userId) return m.user;
        }
      }
    }
    if (Get.isRegistered<AuthController>()) {
      final current = Get.find<AuthController>().currentUser;
      if (current != null && current.id == userId) return current;
    }
    return null;
  }

  List<User> _resolveSplitUsers(List<int>? splitUserIds, User payer) {
    if (Get.isRegistered<RoomController>()) {
      final room = Get.find<RoomController>().currentRoom;
      if (room != null) {
        final active = room.memberships
            .where((m) => m.status == 'ACCEPTED')
            .toList();
        if (splitUserIds != null && splitUserIds.isNotEmpty) {
          final idSet = splitUserIds.toSet();
          final matched = active
              .where((m) => idSet.contains(m.userId))
              .map((m) => m.user)
              .toList();
          if (matched.isNotEmpty) return matched;
        } else if (active.isNotEmpty) {
          return active.map((m) => m.user).toList();
        }
      }
    }
    return [payer];
  }

  @override
  void onInit() {
    super.onInit();
    _sync.onBecameOnline = () async {
      await syncPendingExpenses(showFeedback: true);
    };
    _sync.refreshPendingCount(userId: _currentUserId);
  }

  void clearSessionData() {
    _expenses.clear();
    _balanceSummary.value = null;
    _settlements.clear();
    _currentRoomId.value = null;
    clearFilters();
    settlementSearchQuery.value = '';
    settlementFilter.value = SettlementFilter.all;
    update();
  }

  // ──────────────────── SEARCH & FILTER HELPERS ────────────────────

  List<Expense> get filteredExpenses => filterState.value.apply(
    _expenses.toList(),
    currentUserId: _currentUserId,
  );

  double get filteredTotalAmount =>
      filteredExpenses.fold(0.0, (sum, e) => sum + e.amount);

  int get pendingExpensesInCurrentRoom =>
      _expenses.where((e) => e.isPendingSync).length;

  void setSearchQuery(String query) {
    filterState.value = filterState.value.copyWith(searchQuery: query);
  }

  void setCategoryFilter(String? category) {
    if (category == null || category == filterState.value.category) {
      filterState.value = filterState.value.copyWith(clearCategory: true);
    } else {
      filterState.value = filterState.value.copyWith(category: category);
    }
  }

  void setPaidByFilter(int? userId) {
    if (userId == null) {
      filterState.value = filterState.value.copyWith(clearPaidById: true);
    } else {
      filterState.value = filterState.value.copyWith(paidById: userId);
    }
  }

  void setInvolvementFilter(ExpenseInvolvementFilter involvement) {
    filterState.value = filterState.value.copyWith(involvement: involvement);
  }

  void setDatePreset(ExpenseDatePreset preset, {DateTimeRange? customRange}) {
    filterState.value = filterState.value.copyWith(
      datePreset: preset,
      customDateRange: customRange,
      clearCustomDateRange: preset != ExpenseDatePreset.custom,
    );
  }

  void setAmountRange(double? minAmount, double? maxAmount) {
    filterState.value = filterState.value.copyWith(
      minAmount: minAmount,
      clearMinAmount: minAmount == null,
      maxAmount: maxAmount,
      clearMaxAmount: maxAmount == null,
    );
  }

  void setSortOption(ExpenseSortOption sortOption) {
    filterState.value = filterState.value.copyWith(sortOption: sortOption);
  }

  void applyFilterState(ExpenseFilterState next) {
    filterState.value = next;
  }

  void clearFilters() {
    filterState.value = const ExpenseFilterState();
  }

  List<Settlement> get filteredSettlements {
    final q = settlementSearchQuery.value.trim().toLowerCase();
    return _settlements.where((s) {
      switch (settlementFilter.value) {
        case SettlementFilter.all:
          break;
        case SettlementFilter.pending:
          if (!s.isPending) return false;
          break;
        case SettlementFilter.approved:
          if (!s.isApproved) return false;
          break;
        case SettlementFilter.denied:
          if (!s.isDenied) return false;
          break;
      }
      if (q.isNotEmpty) {
        final matchPayer = s.payer.fullName.toLowerCase().contains(q);
        final matchReceiver = s.receiver.fullName.toLowerCase().contains(q);
        final matchNotes = s.notes?.toLowerCase().contains(q) ?? false;
        final matchAmount = s.amount.toStringAsFixed(0).contains(q);
        if (!matchPayer && !matchReceiver && !matchNotes && !matchAmount) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  // ──────────────────── MERGE & FETCH EXPENSES ────────────────────

  Future<List<Expense>> _mergeWithPending(
    int roomId,
    List<Expense> serverOrCached,
  ) async {
    final pending = await _sync.getPendingForRoom(
      roomId,
      userId: _currentUserId,
    );
    final pendingDisplay = pending.reversed
        .map(
          (p) => p.toDisplayExpense(fallbackUser: _fallbackUser(p.paidById)),
        )
        .toList();
    return [...pendingDisplay, ...serverOrCached];
  }

  Future<void> fetchExpenses(int roomId, {String? category}) async {
    _currentRoomId.value = roomId;
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    // Attempt to upload queued offline expenses before fetching fresh data
    final online = await _sync.checkConnectivity();
    if (online) {
      await syncPendingExpenses(roomId: roomId, showFeedback: false);
    }

    try {
      final response = await _api.dio.get(
        '/rooms/$roomId/expenses',
        queryParameters: category != null ? {'category': category} : null,
      );
      final list = response.data as List;
      var serverExpenses = list.map((e) => Expense.fromJson(e)).toList();
      final wasOffline = !_sync.isOnline.value;
      _sync.isOnline.value = true;
      if (wasOffline && _sync.pendingCount.value > 0) {
        final synced = await syncPendingExpenses(
          roomId: roomId,
          showFeedback: false,
        );
        if (synced > 0) {
          final refreshed = await _api.dio.get(
            '/rooms/$roomId/expenses',
            queryParameters: category != null ? {'category': category} : null,
          );
          serverExpenses = (refreshed.data as List)
              .map((e) => Expense.fromJson(e))
              .toList();
        }
      }
      if (category == null) {
        await _sync.cacheExpenses(
          roomId,
          serverExpenses,
          userId: _currentUserId,
        );
        if (Get.isRegistered<NotificationService>()) {
          final roomName = Get.isRegistered<RoomController>()
              ? Get.find<RoomController>().currentRoom?.name
              : null;
          await Get.find<NotificationService>().syncFromExpenses(
            roomId: roomId,
            roomName: roomName,
            expenses: serverExpenses,
            currentUserId: _currentUserId,
          );
        }
      }
      _expenses.value = await _mergeWithPending(roomId, serverExpenses);
      _isLoading.value = false;
      update();
    } catch (e) {
      if (OfflineSyncService.isNetworkError(e)) {
        _sync.markOffline();
        final cached = await _sync.loadCachedExpenses(
          roomId,
          userId: _currentUserId,
        );
        _expenses.value = await _mergeWithPending(roomId, cached);
        _errorMessage.value = null;
      } else {
        _errorMessage.value = _api.getErrorMessage(e);
      }
      _isLoading.value = false;
      update();
    }
  }

  // ──────────────────── ADD / UPDATE / DELETE & OFFLINE QUEUE ────────────────────

  Future<bool> addExpense({
    required int roomId,
    required String title,
    required double amount,
    required String category,
    required DateTime expenseDate,
    int? paidById,
    List<int>? splitUserIds,
    String? description,
  }) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    lastSavedOffline.value = false;
    update();

    final effectivePayerId = paidById ?? _currentUserId;
    final data = <String, dynamic>{
      'title': title.trim(),
      'amount': amount,
      'category': category,
      'expense_date':
          '${expenseDate.year}-${expenseDate.month.toString().padLeft(2, '0')}-${expenseDate.day.toString().padLeft(2, '0')}',
    };
    if (paidById != null) data['paid_by_id'] = paidById;
    if (splitUserIds != null && splitUserIds.isNotEmpty) {
      data['split_user_ids'] = splitUserIds;
    }
    if (description != null && description.trim().isNotEmpty) {
      data['description'] = description.trim();
    }

    final online = await _sync.checkConnectivity();
    if (online) {
      try {
        final response = await _api.dio.post(
          '/rooms/$roomId/expenses',
          data: data,
        );

        _sync.markOnline();
        final newExpense = Expense.fromJson(response.data);
        final firstSyncedIdx = _expenses.indexWhere((e) => !e.isPendingSync);
        if (firstSyncedIdx == -1) {
          _expenses.add(newExpense);
        } else {
          _expenses.insert(firstSyncedIdx, newExpense);
        }
        await _sync.cacheExpenses(
          roomId,
          _expenses.toList(),
          userId: _currentUserId,
        );
        await fetchBalances(roomId);

        _isLoading.value = false;
        update();
        return true;
      } catch (e) {
        if (!OfflineSyncService.isNetworkError(e)) {
          _isLoading.value = false;
          _errorMessage.value = _api.getErrorMessage(e);
          update();
          return false;
        }
        _sync.markOffline();
      }
    }

    // Offline or network unreachable -> queue locally!
    final payerUser =
        (effectivePayerId != null
            ? _resolveRoomUser(effectivePayerId)
            : null) ??
        _fallbackUser(effectivePayerId);
    final splitUsers = _resolveSplitUsers(splitUserIds, payerUser);
    final now = DateTime.now();
    final pending = PendingExpense(
      localId: 'local_${now.microsecondsSinceEpoch}',
      roomId: roomId,
      ownerUserId: _currentUserId ?? payerUser.id,
      title: title.trim(),
      amount: amount,
      category: category,
      expenseDate: expenseDate,
      paidById: effectivePayerId,
      splitUserIds: splitUserIds,
      description: description?.trim().isNotEmpty == true
          ? description!.trim()
          : null,
      createdAt: now,
      cachedPayer: payerUser,
      cachedSplitUsers: splitUsers,
    );

    await _sync.enqueuePendingExpense(pending);
    _expenses.insert(0, pending.toDisplayExpense(fallbackUser: payerUser));
    lastSavedOffline.value = true;
    _isLoading.value = false;
    update();
    return true;
  }

  Future<bool> updatePendingExpense({
    required String localId,
    required String title,
    required double amount,
    required String category,
    required DateTime expenseDate,
    int? paidById,
    List<int>? splitUserIds,
    String? description,
  }) async {
    final items = await _sync.loadPendingExpenses(userId: _currentUserId);
    final idx = items.indexWhere((p) => p.localId == localId);
    if (idx == -1) return false;

    final existing = items[idx];
    final effectivePayerId = paidById ?? existing.paidById ?? _currentUserId;
    final payerUser =
        (effectivePayerId != null
            ? _resolveRoomUser(effectivePayerId)
            : null) ??
        existing.cachedPayer ??
        _fallbackUser(effectivePayerId);
    final splitUsers = _resolveSplitUsers(splitUserIds, payerUser);

    final updated = existing.copyWith(
      title: title.trim(),
      amount: amount,
      category: category,
      expenseDate: expenseDate,
      paidById: effectivePayerId,
      splitUserIds: splitUserIds,
      description: description?.trim().isNotEmpty == true
          ? description!.trim()
          : null,
      clearSyncError: true,
      cachedPayer: payerUser,
      cachedSplitUsers: splitUsers,
    );

    await _sync.updatePendingExpense(updated);
    final displayIdx = _expenses.indexWhere((e) => e.localId == localId);
    if (displayIdx != -1) {
      _expenses[displayIdx] = updated.toDisplayExpense(fallbackUser: payerUser);
    }
    update();
    return true;
  }

  Future<int> syncPendingExpenses({
    int? roomId,
    bool showFeedback = false,
    bool includeFailed = false,
  }) async {
    if (_isSyncingLock) return 0;
    final online = await _sync.checkConnectivity();
    if (!online) return 0;

    _isSyncingLock = true;
    _sync.isSyncing.value = true;

    var syncedCount = 0;
    final affectedRooms = <int>{};

    try {
      final allPending = await _sync.loadPendingExpenses(
        userId: _currentUserId,
      );
      if (allPending.isEmpty) return 0;

      // Chronological upload order
      allPending.sort((a, b) => a.createdAt.compareTo(b.createdAt));

      for (final item in allPending) {
        if (roomId != null && item.roomId != roomId) continue;
        if (!includeFailed && item.syncError != null) continue;

        try {
          await _api.dio.post(
            '/rooms/${item.roomId}/expenses',
            data: item.toApiPayload(),
          );
          _sync.markOnline();
          await _sync.removePendingExpense(
            item.localId,
            userId: _currentUserId,
          );
          syncedCount++;
          affectedRooms.add(item.roomId);
        } catch (e) {
          if (OfflineSyncService.isNetworkError(e)) {
            _sync.markOffline();
            break;
          }
          // Server rejected this specific item (e.g. validation/membership change)
          final errMsg = _api.getErrorMessage(e);
          await _sync.updatePendingExpense(item.copyWith(syncError: errMsg));
        }
      }

      if (syncedCount > 0) {
        _sync.lastSyncMessage.value =
            'Uploaded $syncedCount offline ${syncedCount == 1 ? 'expense' : 'expenses'}';
        if (Get.isRegistered<NotificationService>()) {
          await Get.find<NotificationService>().notifyOfflineSynced(syncedCount);
        }
      }

      final activeRoom = _currentRoomId.value;
      if (activeRoom != null &&
          (affectedRooms.contains(activeRoom) || syncedCount > 0)) {
        try {
          final resp = await _api.dio.get('/rooms/$activeRoom/expenses');
          final serverList = (resp.data as List)
              .map((e) => Expense.fromJson(e))
              .toList();
          await _sync.cacheExpenses(
            activeRoom,
            serverList,
            userId: _currentUserId,
          );
          _expenses.value = await _mergeWithPending(activeRoom, serverList);
          await fetchBalances(activeRoom);
        } catch (_) {
          // Even if reload fails, remove synced local items from memory
          final cached = await _sync.loadCachedExpenses(
            activeRoom,
            userId: _currentUserId,
          );
          _expenses.value = await _mergeWithPending(activeRoom, cached);
        }
      } else if (activeRoom != null) {
        final syncedOnly = _expenses.where((e) => !e.isPendingSync).toList();
        _expenses.value = await _mergeWithPending(activeRoom, syncedOnly);
      }

      if (showFeedback && syncedCount > 0 && Get.overlayContext != null) {
        Get.snackbar(
          'Back online • Synced',
          '$syncedCount offline ${syncedCount == 1 ? 'expense' : 'expenses'} uploaded successfully.',
          snackPosition: SnackPosition.BOTTOM,
        );
      }
      update();
      return syncedCount;
    } finally {
      _isSyncingLock = false;
      _sync.isSyncing.value = false;
    }
  }

  Future<bool> updateExpense({
    required int roomId,
    required int expenseId,
    required String title,
    required double amount,
    required String category,
    required DateTime expenseDate,
    int? paidById,
    List<int>? splitUserIds,
    String? description,
  }) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      final dateStr =
          '${expenseDate.year.toString().padLeft(4, '0')}-${expenseDate.month.toString().padLeft(2, '0')}-${expenseDate.day.toString().padLeft(2, '0')}';

      final data = <String, dynamic>{
        'title': title.trim(),
        'amount': amount,
        'category': category,
        'expense_date': dateStr,
        'description': description?.trim().isNotEmpty == true
            ? description!.trim()
            : '',
      };
      if (paidById != null) {
        data['paid_by_id'] = paidById;
      }
      data['split_user_ids'] = splitUserIds ?? const <int>[];

      final response = await _api.dio.put(
        '/rooms/$roomId/expenses/$expenseId',
        data: data,
      );
      _sync.markOnline();
      final updatedExpense = Expense.fromJson(response.data);
      final idx = _expenses.indexWhere((e) => e.id == expenseId);
      if (idx != -1) {
        _expenses[idx] = updatedExpense;
      }
      await _sync.cacheExpenses(
        roomId,
        _expenses.where((e) => !e.isPendingSync).toList(),
        userId: _currentUserId,
      );
      await fetchBalances(roomId);
      _isLoading.value = false;
      update();
      return true;
    } catch (e) {
      _isLoading.value = false;
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> deleteExpense(
    int roomId,
    int expenseId, {
    String? localId,
  }) async {
    if (localId != null || expenseId < 0) {
      if (localId != null) {
        await _sync.removePendingExpense(localId, userId: _currentUserId);
        _expenses.removeWhere((e) => e.localId == localId);
      } else {
        _expenses.removeWhere((e) => e.id == expenseId);
      }
      update();
      return true;
    }

    try {
      await _api.dio.delete('/rooms/$roomId/expenses/$expenseId');
      _expenses.removeWhere((e) => e.id == expenseId);
      await _sync.cacheExpenses(
        roomId,
        _expenses.toList(),
        userId: _currentUserId,
      );
      await fetchBalances(roomId);
      update();
      return true;
    } catch (e) {
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  // ──────────────────── BALANCES & SETTLEMENTS ────────────────────

  Future<void> fetchBalances(int roomId) async {
    try {
      final response = await _api.dio.get('/rooms/$roomId/balances');
      final summary = BalanceSummary.fromJson(response.data);
      _balanceSummary.value = summary;
      await _sync.cacheBalanceSummary(roomId, summary, userId: _currentUserId);
      update();
    } catch (e) {
      if (OfflineSyncService.isNetworkError(e)) {
        _sync.markOffline();
        final cached = await _sync.loadCachedBalanceSummary(
          roomId,
          userId: _currentUserId,
        );
        if (cached != null) {
          _balanceSummary.value = cached;
          update();
          return;
        }
      }
      _errorMessage.value = _api.getErrorMessage(e);
      update();
    }
  }

  Future<bool> recordSettlement({
    required int roomId,
    required int receiverId,
    required double amount,
    String? notes,
    String? paymentMode,
  }) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      await _api.dio.post(
        '/rooms/$roomId/settle',
        data: {
          'receiver_id': receiverId,
          'amount': amount,
          'notes': notes ?? 'Debt settlement',
          if (paymentMode != null) 'payment_mode': paymentMode,
        },
      );
      await Future.wait([fetchBalances(roomId), fetchSettlements(roomId)]);
      _isLoading.value = false;
      update();
      return true;
    } catch (e) {
      _isLoading.value = false;
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<void> fetchSettlements(int roomId) async {
    try {
      final response = await _api.dio.get('/rooms/$roomId/settlements');
      final list = response.data as List;
      final fetched = list.map((s) => Settlement.fromJson(s)).toList();
      _settlements.value = fetched;
      await _sync.cacheSettlements(roomId, fetched, userId: _currentUserId);
      update();
    } catch (e) {
      if (OfflineSyncService.isNetworkError(e)) {
        _sync.markOffline();
        final cached = await _sync.loadCachedSettlements(
          roomId,
          userId: _currentUserId,
        );
        if (cached.isNotEmpty) {
          _settlements.value = cached;
          update();
          return;
        }
      }
      _errorMessage.value = _api.getErrorMessage(e);
      update();
    }
  }

  Future<bool> verifySettlement(int roomId, int settlementId) async {
    try {
      await _api.dio.post('/rooms/$roomId/settlements/$settlementId/verify');
      await Future.wait([
        fetchBalances(roomId),
        fetchSettlements(roomId),
        if (Get.isRegistered<RoomController>())
          Get.find<RoomController>().fetchPendingSettlementNotifications(),
      ]);
      update();
      return true;
    } catch (e) {
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> denySettlement(
    int roomId,
    int settlementId, {
    String? reason,
  }) async {
    try {
      await _api.dio.post(
        '/rooms/$roomId/settlements/$settlementId/deny',
        data: {'reason': reason ?? 'Payment not received'},
      );
      await Future.wait([
        fetchBalances(roomId),
        fetchSettlements(roomId),
        if (Get.isRegistered<RoomController>())
          Get.find<RoomController>().fetchPendingSettlementNotifications(),
      ]);
      update();
      return true;
    } catch (e) {
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }
}
