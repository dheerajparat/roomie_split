import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../controllers/auth_controller.dart';
import '../controllers/room_controller.dart';
import '../controllers/settings_controller.dart';
import '../models/balance.dart';
import '../models/expense.dart';
import '../models/room.dart';

enum AppNotificationType {
  invitation,
  settlement,
  expense,
  reminder,
  sync,
  system,
}

class AppNotification {
  final String id;
  final AppNotificationType type;
  final String title;
  final String body;
  final DateTime createdAt;
  final bool isRead;
  final int? roomId;
  final int? targetId;
  final double? amount;

  const AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.createdAt,
    this.isRead = false,
    this.roomId,
    this.targetId,
    this.amount,
  });

  AppNotification copyWith({bool? isRead}) => AppNotification(
    id: id,
    type: type,
    title: title,
    body: body,
    createdAt: createdAt,
    isRead: isRead ?? this.isRead,
    roomId: roomId,
    targetId: targetId,
    amount: amount,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'type': type.name,
    'title': title,
    'body': body,
    'created_at': createdAt.toIso8601String(),
    'is_read': isRead,
    'room_id': roomId,
    'target_id': targetId,
    'amount': amount,
  };

  factory AppNotification.fromJson(Map<String, dynamic> json) {
    final typeStr = json['type']?.toString() ?? 'sync';
    final type = AppNotificationType.values.firstWhere(
      (v) => v.name == typeStr,
      orElse: () => AppNotificationType.sync,
    );
    return AppNotification(
      id: json['id']?.toString() ?? '',
      type: type,
      title: json['title']?.toString() ?? '',
      body: json['body']?.toString() ?? '',
      createdAt:
          DateTime.tryParse(json['created_at']?.toString() ?? '') ??
          DateTime.now(),
      isRead: json['is_read'] == true,
      roomId: (json['room_id'] as num?)?.toInt(),
      targetId: (json['target_id'] as num?)?.toInt(),
      amount: (json['amount'] as num?)?.toDouble(),
    );
  }
}

class NotificationService extends GetxService {
  NotificationService({this.enablePlatformNotifications = true});

  static const _storageKeyPrefix = 'roomiesplit_notifications_v1';
  static const _notifiedIdsKeyPrefix = 'roomiesplit_notified_ids_v1';
  static const _channelId = 'roomiesplit_alerts';
  static const _channelName = 'RoomieSplit Alerts';
  static const _channelDescription =
      'Notifications for room invitations, expenses, settlements, and bill reminders';

  final bool enablePlatformNotifications;
  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  final RxList<AppNotification> notifications = <AppNotification>[].obs;
  final Set<String> _alreadyPushedIds = <String>{};
  final Set<int> _seededExpenseRooms = <int>{};
  final Set<int> _seenExpenseIds = <int>{};

  bool _initialized = false;
  Future<void>? _initFuture;
  Timer? _pollTimer;

  int get unreadCount => notifications.where((n) => !n.isRead).length;

  @override
  void onInit() {
    super.onInit();
    _initFuture = _init();
  }

  Future<void> _ensureInitialized() => _initFuture ??= _init();

  @override
  void onClose() {
    _pollTimer?.cancel();
    super.onClose();
  }

  Future<void> _init() async {
    await loadSavedNotifications();
    if (enablePlatformNotifications && !kIsWeb) {
      await _initLocalPlugin();
      _startPolling();
    }
  }

  Future<void> _initLocalPlugin() async {
    if (_initialized) return;
    try {
      const androidSettings = AndroidInitializationSettings(
        '@mipmap/ic_launcher',
      );
      const linuxSettings = LinuxInitializationSettings(
        defaultActionName: 'Open RoomieSplit',
      );
      const darwinSettings = DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      );
      const settings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
        macOS: darwinSettings,
        linux: linuxSettings,
      );
      await _plugin.initialize(settings: settings);
      _initialized = true;
      await requestPermissions();
    } catch (e) {
      debugPrint('Local notifications init skipped: $e');
    }
  }

  Future<bool> requestPermissions() async {
    if (!enablePlatformNotifications || kIsWeb) return false;
    try {
      if (defaultTargetPlatform == TargetPlatform.android) {
        final androidImpl = _plugin
            .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin
            >();
        final granted = await androidImpl?.requestNotificationsPermission();
        return granted ?? true;
      }
      return true;
    } catch (e) {
      debugPrint('Notification permission request failed: $e');
      return false;
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(const Duration(seconds: 45), (_) async {
      if (!Get.isRegistered<AuthController>() ||
          !Get.find<AuthController>().isAuthenticated) {
        return;
      }
      if (!Get.isRegistered<RoomController>()) return;
      final roomCtrl = Get.find<RoomController>();
      await Future.wait([
        roomCtrl.fetchPendingInvitations(),
        roomCtrl.fetchPendingSettlementNotifications(),
      ]);
    });
  }

  String _userScope() {
    if (Get.isRegistered<AuthController>()) {
      final id = Get.find<AuthController>().currentUser?.id;
      if (id != null) return 'u_$id';
    }
    return 'guest';
  }

  Future<void> loadSavedNotifications() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final scope = _userScope();
      final raw = prefs.getString('${_storageKeyPrefix}_$scope');
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw) as List<dynamic>;
        notifications.assignAll(
          decoded
              .whereType<Map>()
              .map(
                (e) => AppNotification.fromJson(Map<String, dynamic>.from(e)),
              )
              .take(80),
        );
      } else {
        notifications.clear();
      }
      final notified = prefs.getStringList('${_notifiedIdsKeyPrefix}_$scope');
      _alreadyPushedIds
        ..clear()
        ..addAll(notified ?? const <String>[]);
    } catch (_) {
      // Ignore in widget tests without SharedPreferences channel.
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final scope = _userScope();
      await prefs.setString(
        '${_storageKeyPrefix}_$scope',
        jsonEncode(notifications.take(80).map((e) => e.toJson()).toList()),
      );
      await prefs.setStringList(
        '${_notifiedIdsKeyPrefix}_$scope',
        _alreadyPushedIds.take(200).toList(),
      );
    } catch (_) {}
  }

  bool get _pushEnabled {
    if (!Get.isRegistered<SettingsController>()) return true;
    return Get.find<SettingsController>().pushNotifications.value;
  }

  Future<void> syncFromRoomAlerts({
    required List<RoomInvitation> invitations,
    required List<SettlementNotification> settlements,
    List<SettlementNotification> deniedSettlements = const [],
  }) async {
    for (final inv in invitations) {
      await _recordAlert(
        AppNotification(
          id: 'invite_${inv.membershipId}',
          type: AppNotificationType.invitation,
          title: 'Room invitation: ${inv.roomName}',
          body:
              '${inv.invitedBy.fullName} invited you to join ${inv.roomName}.',
          createdAt: inv.createdAt ?? DateTime.now(),
          roomId: inv.roomId,
          targetId: inv.membershipId,
        ),
      );
    }

    for (final s in settlements) {
      final modeLabel = s.paymentMode == 'ONLINE_UPI'
          ? 'Online UPI'
          : s.paymentMode == 'OFFLINE_CASH'
              ? 'Cash / Offline'
              : 'payment';
      await _recordAlert(
        AppNotification(
          id: 'settle_${s.settlementId}',
          type: AppNotificationType.settlement,
          title: '${s.payer.fullName} paid ₹${s.amount.toStringAsFixed(0)} — Payment received?',
          body:
              '${s.payer.fullName} sent ₹${s.amount.toStringAsFixed(2)} via $modeLabel in ${s.roomName}. Confirm & settle or deny if not received.',
          createdAt: s.settledAt,
          roomId: s.roomId,
          targetId: s.settlementId,
          amount: s.amount,
        ),
      );
    }

    for (final d in deniedSettlements) {
      final recName = d.receiver?.fullName ?? 'Receiver';
      final reasonText =
          (d.deniedReason != null && d.deniedReason!.trim().isNotEmpty)
              ? ' (${d.deniedReason})'
              : '';
      await _recordAlert(
        AppNotification(
          id: 'settle_denied_${d.settlementId}',
          type: AppNotificationType.settlement,
          title: 'Payment denied by $recName',
          body:
              '$recName denied your ₹${d.amount.toStringAsFixed(2)} settlement in ${d.roomName}$reasonText. Please verify & retry.',
          createdAt: d.settledAt,
          roomId: d.roomId,
          targetId: d.settlementId,
          amount: d.amount,
        ),
      );
    }
  }

  Future<void> syncFromExpenses({
    required int roomId,
    required String? roomName,
    required List<Expense> expenses,
    int? currentUserId,
  }) async {
    final synced = expenses.where((e) => !e.isPendingSync && e.id > 0).toList();
    if (!_seededExpenseRooms.contains(roomId)) {
      _seededExpenseRooms.add(roomId);
      _seenExpenseIds.addAll(synced.map((e) => e.id));
      return;
    }

    for (final exp in synced) {
      if (_seenExpenseIds.contains(exp.id)) continue;
      _seenExpenseIds.add(exp.id);
      if (currentUserId != null && exp.paidById == currentUserId) continue;

      await _recordAlert(
        AppNotification(
          id: 'expense_${exp.id}',
          type: AppNotificationType.expense,
          title: 'New expense in ${roomName ?? 'Room'}',
          body:
              '${exp.paidBy.fullName} added ${exp.title} (₹${exp.amount.toStringAsFixed(0)})',
          createdAt: exp.createdAt ?? DateTime.now(),
          roomId: roomId,
          targetId: exp.id,
          amount: exp.amount,
        ),
      );
    }
  }

  Future<void> notifyOfflineSynced(int count) async {
    if (count <= 0) return;
    await _recordAlert(
      AppNotification(
        id: 'sync_${DateTime.now().millisecondsSinceEpoch}',
        type: AppNotificationType.sync,
        title: 'Offline expenses synced',
        body:
            '$count offline ${count == 1 ? 'expense was' : 'expenses were'} uploaded to your room.',
        createdAt: DateTime.now(),
      ),
    );
  }

  Future<void> notifyDueReminder({
    required String reminderId,
    required String title,
    double? amount,
    required DateTime dueDate,
  }) async {
    final dayKey =
        '${dueDate.year}-${dueDate.month.toString().padLeft(2, '0')}-${dueDate.day.toString().padLeft(2, '0')}';
    final amountStr = amount != null ? ' (₹${amount.toStringAsFixed(0)})' : '';
    await _recordAlert(
      AppNotification(
        id: 'rem_${reminderId}_$dayKey',
        type: AppNotificationType.reminder,
        title: 'Bill reminder due: $title',
        body: '$title$amountStr is due today.',
        createdAt: DateTime.now(),
        amount: amount,
      ),
    );
  }

  Future<void> sendTestNotification() async {
    await _recordAlert(
      AppNotification(
        id: 'test_${DateTime.now().millisecondsSinceEpoch}',
        type: AppNotificationType.system,
        title: 'RoomieSplit Notifications Active',
        body:
            'You will receive alerts for room invites, settlements, expenses, and bill reminders.',
        createdAt: DateTime.now(),
      ),
      forceSystemPush: true,
    );
  }

  Future<void> _recordAlert(
    AppNotification item, {
    bool forceSystemPush = false,
  }) async {
    await _ensureInitialized();
    final exists = notifications.any((n) => n.id == item.id);
    if (!exists) {
      notifications.insert(0, item);
      if (notifications.length > 80) {
        notifications.removeRange(80, notifications.length);
      }
      await _persist();
    }

    if ((forceSystemPush || !_alreadyPushedIds.contains(item.id)) &&
        _pushEnabled) {
      _alreadyPushedIds.add(item.id);
      await _persist();
      await _showSystemNotification(item);
    }
  }

  Future<void> _showSystemNotification(AppNotification item) async {
    if (!enablePlatformNotifications || kIsWeb) return;
    if (!_initialized) {
      await _initLocalPlugin();
    }
    try {
      const androidDetails = AndroidNotificationDetails(
        _channelId,
        _channelName,
        channelDescription: _channelDescription,
        importance: Importance.high,
        priority: Priority.high,
        icon: '@mipmap/ic_launcher',
      );
      const linuxDetails = LinuxNotificationDetails();
      const darwinDetails = DarwinNotificationDetails();
      const details = NotificationDetails(
        android: androidDetails,
        iOS: darwinDetails,
        macOS: darwinDetails,
        linux: linuxDetails,
      );
      await _plugin.show(
        id: item.id.hashCode & 0x7fffffff,
        title: item.title,
        body: item.body,
        notificationDetails: details,
        payload: item.id,
      );
    } catch (e) {
      debugPrint('Failed to show local notification: $e');
    }
  }

  Future<void> markRead(String id) async {
    await _ensureInitialized();
    final idx = notifications.indexWhere((n) => n.id == id);
    if (idx != -1 && !notifications[idx].isRead) {
      notifications[idx] = notifications[idx].copyWith(isRead: true);
      await _persist();
    }
  }

  Future<void> markAllRead() async {
    await _ensureInitialized();
    var changed = false;
    for (var i = 0; i < notifications.length; i++) {
      if (!notifications[i].isRead) {
        notifications[i] = notifications[i].copyWith(isRead: true);
        changed = true;
      }
    }
    if (changed) {
      await _persist();
    }
  }

  Future<void> removeNotification(String id) async {
    notifications.removeWhere((n) => n.id == id);
    await _persist();
  }

  Future<void> clearAll() async {
    notifications.clear();
    await _persist();
  }

  void resetSession() {
    _seededExpenseRooms.clear();
    _seenExpenseIds.clear();
    notifications.clear();
    _alreadyPushedIds.clear();
  }
}
