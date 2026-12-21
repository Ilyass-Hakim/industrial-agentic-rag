import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/assistants.dart';
import 'auth_service.dart';
import 'chat_api.dart';

/// One message of a conversation.
class ChatMessage {
  const ChatMessage({
    required this.text,
    required this.fromUser,
    this.sources = const [],
    this.photo,
    this.hasPhoto = false,
    this.status = 'answered',
    this.uncertainties = const [],
    this.action,
    this.decision,
  });

  factory ChatMessage.reply(ChatReply reply) => ChatMessage(
        text: reply.answer,
        fromUser: false,
        sources: reply.sources,
        status: reply.status,
        uncertainties: reply.uncertainties,
        action: reply.action,
      );

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        text: json['text'] as String,
        fromUser: json['fromUser'] as bool,
        hasPhoto: json['hasPhoto'] as bool? ?? false,
        sources: ((json['sources'] as List?) ?? const [])
            .map((source) => ChatSource.fromJson(source as Map<String, dynamic>))
            .toList(),
        status: json['status'] as String? ?? 'answered',
        uncertainties: List<String>.from((json['uncertainties'] as List?) ?? const []),
        action: json['action'] == null ? null : ProposedAction.fromJson(json['action'] as Map<String, dynamic>),
        decision: json['decision'] as String?,
      );

  final String text;
  final bool fromUser;
  final List<ChatSource> sources;

  /// What the API said of the answer, as in [ChatReply.status].
  final String status;
  final List<String> uncertainties;

  /// The action waiting for the user's approval.
  final ProposedAction? action;

  /// "approved" or "rejected", once the user decided on [action].
  final String? decision;

  /// The same message, once the user approved or rejected its action.
  ChatMessage decided({required bool approved}) => ChatMessage(
        text: text,
        fromUser: fromUser,
        sources: sources,
        status: status,
        uncertainties: uncertainties,
        action: action,
        decision: approved ? 'approved' : 'rejected',
      );

  /// The photo sent with the question. Kept in memory only, not saved.
  final Uint8List? photo;
  final bool hasPhoto;

  Map<String, dynamic> toJson() => {
        'text': text,
        'fromUser': fromUser,
        'hasPhoto': hasPhoto || photo != null,
        'sources': sources.map((source) => source.toJson()).toList(),
        'status': status,
        'uncertainties': uncertainties,
        if (action != null) 'action': action!.toJson(),
        if (decision != null) 'decision': decision,
      };
}

/// A conversation with one assistant, owned by one account.
class Conversation {
  Conversation({
    required this.id,
    required this.assistant,
    required this.owner,
    required this.createdAt,
    required this.updatedAt,
    List<ChatMessage>? messages,
  }) : messages = messages ?? [];

  factory Conversation.fromJson(Map<String, dynamic> json, Assistant assistant) => Conversation(
        id: json['id'] as String,
        assistant: assistant,
        owner: json['owner'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        updatedAt: DateTime.parse(json['updatedAt'] as String),
        messages: (json['messages'] as List)
            .map((message) => ChatMessage.fromJson(message as Map<String, dynamic>))
            .toList(),
      );

  final String id;
  final Assistant assistant;
  final String owner;
  final DateTime createdAt;
  DateTime updatedAt;
  final List<ChatMessage> messages;

  /// The first question, used as the title in the history.
  String get title {
    for (final message in messages) {
      if (message.fromUser) return message.text;
    }
    return 'Nouvelle conversation';
  }

  int get questionCount => messages.where((message) => message.fromUser).length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'assistant': assistant.name,
        'owner': owner,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'messages': messages.map((message) => message.toJson()).toList(),
      };
}

/// Conversations saved on the device, filtered by the signed-in account.
class ChatHistory extends ChangeNotifier {
  static const _key = 'conversations';

  late SharedPreferences _prefs;
  final List<Conversation> _all = [];

  /// Reads the saved conversations. Those without a known assistant are left out.
  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    _all.clear();
    final saved = _prefs.getString(_key);
    if (saved == null) return;
    for (final item in jsonDecode(saved) as List) {
      final json = item as Map<String, dynamic>;
      final assistant = Assistant.fromId(json['assistant'] as String?);
      if (assistant != null) _all.add(Conversation.fromJson(json, assistant));
    }
  }

  /// Conversations of the signed-in account, most recent first.
  List<Conversation> get conversations {
    final owner = authService.currentUser?.email;
    final mine = _all.where((conversation) => conversation.owner == owner).toList();
    mine.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return mine;
  }

  int get questionCount =>
      conversations.fold(0, (total, conversation) => total + conversation.questionCount);

  Conversation? find(String id) {
    for (final conversation in _all) {
      if (conversation.id == id) return conversation;
    }
    return null;
  }

  /// A new, empty conversation. It is saved with its first message.
  Conversation create(Assistant assistant) {
    final now = DateTime.now();
    return Conversation(
      id: now.microsecondsSinceEpoch.toString(),
      assistant: assistant,
      owner: authService.currentUser?.email ?? '',
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> save(Conversation conversation) async {
    conversation.updatedAt = DateTime.now();
    if (!_all.contains(conversation)) _all.add(conversation);
    notifyListeners();
    await _persist();
  }

  Future<void> delete(String id) async {
    _all.removeWhere((conversation) => conversation.id == id);
    notifyListeners();
    await _persist();
  }

  /// Deletes every conversation of the signed-in account.
  Future<void> clear() async {
    final owner = authService.currentUser?.email;
    _all.removeWhere((conversation) => conversation.owner == owner);
    notifyListeners();
    await _persist();
  }

  Future<void> _persist() => _prefs.setString(
        _key,
        jsonEncode(_all.map((conversation) => conversation.toJson()).toList()),
      );
}

final chatHistory = ChatHistory();
