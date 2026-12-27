import 'dart:convert';
import 'dart:io';

import 'package:book_guard_app/src/phone_prompt.dart';
import 'package:flutter_test/flutter_test.dart';

PhonePage? _page(Object? json) => json is Map<String, dynamic>
    ? (page: json['page'] as int, text: json['text'] as String)
    : null;

PhoneStretch _stretch(Map<String, dynamic> c) => PhoneStretch(
  label: c['label'] as String,
  isbn: c['isbn'] as String,
  pages: c['pages'] as int,
  start: _page(c['start'])!,
  check: _page(c['check']),
  end: _page(c['end'])!,
  ebook: c['ebook'] as bool,
  span: c['span'] as String,
  checklist: (c['checklist'] as List<Object?>).cast<String>(),
  summary: c['summary'] as String,
);

void main() {
  final cases = (jsonDecode(
    File('test/fixtures/phone_prompt_goldens.json').readAsStringSync(),
  ) as Map<String, dynamic>).cast<String, Map<String, dynamic>>();

  for (final MapEntry(:key, :value) in cases.entries) {
    test("$key: the prompt is the PC's, asking only for a verdict", () {
      expect(_stretch(value).prompt, value['prompt']);
    });
  }

  PhoneStretch long(int pageChars) => PhoneStretch(
    label: 'L',
    isbn: 'i',
    pages: 2,
    start: (page: 1, text: ''),
    end: (page: 2, text: ''),
    span: 'a' * pageChars,
    summary: 'b' * 5000,
  );

  test('the small model judges only pages it is shown whole', () {
    expect(long(2800).localPrompt, contains('a' * 2800));
    expect(long(2800).localPrompt.length, lessThan(4700));
    expect(long(2801).localPrompt, '');
  });

  test('without any page text there is nothing for it to judge', () {
    const stretch = PhoneStretch(
      label: 'L',
      isbn: 'i',
      pages: 2,
      start: (page: 1, text: ''),
      end: (page: 2, text: ''),
      summary: 's',
    );
    expect(stretch.localPrompt, '');
    expect(stretch.prompt, contains('(no legible text)'));
  });
}
