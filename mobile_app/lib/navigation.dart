import 'package:flutter/material.dart';

import 'data/assistants.dart';
import 'screens/chat_page.dart';
import 'widgets/common.dart';

/// Opens a screen on top of the current one, at a readable width on large screens.
Future<T?> openPage<T>(BuildContext context, Widget page) {
  return Navigator.push<T>(context, MaterialPageRoute<T>(builder: (_) => ReadableWidth(child: page)));
}

/// Opens a conversation with an assistant: a new one, a saved one, or a new
/// one that starts with a question, a [draft] to complete, or a device tool.
Future<void> openChat(
  BuildContext context,
  Assistant assistant, {
  String? question,
  String? conversationId,
  String? draft,
  ChatStart? start,
}) {
  return openPage<void>(
    context,
    ChatPage(
      assistant: assistant,
      initialQuestion: question,
      conversationId: conversationId,
      draft: draft,
      start: start,
    ),
  );
}
