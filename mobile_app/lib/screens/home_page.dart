import 'package:flutter/material.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/chat_history.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/field_tools.dart';
import '../widgets/robot_cell.dart';
import 'history_page.dart';

/// The home section: hazard tape, the robot cell, the two assistant signs,
/// how a request goes and the latest conversations.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.onOpen});

  /// Switches to the section of an assistant.
  final ValueChanged<Assistant> onOpen;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            if (wide) const HazardStripe(),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Hero(onOpen: onOpen),
                  const SizedBox(height: 28),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 640 ? 2 : 1;
                      final width = (constraints.maxWidth - 18 * (columns - 1)) / columns;
                      return Wrap(
                        spacing: 18,
                        runSpacing: 18,
                        children: [
                          for (final assistant in Assistant.values)
                            SizedBox(width: width, child: _AssistantCard(assistant, onTap: () => onOpen(assistant))),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 30),
                  const SectionHeader(title: 'Sur le terrain'),
                  const FieldTools(),
                  const SizedBox(height: 30),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final steps = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const SectionHeader(title: 'Comment ils travaillent'),
                          const _Steps(),
                        ],
                      );
                      final recent = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SectionHeader(
                            title: 'Conversations récentes',
                            actionLabel: 'Tout voir',
                            onAction: () => openPage(context, const HistoryPage()),
                          ),
                          const _RecentConversations(),
                        ],
                      );
                      if (constraints.maxWidth >= 760) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 56, child: steps),
                            const SizedBox(width: 24),
                            Expanded(flex: 44, child: recent),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [steps, const SizedBox(height: 28), recent],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The title next to the robot cell. Side by side on large screens, one
/// above the other on phones.
class _Hero extends StatelessWidget {
  const _Hero({required this.onOpen});

  final ValueChanged<Assistant> onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final stage = Container(
      decoration: BoxDecoration(
        color: c.background,
        border: Border.all(color: c.edge, width: 3),
      ),
      child: const RobotCell(),
    );
    Widget intro(double titleSize) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text("Deux assistants IA pour l'usine", style: display(titleSize)),
        const SizedBox(height: 16),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Text(
            'La sécurité au poste de travail et la maintenance des équipements. Des réponses '
            'qui citent leurs sources, et rien ne part sans votre accord.',
            style: TextStyle(fontSize: 17, height: 1.45, color: c.muted),
          ),
        ),
        const SizedBox(height: 22),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            FilledButton(
              onPressed: () => onOpen(Assistant.safedoc),
              child: Text('Ouvrir ${Assistant.safedoc.title}'),
            ),
            OutlinedButton(
              onPressed: () => onOpen(Assistant.maintidoc),
              child: Text('Ouvrir ${Assistant.maintidoc.title}'),
            ),
          ],
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 760) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: intro(60)),
              const SizedBox(width: 26),
              SizedBox(width: constraints.maxWidth * 0.46, height: 320, child: stage),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: (constraints.maxWidth * 0.56).clamp(240.0, 400.0), child: stage),
            const SizedBox(height: 24),
            intro(44),
          ],
        );
      },
    );
  }
}

/// An assistant as a sign: its colored plate, then its name and what it does.
class _AssistantCard extends StatelessWidget {
  const _AssistantCard(this.assistant, {required this.onTap});

  final Assistant assistant;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.background,
      shape: RoundedRectangleBorder(side: BorderSide(color: c.edge, width: 3)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ColoredBox(
                color: assistant.color,
                child: SizedBox(width: 96, child: Center(child: AssistantSign(assistant, size: 70))),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(assistant.title, style: condensed(28, weight: FontWeight.w800)),
                      const SizedBox(height: 2),
                      Text(assistant.role, style: TextStyle(fontSize: 14, color: c.muted)),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [for (final capability in assistant.capabilities) Tag(capability)],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The four steps of a request, under thick rules like a floor marking.
class _Steps extends StatelessWidget {
  const _Steps();

  static const _steps = [
    ('Votre question', 'texte, voix, photo'),
    ('Les documents', 'pages et figures'),
    ('Les outils', 'historique, tickets'),
    ('Votre accord', 'avant toute action'),
  ];

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 420 ? 4 : 2;
        final width = (constraints.maxWidth - 10 * (columns - 1)) / columns;
        return Wrap(
          spacing: 10,
          runSpacing: 16,
          children: [
            for (var i = 0; i < _steps.length; i++)
              Container(
                width: width,
                padding: const EdgeInsets.only(top: 8),
                decoration: BoxDecoration(border: Border(top: BorderSide(color: c.edge, width: 5))),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${i + 1}', style: display(32, color: c.isDark ? AppPalette.yellow : c.text)),
                    const SizedBox(height: 4),
                    Text(_steps[i].$1, style: condensed(17)),
                    Text(_steps[i].$2, style: TextStyle(fontSize: 13, color: c.muted)),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The last three conversations, each marked with the color of its assistant.
class _RecentConversations extends StatelessWidget {
  const _RecentConversations();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ListenableBuilder(
      listenable: chatHistory,
      builder: (context, _) {
        final recent = chatHistory.conversations.take(3).toList();
        if (recent.isEmpty) {
          return Text(
            'Aucune conversation pour le moment. Posez une première question à SafeDoc ou à MaintiDoc.',
            style: TextStyle(fontSize: 14.5, color: c.muted, height: 1.4),
          );
        }
        return Column(
          children: [
            for (final conversation in recent)
              InkWell(
                onTap: () => openChat(context, conversation.assistant, conversationId: conversation.id),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: c.line))),
                  child: Row(
                    children: [
                      Container(width: 10, height: 28, color: conversation.assistant.color),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          conversation.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 15),
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, color: c.faint),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}
