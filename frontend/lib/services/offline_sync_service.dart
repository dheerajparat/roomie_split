import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/auth_controller.dart';
import '../models/balance.dart';
import '../models/expense.dart';
import '../models/room.dart';

class OfflineSyncService extends GetxService with WidgetsBindingObserver {
  OfflineSyncService({
    Connectivity? connectivity,
    this.enablePlatformListeners = true,
  }) : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;
  final bool enablePlatformListeners;

  final RxBool isOnline = true.obs;
  final RxBool isSyncing = false.obs;
  final RxInt pendingCount = 0.obs;
  final RxnString lastSyncMessage = RxnString();

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  Future<void> Function()? onBecameOnline;

  @override
  void onInit() {
    super.onInit();
    if (enablePlatformListeners) {
      WidgetsBinding.instance.addObserver(this);
      _initConnectivity();
      refreshPendingCount();
    }
  }

  @override
  void onClose() {
    _connectivitySub?.cancel();
    if (enablePlatformListeners) {
      WidgetsBinding.instance.removeObserver(this);
    }
    super.onClose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      checkAndTriggerSync();
    }
  }

  Future<void> _initConnectivity() async {
    await checkConnectivity();
    try {
      _connectivitySub = _connectivity.onConnectivityChanged.listen((results) {
        final wasOffline = !isOnline.value;
        final nowOnline = _hasConnection(results);
        isOnline.value = nowOnline;
        if (nowOnline && (wasOffline || pendingCount.value > 0)) {
          onBecameOnline?.call();
        }
      });
    } catch (_) {
      // Ignore on unsupported platforms or test bindings.
    }
  }

  bool _hasConnection(List<ConnectivityResult> results) {
    if (results.isEmpty) return false;
    return results.any((r) => r != ConnectivityResult.none);
  }

  Future<bool> checkConnectivity() async {
    if (!enablePlatformListeners) return isOnline.value;
    try {
      final results = await _connectivity.checkConnectivity();
      final online = _hasConnection(results);
      isOnline.value = online;
      return online;
    } catch (_) {
      return isOnline.value;
    }
  }

  Future<void> checkAndTriggerSync() async {
    final online = await checkConnectivity();
    if (online && pendingCount.value > 0) {
      await onBecameOnline?.call();
    }
  }

  void markOffline() {
    isOnline.value = false;
  }

  void markOnline() {
    final wasOffline = !isOnline.value;
    isOnline.value = true;
    if (wasOffline && pendingCount.value > 0) {
      onBecameOnline?.call();
    }
  }

  static bool isNetworkError(dynamic error) {
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionError:
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return true;
        case DioExceptionType.unknown:
          return error.response == null;
        case DioExceptionType.badResponse:
        case DioExceptionType.cancel:
        case DioExceptionType.badCertificate:
        case DioExceptionType.transformTimeout:
          return false;
      }
    }
    return false;
  }

  String _scope({int? userId}) {
    if (userId != null && userId > 0) return 'u_$userId';
    if (Get.isRegistered<AuthController>()) {
      final authUser = Get.find<AuthController>().currentUser;
      if (authUser != null) return 'u_${authUser.id}';
    }
    return 'default';
  }

  String _pendingKey({int? userId}) =>
      'offline_pending_expenses_${_scope(userId: userId)}';

  String _roomsCacheKey({int? userId}) =>
      'cache_rooms_${_scope(userId: userId)}';

  String _roomDetailCacheKey(int roomId, {int? userId}) =>
      'cache_room_${roomId}_${_scope(userId: userId)}';

  String _expensesCacheKey(int roomId, {int? userId}) =>
      'cache_expenses_${roomId}_${_scope(userId: userId)}';

  String _balancesCacheKey(int roomId, {int? userId}) =>
      'cache_balances_${roomId}_${_scope(userId: userId)}';

  String _settlementsCacheKey(int roomId, {int? userId}) =>
      'cache_settlements_${roomId}_${_scope(userId: userId)}';

  // ──────────────────── PENDING OFFLINE EXPENSES QUEUE ────────────────────

  Future<List<PendingExpense>> loadPendingExpenses({int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_pendingKey(userId: userId));
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .map((e) => PendingExpense.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> savePendingExpenses(
    List<PendingExpense> items, {
    int? userId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(items.map((e) => e.toJson()).toList());
    await prefs.setString(_pendingKey(userId: userId), encoded);
    pendingCount.value = items.length;
  }

  Future<void> enqueuePendingExpense(PendingExpense item) async {
    final items = await loadPendingExpenses(userId: item.ownerUserId);
    items.add(item);
    await savePendingExpenses(items, userId: item.ownerUserId);
  }

  Future<void> updatePendingExpense(PendingExpense updated) async {
    final items = await loadPendingExpenses(userId: updated.ownerUserId);
    final idx = items.indexWhere((e) => e.localId == updated.localId);
    if (idx != -1) {
      items[idx] = updated;
      await savePendingExpenses(items, userId: updated.ownerUserId);
    }
  }

  Future<void> removePendingExpense(String localId, {int? userId}) async {
    final items = await loadPendingExpenses(userId: userId);
    items.removeWhere((e) => e.localId == localId);
    await savePendingExpenses(items, userId: userId);
  }

  Future<List<PendingExpense>> getPendingForRoom(
    int roomId, {
    int? userId,
  }) async {
    final items = await loadPendingExpenses(userId: userId);
    return items.where((e) => e.roomId == roomId).toList();
  }

  Future<void> refreshPendingCount({int? userId}) async {
    final items = await loadPendingExpenses(userId: userId);
    pendingCount.value = items.length;
  }

  // ──────────────────── LOCAL READ CACHE ────────────────────

  Future<void> cacheRooms(List<Room> rooms, {int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _roomsCacheKey(userId: userId),
      jsonEncode(rooms.map((r) => r.toJson()).toList()),
    );
  }

  Future<List<Room>> loadCachedRooms({int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_roomsCacheKey(userId: userId));
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list.map((r) => Room.fromJson(r as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> cacheRoomDetails(Room room, {int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _roomDetailCacheKey(room.id, userId: userId),
      jsonEncode(room.toJson()),
    );
  }

  Future<Room?> loadCachedRoomDetails(int roomId, {int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_roomDetailCacheKey(roomId, userId: userId));
    if (raw == null || raw.isEmpty) return null;
    try {
      return Room.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheExpenses(
    int roomId,
    List<Expense> expenses, {
    int? userId,
  }) async {
    final syncedOnly = expenses.where((e) => !e.isPendingSync).toList();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _expensesCacheKey(roomId, userId: userId),
      jsonEncode(syncedOnly.map((e) => e.toJson()).toList()),
    );
  }

  Future<List<Expense>> loadCachedExpenses(int roomId, {int? userId}) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_expensesCacheKey(roomId, userId: userId));
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((e) => Expense.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> cacheBalanceSummary(
    int roomId,
    BalanceSummary summary, {
    int? userId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _balancesCacheKey(roomId, userId: userId),
      jsonEncode(summary.toJson()),
    );
  }

  Future<BalanceSummary?> loadCachedBalanceSummary(
    int roomId, {
    int? userId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_balancesCacheKey(roomId, userId: userId));
    if (raw == null || raw.isEmpty) return null;
    try {
      return BalanceSummary.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> cacheSettlements(
    int roomId,
    List<Settlement> settlements, {
    int? userId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _settlementsCacheKey(roomId, userId: userId),
      jsonEncode(settlements.map((s) => s.toJson()).toList()),
    );
  }

  Future<List<Settlement>> loadCachedSettlements(
    int roomId, {
    int? userId,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_settlementsCacheKey(roomId, userId: userId));
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((s) => Settlement.fromJson(s as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }
}
