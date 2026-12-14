import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

import '../../controllers/auth_controller.dart';
import '../../controllers/expense_controller.dart';
import '../../controllers/room_controller.dart';
import '../../core/constants.dart';
import '../../models/room.dart';
import '../../services/ai_chat_service.dart';
import '../../services/local_ai_assistant.dart';
import '../../widgets/smart_share_expense_dialog.dart';

class AiChatScreen extends StatefulWidget {
  const AiChatScreen({super.key});

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  final _messageController = TextEditingController();
  final _scrollController = ScrollController();
  final _messages = <_ChatMessage>[
    const _ChatMessage(
      role: 'assistant',
      text:
          'Hi! I\'m your RoomieSplit AI assistant.\nAsk me "Who owes whom?", "Total this month?", "Recent expenses", or say "Blinkit ₹450 paid by me" in English, Hinglish, or Hindi.',
    ),
  ];

  AiExpenseDraft? _pendingDraft;
  AiPendingAction? _pendingAction;
  String? _draftProvider;
  int? _selectedRoomId;
  String _selectedLanguage = 'auto';
  bool _sending = false;
  bool _loadingRooms = false;

  static const _quickPrompts = [
    ('Who owes whom?', Icons.swap_horiz_rounded),
    ('This month total', Icons.analytics_outlined),
    ('Financial health report', Icons.health_and_safety_outlined),
    ('Monthly expense graph', Icons.bar_chart_rounded),
    ('Pending bills?', Icons.receipt_outlined),
    ('Export this month CSV', Icons.download_rounded),
    ('Add Blinkit ₹450 today', Icons.add_shopping_cart_rounded),
  ];

  static const _languages = [
    ('auto', 'Auto'),
    ('en', 'English'),
    ('hinglish', 'Hinglish'),
    ('hi', 'हिंदी'),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrapRoom());
  }

  Future<void> _bootstrapRoom() async {
    final roomCtrl = Get.find<RoomController>();
    if (roomCtrl.rooms.isEmpty) {
      setState(() => _loadingRooms = true);
      await roomCtrl.fetchRooms();
      if (!mounted) return;
      setState(() => _loadingRooms = false);
    }
    final rooms = roomCtrl.rooms;
    if (rooms.isNotEmpty) {
      final preferredId = roomCtrl.currentRoom?.id ?? rooms.first.id;
      await _selectRoom(preferredId);
    }
  }

  Future<void> _selectRoom(int? roomId) async {
    if (roomId == null) return;
    setState(() {
      _selectedRoomId = roomId;
      _pendingDraft = null;
      _pendingAction = null;
      _draftProvider = null;
    });
    final roomCtrl = Get.find<RoomController>();
    final expCtrl = Get.find<ExpenseController>();
    await Future.wait([
      roomCtrl.fetchRoomDetails(roomId),
      expCtrl.fetchExpenses(roomId),
      expCtrl.fetchBalances(roomId),
      expCtrl.fetchSettlements(roomId),
    ]);
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send([String? presetMessage]) async {
    final message = (presetMessage ?? _messageController.text).trim();
    if (message.isEmpty || _sending) return;

    if (_selectedRoomId == null) {
      Get.snackbar(
        'Select a room',
        'Create or join a room first to chat about expenses.',
        snackPosition: SnackPosition.BOTTOM,
      );
      return;
    }

    if (presetMessage == null) {
      _messageController.clear();
    }

    setState(() {
      _messages.add(_ChatMessage(role: 'user', text: message));
      _sending = true;
    });
    _scrollToBottom();

    final roomCtrl = Get.find<RoomController>();
    final expCtrl = Get.find<ExpenseController>();
    final authCtrl = Get.find<AuthController>();
    final currentRoom = roomCtrl.currentRoom?.id == _selectedRoomId
        ? roomCtrl.currentRoom
        : null;

    try {
      final recentHistory = _messages
          .take(_messages.length - 1)
          .toList()
          .reversed
          .take(10)
          .toList()
          .reversed
          .map((item) => {'role': item.role, 'content': item.text})
          .toList();

      var result = await AiChatService.send(
        roomId: _selectedRoomId!,
        message: message,
        language: _selectedLanguage,
        history: recentHistory,
        draft: _pendingDraft,
        pendingAction: _pendingAction,
      );

      // If the cloud backend has no Gemini key and returned the generic stub
      // for a user question or Hinglish phrase, enrich with local room intelligence.
      if (LocalAiAssistant.isGenericStubReply(result, message)) {
        result = LocalAiAssistant.respond(
          message: message,
          language: _selectedLanguage,
          room: currentRoom,
          expenses: expCtrl.expenses,
          balances: expCtrl.balanceSummary,
          settlements: expCtrl.settlements,
          currentUserId: authCtrl.currentUser?.id,
          pendingDraft: _pendingDraft,
          pendingAction: _pendingAction,
        );
      }

      if (!mounted) return;
      await _applyResult(result);
    } catch (_) {
      final localResult = LocalAiAssistant.respond(
        message: message,
        language: _selectedLanguage,
        room: currentRoom,
        expenses: expCtrl.expenses,
        balances: expCtrl.balanceSummary,
        settlements: expCtrl.settlements,
        currentUserId: authCtrl.currentUser?.id,
        pendingDraft: _pendingDraft,
        pendingAction: _pendingAction,
      );
      if (!mounted) return;
      await _applyResult(localResult);
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _applyResult(AiChatResult result) async {
    if (result.intent == 'confirm_pending_draft') {
      await _confirmDraft();
      return;
    }
    if (result.intent == 'confirm_pending_action') {
      await _confirmPendingAction();
      return;
    }
    if ((result.intent == 'expense_saved' ||
            result.intent == 'action_completed') &&
        _selectedRoomId != null) {
      final roomCtrl = Get.find<RoomController>();
      final expCtrl = Get.find<ExpenseController>();
      await Future.wait([
        roomCtrl.fetchRoomDetails(_selectedRoomId!),
        expCtrl.fetchExpenses(_selectedRoomId!),
        expCtrl.fetchBalances(_selectedRoomId!),
        expCtrl.fetchSettlements(_selectedRoomId!),
      ]);
      if (!mounted) return;
    }
    setState(() {
      _messages.add(
        _ChatMessage(
          role: 'assistant',
          text: result.reply,
          provider: result.provider,
          exportData: result.exportData,
          shareText: result.shareText,
        ),
      );
      final showDraft =
          (result.intent == 'create_expense' ||
              result.intent == 'duplicate_warning') &&
          result.draft?.isComplete == true;
      _pendingDraft = showDraft ? result.draft : null;
      _pendingAction =
          result.intent == 'confirm_action' ? result.pendingAction : null;
      _draftProvider = showDraft ? result.provider : null;
    });
  }

  Future<void> _confirmPendingAction() async {
    final action = _pendingAction;
    if (action == null || _selectedRoomId == null || _sending) return;
    setState(() => _sending = true);

    final roomCtrl = Get.find<RoomController>();
    final expCtrl = Get.find<ExpenseController>();
    try {
      final result = await AiChatService.send(
        roomId: _selectedRoomId!,
        message: 'Confirm action',
        language: _selectedLanguage,
        pendingAction: action,
        confirm: true,
      );
      if (!mounted) return;
      setState(() {
        _messages.add(
          _ChatMessage(
            role: 'assistant',
            text: result.reply,
            provider: result.provider,
          ),
        );
        _pendingAction = null;
      });
      await Future.wait([
        roomCtrl.fetchRoomDetails(_selectedRoomId!),
        expCtrl.fetchExpenses(_selectedRoomId!),
        expCtrl.fetchBalances(_selectedRoomId!),
        expCtrl.fetchSettlements(_selectedRoomId!),
      ]);
    } catch (_) {
      var replyText = 'Could not complete action right now.';
      if (action.actionType == 'delete_expense') {
        final expId = action.targetId ?? 0;
        final localId = action.payload['local_id']?.toString();
        final ok = await expCtrl.deleteExpense(
          _selectedRoomId!,
          expId,
          localId: localId,
        );
        if (ok) {
          replyText = 'Deleted "${action.payload['title'] ?? 'expense'}".';
        }
      }
      if (!mounted) return;
      setState(() {
        _messages.add(
          _ChatMessage(role: 'assistant', text: replyText, provider: 'local'),
        );
        _pendingAction = null;
      });
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _confirmDraft() async {
    final draft = _pendingDraft;
    if (draft == null || _selectedRoomId == null || _sending) return;
    setState(() => _sending = true);

    final expCtrl = Get.find<ExpenseController>();
    try {
      final result = await AiChatService.send(
        roomId: _selectedRoomId!,
        message: 'Confirm and add this expense',
        language: _selectedLanguage,
        draft: draft,
        confirm: true,
      );
      if (!mounted) return;
      setState(() {
        _messages.add(
          _ChatMessage(
            role: 'assistant',
            text: result.reply,
            provider: result.provider,
          ),
        );
        _pendingDraft = result.intent == 'duplicate_warning' ? draft : null;
      });
      if (result.intent == 'create_expense') {
        await Future.wait([
          expCtrl.fetchExpenses(_selectedRoomId!),
          expCtrl.fetchBalances(_selectedRoomId!),
        ]);
        if (mounted) {
          Get.snackbar(
            'Expense added',
            '${draft.title} (₹${draft.amount!.toStringAsFixed(0)}) saved to room.',
            snackPosition: SnackPosition.BOTTOM,
          );
        }
      }
    } catch (_) {
      // Fall back to ExpenseController (supports offline queue too).
      final ok = await expCtrl.addExpense(
        roomId: _selectedRoomId!,
        title: draft.title ?? 'Expense',
        amount: draft.amount ?? 0,
        category: draft.category ?? 'Other',
        expenseDate: draft.expenseDate ?? DateTime.now(),
        paidById: draft.paidById,
        splitUserIds: draft.splitUserIds.isEmpty ? null : draft.splitUserIds,
        description: draft.description,
      );
      if (!mounted) return;
      if (ok) {
        setState(() {
          _messages.add(
            _ChatMessage(
              role: 'assistant',
              text: expCtrl.lastSavedOffline.value
                  ? 'Saved "${draft.title}" (₹${draft.amount!.toStringAsFixed(0)}) offline. It will sync automatically when online.'
                  : 'Added "${draft.title}" for ₹${draft.amount!.toStringAsFixed(2)}.',
              provider: 'local',
            ),
          );
          _pendingDraft = null;
        });
      } else {
        Get.snackbar(
          'Could not add expense',
          expCtrl.errorMessage ?? 'Please try again.',
          snackPosition: SnackPosition.BOTTOM,
        );
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
    }
  }

  Future<void> _editDraftDialog() async {
    final draft = _pendingDraft;
    if (draft == null) return;
    final roomCtrl = Get.find<RoomController>();
    final authCtrl = Get.find<AuthController>();
    if (_selectedRoomId != null &&
        roomCtrl.currentRoom?.id != _selectedRoomId) {
      await roomCtrl.fetchRoomDetails(_selectedRoomId!);
      if (!mounted) return;
    }
    final activeMembers =
        roomCtrl.currentRoom?.memberships
            .where((m) => m.status == 'ACCEPTED')
            .toList() ??
        <RoomMembership>[];

    final saved = await showDialog<AiExpenseDraft>(
      context: context,
      builder: (_) => _EditDraftDialog(
        draft: draft,
        activeMembers: activeMembers,
        currentUserId: authCtrl.currentUser?.id,
      ),
    );

    if (saved != null && mounted) {
      setState(() => _pendingDraft = saved);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Obx(() {
      final rooms = Get.find<RoomController>().rooms;
      final hasSelectedRoom = rooms.any((room) => room.id == _selectedRoomId);

      return Scaffold(
        appBar: AppBar(
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [scheme.primary, scheme.tertiary],
                  ),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: scheme.onPrimary,
                ),
              ),
              const SizedBox(width: 10),
              const Flexible(
                child: Text(
                  'AI Assistant',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Scan Receipt or PDF',
              onPressed: _selectedRoomId == null
                  ? null
                  : () async {
                      final added = await SmartImportSheet.show(
                        context,
                        roomId: _selectedRoomId,
                      );
                      if (added == true && _selectedRoomId != null) {
                        await _selectRoom(_selectedRoomId);
                      }
                    },
              icon: const Icon(Icons.document_scanner_rounded),
            ),
          ],
        ),
        body: _loadingRooms
            ? const Center(child: CircularProgressIndicator())
            : rooms.isEmpty
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.auto_awesome_rounded,
                        size: 56,
                        color: scheme.primary,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Create or join a room first',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Once you are in a room, I can answer balance questions and record expenses for you.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                      const SizedBox(height: 18),
                      FilledButton.icon(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back_rounded),
                        label: const Text('Back to Rooms'),
                      ),
                    ],
                  ),
                ),
              )
            : Column(
                children: [
                  // Room & Language bar
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
                    child: Column(
                      children: [
                        DropdownButtonFormField<int>(
                          isExpanded: true,
                          initialValue: hasSelectedRoom ? _selectedRoomId : null,
                          decoration: const InputDecoration(
                            labelText: 'Chat about room',
                            prefixIcon: Icon(Icons.home_work_outlined),
                            isDense: true,
                          ),
                          items: rooms
                              .map(
                                (room) => DropdownMenuItem<int>(
                                  value: room.id,
                                  child: Text(room.name),
                                ),
                              )
                              .toList(),
                          onChanged: _selectRoom,
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 34,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            children: _languages.map((lang) {
                              final selected = _selectedLanguage == lang.$1;
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  label: Text(
                                    lang.$2,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                  selected: selected,
                                  visualDensity: VisualDensity.compact,
                                  onSelected: (_) => setState(
                                    () => _selectedLanguage = lang.$1,
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Chat Messages
                  Expanded(
                    child: ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                      itemCount: _messages.length + (_sending ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == _messages.length) {
                          return Align(
                            alignment: Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHighest,
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: scheme.primary,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  const Text('Thinking…'),
                                ],
                              ),
                            ),
                          );
                        }
                        final message = _messages[index];
                        final isUser = message.role == 'user';
                        return Align(
                          alignment: isUser
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            constraints: BoxConstraints(
                              maxWidth: isUser ? 320 : 380,
                            ),
                            margin: const EdgeInsets.only(bottom: 10),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 11,
                            ),
                            decoration: BoxDecoration(
                              gradient: isUser
                                  ? LinearGradient(
                                      colors: [
                                        scheme.primary,
                                        Color.alphaBlend(
                                          scheme.tertiary.withAlpha(70),
                                          scheme.primary,
                                        ),
                                      ],
                                    )
                                  : null,
                              color: isUser
                                  ? null
                                  : scheme.surfaceContainerHighest,
                              borderRadius: BorderRadius.only(
                                topLeft: const Radius.circular(18),
                                topRight: const Radius.circular(18),
                                bottomLeft: Radius.circular(isUser ? 18 : 4),
                                bottomRight: Radius.circular(isUser ? 4 : 18),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (isUser)
                                  SelectableText(
                                    message.text,
                                    style: TextStyle(
                                      color: scheme.onPrimary,
                                      height: 1.38,
                                    ),
                                  )
                                else
                                  MarkdownBody(
                                    data: message.text,
                                    selectable: true,
                                    softLineBreak: true,
                                    styleSheet: MarkdownStyleSheet.fromTheme(
                                      theme,
                                    ).copyWith(
                                      p: theme.textTheme.bodyMedium?.copyWith(
                                        color: scheme.onSurface,
                                        height: 1.42,
                                      ),
                                      h1: theme.textTheme.titleMedium?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: scheme.primary,
                                      ),
                                      h2: theme.textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: scheme.primary,
                                      ),
                                      h3: theme.textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.w800,
                                        color: scheme.primary,
                                      ),
                                      strong: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                      ),
                                      listBullet: TextStyle(
                                        color: scheme.primary,
                                        fontWeight: FontWeight.w700,
                                      ),
                                      code: TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 12,
                                        color: scheme.onSurface,
                                        backgroundColor: scheme.surface
                                            .withAlpha(160),
                                      ),
                                      codeblockPadding: const EdgeInsets.all(
                                        10,
                                      ),
                                      codeblockDecoration: BoxDecoration(
                                        color: scheme.surface,
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: scheme.outlineVariant
                                              .withAlpha(140),
                                        ),
                                      ),
                                      blockquotePadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                      blockquoteDecoration: BoxDecoration(
                                        color: scheme.primaryContainer
                                            .withAlpha(90),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border(
                                          left: BorderSide(
                                            color: scheme.primary,
                                            width: 3,
                                          ),
                                        ),
                                      ),
                                      tableBorder: TableBorder.all(
                                        color: scheme.outlineVariant
                                            .withAlpha(130),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      tableHead: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: scheme.onSurface,
                                      ),
                                      tableBody: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurface,
                                      ),
                                      tableCellsPadding:
                                          const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 5,
                                          ),
                                      tableColumnWidth:
                                          const IntrinsicColumnWidth(),
                                    ),
                                  ),
                                if (!isUser &&
                                    (message.exportData != null ||
                                        message.shareText != null)) ...[
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      if (message.exportData != null)
                                        OutlinedButton.icon(
                                          onPressed: () async {
                                            await Clipboard.setData(
                                              ClipboardData(
                                                text: message.exportData!,
                                              ),
                                            );
                                            if (context.mounted) {
                                              Get.snackbar(
                                                'Export copied',
                                                'CSV copied to clipboard.',
                                                snackPosition:
                                                    SnackPosition.BOTTOM,
                                              );
                                            }
                                          },
                                          icon: const Icon(
                                            Icons.copy_rounded,
                                            size: 15,
                                          ),
                                          label: const Text('Copy CSV'),
                                        ),
                                      if (message.shareText != null)
                                        OutlinedButton.icon(
                                          onPressed: () async {
                                            await Clipboard.setData(
                                              ClipboardData(
                                                text: message.shareText!,
                                              ),
                                            );
                                            if (context.mounted) {
                                              Get.snackbar(
                                                'Reminder copied',
                                                'Payment reminder copied to clipboard.',
                                                snackPosition:
                                                    SnackPosition.BOTTOM,
                                              );
                                            }
                                          },
                                          icon: const Icon(
                                            Icons.share_rounded,
                                            size: 15,
                                          ),
                                          label: const Text('Copy Reminder'),
                                        ),
                                    ],
                                  ),
                                ],
                                if (!isUser && message.provider != null) ...[
                                  const SizedBox(height: 5),
                                  Text(
                                    message.provider == 'gemini'
                                        ? 'Gemini AI'
                                        : 'Smart Room Assistant',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),

                  // Quick Prompt Chips
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      children: _quickPrompts.map((prompt) {
                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ActionChip(
                            avatar: Icon(prompt.$2, size: 15),
                            label: Text(
                              prompt.$1,
                              style: const TextStyle(fontSize: 12),
                            ),
                            visualDensity: VisualDensity.compact,
                            onPressed: _sending ? null : () => _send(prompt.$1),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 6),

                  if (_pendingAction != null) _buildActionCard(theme),

                  if (_pendingDraft != null) _buildDraftCard(theme),

                  // Input Bar
                  SafeArea(
                    top: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                      child: Row(
                        children: [
                          IconButton.filledTonal(
                            tooltip: 'Scan Receipt or Bill',
                            onPressed: _sending || _selectedRoomId == null
                                ? null
                                : () async {
                                    final added = await SmartImportSheet.show(
                                      context,
                                      roomId: _selectedRoomId,
                                    );
                                    if (added == true &&
                                        _selectedRoomId != null) {
                                      await _selectRoom(_selectedRoomId);
                                    }
                                  },
                            icon: const Icon(Icons.document_scanner_rounded),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: TextField(
                              controller: _messageController,
                              minLines: 1,
                              maxLines: 4,
                              textInputAction: TextInputAction.send,
                              onSubmitted: (_) => _send(),
                              decoration: const InputDecoration(
                                hintText: 'Ask or add expense…',
                                isDense: true,
                                prefixIconConstraints: BoxConstraints(
                                  minWidth: 40,
                                  minHeight: 40,
                                ),
                                prefixIcon: Icon(
                                  Icons.chat_bubble_outline_rounded,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton.filled(
                            onPressed: _sending ? null : () => _send(),
                            icon: const Icon(Icons.send_rounded),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
      );
    });
  }

  Widget _buildActionCard(ThemeData theme) {
    final action = _pendingAction!;
    final scheme = theme.colorScheme;
    final isDanger = action.actionType == 'delete_expense';
    return Card(
      margin: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      color: isDanger ? scheme.errorContainer : scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  isDanger
                      ? Icons.delete_outline_rounded
                      : Icons.task_alt_rounded,
                  color: isDanger ? scheme.error : scheme.secondary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    action.summary,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: isDanger
                          ? scheme.onErrorContainer
                          : scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _sending
                      ? null
                      : () => setState(() => _pendingAction = null),
                  child: const Text('Cancel'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  style: isDanger
                      ? FilledButton.styleFrom(backgroundColor: scheme.error)
                      : null,
                  onPressed: _sending ? null : _confirmPendingAction,
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Confirm'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDraftCard(ThemeData theme) {
    final draft = _pendingDraft!;
    final scheme = theme.colorScheme;
    final dateStr = draft.expenseDate != null
        ? DateFormat('dd MMM yyyy').format(draft.expenseDate!)
        : 'Today';

    return Card(
      margin: const EdgeInsets.fromLTRB(14, 2, 14, 8),
      color: scheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.receipt_long_rounded, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${draft.title} • ₹${draft.amount!.toStringAsFixed(2)}',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                if (_draftProvider != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.surface.withAlpha(180),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _draftProvider == 'gemini' ? 'Gemini' : 'Smart Draft',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: scheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              '${draft.category ?? 'Other'} • $dateStr'
              '${draft.paidByName != null ? ' • Paid by ${draft.paidByName}' : ''}'
              ' • Split: ${draft.splitWithNames.isNotEmpty ? draft.splitWithNames.join(', ') : (draft.splitUserIds.isNotEmpty ? '${draft.splitUserIds.length} member(s)' : 'Everyone')}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onPrimaryContainer.withAlpha(210),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _sending
                      ? null
                      : () => setState(() {
                          _pendingDraft = null;
                          _draftProvider = null;
                        }),
                  child: const Text('Dismiss'),
                ),
                const SizedBox(width: 6),
                OutlinedButton.icon(
                  onPressed: _sending ? null : _editDraftDialog,
                  icon: const Icon(Icons.edit_outlined, size: 16),
                  label: const Text('Edit'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _sending ? null : _confirmDraft,
                  icon: const Icon(Icons.check_rounded, size: 18),
                  label: const Text('Add'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatMessage {
  final String role;
  final String text;
  final String? provider;
  final String? exportData;
  final String? shareText;

  const _ChatMessage({
    required this.role,
    required this.text,
    this.provider,
    this.exportData,
    this.shareText,
  });
}

class _EditDraftDialog extends StatefulWidget {
  final AiExpenseDraft draft;
  final List<RoomMembership> activeMembers;
  final int? currentUserId;

  const _EditDraftDialog({
    required this.draft,
    required this.activeMembers,
    this.currentUserId,
  });

  @override
  State<_EditDraftDialog> createState() => _EditDraftDialogState();
}

class _EditDraftDialogState extends State<_EditDraftDialog> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _amountCtrl;
  late String _selectedCategory;
  late DateTime _selectedDate;
  int? _selectedPayerId;
  late bool _splitAll;
  late final Set<int> _selectedSplitUserIds;

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    _titleCtrl = TextEditingController(text: draft.title ?? '');
    _amountCtrl = TextEditingController(
      text: draft.amount != null
          ? draft.amount!.toStringAsFixed(
              draft.amount!.truncateToDouble() == draft.amount ? 0 : 2,
            )
          : '',
    );
    _selectedCategory = AppConstants.categories.any(
      (c) => c['name'] == draft.category,
    )
        ? draft.category!
        : 'Other';
    _selectedDate = draft.expenseDate ?? DateTime.now();

    final validIds = widget.activeMembers.map((m) => m.userId).toSet();
    _selectedPayerId =
        draft.paidById != null && validIds.contains(draft.paidById)
        ? draft.paidById
        : (widget.currentUserId != null &&
                  validIds.contains(widget.currentUserId)
              ? widget.currentUserId
              : (widget.activeMembers.isNotEmpty
                    ? widget.activeMembers.first.userId
                    : null));

    final draftSplits = draft.splitUserIds.where(validIds.contains).toSet();
    if (draftSplits.isNotEmpty &&
        draftSplits.length < widget.activeMembers.length) {
      _splitAll = false;
      _selectedSplitUserIds = draftSplits;
    } else {
      _splitAll = true;
      _selectedSplitUserIds = {...validIds};
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _amountCtrl.dispose();
    super.dispose();
  }

  void _save() {
    final title = _titleCtrl.text.trim();
    final amt = double.tryParse(_amountCtrl.text.trim());
    if (title.isEmpty || amt == null || amt <= 0) return;
    if (widget.activeMembers.isNotEmpty &&
        !_splitAll &&
        _selectedSplitUserIds.isEmpty) {
      return;
    }

    final payerMember = widget.activeMembers
        .where((m) => m.userId == _selectedPayerId)
        .firstOrNull;
    final splitIds = _splitAll
        ? widget.activeMembers.map((m) => m.userId).toList()
        : widget.activeMembers
              .where((m) => _selectedSplitUserIds.contains(m.userId))
              .map((m) => m.userId)
              .toList();
    final splitNames = _splitAll
        ? const <String>[]
        : widget.activeMembers
              .where((m) => _selectedSplitUserIds.contains(m.userId))
              .map((m) => m.user.fullName)
              .toList();

    FocusScope.of(context).unfocus();
    Navigator.of(context).pop(
      widget.draft.copyWith(
        title: title,
        amount: amt,
        category: _selectedCategory,
        expenseDate: _selectedDate,
        paidById: _selectedPayerId,
        paidByName: payerMember?.user.fullName ?? widget.draft.paidByName,
        splitUserIds: _splitAll ? const [] : splitIds,
        splitWithNames: splitNames,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final members = widget.activeMembers;
    final amt = double.tryParse(_amountCtrl.text.trim()) ?? 0;
    final splitCount = _splitAll ? members.length : _selectedSplitUserIds.length;
    final perShare = (splitCount > 0 && amt > 0) ? amt / splitCount : 0.0;
    final theme = Theme.of(context);

    return AlertDialog(
      title: const Text('Edit Expense Draft'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _titleCtrl,
                decoration: const InputDecoration(labelText: 'Title'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _amountCtrl,
                onChanged: (_) => setState(() {}),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount (₹)',
                  prefixText: '₹ ',
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _selectedCategory,
                decoration: const InputDecoration(labelText: 'Category'),
                items: AppConstants.categories
                    .map(
                      (c) => DropdownMenuItem<String>(
                        value: c['name'] as String,
                        child: Text(c['name'] as String),
                      ),
                    )
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _selectedCategory = v);
                },
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.calendar_today_rounded),
                title: const Text('Date'),
                subtitle: Text(DateFormat('dd MMM yyyy').format(_selectedDate)),
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _selectedDate,
                    firstDate: DateTime(2020),
                    lastDate: DateTime.now().add(const Duration(days: 365)),
                  );
                  if (picked != null && mounted) {
                    setState(() => _selectedDate = picked);
                  }
                },
              ),
              if (members.isNotEmpty) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<int>(
                  initialValue:
                      members.any((m) => m.userId == _selectedPayerId)
                      ? _selectedPayerId
                      : null,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Paid By'),
                  items: members
                      .map(
                        (m) => DropdownMenuItem<int>(
                          value: m.userId,
                          child: Text(
                            m.user.fullName,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      )
                      .toList(),
                  onChanged: (v) => setState(() => _selectedPayerId = v),
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest.withAlpha(
                      90,
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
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
                                  'Split With',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  _splitAll
                                      ? 'Everyone (${members.length})'
                                      : '${_selectedSplitUserIds.length} selected',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _splitAll,
                            onChanged: (val) => setState(() {
                              _splitAll = val;
                              if (val) {
                                _selectedSplitUserIds
                                  ..clear()
                                  ..addAll(members.map((m) => m.userId));
                              }
                            }),
                          ),
                        ],
                      ),
                      if (!_splitAll) ...[
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => setState(() {
                                _selectedSplitUserIds
                                  ..clear()
                                  ..addAll(members.map((m) => m.userId));
                              }),
                              child: const Text('All'),
                            ),
                            if (widget.currentUserId != null)
                              TextButton(
                                onPressed: () => setState(() {
                                  _selectedSplitUserIds
                                    ..clear()
                                    ..add(widget.currentUserId!);
                                }),
                                child: const Text('Only Me'),
                              ),
                          ],
                        ),
                        ...members.map(
                          (m) => CheckboxListTile(
                            value: _selectedSplitUserIds.contains(m.userId),
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(m.user.fullName),
                            onChanged: (checked) => setState(() {
                              if (checked == true) {
                                _selectedSplitUserIds.add(m.userId);
                              } else {
                                _selectedSplitUserIds.remove(m.userId);
                              }
                            }),
                          ),
                        ),
                      ],
                      if (splitCount > 0 && amt > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '₹${amt.toStringAsFixed(0)} ÷ $splitCount = ₹${perShare.toStringAsFixed(2)} each',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ],
          ),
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
          onPressed:
              (members.isNotEmpty && !_splitAll && _selectedSplitUserIds.isEmpty)
              ? null
              : _save,
          child: const Text('Update'),
        ),
      ],
    );
  }
}
