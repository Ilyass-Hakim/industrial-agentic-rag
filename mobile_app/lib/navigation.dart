import 'package:flutter/material.dart';

import 'data/assistants.dart';
import 'screens/chat_page.dart';
import 'widgets/common.dart';

/// Opens a screen on top of the current one, at a readable width on large screens.
Future<void> openPage(BuildContext context, Widget page) {
  return Navigator.push(context, MaterialPageRoute<void>(builder: (_) => ReadableWidth(child: page)));
}

/// Opens a conversation with an assistant: a new one, a saved one, or a new
/// one that starts with a question.
Future<void> openChat(
  BuildContext context,
  Assistant assistant, {
  String? question,
  String? conversationId,
}) {
  return openPage(
    context,
    ChatPage(assistant: assistant, initialQuestion: question, conversationId: conversationId),
  );
}
