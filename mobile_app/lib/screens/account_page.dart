import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../navigation.dart';
import '../services/auth_service.dart';
import '../services/chat_history.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'history_page.dart';
import 'settings_page.dart';

/// The visitor's account: profile, statistics, history, settings, sign out.
class AccountPage extends StatelessWidget {
  const AccountPage({super.key});

  Future<void> _editName(BuildContext context, String currentName) async {
    final controller = TextEditingController(text: currentName);
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Modifier le nom'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: fieldDecoration('Nom complet', Icons.person_outline),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            style: TextButton.styleFrom(foregroundColor: context.colors.muted),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text),
            child: const Text('Enregistrer'),
          ),
        ],
      ),
    );
    if (name == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final error = await authService.updateName(name);
    if (error != null) messenger.showSnackBar(SnackBar(content: Text(error)));
  }

  Future<void> _signOut(BuildContext context) async {
    final confirmed = await confirm(
      context,
      title: 'Se déconnecter ?',
      message: 'Vos conversations restent enregistrées sur cet appareil.',
      action: 'Se déconnecter',
      destructive: true,
    );
    if (confirmed) await authService.signOut();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: ListenableBuilder(
          listenable: Listenable.merge([authService, chatHistory]),
          builder: (context, _) {
            final user = authService.currentUser;
            if (user == null) return const SizedBox.shrink();

            return ListView(
              padding: const EdgeInsets.only(bottom: 28),
              children: [
                const PageTitle('Compte'),
                const SizedBox(height: 22),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Panel(
                        child: Row(
                          children: [
                            _ProfilePhoto(user: user),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    user.name,
                                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    user.email,
                                    overflow: TextOverflow.ellipsis,
                                    style: mono(size: 12, color: c.muted),
                                  ),
                                  const SizedBox(height: 8),
                                  Tag('Rôle : ${user.roleLabel}'),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Modifier le nom',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => _editName(context, user.name),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(child: _Stat(value: chatHistory.questionCount, label: 'Questions posées')),
                          const SizedBox(width: 12),
                          Expanded(child: _Stat(value: chatHistory.conversations.length, label: 'Conversations')),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Panel(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            ListTile(
                              leading: const Icon(Icons.history_rounded),
                              title: const Text('Historique des conversations'),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => openPage(context, const HistoryPage()),
                            ),
                            ListTile(
                              leading: const Icon(Icons.tune_rounded),
                              title: const Text('Paramètres'),
                              trailing: const Icon(Icons.chevron_right_rounded),
                              onTap: () => openPage(context, const SettingsPage()),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Panel(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: ListTile(
                          leading: Icon(Icons.logout_rounded, color: c.danger),
                          title: Text('Se déconnecter', style: TextStyle(color: c.danger)),
                          onTap: () => _signOut(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

enum _PhotoAction { camera, gallery, remove }

/// The visitor's photo, or initials, inside a thick frame.
/// A tap offers to take a photo, pick one from the gallery or remove it.
class _ProfilePhoto extends StatefulWidget {
  const _ProfilePhoto({required this.user});

  final UserAccount user;

  @override
  State<_ProfilePhoto> createState() => _ProfilePhotoState();
}

class _ProfilePhotoState extends State<_ProfilePhoto> {
  final _picker = ImagePicker();
  bool _saving = false;

  Future<void> _change() async {
    final canUseCamera = _picker.supportsImageSource(ImageSource.camera);
    final action = await showModalBottomSheet<_PhotoAction>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Photo de profil', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
            ),
            if (canUseCamera)
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('Prendre une photo'),
                onTap: () => Navigator.pop(context, _PhotoAction.camera),
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choisir dans la galerie'),
              onTap: () => Navigator.pop(context, _PhotoAction.gallery),
            ),
            if (widget.user.avatarUrl != null)
              ListTile(
                leading: Icon(Icons.delete_outline, color: context.colors.danger),
                title: Text('Retirer la photo', style: TextStyle(color: context.colors.danger)),
                onTap: () => Navigator.pop(context, _PhotoAction.remove),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (action == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    final String? error;
    if (action == _PhotoAction.remove) {
      setState(() => _saving = true);
      error = await authService.removeAvatar();
    } else {
      final camera = action == _PhotoAction.camera;
      final XFile? photo;
      try {
        photo = await _picker.pickImage(
          source: camera ? ImageSource.camera : ImageSource.gallery,
          preferredCameraDevice: CameraDevice.front,
          maxWidth: 512,
          maxHeight: 512,
          imageQuality: 85,
        );
      } catch (_) {
        messenger.showSnackBar(SnackBar(
          content: Text(camera ? "Impossible d'ouvrir l'appareil photo" : "Impossible d'ouvrir la galerie"),
        ));
        return;
      }
      if (photo == null || !mounted) return;
      setState(() => _saving = true);
      final bytes = await photo.readAsBytes();
      error = await authService.updateAvatar(bytes, photo.mimeType ?? 'image/jpeg');
    }

    if (!mounted) return;
    setState(() => _saving = false);
    messenger.showSnackBar(SnackBar(
      content: Text(error ?? (action == _PhotoAction.remove ? 'Photo retirée' : 'Photo de profil mise à jour')),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      label: 'Changer la photo de profil',
      child: InkResponse(
        onTap: _saving ? null : _change,
        radius: 36,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Stack(
            children: [
              Container(
                width: 60,
                height: 60,
                padding: const EdgeInsets.all(2.5),
                color: c.edge,
                child: UserAvatar(widget.user, size: 55),
              ),
              if (_saving)
                const Positioned.fill(
                  child: Padding(
                    padding: EdgeInsets.all(18),
                    child: CircularProgressIndicator(strokeWidth: 2.5),
                  ),
                ),
              Positioned(
                right: 0,
                bottom: 0,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    color: AppPalette.yellow,
                    border: Border.all(color: c.background, width: 2),
                  ),
                  child: const Icon(Icons.photo_camera, size: 12, color: AppPalette.onYellow),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.value, required this.label});

  final int value;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$value', style: display(44)),
          const SizedBox(height: 6),
          Text(label, style: TextStyle(fontSize: 13, color: context.colors.muted)),
        ],
      ),
    );
  }
}
