import 'package:flutter/material.dart';

import '../theme/hearth_theme.dart';

Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: HearthScope.of(context).card,
      title: Text(title),
      content: Text(message, style: const TextStyle(color: HearthColors.muted)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text(
            confirmLabel,
            style: const TextStyle(color: HearthColors.danger),
          ),
        ),
      ],
    ),
  );
  return result ?? false;
}