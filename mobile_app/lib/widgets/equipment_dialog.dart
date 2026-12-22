import 'package:flutter/material.dart';

import 'common.dart';

/// Asks for the identifier of an equipment. Returns null when cancelled.
Future<String?> askEquipmentId(BuildContext context, {required String title}) {
  return showDialog<String>(context: context, builder: (_) => _EquipmentDialog(title: title));
}

class _EquipmentDialog extends StatefulWidget {
  const _EquipmentDialog({required this.title});

  final String title;

  @override
  State<_EquipmentDialog> createState() => _EquipmentDialogState();
}

class _EquipmentDialogState extends State<_EquipmentDialog> {
  final _id = TextEditingController(text: 'SAN-LAB-2000');

  @override
  void dispose() {
    _id.dispose();
    super.dispose();
  }

  void _submit() {
    final id = _id.text.trim().toUpperCase();
    if (id.isNotEmpty) Navigator.pop(context, id);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _id,
        autofocus: true,
        textCapitalization: TextCapitalization.characters,
        onSubmitted: (_) => _submit(),
        decoration: fieldDecoration("Identifiant de l'équipement", Icons.precision_manufacturing_outlined),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(onPressed: _submit, child: const Text('Enregistrer')),
      ],
    );
  }
}
