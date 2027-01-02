/// Runs the Python twin for a test: one JSON job in, its answer out.
library;

import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';

/// What `test/[script]` prints for [job].
Future<Object?> askPython(
  String script,
  Map<String, Object?> job, {
  Map<String, String> environment = const {},
}) async {
  final run = await Process.start(
    '/usr/bin/python3',
    ['test/$script'],
    environment: {'PYTHONPATH': '../..', ...environment},
  );
  run.stdin.write(jsonEncode(job));
  await run.stdin.close();
  final (out, err) = await (
    run.stdout.transform(utf8.decoder).join(),
    run.stderr.transform(utf8.decoder).join(),
  ).wait;
  expect(await run.exitCode, 0, reason: err);
  return jsonDecode(out);
}
