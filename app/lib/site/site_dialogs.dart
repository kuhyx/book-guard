/// The browser version's dialogs: grading, a new book, reset.
library;

import 'package:book_guard_app/site/grading.dart';
import 'package:book_guard_app/site/site_pc.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Copy the prompt to a chatbot, paste its answer back.
class GradeDialog extends StatefulWidget {
  /// Creates the dialog for one waiting summary.
  const new({
    required this.pc,
    required this.id,
    required this.prompt,
    super.key,
  });

  /// Where the verdict goes.
  final SitePc pc;

  /// The session.
  final String id;

  /// What the chatbot is asked.
  final String prompt;

  @override
  State<GradeDialog> createState() => _GradeDialogState();
}

class _GradeDialogState extends State<GradeDialog> {
  final _answer = TextEditingController();
  bool _show = false;
  bool _copied = false;
  String? _error;

  @override
  void dispose() {
    _answer.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    try {
      await Clipboard.setData(ClipboardData(text: widget.prompt));
      if (mounted) setState(() => _copied = true);
    } on PlatformException {
      // No clipboard access: show the text to select by hand.
      if (mounted) setState(() => _show = true);
    }
  }

  Future<void> _save() async {
    final verdict = parseVerdict(_answer.text);
    if (verdict == null) {
      setState(() => _error = 'No {"passed": ...} object in that answer.');
      return;
    }
    await widget.pc.grade(widget.id, verdict);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Grade with your chatbot'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          '1. Copy the prompt into any chatbot you use.\n'
          '2. Paste its whole answer below.',
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _copy,
          icon: Icon(_copied ? Icons.check : Icons.copy),
          label: Text(_copied ? 'Copied' : 'Copy prompt'),
        ),
        TextButton(
          onPressed: () => setState(() => _show = !_show),
          child: Text(_show ? 'Hide prompt' : 'Show prompt'),
        ),
        if (_show) SelectableText(widget.prompt),
        TextField(
          controller: _answer,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: "The chatbot's answer",
            errorText: _error,
            errorMaxLines: 3,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _save, child: const Text('Apply verdict')),
    ],
  );
}

/// Title, author and last page of the visitor's own book.
class NewBookDialog extends StatefulWidget {
  /// Creates the dialog.
  const new({required this.pc, super.key});

  /// Where the book goes.
  final SitePc pc;

  @override
  State<NewBookDialog> createState() => _NewBookDialogState();
}

class _NewBookDialogState extends State<NewBookDialog> {
  final _title = TextEditingController();
  final _author = TextEditingController();
  final _pages = TextEditingController();
  String? _error;

  @override
  void dispose() {
    for (final c in [_title, _author, _pages]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _add() async {
    final pages = int.tryParse(_pages.text.trim());
    if (_title.text.trim().isEmpty || pages == null || pages < 1) {
      setState(() => _error = 'A title and the last page number, please.');
      return;
    }
    await widget.pc.addBook(_title.text.trim(), _author.text.trim(), pages);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('New book'),
    scrollable: true,
    content: Column(
      children: [
        TextField(
          controller: _title,
          decoration: const InputDecoration(labelText: 'Title'),
        ),
        TextField(
          controller: _author,
          decoration: const InputDecoration(labelText: 'Author'),
        ),
        TextField(
          controller: _pages,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'Last page of your copy',
            errorText: _error,
            errorMaxLines: 2,
          ),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _add, child: const Text('Add book')),
    ],
  );
}

/// Which records to start again from: true sample, false empty, null cancel.
class ResetDialog extends StatelessWidget {
  /// Creates the dialog.
  const new({super.key});

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Start again?'),
    content: const Text('Everything saved in this browser is replaced.'),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: const Text('Empty'),
      ),
      FilledButton(
        onPressed: () => Navigator.of(context).pop(true),
        child: const Text('Sample data'),
      ),
    ],
  );
}
