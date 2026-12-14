import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../controllers/auth_controller.dart';
import '../controllers/expense_controller.dart';
import '../controllers/room_controller.dart';
import '../core/constants.dart';
import '../models/room.dart';
import '../screens/scanner/receipt_scanner_screen.dart';
import '../services/local_ai_assistant.dart';
import '../services/receipt_analyzer_service.dart';
import '../services/shared_content_service.dart';
import 'animated_ui.dart';

typedef ReceiptAnalyzerFn =
    Future<AnalyzedReceiptResult> Function(SharedItem item);

class SmartShareExpenseDialog extends StatefulWidget {
  final SharedItem sharedItem;
  final int? initialRoomId;
  final ReceiptAnalyzerFn? analyzerOverride;

  const SmartShareExpenseDialog({
    super.key,
    required this.sharedItem,
    this.initialRoomId,
    this.analyzerOverride,
  });

  /// Opens the smart analyzer popup for a shared/picked photo, PDF, or text.
  static Future<bool?> show(
    BuildContext context, {
    required SharedItem item,
    int? initialRoomId,
    ReceiptAnalyzerFn? analyzerOverride,
  }) {
    return showGeneralDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (ctx, _, _) => SmartShareExpenseDialog(
        sharedItem: item,
        initialRoomId: initialRoomId,
        analyzerOverride: analyzerOverride,
      ),
      transitionBuilder: (ctx, animation, secondaryAnimation, child) {
        final curved = animation.drive(
          CurveTween(curve: Curves.easeOutCubic),
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.90, end: 1.0).animate(curved),
            child: child,
          ),
        );
      },
    );
  }

  @override
  State<SmartShareExpenseDialog> createState() =>
      _SmartShareExpenseDialogState();
}

class _SmartShareExpenseDialogState extends State<SmartShareExpenseDialog> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _amountController = TextEditingController();
  final _descController = TextEditingController();

  bool _isAnalyzing = true;
  bool _isSubmitting = false;
  bool _isSaved = false;
  bool _savedOffline = false;
  bool _loadingRoomMembers = false;

  AnalyzedReceiptResult? _analysis;
  int? _selectedRoomId;
  String? _selectedCategory;
  DateTime? _selectedDate;
  int? _selectedPayerId;
  bool _splitAll = true;
  final Set<int> _selectedSplitUserIds = <int>{};
  String _amountText = '';
  bool _categoryValidationError = false;
  bool _dateValidationError = false;

  @override
  void initState() {
    super.initState();
    _initAndAnalyze();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _amountController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _initAndAnalyze() async {
    final roomProv = Get.find<RoomController>();
    final auth = Get.find<AuthController>();

    if (roomProv.rooms.isEmpty) {
      await roomProv.fetchRooms();
    }

    int? roomId = widget.initialRoomId;
    roomId ??= roomProv.currentRoom?.id;
    if (roomId == null && roomProv.rooms.length == 1) {
      roomId = roomProv.rooms.first.id;
    }

    if (roomId != null) {
      await _selectRoom(roomId, silent: true);
    } else {
      _selectedPayerId = auth.currentUser?.id;
    }

    final analyzeFuture =
        (widget.analyzerOverride ?? ReceiptAnalyzerService.analyzeSharedItem)(
          widget.sharedItem,
        );
    // Keep scanner animation visible briefly so transition feels smooth
    final results = await Future.wait<dynamic>([
      analyzeFuture,
      Future<void>.delayed(const Duration(milliseconds: 250)),
    ]);

    if (!mounted) return;
    final analysis = results.first as AnalyzedReceiptResult;

    setState(() {
      _analysis = analysis;
      _isAnalyzing = false;
      if (analysis.hasTitle) {
        _titleController.text = analysis.title!;
      }
      if (analysis.hasAmount) {
        final amt = analysis.amount!;
        final formatted = amt.truncateToDouble() == amt
            ? amt.toStringAsFixed(0)
            : amt.toStringAsFixed(2);
        _amountController.text = formatted;
        _amountText = formatted;
      }
      if (analysis.hasCategory) {
        _selectedCategory = analysis.category;
      }
      if (analysis.hasDate) {
        _selectedDate = analysis.expenseDate;
      }
      if (analysis.description != null && analysis.description!.isNotEmpty) {
        _descController.text = analysis.description!;
      }
    });
    _applyDetectedPeople(analysis);
  }

  void _applyDetectedPeople(AnalyzedReceiptResult analysis) {
    final roomProv = Get.find<RoomController>();
    final room = roomProv.currentRoom;
    if (room == null || room.id != _selectedRoomId) return;
    final members = room.memberships
        .where((m) => m.status == 'ACCEPTED')
        .toList();
    String normalise(String value) =>
        value.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9@._ -]'), '');
    final payerText = normalise(analysis.paidByName ?? '');
    if (payerText.isNotEmpty) {
      for (final member in members) {
        final candidates = [
          member.user.fullName,
          member.user.username,
          member.user.email,
        ].map(normalise);
        if (candidates.any(
          (candidate) =>
              candidate == payerText ||
              candidate.contains(payerText) ||
              payerText.contains(candidate),
        )) {
          _selectedPayerId = member.userId;
          break;
        }
      }
    }
    final detectedSplitIds = <int>{};
    for (final name in analysis.splitWithNames) {
      final query = normalise(name);
      for (final member in members) {
        final candidates = [
          member.user.fullName,
          member.user.username,
          member.user.email,
        ].map(normalise);
        if (candidates.any(
          (candidate) =>
              candidate == query ||
              candidate.contains(query) ||
              query.contains(candidate),
        )) {
          detectedSplitIds.add(member.userId);
        }
      }
    }
    if (detectedSplitIds.isEmpty &&
        widget.sharedItem.kind == SharedItemKind.text &&
        (widget.sharedItem.text ?? '').trim().isNotEmpty) {
      final auth = Get.find<AuthController>();
      final localDraft = LocalAiAssistant.respond(
        message: widget.sharedItem.text!,
        language: 'auto',
        room: room,
        expenses: const [],
        currentUserId: auth.currentUser?.id,
      ).draft;
      if (localDraft != null) {
        if (payerText.isEmpty && localDraft.paidById != null) {
          _selectedPayerId = localDraft.paidById;
        }
        detectedSplitIds.addAll(localDraft.splitUserIds);
      }
    }
    if (detectedSplitIds.isNotEmpty && mounted) {
      setState(() {
        _splitAll = false;
        _selectedSplitUserIds
          ..clear()
          ..addAll(detectedSplitIds);
      });
    }
  }

  Future<void> _selectRoom(int roomId, {bool silent = false}) async {
    final roomProv = Get.find<RoomController>();
    final auth = Get.find<AuthController>();

    if (!silent && mounted) {
      setState(() {
        _selectedRoomId = roomId;
        _loadingRoomMembers = true;
      });
    } else {
      _selectedRoomId = roomId;
    }

    if (roomProv.currentRoom?.id != roomId) {
      await roomProv.fetchRoomDetails(roomId);
    }

    final room = roomProv.currentRoom;
    final activeMembers =
        room?.memberships.where((m) => m.status == 'ACCEPTED').toList() ?? [];

    final currentUserId = auth.currentUser?.id;
    final validIds = activeMembers.map((m) => m.userId).toSet();

    if (!mounted) return;
    setState(() {
      _loadingRoomMembers = false;
      if (_selectedPayerId == null || !validIds.contains(_selectedPayerId)) {
        if (currentUserId != null && validIds.contains(currentUserId)) {
          _selectedPayerId = currentUserId;
        } else if (activeMembers.isNotEmpty) {
          _selectedPayerId = activeMembers.first.userId;
        }
      }
      if (_splitAll) {
        _selectedSplitUserIds
          ..clear()
          ..addAll(validIds);
      } else {
        _selectedSplitUserIds.retainAll(validIds);
      }
    });
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate ?? DateTime.now(),
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
    );
    if (picked != null && mounted) {
      setState(() {
        _selectedDate = picked;
        _dateValidationError = false;
      });
    }
  }

  Future<void> _submit() async {
    if (_isSubmitting) return;

    final formValid = _formKey.currentState?.validate() ?? false;
    final catMissing = _selectedCategory == null;
    final dateMissing = _selectedDate == null;

    setState(() {
      _categoryValidationError = catMissing;
      _dateValidationError = dateMissing;
    });

    if (!formValid || catMissing || dateMissing) return;

    if (_selectedRoomId == null) {
      Get.snackbar(
        'Select a room',
        'Please choose which room this expense belongs to.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }

    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || amount <= 0) return;

    if (!_splitAll && _selectedSplitUserIds.isEmpty) {
      Get.snackbar(
        'Select roommate',
        'Please select at least one roommate to split with.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }

    setState(() => _isSubmitting = true);

    final expProv = Get.find<ExpenseController>();
    final success = await expProv.addExpense(
      roomId: _selectedRoomId!,
      title: _titleController.text.trim(),
      amount: amount,
      category: _selectedCategory!,
      expenseDate: _selectedDate!,
      paidById: _selectedPayerId,
      splitUserIds: _splitAll ? null : _selectedSplitUserIds.toList(),
      description: _descController.text.trim(),
    );

    if (!mounted) return;

    if (success) {
      setState(() {
        _isSubmitting = false;
        _isSaved = true;
        _savedOffline = expProv.lastSavedOffline.value;
      });
      await Future<void>.delayed(const Duration(milliseconds: 420));
      if (!mounted) return;
      Navigator.of(context).pop(true);
      if (_savedOffline) {
        Get.snackbar(
          'Saved offline',
          'Expense saved locally and will upload automatically when online.',
          snackPosition: SnackPosition.BOTTOM,
        );
      } else {
        Get.snackbar(
          'Expense added',
          '${_titleController.text.trim()} (₹${amount.toStringAsFixed(0)}) added!',
          snackPosition: SnackPosition.BOTTOM,
        );
      }
      return;
    }

    setState(() => _isSubmitting = false);
    if (expProv.errorMessage != null) {
      Get.snackbar(
        'Could not save expense',
        expProv.errorMessage!,
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Theme.of(context).colorScheme.error,
        colorText: Theme.of(context).colorScheme.onError,
      );
    }
  }

  Widget _buildFilePreview(ThemeData theme) {
    final item = widget.sharedItem;
    if (item.kind == SharedItemKind.image) {
      if (item.fileBytes != null && item.fileBytes!.isNotEmpty) {
        return Image.memory(
          item.fileBytes!,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackFileTile(theme),
        );
      }
      if (item.filePath != null &&
          !kIsWeb &&
          File(item.filePath!).existsSync()) {
        return Image.file(
          File(item.filePath!),
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _fallbackFileTile(theme),
        );
      }
    }
    return _fallbackFileTile(theme);
  }

  Widget _fallbackFileTile(ThemeData theme) {
    final item = widget.sharedItem;
    final IconData icon;
    final String label;
    switch (item.kind) {
      case SharedItemKind.pdf:
        icon = Icons.picture_as_pdf_rounded;
        label = item.fileName ?? 'Shared PDF Bill';
        break;
      case SharedItemKind.text:
        icon = Icons.receipt_long_rounded;
        label = 'Shared Bill / UPI Text';
        break;
      case SharedItemKind.image:
        icon = Icons.image_rounded;
        label = item.fileName ?? 'Shared Receipt Photo';
        break;
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.primaryContainer,
            theme.colorScheme.secondaryContainer,
          ],
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 34, color: theme.colorScheme.primary),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _fieldBadge(
    ThemeData theme, {
    required bool detected,
    bool compact = false,
  }) {
    final label = compact
        ? (detected ? 'Auto' : 'Manual')
        : (detected ? 'Auto-detected' : 'Enter manually');
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 3),
      decoration: BoxDecoration(
        color: detected
            ? theme.colorScheme.primaryContainer
            : theme.colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            detected ? Icons.auto_awesome_rounded : Icons.edit_rounded,
            size: 12,
            color: detected
                ? theme.colorScheme.primary
                : theme.colorScheme.onTertiaryContainer,
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: detected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onTertiaryContainer,
            ),
          ),
        ],
      ),
    );
  }

  bool _hasPossibleDuplicate(ExpenseController expProv) {
    final amt = double.tryParse(_amountText.trim());
    final dt = _selectedDate;
    if (amt == null || dt == null || _selectedRoomId == null) return false;
    return expProv.expenses.any(
      (e) =>
          e.roomId == _selectedRoomId &&
          (e.amount - amt).abs() < 0.01 &&
          e.expenseDate.year == dt.year &&
          e.expenseDate.month == dt.month &&
          e.expenseDate.day == dt.day,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 580, maxHeight: 760),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 280),
          child: _isSaved
              ? AnimatedSuccessBadge(
                  key: const ValueKey('saved'),
                  message: _savedOffline
                      ? 'Saved offline!\nWill auto-upload when online'
                      : 'Expense added successfully!',
                )
              : _isAnalyzing
              ? Padding(
                  key: const ValueKey('analyzing'),
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.auto_awesome_rounded,
                            color: theme.colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Smart Receipt Analyzer',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          IconButton(
                            onPressed: () {
                              FocusScope.of(context).unfocus();
                              Navigator.of(context).maybePop(false);
                            },
                            icon: const Icon(Icons.close_rounded),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ScanningPulseBox(
                        preview: _buildFilePreview(theme),
                        label: widget.sharedItem.kind == SharedItemKind.image
                            ? 'Scanning photo on device...'
                            : 'Analyzing shared file...',
                      ),
                    ],
                  ),
                )
              : _buildFormBody(theme),
        ),
      ),
    );
  }

  Widget _buildFormBody(ThemeData theme) {
    final roomProv = Get.find<RoomController>();
    final expProv = Get.find<ExpenseController>();
    final rooms = roomProv.rooms;
    final currentRoom = roomProv.currentRoom?.id == _selectedRoomId
        ? roomProv.currentRoom
        : null;
    final activeMembers =
        currentRoom?.memberships
            .where((m) => m.status == 'ACCEPTED')
            .toList() ??
        <RoomMembership>[];

    final enteredAmount = double.tryParse(_amountText) ?? 0.0;
    final splitCount = _splitAll
        ? activeMembers.length
        : _selectedSplitUserIds.length;
    final perPersonShare = (splitCount > 0 && enteredAmount > 0)
        ? enteredAmount / splitCount
        : 0.0;

    final analysis = _analysis;
    final missing = analysis?.missingFields ?? [];
    final hasDuplicate = _hasPossibleDuplicate(expProv);

    return Column(
      key: const ValueKey('form'),
      mainAxisSize: MainAxisSize.min,
      children: [
        // Modern Gradient Header
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 10, 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [
                theme.colorScheme.primaryContainer,
                theme.colorScheme.surface,
              ],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  widget.sharedItem.kind == SharedItemKind.pdf
                      ? Icons.picture_as_pdf_rounded
                      : widget.sharedItem.kind == SharedItemKind.text
                      ? Icons.text_snippet_rounded
                      : Icons.document_scanner_rounded,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Add Shared Expense',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      missing.isEmpty
                          ? 'All details auto-detected! Review & confirm'
                          : 'Detected ${analysis?.detectedCount ?? 0}/4 • Enter ${missing.join(', ')}',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                onPressed: () {
                  FocusScope.of(context).unfocus();
                  Navigator.of(context).maybePop(false);
                },
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        const Divider(),

        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 18),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Preview Banner + Warning
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 92,
                      child: _buildFilePreview(theme),
                    ),
                  ),
                  if (analysis?.warningMessage != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.tertiaryContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.info_outline_rounded,
                            size: 18,
                            color: theme.colorScheme.onTertiaryContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              analysis!.warningMessage!,
                              style: TextStyle(
                                fontSize: 12,
                                color: theme.colorScheme.onTertiaryContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  if (hasDuplicate) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer.withValues(
                          alpha: 0.7,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 18,
                            color: theme.colorScheme.onErrorContainer,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'An expense of ₹$_amountText on ${DateFormat('dd MMM').format(_selectedDate!)} already exists in this room.',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: theme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),

                  // Room Selector
                  if (rooms.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text(
                        'No rooms found. Create or join a room first.',
                        style: TextStyle(fontWeight: FontWeight.w600),
                      ),
                    )
                  else ...[
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Room *',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        _fieldBadge(theme, detected: _selectedRoomId != null),
                      ],
                    ),
                    const SizedBox(height: 6),
                    DropdownButtonFormField<int>(
                      initialValue: rooms.any((r) => r.id == _selectedRoomId)
                          ? _selectedRoomId
                          : null,
                      hint: const Text('Choose a room'),
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.home_work_outlined),
                        isDense: true,
                      ),
                      items: rooms
                          .map(
                            (r) => DropdownMenuItem<int>(
                              value: r.id,
                              child: Text(r.name),
                            ),
                          )
                          .toList(),
                      onChanged: (val) {
                        if (val != null) _selectRoom(val);
                      },
                      validator: (v) =>
                          v == null ? 'Please select a room' : null,
                    ),
                  ],
                  const SizedBox(height: 14),

                  // Title
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'What was bought? *',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      _fieldBadge(theme, detected: analysis?.hasTitle ?? false),
                    ],
                  ),
                  const SizedBox(height: 6),
                  TextFormField(
                    controller: _titleController,
                    autofocus: !(analysis?.hasTitle ?? false),
                    decoration: const InputDecoration(
                      hintText: 'e.g. Blinkit Groceries, WiFi Bill',
                      prefixIcon: Icon(Icons.shopping_bag_outlined),
                      isDense: true,
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty)
                        ? 'Please enter what was bought'
                        : null,
                  ),
                  const SizedBox(height: 14),

                  // Amount & Date
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    'Amount *',
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                _fieldBadge(
                                  theme,
                                  detected: analysis?.hasAmount ?? false,
                                  compact: true,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            TextFormField(
                              controller: _amountController,
                              autofocus:
                                  (analysis?.hasTitle ?? false) &&
                                  !(analysis?.hasAmount ?? false),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: (v) => setState(() => _amountText = v),
                              decoration: const InputDecoration(
                                prefixText: '₹ ',
                                hintText: '0.00',
                                isDense: true,
                              ),
                              validator: (v) {
                                final parsed = double.tryParse(v?.trim() ?? '');
                                if (parsed == null || parsed <= 0) {
                                  return 'Enter valid ₹';
                                }
                                return null;
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Flexible(
                                  child: Text(
                                    'Date *',
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelLarge?.copyWith(
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                _fieldBadge(
                                  theme,
                                  detected: analysis?.hasDate ?? false,
                                  compact: true,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            InkWell(
                              onTap: _pickDate,
                              borderRadius: BorderRadius.circular(12),
                              child: InputDecorator(
                                decoration: InputDecoration(
                                  isDense: true,
                                  errorText: _dateValidationError
                                      ? 'Pick a date'
                                      : null,
                                  prefixIcon: const Icon(
                                    Icons.calendar_month_outlined,
                                    size: 18,
                                  ),
                                ),
                                child: Text(
                                  _selectedDate != null
                                      ? DateFormat(
                                          'dd MMM yy',
                                        ).format(_selectedDate!)
                                      : 'Tap to pick',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: _selectedDate == null
                                        ? theme.colorScheme.onSurfaceVariant
                                        : null,
                                  ),
                                ),
                              ),
                            ),
                            if (_selectedDate == null)
                              Align(
                                alignment: Alignment.centerRight,
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: () => setState(() {
                                    _selectedDate = DateTime.now();
                                    _dateValidationError = false;
                                  }),
                                  child: const Text('Use Today'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    children: [50, 100, 200, 500].map((inc) {
                      return ActionChip(
                        label: Text('+₹$inc'),
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          final curr =
                              double.tryParse(_amountController.text) ?? 0;
                          final next = curr + inc;
                          final str = next.truncateToDouble() == next
                              ? next.toStringAsFixed(0)
                              : next.toStringAsFixed(2);
                          setState(() {
                            _amountController.text = str;
                            _amountText = str;
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),

                  // Category
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Category *',
                        style: theme.textTheme.labelLarge?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      _fieldBadge(
                        theme,
                        detected: analysis?.hasCategory ?? false,
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: AppConstants.categories.map((cat) {
                      final name = cat['name'] as String;
                      final selected = _selectedCategory == name;
                      return FilterChip(
                        selected: selected,
                        avatar: Icon(
                          cat['icon'] as IconData,
                          size: 16,
                          color: selected
                              ? theme.colorScheme.onSecondaryContainer
                              : (cat['color'] as Color),
                        ),
                        label: Text(name),
                        onSelected: (_) => setState(() {
                          _selectedCategory = name;
                          _categoryValidationError = false;
                        }),
                      );
                    }).toList(),
                  ),
                  if (_categoryValidationError)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        'Please select a category',
                        style: TextStyle(
                          color: theme.colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const SizedBox(height: 14),

                  // Paid By
                  Text(
                    'Paid By',
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  if (_loadingRoomMembers)
                    const LinearProgressIndicator()
                  else
                    DropdownButtonFormField<int>(
                      initialValue:
                          activeMembers.any((m) => m.userId == _selectedPayerId)
                          ? _selectedPayerId
                          : null,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.account_balance_wallet_outlined),
                        isDense: true,
                      ),
                      items: activeMembers
                          .map(
                            (m) => DropdownMenuItem<int>(
                              value: m.userId,
                              child: Text(
                                '${m.user.fullName} (@${m.user.username})',
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _selectedPayerId = v),
                    ),
                  const SizedBox(height: 14),

                  // Split Options
                  Card(
                    color: theme.colorScheme.surfaceContainerHighest.withAlpha(
                      90,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Split with Roommates',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      _splitAll
                                          ? 'Equally among all active members'
                                          : 'Custom selected members',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color:
                                            theme.colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: _splitAll,
                                onChanged: (val) {
                                  setState(() {
                                    _splitAll = val;
                                    if (_splitAll) {
                                      _selectedSplitUserIds
                                        ..clear()
                                        ..addAll(
                                          activeMembers.map((m) => m.userId),
                                        );
                                    }
                                  });
                                },
                              ),
                            ],
                          ),
                          if (!_splitAll && activeMembers.isNotEmpty) ...[
                            const Divider(height: 14),
                            ...activeMembers.map((m) {
                              final checked = _selectedSplitUserIds.contains(
                                m.userId,
                              );
                              return CheckboxListTile(
                                value: checked,
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text(m.user.fullName),
                                onChanged: (val) {
                                  setState(() {
                                    if (val == true) {
                                      _selectedSplitUserIds.add(m.userId);
                                    } else {
                                      _selectedSplitUserIds.remove(m.userId);
                                    }
                                  });
                                },
                              );
                            }),
                          ],
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withAlpha(22),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  Icons.calculate_outlined,
                                  size: 18,
                                  color: theme.colorScheme.primary,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    splitCount > 0
                                        ? '₹${enteredAmount.toStringAsFixed(0)} ÷ $splitCount = ₹${perPersonShare.toStringAsFixed(2)} each'
                                        : 'Select at least 1 person',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: theme.colorScheme.primary,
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
                  const SizedBox(height: 12),

                  // Notes
                  TextFormField(
                    controller: _descController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'Notes / Remarks (Optional)',
                      prefixIcon: Icon(Icons.notes_rounded),
                      isDense: true,
                    ),
                  ),

                  // Raw Extracted Text Preview
                  if (analysis != null && analysis.rawText.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        'View extracted text',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: theme.colorScheme.primary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      children: [
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surfaceContainerHighest,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: SelectableText(
                            analysis.rawText,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _isSubmitting
                      ? null
                      : () {
                          FocusScope.of(context).unfocus();
                          Navigator.of(context).maybePop(false);
                        },
                  child: const Text('Cancel'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton.icon(
                  onPressed: (_isSubmitting || rooms.isEmpty) ? null : _submit,
                  icon: _isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.check_circle_rounded),
                  label: Text(_isSubmitting ? 'Saving...' : 'Add Expense'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Bottom sheet letting user scan directly with the phone camera, pick a
/// gallery screenshot/photo, analyze a PDF, or paste Bill/UPI text.
class SmartImportSheet {
  static final ImagePicker _imagePicker = ImagePicker();

  static Future<bool?> show(BuildContext context, {int? roomId}) async {
    final theme = Theme.of(context);
    final supportsCamera =
        !kIsWeb && (Platform.isAndroid || Platform.isIOS);
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Smart Receipt & Bill Scan',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Scan directly on your phone using Camera, Gallery screenshot, PDF, or UPI/SMS text.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                if (supportsCamera)
                  ListTile(
                    leading: CircleAvatar(
                      backgroundColor: theme.colorScheme.primary,
                      child: Icon(
                        Icons.photo_camera_rounded,
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                    title: const Text(
                      'Scan Bill with Camera',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: const Text(
                      'Take a photo of receipt & scan directly on phone',
                    ),
                    onTap: () => Navigator.of(ctx).pop('camera'),
                  ),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.primaryContainer,
                    child: Icon(
                      Icons.photo_library_rounded,
                      color: theme.colorScheme.primary,
                    ),
                  ),
                  title: const Text(
                    'Pick Photo / Payment Screenshot',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'GPay, PhonePe, Paytm screenshot or bill photo',
                  ),
                  onTap: () => Navigator.of(ctx).pop('gallery'),
                ),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.secondaryContainer,
                    child: Icon(
                      Icons.picture_as_pdf_rounded,
                      color: theme.colorScheme.secondary,
                    ),
                  ),
                  title: const Text(
                    'Analyze PDF Bill / Invoice',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Electricity, WiFi, Swiggy, Amazon PDFs',
                  ),
                  onTap: () => Navigator.of(ctx).pop('pdf'),
                ),
                ListTile(
                  leading: CircleAvatar(
                    backgroundColor: theme.colorScheme.tertiaryContainer,
                    child: Icon(
                      Icons.content_paste_go_rounded,
                      color: theme.colorScheme.onTertiaryContainer,
                    ),
                  ),
                  title: const Text(
                    'Paste UPI / Bill Text',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text('Analyze copied SMS or WhatsApp bill'),
                  onTap: () => Navigator.of(ctx).pop('text'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (selected == null || !context.mounted) return null;

    if (selected == 'text') {
      final pasted = await showDialog<String>(
        context: context,
        builder: (_) => const _PasteTextDialog(),
      );
      if (pasted != null && pasted.isNotEmpty && context.mounted) {
        return SmartShareExpenseDialog.show(
          context,
          item: SharedItem(kind: SharedItemKind.text, text: pasted),
          initialRoomId: roomId,
        );
      }
      return null;
    }

    if (selected == 'camera' || selected == 'gallery') {
      try {
        final XFile? picked = selected == 'camera'
            ? await ReceiptScannerScreen.open(context)
            : await _imagePicker.pickImage(
                source: ImageSource.gallery,
                maxWidth: 2048,
                imageQuality: 92,
              );
        if (picked != null && context.mounted) {
          final bytes = await picked.readAsBytes();
          final sizeBytes = bytes.length;
          if (!context.mounted) return null;
          return await SmartShareExpenseDialog.show(
            context,
            item: SharedItem(
              kind: SharedItemKind.image,
              filePath: picked.path,
              fileBytes: bytes,
              fileName: picked.name,
              mimeType: picked.mimeType,
              sizeBytes: sizeBytes,
            ),
            initialRoomId: roomId,
          );
        }
        return null;
      } on PlatformException catch (e) {
        if (selected == 'camera') {
          if (context.mounted) {
            Get.snackbar(
              'Camera unavailable',
              e.message ?? 'Please allow camera access or pick a photo.',
              snackPosition: SnackPosition.BOTTOM,
            );
          }
          return null;
        }
        // Fall through to FilePicker for gallery if ImagePicker failed.
      } catch (_) {
        if (selected == 'camera') return null;
      }
    }

    final isPdf = selected == 'pdf';
    PlatformFile? file;
    try {
      file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: isPdf ? ['pdf'] : ['jpg', 'jpeg', 'png', 'webp'],
      );
    } on PlatformException catch (_) {
      if (isPdf) {
        try {
          file = await FilePicker.pickFile(type: FileType.any);
        } catch (_) {}
      }
    } catch (_) {
      if (isPdf) {
        try {
          file = await FilePicker.pickFile(type: FileType.any);
        } catch (_) {}
      }
    }
    if (file == null || !context.mounted) return null;

    final path = file.path;
    Uint8List? bytes;
    try {
      final read = await file.readAsBytes();
      if (read.isNotEmpty) bytes = read;
    } catch (_) {}
    if ((bytes == null || bytes.isEmpty) &&
        !kIsWeb &&
        path != null &&
        path.isNotEmpty) {
      try {
        final localFile = File(path);
        if (await localFile.exists()) {
          bytes = await localFile.readAsBytes();
        }
      } catch (_) {}
    }

    if ((bytes == null || bytes.isEmpty) && (path == null || path.isEmpty)) {
      if (context.mounted) {
        Get.snackbar(
          'Could not read file',
          isPdf
              ? 'Selected PDF could not be opened. Try saving it locally first.'
              : 'Selected image could not be opened.',
          snackPosition: SnackPosition.BOTTOM,
        );
      }
      return null;
    }

    int? sizeBytes = bytes?.length;
    if (sizeBytes == null && !kIsWeb && path != null && path.isNotEmpty) {
      try {
        sizeBytes = await File(path).length();
      } catch (_) {}
    }
    if (!context.mounted) return null;

    final resolvedIsPdf =
        isPdf || (file.name.toLowerCase().endsWith('.pdf'));

    return SmartShareExpenseDialog.show(
      context,
      item: SharedItem(
        kind: resolvedIsPdf ? SharedItemKind.pdf : SharedItemKind.image,
        filePath: path,
        fileBytes: bytes,
        fileName: file.name,
        mimeType: resolvedIsPdf ? 'application/pdf' : null,
        sizeBytes: sizeBytes,
      ),
      initialRoomId: roomId,
    );
  }
}

class _PasteTextDialog extends StatefulWidget {
  const _PasteTextDialog();

  @override
  State<_PasteTextDialog> createState() => _PasteTextDialogState();
}

class _PasteTextDialogState extends State<_PasteTextDialog> {
  final _textCtrl = TextEditingController();

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Paste Bill / UPI Text'),
      content: TextField(
        controller: _textCtrl,
        maxLines: 5,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'e.g. Paid ₹450 to Blinkit on 05 Dec 2026',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            FocusScope.of(context).unfocus();
            Navigator.of(context).pop();
          },
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            FocusScope.of(context).unfocus();
            Navigator.of(context).pop(_textCtrl.text.trim());
          },
          child: const Text('Analyze'),
        ),
      ],
    );
  }
}
