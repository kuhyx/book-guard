/// Reads the command line and runs its verb, as argparse does in Python.
library;

import 'package:python_compat/arguments.dart';
import 'package:python_compat/python_compat.dart';

/// Runs a verb with its values, and gives the exit code.
typedef RunVerb = Future<int> Function(Map<String, Object> values);

/// What a verb does, what it takes and how it runs.
typedef Verb = ({String use, Arguments takes, RunVerb run});

/// Options that no command line may hold together.
const _apart = [('--week', '--month')];

/// An option of `status` that takes one word, or two with a space between.
const _spaced = '--at';

/// The command line of `book-guard`.
class CommandLine {
  /// Creates it. [emit] writes a line of output and [complain] one of errors.
  const new(this.verbs, {required this.emit, required this.complain});

  /// By name.
  final Map<String, Verb> verbs;

  /// Writes a line of output.
  final void Function(String line) emit;

  /// Writes a line of errors.
  final void Function(String line) complain;

  /// Runs [arguments] and gives the exit code: 2 for a wrong command line.
  Future<int> start(List<String> arguments) async {
    if (arguments.isEmpty) return _refuse('which command?\n$_usage');
    final [name, ...words] = arguments;
    if (name == '-h' || name == '--help') {
      emit(_usage);
      return 0;
    }
    final verb = verbs[name];
    if (verb == null) {
      return _refuse('no command ${pythonReprOf(name)}\n$_usage');
    }
    try {
      final read = verb.takes.read(_joined(words));
      if (read.unknown.isNotEmpty) {
        throw UsageError('unrecognized arguments: ${read.unknown.join(' ')}');
      }
      for (final (one, other) in _apart) {
        if (read.values.containsKey(one) && read.values.containsKey(other)) {
          throw UsageError('argument $other: not allowed with argument $one');
        }
      }
      return await verb.run(read.values);
    } on HelpAsked {
      emit(_usageOf(name, verb));
      return 0;
    } on UsageError catch (error) {
      return _refuse(error.message);
    }
  }

  int _refuse(String why) {
    complain('book-guard: error: $why');
    return 2;
  }

  static List<String> _joined(List<String> words) {
    final at = words.indexOf(_spaced) + 1;
    if (at == 0 || at + 1 >= words.length) return words;
    if (words[at].startsWith('-') || words[at + 1].startsWith('-')) {
      return words;
    }
    return [
      ...words.take(at),
      '${words[at]} ${words[at + 1]}',
      ...words.skip(at + 2),
    ];
  }

  String get _usage => [
    'usage: book-guard COMMAND ...',
    for (final MapEntry(key: name, value: verb) in verbs.entries)
      '  ${name.padRight(20)}${verb.use}',
  ].join('\n');

  static String _usageOf(String name, Verb verb) => [
    'usage: book-guard $name',
    for (final MapEntry(key: option, value: kind) in verb.takes.options.entries)
      if (kind.required)
        '$option ...'
      else
        '[$option${kind.values == 0 ? '' : ' ...'}]',
    for (final place in verb.takes.places) place.name,
  ].join(' ');
}
