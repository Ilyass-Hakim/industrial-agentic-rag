import 'package:flutter/material.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/chat_history.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// The saved conversations with both assistants. Swipe left to delete one.
class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  Future<void> _clearAll(BuildContext context) async {
    final confirmed = await confirm(
      context,
      title: "Effacer l'historique ?",
      message: 'Toutes vos conversations seront supprimées.',
      action: 'Effacer',
      destructive: true,
    );
    if (confirmed) await chatHistory.clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListenableBuilder(
      listenable: chatHistory,
      builder: (context, _) {
        final conversations = chatHistory.conversations;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Historique'),
            actions: [
              if (conversations.isNotEmpty)
                IconButton(
                  tooltip: "Effacer l'historique",
                  icon: const Icon(Icons.delete_sweep_outlined),
                  onPressed: () => _clearAll(context),
                ),
            ],
          ),
          body: conversations.isEmpty
              ? EmptyState(
                  icon: Icons.forum_outlined,
                  title: 'Aucune conversation',
                  message: 'Vos échanges avec SafeDoc et MaintiDoc apparaîtront ici.',
                  action: Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.center,
                    children: [
                      for (final assistant in Assistant.values)
                        OutlinedButton.icon(
                          onPressed: () => openChat(context, assistant),
                          icon: Icon(assistant.icon, size: 19),
                          label: Text(assistant.title),
                        ),
                    ],
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                  itemCount: conversations.length,
                  separatorBuilder: (context, index) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final conversation = conversations[index];
                    return Dismissible(
                      key: ValueKey(conversation.id),
                      direction: DismissDirection.endToStart,
                      onDismissed: (_) => chatHistory.delete(conversation.id),
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 24),
                        color: c.danger.withValues(alpha: 0.14),
                        child: Icon(Icons.delete_outline, color: c.danger),
                      ),
                      child: ConversationTile(conversation),
                    );
                  },
                ),
        );
      },
    );
  }
}

/// A saved conversation: its assistant, its first question and its date.
class ConversationTile extends StatelessWidget {
  const ConversationTile(this.conversation, {super.key});

  final Conversation conversation;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final count = conversation.questionCount;
    return Panel(
      onTap: () => openChat(context, conversation.assistant, conversationId: conversation.id),
      child: Row(
        children: [
          AssistantSign(conversation.assistant, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  conversation.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  '${conversation.assistant.title}, $count question${count > 1 ? 's' : ''}, '
                  '${formatDate(conversation.updatedAt)}',
                  style: TextStyle(fontSize: 12.5, color: c.muted),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: c.faint),
        ],
      ),
    );
  }
}
