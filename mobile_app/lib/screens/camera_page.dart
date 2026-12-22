import 'package:camera/camera.dart';
import 'package:flutter/material.dart';

import '../widgets/common.dart';

/// Takes a photo with the camera of the computer, in a browser. Phones use their own camera app.
class CameraPage extends StatefulWidget {
  const CameraPage({super.key});

  @override
  State<CameraPage> createState() => _CameraPageState();
}

class _CameraPageState extends State<CameraPage> {
  CameraController? _camera;
  bool _failed = false;
  bool _taking = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _camera?.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      final camera = cameras.firstWhere(
        (camera) => camera.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      controller = CameraController(camera, ResolutionPreset.high, enableAudio: false);
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }
      setState(() => _camera = controller);
    } catch (error) {
      debugPrint('Camera failed: $error');
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _take() async {
    final camera = _camera;
    if (camera == null || _taking) return;
    setState(() => _taking = true);
    try {
      final photo = await camera.takePicture();
      if (mounted) Navigator.pop(context, photo);
    } catch (error) {
      debugPrint('Photo failed: $error');
      if (mounted) setState(() => _taking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera;
    return Scaffold(
      appBar: AppBar(title: const Text('Prendre une photo')),
      body: _failed
          ? const EmptyState(
              icon: Icons.no_photography_outlined,
              title: 'Caméra indisponible',
              message: "Autorisez l'accès à la caméra, puis réessayez.",
            )
          : camera == null
              ? const Center(child: CircularProgressIndicator())
              : Column(
                  children: [
                    Expanded(child: Center(child: CameraPreview(camera))),
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: AccentButton(
                        label: 'Prendre la photo',
                        icon: Icons.photo_camera_outlined,
                        loading: _taking,
                        onPressed: _take,
                      ),
                    ),
                  ],
                ),
    );
  }
}
