import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show Supabase;

import '../data/assistants.dart';
import 'app_settings.dart';

/// A part of a document the assistant relied on to answer.
class ChatSource {
  const ChatSource({required this.page, required this.type, this.document, this.imageUrl});

  factory ChatSource.fromJson(Map<String, dynamic> json) => ChatSource(
        page: json['page'] as int,
        type: (json['type'] ?? json['element_id'] ?? 'text') as String,
        document: json['document'] as String?,
        imageUrl: json['image_url'] as String?,
      );

  final int page;
  final String type;

  /// Name of the document, when the server sends it.
  final String? document;
  final String? imageUrl;

  /// "Manuel SAN, p. 5", the tool name alone for a tool result, or "p. 5" when the document is unknown.
  String get label {
    if (document == null) return 'p. $page';
    return page > 0 ? '$document, p. $page' : document!;
  }

  Map<String, dynamic> toJson() => {
        'page': page,
        'type': type,
        'document': document,
        'image_url': imageUrl,
      };
}

/// An action the assistant prepared, such as a ticket, that waits for the user's approval.
class ProposedAction {
  const ProposedAction({required this.approvalId, required this.tool, required this.arguments});

  factory ProposedAction.fromJson(Map<String, dynamic> json) => ProposedAction(
        approvalId: json['approval_id'] as String,
        tool: json['tool'] as String,
        arguments: Map<String, dynamic>.from(json['arguments'] as Map),
      );

  final String approvalId;
  final String tool;
  final Map<String, dynamic> arguments;

  String get title => tool == 'create_ticket' ? 'Ticket de maintenance' : "Déclaration d'incident";

  Map<String, dynamic> toJson() => {'approval_id': approvalId, 'tool': tool, 'arguments': arguments};
}

/// The answer of an assistant: its status, the checked sources it cites, what it is unsure of,
/// and the action it prepared when it waits for an approval.
class ChatReply {
  const ChatReply({
    required this.answer,
    required this.sources,
    this.status = 'answered',
    this.uncertainties = const [],
    this.action,
  });

  factory ChatReply.fromJson(Map<String, dynamic> json) => ChatReply(
        answer: json['answer'] as String,
        status: json['status'] as String? ?? 'answered',
        uncertainties: List<String>.from((json['uncertainties'] as List?) ?? const []),
        action: json['proposed_action'] == null
            ? null
            : ProposedAction.fromJson(json['proposed_action'] as Map<String, dynamic>),
        sources: ((json['citations'] ?? json['sources'] ?? const []) as List)
            .map((source) => ChatSource.fromJson(source as Map<String, dynamic>))
            .toList(),
      );

  final String answer;
  final List<ChatSource> sources;

  /// answered, not_found, clarification_needed, approval_required or refused.
  final String status;
  final List<String> uncertainties;
  final ProposedAction? action;
}

/// An error the API explains, such as an expired session or a refused access.
class ApiException implements Exception {
  const ApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Client of the SmartPlant back-end API.
class ChatApi {
  ChatApi._();

  /// Address set in the settings, or the default one.
  static String get baseUrl => appSettings.serverUrl;

  /// The session token of the signed-in user, which the API checks on every request.
  static Map<String, String> get _authorization {
    final token = Supabase.instance.client.auth.currentSession?.accessToken;
    return token == null ? const {} : {'Authorization': 'Bearer $token'};
  }

  /// The message the API gives with an error, when it gives one.
  static String? _detail(http.Response response) {
    try {
      final detail = (jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>)['detail'];
      return detail is String ? detail : null;
    } catch (_) {
      return null;
    }
  }

  /// Full address of an image served by the API, such as /images/x.jpg.
  static String imageUrl(String path) => '$baseUrl$path';

  /// Sends a question to an assistant, with an optional photo, and returns the answer.
  static Future<ChatReply> ask(String question, {required Assistant assistant, XFile? photo}) async {
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/chat'))
      ..fields['question'] = question
      ..fields['assistant'] = assistant.name
      ..headers.addAll(_authorization);
    if (photo != null) {
      request.files.add(http.MultipartFile.fromBytes(
        'photo',
        await photo.readAsBytes(),
        filename: photo.name,
      ));
    }

    final response = await http.Response.fromStream(
      await request.send().timeout(const Duration(minutes: 2)),
    );
    return _reply(response);
  }

  /// Approves or rejects an action the assistant prepared, and returns what was done.
  static Future<ChatReply> decide(String approvalId, {required bool approved}) async {
    final response = await http
        .post(
          Uri.parse('$baseUrl/approvals/$approvalId'),
          headers: {..._authorization, 'Content-Type': 'application/json'},
          body: jsonEncode({'approved': approved}),
        )
        .timeout(const Duration(minutes: 1));
    return _reply(response);
  }

  static ChatReply _reply(http.Response response) {
    if (response.statusCode != 200) {
      throw ApiException(_detail(response) ?? 'Erreur du serveur (${response.statusCode}).');
    }
    return ChatReply.fromJson(jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>);
  }

  /// True when the API answers on /health at the given address.
  static Future<bool> isReachable([String? url]) async {
    try {
      final response = await http
          .get(Uri.parse('${url ?? baseUrl}/health'))
          .timeout(const Duration(seconds: 5));
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }
}
