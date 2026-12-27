import 'package:book_guard_app/src/phone_prompt_gen.dart';

/// One page as the phone knows it: its number and the text on it.
typedef PhonePage = ({int page, String text});

/// What the phone knows of a stretch and the summary of it. Mirrors the
/// PC's `build_prompt`; the goldens in `test/fixtures` hold the two equal.
class PhoneStretch {
  /// Creates the stretch.
  const new({
    required this.label,
    required this.isbn,
    required this.pages,
    required this.start,
    required this.end,
    required this.summary,
    this.check,
    this.ebook = false,
    this.span = '',
    this.checklist = const [],
  });

  /// `Title -- Author`.
  final String label;

  /// The book's ISBN.
  final String isbn;

  /// Pages read.
  final int pages;

  /// The first page.
  final PhonePage start;

  /// The last page.
  final PhonePage end;

  /// The summary to judge.
  final String summary;

  /// A check page in the middle, from older sessions.
  final PhonePage? check;

  /// Read in the app: [span] is the text itself.
  final bool ebook;

  /// The text of the stretch, when the phone has it.
  final String span;

  /// A rewrite: what the PC's previous grading said was missing.
  final List<String> checklist;

  /// The prompt for Claude on the phone.
  String get prompt => [
    'Book: $label (ISBN $isbn).',
    ...ebook ? _ebookLines() : _photoLines(),
    if (checklist.isNotEmpty) ...[
      phoneRewriteHead,
      for (final item in checklist) '- $item',
      phoneRewriteTail,
    ] else if (ebook)
      phoneEbookRules
    else if (span.isEmpty)
      phonePhotoRules
    else
      phoneSpanRules,
    phoneAnswer,
  ].join('\n');

  List<String> _ebookLines() {
    final intro =
        'The reader read this stretch in an e-book reader app, about pages '
        '${start.page}-${end.page - 1} of their paper copy ($pages pages; the '
        'e-book is another edition, so page numbers are estimates). Below is '
        'exactly the text they had on screen, from where they started to where '
        'they stopped.';
    return [
      intro,
      '--- the text they read ---',
      if (span.isEmpty) '(the text is not available)' else span,
      "--- the reader's summary of what they read ---",
      summary.trim(),
      '---',
      phoneEbookSeen,
    ];
  }

  List<String> _photoLines() {
    final middle = check;
    final shown = [
      (start, ' (where they started)'),
      if (middle != null) (middle, ' (a check page in the middle)'),
      (end, ' (where they STOPPED -- the last page read)'),
    ];
    final between = middle == null ? '' : ', a check page in between,';
    final intro =
        'The reader read pages ${start.page}-${end.page} ($pages pages). They '
        'photographed the page they started on'
        '$between and the page where they STOPPED -- the stop page was '
        'read too.';
    return [
      intro,
      'Transcribed text of those photos (OCR: expect garbled words):',
      for (final (page, role) in shown) _pageBlock(page, role),
      if (span.isNotEmpty) ...[phoneSpanHeader, span],
      "--- the reader's summary of what they read ---",
      summary.trim(),
      '---',
      if (span.isNotEmpty)
        phoneSpanSeen
      else
        phonePhotoSeen
            .replaceFirst('{shown}', '${shown.length}')
            .replaceFirst('{pages}', '$pages'),
    ];
  }

  String _pageBlock(PhonePage page, String role) {
    final text = page.text.isEmpty ? '(no legible text)' : page.text;
    return '--- page ${page.page}$role ---\n$text';
  }

  /// The short prompt for the small model; empty when there is no text for
  /// it to judge against, or more than it can be shown: it gives no verdict
  /// on pages it did not see.
  String get localPrompt {
    final text = span.isNotEmpty
        ? span
        : [start.text, check?.text ?? '', end.text].join('\n').trim();
    if (text.isEmpty || text.length > 2800) return '';
    return [
      'Book: $label.',
      '--- text of the pages ---',
      text,
      "--- the reader's summary ---",
      _cut(summary.trim(), 1200),
      '---',
      phoneLocalRules,
      phoneAnswer,
    ].join('\n');
  }

  static String _cut(String text, int length) =>
      text.length <= length ? text : text.substring(0, length);
}
