import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/expense_controller.dart';
import '../../controllers/room_controller.dart';
import '../../services/ai_chat_service.dart';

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
      text: 'Ask me about your room expenses, or say “add Blinkit ₹450 paid by me”.',
    ),
  ];
  AiExpenseDraft? _pendingDraft;
  int? _selectedRoomId;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final rooms = Get.find<RoomController>().rooms;
    if (rooms.isNotEmpty) {
      _selectedRoomId = Get.find<RoomController>().currentRoom?.id ?? rooms.first.id;
    }
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final message = _messageController.text.trim();
    if (message.isEmpty || _sending || _selectedRoomId == null) return;
    _messageController.clear();
    setState(() {
      _messages.add(_ChatMessage(role: 'user', text: message));
      _sending = true;
    });
    _scrollToBottom();
    try {
      final result = await AiChatService.send(
        roomId: _selectedRoomId!,
        message: message,
        history: _messages
            .take(_messages.length - 1)
            .toList()
            .map((item) => {'role': item.role, 'content': item.text})
            .toList(),
      );
      if (!mounted) return;
      setState(() {
        _messages.add(_ChatMessage(role: 'assistant', text: result.reply));
        _pendingDraft = result.intent == 'create_expense' && result.draft?.isComplete == true
            ? result.draft
            : null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _messages.add(
          const _ChatMessage(
            role: 'assistant',
            text: 'AI chat is unavailable right now. Please try again or use Add Expense.',
          ),
        );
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
    try {
      final result = await AiChatService.send(
        roomId: _selectedRoomId!,
        message: 'Confirm and add this expense',
        draft: draft,
        confirm: true,
      );
      if (!mounted) return;
      setState(() {
        _messages.add(_ChatMessage(role: 'assistant', text: result.reply));
        _pendingDraft = result.intent == 'duplicate_warning' ? draft : null;
      });
      if (result.intent == 'create_expense') {
        await Get.find<ExpenseController>().fetchExpenses(_selectedRoomId!);
        Get.snackbar('Expense added', 'AI saved the expense successfully.');
      }
    } catch (_) {
      if (mounted) {
        Get.snackbar('Could not add expense', 'Please try again.');
      }
    } finally {
      if (mounted) {
        setState(() => _sending = false);
        _scrollToBottom();
      }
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
    final rooms = Get.find<RoomController>().rooms;
    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.auto_awesome_rounded),
            SizedBox(width: 10),
            Text('AI expense chat'),
          ],
        ),
      ),
      body: Column(
        children: [
          if (rooms.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: DropdownButtonFormField<int>(
                initialValue: rooms.any((room) => room.id == _selectedRoomId)
                    ? _selectedRoomId
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Chat about room',
                  prefixIcon: Icon(Icons.home_work_outlined),
                ),
                items: rooms
                    .map(
                      (room) => DropdownMenuItem<int>(
                        value: room.id,
                        child: Text(room.name),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() {
                  _selectedRoomId = value;
                  _pendingDraft = null;
                }),
              ),
            ),
          Expanded(
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              itemCount: _messages.length + (_sending ? 1 : 0),
              itemBuilder: (context, index) {
                if (index == _messages.length) {
                  return const Padding(
                    padding: EdgeInsets.all(12),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                  );
                }
                final message = _messages[index];
                final isUser = message.role == 'user';
                return Align(
                  alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
                  child: Container(
                    constraints: const BoxConstraints(maxWidth: 350),
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: isUser
                          ? theme.colorScheme.primaryContainer
                          : theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(message.text),
                  ),
                );
              },
            ),
          ),
          if (_pendingDraft != null) _buildDraftCard(theme),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _messageController,
                      minLines: 1,
                      maxLines: 4,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _send(),
                      decoration: const InputDecoration(
                        hintText: 'Type in your language…',
                        prefixIcon: Icon(Icons.chat_bubble_outline_rounded),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDraftCard(ThemeData theme) {
    final draft = _pendingDraft!;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      color: theme.colorScheme.primaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
        child: Row(
          children: [
            const Icon(Icons.receipt_long_rounded),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${draft.title} • ₹${draft.amount!.toStringAsFixed(2)}\n${draft.category ?? 'Other'}',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
            FilledButton(
              onPressed: _sending ? null : _confirmDraft,
              child: const Text('Add'),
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

  const _ChatMessage({required this.role, required this.text});
}
