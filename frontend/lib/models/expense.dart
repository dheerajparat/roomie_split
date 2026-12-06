import 'user.dart';

class ExpenseSplit {
  final int id;
  final int userId;
  final User user;
  final double shareAmount;

  ExpenseSplit({
    required this.id,
    required this.userId,
    required this.user,
    required this.shareAmount,
  });

  factory ExpenseSplit.fromJson(Map<String, dynamic> json) {
    return ExpenseSplit(
      id: json['id'],
      userId: json['user_id'],
      user: User.fromJson(json['user']),
      shareAmount: (json['share_amount'] as num).toDouble(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'user': user.toJson(),
      'share_amount': shareAmount,
    };
  }
}

class Expense {
  final int id;
  final int roomId;
  final String title;
  final String? description;
  final double amount;
  final String category;
  final DateTime expenseDate;
  final int paidById;
  final User paidBy;
  final DateTime? createdAt;
  final List<ExpenseSplit> splits;
  final bool isPendingSync;
  final String? localId;
  final String? syncError;

  Expense({
    required this.id,
    required this.roomId,
    required this.title,
    this.description,
    required this.amount,
    required this.category,
    required this.expenseDate,
    required this.paidById,
    required this.paidBy,
    this.createdAt,
    this.splits = const [],
    this.isPendingSync = false,
    this.localId,
    this.syncError,
  });

  factory Expense.fromJson(Map<String, dynamic> json) {
    var rawSplits = json['splits'] as List? ?? [];
    List<ExpenseSplit> splitsList = rawSplits
        .map((s) => ExpenseSplit.fromJson(s))
        .toList();

    return Expense(
      id: json['id'],
      roomId: json['room_id'],
      title: json['title'] ?? '',
      description: json['description'],
      amount: (json['amount'] as num).toDouble(),
      category: json['category'] ?? 'Groceries',
      expenseDate: DateTime.parse(json['expense_date']),
      paidById: json['paid_by_id'],
      paidBy: User.fromJson(json['paid_by']),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'])
          : null,
      splits: splitsList,
      isPendingSync: json['is_pending_sync'] ?? false,
      localId: json['local_id'],
      syncError: json['sync_error'],
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'room_id': roomId,
      'title': title,
      'description': description,
      'amount': amount,
      'category': category,
      'expense_date':
          '${expenseDate.year}-${expenseDate.month.toString().padLeft(2, '0')}-${expenseDate.day.toString().padLeft(2, '0')}',
      'paid_by_id': paidById,
      'paid_by': paidBy.toJson(),
      'created_at': createdAt?.toIso8601String(),
      'splits': splits.map((s) => s.toJson()).toList(),
      'is_pending_sync': isPendingSync,
      'local_id': localId,
      'sync_error': syncError,
    };
  }
}

class PendingExpense {
  final String localId;
  final int roomId;
  final int ownerUserId;
  final String title;
  final double amount;
  final String category;
  final DateTime expenseDate;
  final int? paidById;
  final List<int>? splitUserIds;
  final String? description;
  final DateTime createdAt;
  final String? syncError;
  final User? cachedPayer;
  final List<User> cachedSplitUsers;

  PendingExpense({
    required this.localId,
    required this.roomId,
    required this.ownerUserId,
    required this.title,
    required this.amount,
    required this.category,
    required this.expenseDate,
    this.paidById,
    this.splitUserIds,
    this.description,
    required this.createdAt,
    this.syncError,
    this.cachedPayer,
    this.cachedSplitUsers = const [],
  });

  String get formattedExpenseDate =>
      '${expenseDate.year}-${expenseDate.month.toString().padLeft(2, '0')}-${expenseDate.day.toString().padLeft(2, '0')}';

  Map<String, dynamic> toApiPayload() {
    final data = <String, dynamic>{
      'title': title.trim(),
      'amount': amount,
      'category': category,
      'expense_date': formattedExpenseDate,
    };
    if (paidById != null) data['paid_by_id'] = paidById;
    if (splitUserIds != null && splitUserIds!.isNotEmpty) {
      data['split_user_ids'] = splitUserIds;
    }
    if (description != null && description!.trim().isNotEmpty) {
      data['description'] = description!.trim();
    }
    return data;
  }

  Expense toDisplayExpense({required User fallbackUser}) {
    final payer = cachedPayer ?? fallbackUser;
    final splitUsers = cachedSplitUsers.isNotEmpty
        ? cachedSplitUsers
        : [payer];
    final count = splitUsers.length;
    final baseShare = count > 0
        ? double.parse((amount / count).toStringAsFixed(2))
        : 0.0;
    final diff = count > 0
        ? double.parse((amount - (baseShare * count)).toStringAsFixed(2))
        : 0.0;

    final splits = <ExpenseSplit>[];
    for (var i = 0; i < splitUsers.length; i++) {
      final u = splitUsers[i];
      final share = double.parse(
        (baseShare + (i == 0 ? diff : 0.0)).toStringAsFixed(2),
      );
      splits.add(
        ExpenseSplit(id: -(i + 1), userId: u.id, user: u, shareAmount: share),
      );
    }

    return Expense(
      id: -createdAt.microsecondsSinceEpoch.abs(),
      roomId: roomId,
      title: title,
      description: description,
      amount: amount,
      category: category,
      expenseDate: expenseDate,
      paidById: paidById ?? payer.id,
      paidBy: payer,
      createdAt: createdAt,
      splits: splits,
      isPendingSync: true,
      localId: localId,
      syncError: syncError,
    );
  }

  PendingExpense copyWith({
    String? title,
    double? amount,
    String? category,
    DateTime? expenseDate,
    int? paidById,
    List<int>? splitUserIds,
    String? description,
    String? syncError,
    bool clearSyncError = false,
    User? cachedPayer,
    List<User>? cachedSplitUsers,
  }) {
    return PendingExpense(
      localId: localId,
      roomId: roomId,
      ownerUserId: ownerUserId,
      title: title ?? this.title,
      amount: amount ?? this.amount,
      category: category ?? this.category,
      expenseDate: expenseDate ?? this.expenseDate,
      paidById: paidById ?? this.paidById,
      splitUserIds: splitUserIds ?? this.splitUserIds,
      description: description ?? this.description,
      createdAt: createdAt,
      syncError: clearSyncError ? null : (syncError ?? this.syncError),
      cachedPayer: cachedPayer ?? this.cachedPayer,
      cachedSplitUsers: cachedSplitUsers ?? this.cachedSplitUsers,
    );
  }

  factory PendingExpense.fromJson(Map<String, dynamic> json) {
    final rawSplitIds = json['split_user_ids'] as List?;
    final rawSplitUsers = json['cached_split_users'] as List? ?? [];
    return PendingExpense(
      localId: json['local_id'] as String,
      roomId: json['room_id'] as int,
      ownerUserId: json['owner_user_id'] as int? ?? 0,
      title: json['title'] as String? ?? '',
      amount: (json['amount'] as num).toDouble(),
      category: json['category'] as String? ?? 'Groceries',
      expenseDate: DateTime.parse(json['expense_date'] as String),
      paidById: json['paid_by_id'] as int?,
      splitUserIds: rawSplitIds?.map((e) => e as int).toList(),
      description: json['description'] as String?,
      createdAt: DateTime.parse(json['created_at'] as String),
      syncError: json['sync_error'] as String?,
      cachedPayer: json['cached_payer'] != null
          ? User.fromJson(json['cached_payer'] as Map<String, dynamic>)
          : null,
      cachedSplitUsers: rawSplitUsers
          .map((u) => User.fromJson(u as Map<String, dynamic>))
          .toList(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'local_id': localId,
      'room_id': roomId,
      'owner_user_id': ownerUserId,
      'title': title,
      'amount': amount,
      'category': category,
      'expense_date': formattedExpenseDate,
      'paid_by_id': paidById,
      'split_user_ids': splitUserIds,
      'description': description,
      'created_at': createdAt.toIso8601String(),
      'sync_error': syncError,
      'cached_payer': cachedPayer?.toJson(),
      'cached_split_users': cachedSplitUsers.map((u) => u.toJson()).toList(),
    };
  }
}
