import 'package:flutter/material.dart';

import '../widgets/common.dart';

/// A picture of a document on the whole screen, to zoom and move.
class PicturePage extends StatelessWidget {
  const PicturePage({super.key, required this.url, required this.label});

  final String url;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(label, overflow: TextOverflow.ellipsis)),
      body: ColoredBox(
        color: Colors.white,
        child: InteractiveViewer(
          maxScale: 6,
          child: SizedBox.expand(
            child: Image.network(
              url,
              fit: BoxFit.contain,
              errorBuilder: (context, error, stackTrace) => const EmptyState(
                icon: Icons.broken_image_outlined,
                title: 'Image indisponible',
                message: 'Vérifiez que le serveur est lancé.',
              ),
            ),
          ),
        ),
      ),
    );
  }
}
