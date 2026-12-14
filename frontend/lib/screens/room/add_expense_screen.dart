import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../../core/constants.dart';
import '../../controllers/auth_controller.dart';
import '../../controllers/room_controller.dart';
import '../../controllers/expense_controller.dart';
import '../../models/expense.dart';
import '../../services/offline_sync_service.dart';
import '../../widgets/animated_ui.dart';
import '../../widgets/smart_share_expense_dialog.dart';

class AddExpenseScreen extends StatefulWidget {
  final int roomId;
  final Expense? initialExpense;
  final bool isEditingPending;
  final bool isEditingSynced;

  const AddExpenseScreen({
    super.key,
    required this.roomId,
    this.initialExpense,
    this.isEditingPending = false,
    this.isEditingSynced = false,
  });

  bool get isEditing => isEditingPending || isEditingSynced;

  @override
  State<AddExpenseScreen> createState() => _AddExpenseScreenState();
}

class _AddExpenseScreenState extends State<AddExpenseScreen> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _descController = TextEditingController();

  final RxString _selectedCategory = 'Groceries'.obs;
  final Rx<DateTime> _selectedDate = DateTime.now().obs;
  final RxnInt _selectedPayerId = RxnInt();
  final RxBool _isSubmitting = false.obs;
  final RxString _amountText = ''.obs;

  // Split options
  final RxBool _splitAll = true.obs;
  final RxSet<int> _selectedSplitUserIds = <int>{}.obs;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialExpense;
    if (initial != null) {
      _titleController.text = initial.title;
      _amountController.text = initial.amount.toStringAsFixed(
        initial.amount.truncateToDouble() == initial.amount ? 0 : 2,
      );
      _amountText.value = _amountController.text;
      _descController.text = initial.description ?? '';
      _selectedCategory.value = initial.category;
      if (widget.isEditing) {
        _selectedDate.value = initial.expenseDate;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      final auth = Get.find<AuthController>();
      final roomProv = Get.find<RoomController>();
      final room = roomProv.currentRoom;

      _selectedPayerId.value = initial?.paidById ?? auth.currentUser?.id;
      if (room != null) {
        final activeMembers = room.memberships
            .where((m) => m.status == 'ACCEPTED')
            .toList();
        if (initial != null && initial.splits.isNotEmpty) {
          final activeIds = activeMembers.map((m) => m.userId).toSet();
          final initialIds = initial.splits
              .map((s) => s.userId)
              .where((id) => activeIds.contains(id))
              .toSet();
          if (initialIds.isNotEmpty && initialIds.length < activeIds.length) {
            _splitAll.value = false;
            _selectedSplitUserIds.assignAll(initialIds);
            return;
          }
        }
        for (var m in activeMembers) {
          _selectedSplitUserIds.add(m.userId);
        }
      }
    });
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate.value,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null) {
      _selectedDate.value = picked;
    }
  }

  void _submit() async {
    if (_isSubmitting.value) return;
    if (!_formKey.currentState!.validate()) return;

    final amount = double.tryParse(_amountController.text);
    if (amount == null || amount <= 0) {
      Get.snackbar(
        'Invalid amount',
        'Please enter a valid amount',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.redAccent,
        colorText: Colors.white,
      );
      return;
    }

    if (!_splitAll.value && _selectedSplitUserIds.isEmpty) {
      Get.snackbar(
        'Select roommate',
        'Please select at least one roommate to split with',
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.redAccent,
        colorText: Colors.white,
      );
      return;
    }

    _isSubmitting.value = true;

    final expProv = Get.find<ExpenseController>();

    final bool success;
    if (widget.isEditingPending && widget.initialExpense?.localId != null) {
      success = await expProv.updatePendingExpense(
        localId: widget.initialExpense!.localId!,
        title: _titleController.text,
        amount: amount,
        category: _selectedCategory.value,
        expenseDate: _selectedDate.value,
        paidById: _selectedPayerId.value,
        splitUserIds: _splitAll.value ? null : _selectedSplitUserIds.toList(),
        description: _descController.text,
      );
    } else if (widget.isEditingSynced && widget.initialExpense != null) {
      success = await expProv.updateExpense(
        roomId: widget.roomId,
        expenseId: widget.initialExpense!.id,
        title: _titleController.text,
        amount: amount,
        category: _selectedCategory.value,
        expenseDate: _selectedDate.value,
        paidById: _selectedPayerId.value,
        splitUserIds: _splitAll.value ? null : _selectedSplitUserIds.toList(),
        description: _descController.text,
      );
    } else {
      success = await expProv.addExpense(
        roomId: widget.roomId,
        title: _titleController.text,
        amount: amount,
        category: _selectedCategory.value,
        expenseDate: _selectedDate.value,
        paidById: _selectedPayerId.value,
        splitUserIds: _splitAll.value ? null : _selectedSplitUserIds.toList(),
        description: _descController.text,
      );
    }

    if (!mounted) return;

    if (success) {
      final savedOffline = expProv.lastSavedOffline.value;
      Get.back(result: true);
      if (widget.isEditingPending) {
        Get.snackbar(
          'Offline expense updated',
          'Changes saved locally.',
          snackPosition: SnackPosition.BOTTOM,
        );
      } else if (widget.isEditingSynced) {
        Get.snackbar(
          'Expense updated',
          'Changes and splits saved.',
          snackPosition: SnackPosition.BOTTOM,
        );
      } else if (savedOffline) {
        Get.snackbar(
          'Saved offline',
          'No internet connection. It will auto-upload when you are back online.',
          snackPosition: SnackPosition.BOTTOM,
          duration: const Duration(seconds: 4),
        );
      }
      return;
    }

    _isSubmitting.value = false;

    if (expProv.errorMessage != null) {
      Get.snackbar(
        'Could not save expense',
        expProv.errorMessage!,
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.redAccent,
        colorText: Colors.white,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final roomProv = Get.find<RoomController>();
      final room = roomProv.currentRoom;
      final activeMembers =
          room?.memberships.where((m) => m.status == 'ACCEPTED').toList() ?? [];
      final theme = Theme.of(context);

      // Calculate live share preview
      final double enteredAmount = double.tryParse(_amountText.value) ?? 0.0;
      final int splitCount = _splitAll.value
          ? activeMembers.length
          : _selectedSplitUserIds.length;
      final double perPersonShare = (splitCount > 0 && enteredAmount > 0)
          ? (enteredAmount / splitCount)
          : 0.0;

      final isOffline =
          Get.isRegistered<OfflineSyncService>() &&
          !Get.find<OfflineSyncService>().isOnline.value;

      return Scaffold(
        appBar: AppBar(
          title: Text(
            widget.isEditingPending
                ? 'Edit Offline Expense'
                : widget.isEditingSynced
                ? 'Edit Expense'
                : 'Add Expense',
          ),
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20.0),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 650),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!widget.isEditing) ...[
                      StaggeredEntrance(
                        index: 0,
                        child: AnimatedTapScale(
                          child: Card(
                            color: theme.colorScheme.primaryContainer
                                .withValues(alpha: 0.7),
                            child: InkWell(
                              borderRadius: BorderRadius.circular(20),
                              onTap: () async {
                                final added = await SmartImportSheet.show(
                                  context,
                                  roomId: widget.roomId,
                                );
                                if (added == true && mounted) {
                                  Get.back(result: true);
                                }
                              },
                              child: Padding(
                                padding: const EdgeInsets.all(14),
                                child: Row(
                                  children: [
                                    Container(
                                      width: 42,
                                      height: 42,
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        Icons.document_scanner_rounded,
                                        color: theme.colorScheme.onPrimary,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Scan Photo or PDF Bill',
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w800,
                                                ),
                                          ),
                                          Text(
                                            'Auto-extract amount, date, store & category',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                                  color: theme
                                                      .colorScheme
                                                      .onPrimaryContainer,
                                                ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Icon(
                                      Icons.arrow_forward_ios_rounded,
                                      size: 16,
                                      color: theme.colorScheme.primary,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (isOffline) ...[
                      Card(
                        color: theme.colorScheme.tertiaryContainer,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(
                                Icons.cloud_off_rounded,
                                color: theme.colorScheme.onTertiaryContainer,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'You are offline. Expense will be saved locally and uploaded automatically when online.',
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: theme.colorScheme.onTertiaryContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    // Title / Item Name
                    TextFormField(
                      controller: _titleController,
                      decoration: InputDecoration(
                        labelText: 'Item / Title *',
                        hintText:
                            'e.g. Milk & Eggs, WiFi Bill, Vegetables, Rice',
                        prefixIcon: const Icon(Icons.shopping_bag_outlined),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty)
                          ? 'Please enter what was bought'
                          : null,
                    ),
                    const SizedBox(height: 16),

                    // Amount & Date in Row
                    Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: TextFormField(
                            controller: _amountController,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            onChanged: (value) => _amountText.value = value,
                            decoration: InputDecoration(
                              labelText: 'Amount (₹) *',
                              prefixText: '₹ ',
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            validator: (v) => (v == null || v.trim().isEmpty)
                                ? 'Enter amount'
                                : null,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          flex: 5,
                          child: InkWell(
                            onTap: _pickDate,
                            borderRadius: BorderRadius.circular(12),
                            child: InputDecorator(
                              decoration: InputDecoration(
                                labelText: 'Date',
                                prefixIcon: const Icon(
                                  Icons.calendar_month_outlined,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  DateFormat(
                                    'dd MMM yyyy',
                                  ).format(_selectedDate.value),
                                  maxLines: 1,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [50, 100, 200, 500].map((inc) {
                        return ActionChip(
                          label: Text('+₹$inc'),
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            final current =
                                double.tryParse(_amountController.text) ?? 0;
                            final next = current + inc;
                            final formatted = next.truncateToDouble() == next
                                ? next.toStringAsFixed(0)
                                : next.toStringAsFixed(2);
                            _amountController.text = formatted;
                            _amountText.value = formatted;
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),

                    // Category Selector
                    Text(
                      'Category',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: AppConstants.categories.map((cat) {
                        final isSelected =
                            _selectedCategory.value == cat['name'];
                        return FilterChip(
                          selected: isSelected,
                          avatar: Icon(
                            cat['icon'] as IconData,
                            size: 18,
                            color: isSelected
                                ? Colors.white
                                : (cat['color'] as Color),
                          ),
                          label: Text(cat['name'] as String),
                          onSelected: (_) =>
                              _selectedCategory.value = cat['name'] as String,
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 20),

                    // Payer Selector (Who paid)
                    Text(
                      'Paid By',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<int>(
                      initialValue:
                          activeMembers.any(
                            (m) => m.userId == _selectedPayerId.value,
                          )
                          ? _selectedPayerId.value
                          : null,
                      isExpanded: true,
                      decoration: InputDecoration(
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        prefixIcon: const Icon(
                          Icons.account_balance_wallet_outlined,
                        ),
                      ),
                      items: activeMembers.map((m) {
                        return DropdownMenuItem<int>(
                          value: m.userId,
                          child: Text(
                            '${m.user.fullName} (@${m.user.username})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        );
                      }).toList(),
                      onChanged: (val) => _selectedPayerId.value = val,
                    ),
                    const SizedBox(height: 24),

                    // Split Options (Divide)
                    Card(
                      elevation: 0,
                      color: theme.colorScheme.surfaceContainerHighest
                          .withAlpha(90),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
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
                                      const Text(
                                        'Split with Roommates',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 16,
                                        ),
                                      ),
                                      Text(
                                        _splitAll.value
                                            ? 'Divided equally among all active members'
                                            : 'Custom selected members',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.grey[600],
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Switch(
                                  value: _splitAll.value,
                                  onChanged: (val) {
                                    _splitAll.value = val;
                                    if (_splitAll.value) {
                                      _selectedSplitUserIds.clear();
                                      for (var m in activeMembers) {
                                        _selectedSplitUserIds.add(m.userId);
                                      }
                                    }
                                  },
                                ),
                              ],
                            ),
                            const Divider(height: 20),

                            if (!_splitAll.value) ...[
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'Select who shares this expense:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: Colors.grey[700],
                                      fontSize: 13,
                                    ),
                                  ),
                                  Wrap(
                                    spacing: 4,
                                    children: [
                                      TextButton(
                                        onPressed: () {
                                          _selectedSplitUserIds.assignAll(
                                            activeMembers.map((m) => m.userId),
                                          );
                                        },
                                        child: const Text('All'),
                                      ),
                                      TextButton(
                                        onPressed: () {
                                          final meId = Get.find<AuthController>()
                                              .currentUser
                                              ?.id;
                                          if (meId != null) {
                                            _selectedSplitUserIds.assignAll([
                                              meId,
                                            ]);
                                          } else {
                                            _selectedSplitUserIds.clear();
                                          }
                                        },
                                        child: const Text('Only Me'),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              ...activeMembers.map((m) {
                                final isChecked = _selectedSplitUserIds
                                    .contains(m.userId);
                                return CheckboxListTile(
                                  value: isChecked,
                                  title: Text(
                                    m.user.fullName,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  subtitle: Text('@${m.user.username}'),
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  onChanged: (bool? checked) {
                                    if (checked == true) {
                                      _selectedSplitUserIds.add(m.userId);
                                    } else {
                                      _selectedSplitUserIds.remove(m.userId);
                                    }
                                  },
                                );
                              }),
                              const SizedBox(height: 8),
                            ],

                            // Live share calculation badge
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary.withAlpha(20),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.calculate_outlined,
                                    color: theme.colorScheme.primary,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      splitCount > 0
                                          ? '₹${enteredAmount.toStringAsFixed(0)} ÷ $splitCount person(s) = ₹${perPersonShare.toStringAsFixed(2)} each'
                                          : 'Select at least 1 person',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: theme.colorScheme.primary,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Optional Notes
                    TextFormField(
                      controller: _descController,
                      decoration: InputDecoration(
                        labelText: 'Notes / Remarks (Optional)',
                        prefixIcon: const Icon(Icons.notes_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      maxLines: 2,
                    ),
                    const SizedBox(height: 32),

                    FilledButton(
                      onPressed: _isSubmitting.value ? null : _submit,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _isSubmitting.value
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                              ),
                            )
                          : Text(
                              widget.isEditingPending
                                  ? 'Update Offline Expense'
                                  : widget.isEditingSynced
                                  ? 'Save Changes'
                                  : 'Record Expense',
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
