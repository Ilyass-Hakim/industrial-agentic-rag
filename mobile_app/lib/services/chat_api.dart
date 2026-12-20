import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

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

/// The answer of an assistant and the checked sources it cites.
class ChatReply {
  const ChatReply({required this.answer, required this.sources});

  factory ChatReply.fromJson(Map<String, dynamic> json) => ChatReply(
        answer: json['answer'] as String,
        sources: ((json['citations'] ?? json['sources'] ?? const []) as List)
            .map((source) => ChatSource.fromJson(source as Map<String, dynamic>))
            .toList(),
      );

  final String answer;
  final List<ChatSource> sources;
}

/// Client of the SmartPlant back-end API.
class ChatApi {
  ChatApi._();

  /// Address set in the settings, or the default one.
  static String get baseUrl => appSettings.serverUrl;

  /// Full address of an image served by the API, such as /images/x.jpg.
  static String imageUrl(String path) => '$baseUrl$path';

  /// Sends a question to an assistant, with an optional photo, and returns the answer.
  static Future<ChatReply> ask(String question, {required Assistant assistant, XFile? photo}) async {
    final request = http.MultipartRequest('POST', Uri.parse('$baseUrl/chat'))
      ..fields['question'] = question
      ..fields['assistant'] = assistant.name;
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
    if (response.statusCode != 200) {
      throw Exception('Server error ${response.statusCode}');
    }
    final json = jsonDecode(utf8.decode(response.bodyBytes));
    return ChatReply.fromJson(json as Map<String, dynamic>);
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
