import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../core/api_client.dart';
import '../models/balance.dart';
import '../models/room.dart';
import '../models/user.dart';
import '../services/notification_service.dart';
import '../services/offline_sync_service.dart';

enum RoomSortOption {
  recent('Recent'),
  nameAZ('Name (A-Z)'),
  mostMembers('Most members');

  final String label;
  const RoomSortOption(this.label);
}

class RoomController extends GetxController {
  final RxList<Room> _rooms = <Room>[].obs;
  final RxList<RoomInvitation> _pendingInvitations = <RoomInvitation>[].obs;
  final RxList<SettlementNotification> _pendingSettlementNotifications =
      <SettlementNotification>[].obs;
  final Rxn<Room> _currentRoom = Rxn<Room>();
  final RxBool _isLoading = false.obs;
  final RxnString _errorMessage = RxnString();

  // Room search & filter state
  final RxString searchQuery = ''.obs;
  final RxBool onlyCreatedByMe = false.obs;
  final Rx<RoomSortOption> sortOption = RoomSortOption.recent.obs;

  List<Room> get rooms => _rooms.toList();
  List<RoomInvitation> get pendingInvitations => _pendingInvitations.toList();
  List<SettlementNotification> get pendingSettlementNotifications =>
      _pendingSettlementNotifications.toList();
  Room? get currentRoom => _currentRoom.value;
  bool get isLoading => _isLoading.value;
  String? get errorMessage => _errorMessage.value;

  ApiClient get _api => Get.find<ApiClient>();
  OfflineSyncService get _sync {
    if (Get.isRegistered<OfflineSyncService>()) {
      return Get.find<OfflineSyncService>();
    }
    return Get.put(OfflineSyncService(enablePlatformListeners: false));
  }

  void clearSessionData() {
    _rooms.clear();
    _pendingInvitations.clear();
    _pendingSettlementNotifications.clear();
    _currentRoom.value = null;
    searchQuery.value = '';
    onlyCreatedByMe.value = false;
    sortOption.value = RoomSortOption.recent;
    _errorMessage.value = null;
    update();
  }

  List<Room> filteredRooms({int? currentUserId}) {
    final q = searchQuery.value.trim().toLowerCase();
    final list = _rooms.where((r) {
      if (onlyCreatedByMe.value &&
          currentUserId != null &&
          r.createdById != currentUserId) {
        return false;
      }
      if (q.isNotEmpty) {
        final matchName = r.name.toLowerCase().contains(q);
        final matchDesc = r.description?.toLowerCase().contains(q) ?? false;
        final matchCode = r.roomCode?.toLowerCase().contains(q) ?? false;
        if (!matchName && !matchDesc && !matchCode) {
          return false;
        }
      }
      return true;
    }).toList();

    switch (sortOption.value) {
      case RoomSortOption.recent:
        break;
      case RoomSortOption.nameAZ:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case RoomSortOption.mostMembers:
        list.sort((a, b) => b.totalMembers.compareTo(a.totalMembers));
        break;
    }
    return list;
  }

  Future<void> fetchRooms() async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      final response = await _api.dio.get('/rooms');
      final list = response.data as List;
      final fetched = list.map((r) => Room.fromJson(r)).toList();
      _rooms.value = fetched;
      _sync.markOnline();
      await _sync.cacheRooms(fetched);
      _isLoading.value = false;
      update();
    } catch (e) {
      if (OfflineSyncService.isNetworkError(e)) {
        _sync.markOffline();
        final cached = await _sync.loadCachedRooms();
        if (cached.isNotEmpty) {
          _rooms.value = cached;
          _errorMessage.value = null;
        } else {
          _errorMessage.value = _api.getErrorMessage(e);
        }
      } else {
        _errorMessage.value = _api.getErrorMessage(e);
      }
      _isLoading.value = false;
      update();
    }
  }

  Future<void> fetchPendingInvitations() async {
    try {
      final response = await _api.dio.get('/rooms/invitations/pending');
      final list = response.data as List;
      _pendingInvitations.value = list
          .map((inv) => RoomInvitation.fromJson(inv))
          .toList();
      if (Get.isRegistered<NotificationService>()) {
        await Get.find<NotificationService>().syncFromRoomAlerts(
          invitations: _pendingInvitations,
          settlements: _pendingSettlementNotifications,
        );
      }
      update();
    } catch (e) {
      debugPrint('Error fetching pending invites: $e');
    }
  }

  Future<void> fetchPendingSettlementNotifications() async {
    try {
      final response = await _api.dio.get('/rooms/settlements/pending');
      final list = response.data as List;
      _pendingSettlementNotifications.value = list
          .map((item) => SettlementNotification.fromJson(item))
          .toList();

      var deniedList = <SettlementNotification>[];
      try {
        final deniedResp = await _api.dio.get('/rooms/settlements/denied');
        final rawDenied = deniedResp.data as List? ?? const [];
        deniedList = rawDenied
            .map((item) => SettlementNotification.fromJson(item))
            .toList();
      } catch (_) {
        // Older backends without /denied still work gracefully.
      }

      if (Get.isRegistered<NotificationService>()) {
        await Get.find<NotificationService>().syncFromRoomAlerts(
          invitations: _pendingInvitations,
          settlements: _pendingSettlementNotifications,
          deniedSettlements: deniedList,
        );
      }
      update();
    } catch (e) {
      debugPrint('Error fetching settlement notifications: $e');
    }
  }

  Future<bool> approveSettlement(int roomId, int settlementId) async {
    try {
      await _api.dio.post('/rooms/$roomId/settlements/$settlementId/verify');
      _pendingSettlementNotifications.removeWhere(
        (item) => item.settlementId == settlementId,
      );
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
      _pendingSettlementNotifications.removeWhere(
        (item) => item.settlementId == settlementId,
      );
      update();
      return true;
    } catch (e) {
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> createRoom(String name, String? description) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      final response = await _api.dio.post(
        '/rooms',
        data: {'name': name.trim(), 'description': description?.trim()},
      );
      final newRoom = Room.fromJson(response.data);
      _rooms.insert(0, newRoom);
      _currentRoom.value = newRoom;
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

  Future<bool> fetchRoomDetails(int roomId) async {
    try {
      final response = await _api.dio.get('/rooms/$roomId');
      final room = Room.fromJson(response.data);
      _currentRoom.value = room;
      _sync.markOnline();
      await _sync.cacheRoomDetails(room);
      update();
      return true;
    } catch (e) {
      if (OfflineSyncService.isNetworkError(e)) {
        _sync.markOffline();
        final cached = await _sync.loadCachedRoomDetails(roomId);
        if (cached != null) {
          _currentRoom.value = cached;
          _errorMessage.value = null;
          update();
          return true;
        }
      }
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> inviteUser(int roomId, String usernameOrEmail) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();

    try {
      await _api.dio.post(
        '/rooms/$roomId/invite',
        data: {'username_or_email': usernameOrEmail.trim()},
      );
      await fetchRoomDetails(roomId);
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

  Future<bool> respondToInvitation(int membershipId, String action) async {
    try {
      await _api.dio.post(
        '/rooms/invitations/$membershipId/respond',
        data: {'action': action},
      );
      _pendingInvitations.removeWhere(
        (inv) => inv.membershipId == membershipId,
      );
      await fetchRooms();
      update();
      return true;
    } catch (e) {
      _errorMessage.value = _api.getErrorMessage(e);
      update();
      return false;
    }
  }

  Future<bool> deleteRoom(int roomId) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();
    try {
      await _api.dio.delete('/rooms/$roomId');
      _rooms.removeWhere((r) => r.id == roomId);
      if (_currentRoom.value?.id == roomId) _currentRoom.value = null;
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

  Future<List<User>> searchUsers(String query) async {
    final trimmed = query.trim();
    if (trimmed.length < 2) return [];
    try {
      final response = await _api.dio.get(
        '/auth/users/search',
        queryParameters: {'q': trimmed},
      );
      final list = response.data as List;
      return list.map((u) => User.fromJson(u as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('Error searching users: $e');
      return [];
    }
  }

  Future<bool> removeRoommate(int roomId, int userId, {bool isSelf = false}) async {
    _isLoading.value = true;
    _errorMessage.value = null;
    update();
    try {
      await _api.dio.delete('/rooms/$roomId/members/$userId');
      if (isSelf) {
        _rooms.removeWhere((r) => r.id == roomId);
        if (_currentRoom.value?.id == roomId) _currentRoom.value = null;
      } else {
        await Future.wait([fetchRoomDetails(roomId), fetchRooms()]);
      }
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
}
