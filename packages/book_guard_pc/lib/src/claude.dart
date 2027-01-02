/// One call of Claude that knows nothing but what it is given.
///
/// It goes through the `claude` program, as that has the login. The flags keep
/// the settings, the hooks, the tools and every CLAUDE.md of this PC out of it;
/// photos travel in the message itself.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:book_guard_pc/src/book_home.dart';
import 'package:book_guard_pc/src/claude_outage.dart';
import 'package:book_guard_pc/src/limits.dart';
import 'package:book_guard_pc/src/model_answer.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:book_guard_pc/src/verdict.dart';
import 'package:python_compat/python_compat.dart';

/// The model of each call, unless a command names another for one run. No
/// setting: a stored default gets old.
const defaultModel = 'haiku';

// Without a cap it thought for 75 s about one sentence; with it, 11 s.
const _thinkingTokens = '1024';
const _whyLength = 300;

/// The `claude` program.
class Claude {
  /// Creates it. [program] is a whole path, as a unit has no PATH of a shell.
  const new(this._home, {required this.program, this.patience = claudeTimeout});

  final BookHome _home;

  /// Where it is.
  final String program;

  /// The longest call.
  final Duration patience;

  /// The object that Claude answers with. Asks once more if it was no JSON.
  ///
  /// A failure goes to the error log and marks the outage; the next answer ends
  /// that. Throws [ModelUnavailable].
  Future<Map<String, Object?>> ask(
    String system,
    String prompt, {
    List<String> images = const [],
    String model = defaultModel,
    Future<void>? stop,
  }) async {
    final Map<String, Object?> answer;
    try {
      answer = await _twice(system, prompt, images, model, stop);
    } on ModelUnavailable catch (error) {
      if (error is! Stopped) _home.claudeFailed(error.message);
      rethrow;
    }
    _home.claudeOk();
    return answer;
  }

  Future<Map<String, Object?>> _twice(
    String system,
    String prompt,
    List<String> images,
    String model,
    Future<void>? stop,
  ) async {
    try {
      return await _once(system, _message(prompt, images), model, stop);
    } on ModelUnavailable catch (error) {
      if (!error.malformed) rethrow;
      _home.warn('asking Claude again after malformed JSON: $error');
    }
    final again = _message(prompt + retryNote, images);
    return await _once(system, again, model, stop);
  }

  Future<Map<String, Object?>> _once(
    String system,
    String message,
    String model,
    Future<void>? stop,
  ) async {
    final Process run;
    try {
      run = await Process.start(
        program,
        _arguments(system, model),
        workingDirectory: '/',
        environment: {'MAX_THINKING_TOKENS': _thinkingTokens},
      );
    } on ProcessException catch (error) {
      throw ModelUnavailable('claude could not be run: $error');
    }
    String? cutShort;
    void end(String why) {
      cutShort ??= why;
      run.kill(ProcessSignal.sigkill);
    }

    final clock = Timer(
      patience,
      () => end('no answer after ${patience.inSeconds} s'),
    );
    unawaited(stop?.then((_) => end('')));
    // A program that ends early closes its end of the pipe.
    unawaited(run.stdin.done.then((_) {}, onError: (_) {}));
    run.stdin.write('$message\n');
    unawaited(run.stdin.close().then((_) {}, onError: (_) {}));
    final (out, problems, code) = await (
      _textOf(run.stdout),
      _textOf(run.stderr),
      run.exitCode,
    ).wait;
    clock.cancel();
    if (cutShort case final why?) {
      throw why.isEmpty
          ? const Stopped()
          : ModelUnavailable('claude could not be run: $why');
    }
    if (code != 0) {
      final reason = whyFailed(out);
      _home.warn('claude exited $code: $reason ${_end(problems, 400)}');
      throw ModelUnavailable('claude exited $code: $reason');
    }
    return parseResult(out);
  }
}

/// The call was ended, as another one had failed already.
class Stopped extends ModelUnavailable {
  /// Creates it.
  const new() : super('the call was ended');
}

Future<String> _textOf(Stream<List<int>> bytes) =>
    bytes.transform(const Utf8Decoder(allowMalformed: true)).join();

List<String> _arguments(String system, String model) => [
  '-p', //
  '--input-format', 'stream-json',
  '--output-format', 'stream-json',
  '--verbose',
  '--setting-sources', '',
  '--tools', '',
  '--strict-mcp-config',
  '--no-session-persistence',
  '--model', model,
  '--system-prompt', system,
];

String _message(String prompt, List<String> images) => pythonJsonEncode({
  'type': 'user',
  'message': {
    'role': 'user',
    'content': [
      for (final data in images)
        {
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': 'image/jpeg',
            'data': data,
          },
        },
      {'type': 'text', 'text': prompt},
    ],
  },
});

List<Map<String, Object?>> _results(String out) => [
  for (final line in pythonSplitLines(out))
    if (line.startsWith('{') &&
        line.replaceAll(' ', '').contains('"type":"result"'))
      ?_row(line),
];

Map<String, Object?>? _row(String line) {
  try {
    final row = pythonJsonDecode(line);
    return row is Map<String, Object?> ? row : null;
  } on FormatException {
    // A line that was cut short.
    return null;
  }
}

/// Why it failed, in the words of the program: the text of its last result, or
/// the end of [out].
String whyFailed(String out) {
  if (_results(out).lastOrNull case final last?) {
    final said = last['result'];
    final status = last['api_error_status'];
    final text = [
      if (pythonTruthOf(said)) pythonStrip(pythonStrOf(said)),
      if (pythonTruthOf(status)) '(API status ${pythonStrOf(status)})',
    ].where((part) => part.isNotEmpty).join(' ');
    if (text.isNotEmpty) return cut(text, _whyLength);
  }
  final tail = _end(pythonStrip(out), _whyLength);
  return tail.isEmpty ? 'no output' : tail;
}

String _end(String text, int count) {
  final signs = text.runes.toList();
  return signs.length <= count
      ? text
      : String.fromCharCodes(signs.skip(signs.length - count));
}

/// The object in the last result of [out]. Throws [ModelUnavailable] without
/// one.
Map<String, Object?> parseResult(String out) {
  final last = _results(out).lastOrNull;
  if (last == null || pythonTruthOf(last['is_error'])) {
    throw ModelUnavailable(
      'claude returned no successful result: ${whyFailed(out)}',
    );
  }
  return parseAnswer(pythonStrOf(last['result'] ?? ''), 'claude');
}
