import 'package:get/get.dart';

import '../controllers/expense_controller.dart';
import '../controllers/room_controller.dart';

class ExpenseInsightsController extends GetxController {
  final selectedRoomId = RxnInt();
  final isLoading = false.obs;
  final errorMessage = RxnString();

  RoomController get _rooms => Get.find<RoomController>();
  ExpenseController get _expenses => Get.find<ExpenseController>();

  List<dynamic> get rooms => _rooms.rooms;

  List<dynamic> get expenses => _expenses.expenses;

  double get totalAmount =>
      expenses.fold<double>(0, (total, expense) => total + expense.amount);

  double get averageAmount =>
      expenses.isEmpty ? 0 : totalAmount / expenses.length;

  Map<String, double> get categoryTotals {
    final totals = <String, double>{};
    for (final expense in expenses) {
      totals.update(
        expense.category,
        (value) => value + expense.amount,
        ifAbsent: () => expense.amount,
      );
    }
    return totals;
  }

  @override
  void onReady() {
    super.onReady();
    if (rooms.isNotEmpty) {
      final preferredId = _rooms.currentRoom?.id ?? rooms.first.id as int;
      selectRoom(preferredId);
    }
  }

  Future<void> selectRoom(int? roomId) async {
    selectedRoomId.value = roomId;
    if (roomId == null) return;

    isLoading.value = true;
    errorMessage.value = null;
    await Future.wait([
      _expenses.fetchExpenses(roomId),
      _expenses.fetchBalances(roomId),
    ]);
    isLoading.value = false;
    errorMessage.value = _expenses.errorMessage;
  }
}
