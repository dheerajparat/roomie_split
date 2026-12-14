import 'user.dart';

class RoomMembership {
  final int id;
  final int userId;
  final User user;
  final String status;
  final DateTime? createdAt;
  final DateTime? respondedAt;

  RoomMembership({
    required this.id,
    required this.userId,
    required this.user,
    required this.status,
    this.createdAt,
    this.respondedAt,
  });

  factory RoomMembership.fromJson(Map<String, dynamic> json) {
    return RoomMembership(
      id: json['id'],
      userId: json['user_id'],
      user: User.fromJson(json['user']),
      status: json['status'] ?? 'PENDING',
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'])
          : null,
      respondedAt: json['responded_at'] != null
          ? DateTime.tryParse(json['responded_at'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'user': user.toJson(),
      'status': status,
      'created_at': createdAt?.toIso8601String(),
      'responded_at': respondedAt?.toIso8601String(),
    };
  }
}

class Room {
  final int id;
  final String name;
  final String? description;
  final String? roomCode;
  final int createdById;
  final DateTime? createdAt;
  final int totalMembers;
  final String? myStatus;
  final double? monthlyBudget;
  final Map<String, double> categoryBudgets;
  final List<RoomMembership> memberships;

  Room({
    required this.id,
    required this.name,
    this.description,
    this.roomCode,
    required this.createdById,
    this.createdAt,
    this.totalMembers = 0,
    this.myStatus,
    this.monthlyBudget,
    this.categoryBudgets = const {},
    this.memberships = const [],
  });

  factory Room.fromJson(Map<String, dynamic> json) {
    var rawMemberships = json['memberships'] as List? ?? [];
    List<RoomMembership> membersList = rawMemberships
        .map((m) => RoomMembership.fromJson(m))
        .toList();
    final rawCatBudgets = json['category_budgets'];
    final catBudgets = <String, double>{};
    if (rawCatBudgets is Map) {
      rawCatBudgets.forEach((key, value) {
        final v = value is num
            ? value.toDouble()
            : double.tryParse('${value ?? ''}');
        if (v != null && v >= 0) {
          catBudgets[key.toString()] = v;
        }
      });
    }

    return Room(
      id: json['id'],
      name: json['name'],
      description: json['description'],
      roomCode: json['room_code'],
      createdById: json['created_by_id'] ?? 0,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'])
          : null,
      totalMembers: json['total_members'] ?? membersList.length,
      myStatus: json['my_status'],
      monthlyBudget: json['monthly_budget'] is num
          ? (json['monthly_budget'] as num).toDouble()
          : double.tryParse('${json['monthly_budget'] ?? ''}'),
      categoryBudgets: catBudgets,
      memberships: membersList,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'description': description,
      'room_code': roomCode,
      'created_by_id': createdById,
      'created_at': createdAt?.toIso8601String(),
      'total_members': totalMembers,
      'my_status': myStatus,
      'monthly_budget': monthlyBudget,
      'category_budgets': categoryBudgets,
      'memberships': memberships.map((m) => m.toJson()).toList(),
    };
  }
}

class RoomInvitation {
  final int membershipId;
  final int roomId;
  final String roomName;
  final String? roomDescription;
  final User invitedBy;
  final DateTime? createdAt;

  RoomInvitation({
    required this.membershipId,
    required this.roomId,
    required this.roomName,
    this.roomDescription,
    required this.invitedBy,
    this.createdAt,
  });

  factory RoomInvitation.fromJson(Map<String, dynamic> json) {
    return RoomInvitation(
      membershipId: json['membership_id'],
      roomId: json['room_id'],
      roomName: json['room_name'] ?? '',
      roomDescription: json['room_description'],
      invitedBy: User.fromJson(json['invited_by']),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'])
          : null,
    );
  }
}
