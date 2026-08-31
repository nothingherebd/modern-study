import 'package:flutter/material.dart';
import '../../data/models/subtopic.dart';

/// Returns the title/description/required values the user entered, or null
/// if they cancelled. The caller (TopicDetailScreen) owns actually
/// creating/updating the [Subtopic] via the repository.
Future<({String title, String description, bool required})?> showSubtopicDialog(
  BuildContext context, {
  Subtopic? existing,
}) {
  final titleCtrl = TextEditingController(text: existing?.title ?? '');
  final descCtrl = TextEditingController(text: existing?.description ?? '');
  bool required = existing?.required ?? true;

  return showDialog<({String title, String description, bool required})>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(existing == null ? 'Add subtopic' : 'Edit subtopic'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              autofocus: true,
              decoration: const InputDecoration(labelText: 'Title', hintText: 'e.g. Diagnosis'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: descCtrl,
              decoration: const InputDecoration(labelText: 'Description (optional)'),
              maxLines: 2,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: required,
              title: const Text('Counts toward topic progress'),
              subtitle: const Text('Turn off for optional/deeper sections'),
              onChanged: (v) => setState(() => required = v ?? true),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) return;
              Navigator.pop(ctx, (title: title, description: descCtrl.text.trim(), required: required));
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
