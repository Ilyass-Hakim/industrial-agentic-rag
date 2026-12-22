import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../data/assistants.dart';
import '../navigation.dart';
import '../services/chat_api.dart';
import '../services/chat_history.dart';
import '../services/device_location.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/retrieval_steps.dart';
import 'bluetooth_page.dart';
import 'camera_page.dart';
import 'history_page.dart';
import 'nfc_page.dart';
import 'picture_page.dart';

/// The device tool that a new conversation opens with.
enum ChatStart { voice, photo, position }

/// A conversation with one assistant. Shown as its section of the sidebar,
/// or opened on its own from the history or the home screen.
class ChatPage extends StatefulWidget {
  const ChatPage({
    super.key,
    required this.assistant,
    this.conversationId,
    this.initialQuestion,
    this.draft,
    this.start,
    this.embedded = false,
  });

  final Assistant assistant;

  /// Reopens a saved conversation.
  final String? conversationId;

  /// Starts a new conversation with this question.
  final String? initialQuestion;

  /// Text written in the question field, for the user to complete.
  final String? draft;

  /// Opens the microphone, the camera or the GPS right away.
  final ChatStart? start;

  /// True inside the sidebar layout, where there is no back button.
  final bool embedded;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  late Conversation _conversation;
  final _speech = SpeechToText();
  XFile? _photo;
  Uint8List? _photoBytes;
  bool _waiting = false;
  bool _listening = false;
  bool _locating = false;

  /// The approval id of the action being approved or rejected.
  String? _deciding;
  String _textBeforeListening = '';

  List<ChatMessage> get _messages => _conversation.messages;

  @override
  void initState() {
    super.initState();
    final id = widget.conversationId;
    _conversation = (id == null ? null : chatHistory.find(id)) ?? chatHistory.create(widget.assistant);
    final question = widget.initialQuestion;
    _input.text = widget.draft ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (question != null) {
        _send(question);
      } else {
        _scrollToBottom();
      }
      switch (widget.start) {
        case ChatStart.voice:
          _toggleListening();
        case ChatStart.photo:
          _addPhoto();
        case ChatStart.position:
          _addPosition();
        case null:
          break;
      }
    });
  }

  @override
  void dispose() {
    if (_listening) _speech.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _newConversation() {
    if (_waiting) return;
    setState(() {
      _conversation = chatHistory.create(widget.assistant);
      _input.clear();
      _photo = null;
      _photoBytes = null;
    });
  }

  void _tell(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// Adds a photo to the question, from the camera or the gallery.
  Future<void> _addPhoto() async {
    final picker = ImagePicker();
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (kIsWeb || picker.supportsImageSource(ImageSource.camera))
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Prendre une photo'),
                onTap: () => Navigator.pop(sheet, ImageSource.camera),
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.pop(sheet, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    final XFile? photo;
    final Uint8List bytes;
    try {
      photo = kIsWeb && source == ImageSource.camera
          ? await openPage<XFile>(context, const CameraPage())
          : await picker.pickImage(source: source, maxWidth: 1280);
      if (photo == null) return;
      bytes = await photo.readAsBytes();
    } catch (error) {
      debugPrint('Photo failed: $error');
      if (mounted) _tell("Impossible d'ajouter la photo. Vérifiez l'accès à la caméra ou à la galerie.");
      return;
    }
    if (!mounted) return;
    setState(() {
      _photo = photo;
      _photoBytes = bytes;
    });
  }

  void _addText(String addition) {
    final text = [_input.text.trim(), addition].where((part) => part.isNotEmpty).join(' ');
    _input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
  }

  /// Writes the GPS position in the question. An empty SafeDoc question becomes an incident report to complete.
  Future<void> _addPosition() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final position = await currentPosition();
      if (!mounted) return;
      final coordinates = formatCoordinates(position.latitude, position.longitude);
      final report = _input.text.trim().isEmpty && widget.assistant == Assistant.safedoc;
      _addText(report ? 'Déclare un incident à la position GPS $coordinates : ' : '(position GPS $coordinates)');
    } on LocationException catch (error) {
      if (mounted) _tell(error.message);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// Writes in the question the equipment recognized by its NFC tag or its Bluetooth signal.
  Future<void> _addEquipment(Widget page) async {
    final equipment = await openPage<String>(context, page);
    if (equipment != null && mounted) _addText('Équipement $equipment : ');
  }

  void _removePhoto() => setState(() {
        _photo = null;
        _photoBytes = null;
      });

  Future<void> _send([String? text]) async {
    final question = (text ?? _input.text).trim();
    if (question.isEmpty || _waiting) return;
    if (_listening) _speech.stop();
    final conversation = _conversation;
    final photo = _photo;
    final photoBytes = _photoBytes;
    final userMessage = ChatMessage(text: question, fromUser: true, photo: photoBytes);

    setState(() {
      conversation.messages.add(userMessage);
      _input.clear();
      _photo = null;
      _photoBytes = null;
      _waiting = true;
      _listening = false;
    });
    _scrollToBottom();

    try {
      final reply = await ChatApi.ask(question, assistant: conversation.assistant, photo: photo);
      conversation.messages.add(ChatMessage.reply(reply));
      await chatHistory.save(conversation);
      if (!mounted) return;
      setState(() => _waiting = false);
      _scrollToBottom();
    } catch (error) {
      debugPrint('Chat request failed: $error');
      if (!mounted) return;
      setState(() {
        conversation.messages.remove(userMessage);
        _input.text = question;
        _photo = photo;
        _photoBytes = photoBytes;
        _waiting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(error))));
    }
  }

  /// Sends the user's decision on an action the assistant prepared, then shows what was done.
  Future<void> _decide(ChatMessage message, {required bool approved}) async {
    final action = message.action;
    if (action == null || _deciding != null) return;
    final conversation = _conversation;
    setState(() => _deciding = action.approvalId);
    try {
      final reply = await ChatApi.decide(action.approvalId, approved: approved);
      final index = conversation.messages.indexOf(message);
      if (index >= 0) conversation.messages[index] = message.decided(approved: approved);
      conversation.messages.add(ChatMessage.reply(reply));
      await chatHistory.save(conversation);
      if (!mounted) return;
      setState(() => _deciding = null);
      _scrollToBottom();
    } catch (error) {
      debugPrint('Decision failed: $error');
      if (!mounted) return;
      setState(() => _deciding = null);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(_errorText(error))));
    }
  }

  String _errorText(Object error) => error is ApiException
      ? error.message
      : "Le serveur ne répond pas. Vérifiez qu'il est lancé, et son adresse dans Paramètres.";

  void _onSpeechStatus(String status) {
    final stopped = status == SpeechToText.doneStatus || status == SpeechToText.notListeningStatus;
    if (stopped && mounted) setState(() => _listening = false);
  }

  void _onSpeechError(Object error) {
    if (mounted) setState(() => _listening = false);
  }

  /// Starts or stops dictation: the spoken words are written in the question field.
  Future<void> _toggleListening() async {
    if (_listening) {
      await _speech.stop();
      if (mounted) setState(() => _listening = false);
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final available = await _speech.initialize(onStatus: _onSpeechStatus, onError: _onSpeechError);
    _speech
      ..statusListener = _onSpeechStatus
      ..errorListener = _onSpeechError;
    if (!mounted) return;
    if (!available) {
      messenger.showSnackBar(const SnackBar(
        content: Text("La dictée n'est pas disponible. Autorisez l'accès au micro, puis réessayez."),
      ));
      return;
    }
    _textBeforeListening = _input.text.trim();
    setState(() => _listening = true);
    try {
      await _speech.listen(
        onResult: (result) {
          if (!mounted) return;
          final text = [_textBeforeListening, result.recognizedWords].where((part) => part.isNotEmpty).join(' ');
          _input.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
        },
        listenOptions: SpeechListenOptions(
          localeId: kIsWeb ? 'fr-FR' : 'fr_FR',
          listenMode: ListenMode.dictation,
          partialResults: true,
          cancelOnError: true,
          pauseFor: const Duration(seconds: 3),
          listenFor: const Duration(seconds: 60),
        ),
      );
    } catch (error) {
      debugPrint('Dictation failed: $error');
      if (mounted) setState(() => _listening = false);
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(),
            Expanded(child: _messages.isEmpty ? _welcome() : _conversationView()),
            if (_photoBytes != null) _photoPreview(),
            _deviceTools(),
            _composer(),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    final assistant = _conversation.assistant;
    return Container(
      padding: EdgeInsets.fromLTRB(widget.embedded ? 18 : 4, 10, 8, 12),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.colors.line))),
      child: Row(
        children: [
          if (!widget.embedded)
            IconButton(
              tooltip: 'Retour',
              onPressed: () => Navigator.maybePop(context),
              icon: const Icon(Icons.arrow_back_rounded),
            ),
          AssistantSign(assistant, size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(assistant.title, style: condensed(22, weight: FontWeight.w800)),
                const SizedBox(height: 2),
                Text(
                  assistant.role,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: context.colors.muted),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Historique',
            icon: const Icon(Icons.history_rounded),
            onPressed: () => openPage(context, const HistoryPage()),
          ),
          IconButton(
            tooltip: 'Nouvelle conversation',
            icon: const Icon(Icons.add_comment_outlined),
            onPressed: _messages.isEmpty ? null : _newConversation,
          ),
        ],
      ),
    );
  }

  /// Shown before the first question: what the assistant does and a few examples.
  Widget _welcome() {
    final c = context.colors;
    final assistant = _conversation.assistant;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 8, 22, 22),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: (constraints.maxHeight - 30).clamp(0.0, double.infinity)),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AssistantSign(assistant, size: 64),
              const SizedBox(height: 20),
              Text(assistant.welcome, style: display(40)),
              const SizedBox(height: 12),
              Text(assistant.intro, style: TextStyle(fontSize: 15.5, color: c.textSoft, height: 1.45)),
              const SizedBox(height: 22),
              for (final question in assistant.questions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Panel(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    onTap: () => _send(question),
                    child: Row(
                      children: [
                        Expanded(child: Text(question, style: const TextStyle(fontSize: 15))),
                        Icon(Icons.arrow_forward_rounded, size: 20, color: c.text),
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

  Widget _conversationView() {
    final c = context.colors;
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
      itemCount: _messages.length + (_waiting ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == _messages.length) {
          return Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 12),
            child: Container(
              padding: const EdgeInsets.fromLTRB(10, 14, 10, 12),
              decoration: BoxDecoration(border: Border.all(color: c.edge, width: 2)),
              child: const RetrievalSteps(running: true),
            ),
          );
        }
        final message = _messages[index];
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: message.fromUser ? _question(message) : _answer(message),
        );
      },
    );
  }

  Widget _question(ChatMessage message) {
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (message.photo != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Image.memory(message.photo!, height: 140),
              )
            else if (message.hasPhoto)
              const Padding(
                padding: EdgeInsets.only(bottom: 6),
                child: Tag('Photo jointe'),
              ),
            _UserBubble(message.text),
          ],
        ),
      ),
    );
  }

  /// What kind of answer it is, shown above it.
  String _answerLabel(ChatMessage message, int citations) => switch (message.status) {
        'refused' => 'Demande refusée',
        'clarification_needed' => 'Précision demandée',
        'not_found' => 'Absent des documents',
        'approval_required' => 'Brouillon à valider',
        _ => citations == 0
            ? 'Réponse'
            : 'Réponse, $citations source${citations > 1 ? 's' : ''} citée${citations > 1 ? 's' : ''}',
      };

  Widget _answer(ChatMessage message) {
    final citations = {for (final source in message.sources) source.label}.toList();
    final pictures = message.sources.take(3).where((source) => source.imageUrl != null).toList();
    final theme = Theme.of(context);
    final c = context.colors;
    final action = message.action;
    final body = MarkdownBody(
      data: message.text,
      styleSheet: MarkdownStyleSheet.fromTheme(theme).copyWith(
        p: TextStyle(fontSize: 15.5, height: 1.5, color: c.text),
        listBullet: TextStyle(fontSize: 15.5, color: c.text),
        strong: TextStyle(fontWeight: FontWeight.w700, color: c.text),
        a: TextStyle(color: c.text, decoration: TextDecoration.underline),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            AssistantSign(_conversation.assistant, size: 20),
            const SizedBox(width: 8),
            Text(
              _answerLabel(message, citations.length),
              style: TextStyle(fontSize: 12.5, color: message.status == 'refused' ? c.danger : c.muted),
            ),
          ],
        ),
        const SizedBox(height: 6),
        if (action != null)
          _ApprovalCard(
            action: action,
            decision: message.decision,
            busy: _deciding == action.approvalId,
            onDecide: (approved) => _decide(message, approved: approved),
          )
        else if (message.status == 'refused')
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(border: Border.all(color: c.danger, width: 2)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.block_rounded, color: c.danger),
                const SizedBox(width: 10),
                Expanded(child: body),
              ],
            ),
          )
        else
          body,
        if (message.uncertainties.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            color: c.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Incertitudes', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.muted)),
                const SizedBox(height: 4),
                for (final item in message.uncertainties)
                  Text('• $item', style: TextStyle(fontSize: 13.5, height: 1.4, color: c.textSoft)),
              ],
            ),
          ),
        ],
        for (final picture in pictures) _DocumentPicture(picture.label, ChatApi.imageUrl(picture.imageUrl!)),
        if (citations.isNotEmpty) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final citation in citations) Tag(citation, highlight: true)],
          ),
        ],
      ],
    );
  }

  /// The photo about to be sent, with a button to remove it.
  Widget _photoPreview() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 8, 8, 0),
      child: Row(
        children: [
          Image.memory(_photoBytes!, width: 52, height: 52, fit: BoxFit.cover),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _photo?.name ?? '',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: context.colors.muted),
            ),
          ),
          IconButton(
            tooltip: 'Retirer la photo',
            icon: const Icon(Icons.close_rounded),
            onPressed: _removePhoto,
          ),
        ],
      ),
    );
  }

  /// The position, and for MaintiDoc the equipment recognized by NFC or Bluetooth.
  Widget _deviceTools() {
    final tools = [
      (
        _locating ? Icons.gps_not_fixed : Icons.my_location,
        _locating ? 'Localisation…' : 'Ma position',
        _addPosition,
      ),
      if (widget.assistant == Assistant.maintidoc) ...[
        (Icons.nfc_rounded, 'NFC', () => _addEquipment(const NfcPage(picking: true))),
        (Icons.bluetooth, 'Bluetooth', () => _addEquipment(const BluetoothPage(picking: true))),
      ],
    ];
    return SizedBox(
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
        child: Row(
          children: [
            for (final (icon, label, action) in tools)
              TextButton.icon(
                onPressed: _waiting ? null : action,
                icon: Icon(icon, size: 18),
                label: Text(label),
              ),
          ],
        ),
      ),
    );
  }

  Widget _composer() {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                decoration: BoxDecoration(
                  color: _listening ? c.surface : c.background,
                  border: Border.all(color: _listening ? c.edge : c.lineStrong, width: _listening ? 2.5 : 1.5),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    IconButton(
                      tooltip: 'Joindre une photo',
                      icon: const Icon(Icons.photo_camera_outlined),
                      color: c.muted,
                      onPressed: _waiting ? null : _addPhoto,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _input,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => _send(),
                        decoration: InputDecoration(
                          hintText: _listening ? 'Je vous écoute…' : 'Votre question',
                          filled: false,
                          border: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          contentPadding: const EdgeInsets.fromLTRB(0, 14, 4, 14),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: _listening ? 'Arrêter la dictée' : 'Dicter la question',
                      icon: Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded),
                      color: _listening ? c.text : c.muted,
                      onPressed: _waiting ? null : _toggleListening,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
            _SendButton(onPressed: _waiting ? null : () => _send()),
          ],
        ),
      ),
    );
  }
}

/// A draft the assistant prepared, such as a ticket, with the buttons to approve or reject it.
class _ApprovalCard extends StatelessWidget {
  const _ApprovalCard({required this.action, required this.decision, required this.busy, required this.onDecide});

  final ProposedAction action;
  final String? decision;
  final bool busy;
  final ValueChanged<bool> onDecide;

  static const _labels = {
    'equipment_id': 'Équipement',
    'title': 'Titre',
    'location': 'Lieu',
    'severity': 'Gravité',
    'description': 'Description',
  };

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      decoration: BoxDecoration(border: Border.all(color: c.edge, width: 2)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const HazardStripe(height: 8),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(action.title, style: condensed(20, weight: FontWeight.w800)),
                const SizedBox(height: 10),
                for (final entry in action.arguments.entries)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _labels[entry.key] ?? entry.key,
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: c.muted),
                        ),
                        const SizedBox(height: 2),
                        Text('${entry.value}', style: TextStyle(fontSize: 15, height: 1.4, color: c.text)),
                      ],
                    ),
                  ),
                if (decision == null) ...[
                  Text("Rien n'est enregistré sans votre accord.", style: TextStyle(fontSize: 13, color: c.muted)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: busy ? null : () => onDecide(true),
                          icon: const Icon(Icons.check_rounded),
                          label: const Text('Approuver'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: busy ? null : () => onDecide(false),
                          icon: const Icon(Icons.close_rounded),
                          label: const Text('Refuser'),
                        ),
                      ),
                    ],
                  ),
                ] else
                  Tag(decision == 'approved' ? 'Approuvé' : 'Refusé', highlight: decision == 'approved'),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A picture of a cited page, shown whole with its source below. A tap opens it on the whole screen.
class _DocumentPicture extends StatelessWidget {
  const _DocumentPicture(this.label, this.url);

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: InkWell(
        onTap: () => openPage<void>(context, PicturePage(url: url, label: label)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              constraints: const BoxConstraints(maxHeight: 460),
              decoration: BoxDecoration(color: Colors.white, border: Border.all(color: c.line)),
              child: Image.network(
                url,
                width: double.infinity,
                fit: BoxFit.contain,
                loadingBuilder: (context, child, progress) =>
                    progress == null ? child : const SizedBox(height: 170),
                errorBuilder: (context, error, stackTrace) => const SizedBox.shrink(),
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Icon(Icons.zoom_in_rounded, size: 18, color: c.muted),
                const SizedBox(width: 5),
                Expanded(child: Text('$label, agrandir', style: TextStyle(fontSize: 13, color: c.muted))),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A question bubble, aligned on the right.
class _UserBubble extends StatelessWidget {
  const _UserBubble(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
      color: AppPalette.yellow,
      child: Text(text, style: const TextStyle(fontSize: 15, height: 1.4, color: AppPalette.onYellow)),
    );
  }
}

class _SendButton extends StatelessWidget {
  const _SendButton({this.onPressed});

  final VoidCallback? onPressed;

  static const _size = 50.0;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: 'Envoyer',
      child: Material(
        color: onPressed == null ? c.ink.withValues(alpha: 0.4) : c.ink,
        child: InkWell(
          onTap: onPressed,
          child: SizedBox(
            width: _size,
            height: _size,
            child: Icon(Icons.arrow_upward_rounded, color: c.onInk, size: _size * 0.52),
          ),
        ),
      ),
    );
  }
}
