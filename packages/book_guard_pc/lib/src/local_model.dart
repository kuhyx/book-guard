/// The model that answers when Claude does not: the same call, on ollama.
///
/// Measured on 15 real summaries: the dense `qwen3:32b` agrees with Claude on
/// 14; the faster models failed real ones for going past the photos. A page of
/// contents only has to be copied, so there the fast one with eyes does it.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:book_guard_pc/src/model_answer.dart';
import 'package:book_guard_pc/src/model_error.dart';
import 'package:gatelock/gatelock.dart' show GateLog;
import 'package:python_compat/python_compat.dart';

/// Grades summaries; sees no photos.
const localModel = 'qwen3:32b';

/// Reads the contents from a photo.
const localVisionModel = 'qwen3-vl:30b-a3b-instruct';

/// The longest call: a cold start loads 20 GB first.
const localTimeout = Duration(seconds: 180);

/// The shortest one: that start and an answer still fit.
const localFloor = Duration(seconds: 45);

const _smallestWindow = 8192;
const _windowStep = 4096;
const _charsPerToken = 3;
const _answerTokens = 1024;
const _imageTokens = 4096;

/// The window that [text], [images] photos and the answer fit in.
///
/// ollama cuts a longer prompt without a word, and a grader would judge half a
/// book. In steps, so that the votes on one prompt share one load.
int windowFor(String text, {int images = 0}) {
  final need =
      text.runes.length ~/ _charsPerToken +
      images * _imageTokens +
      _answerTokens;
  return max(_smallestWindow, (need / _windowStep).ceil() * _windowStep);
}

/// How long a call may take if [left] is what is left of the grace.
Duration leash(Duration left) => left < localFloor
    ? localFloor
    : left > localTimeout
    ? localTimeout
    : left;

/// The models of ollama.
class LocalModel {
  /// Creates it; [host] is where ollama listens.
  const new(this._warn, {this.host = '127.0.0.1:11434'});

  final GateLog _warn;

  /// Its address.
  final String host;

  /// The object that it answers with. Asks once more if it was no JSON. Throws
  /// [ModelUnavailable].
  Future<Map<String, Object?>> ask(
    String system,
    String prompt, {
    List<String> images = const [],
    Duration patience = localTimeout,
  }) async {
    try {
      return await _once(system, prompt, images, patience);
    } on ModelUnavailable catch (error) {
      if (!error.malformed) rethrow;
      _warn('asking the local model again after malformed JSON: $error');
    }
    return await _once(system, prompt + retryNote, images, patience);
  }

  Future<Map<String, Object?>> _once(
    String system,
    String prompt,
    List<String> images,
    Duration patience,
  ) async {
    final client = HttpClient();
    final Object? content;
    try {
      content = await _post(
        client,
        jsonEncode({
          'model': images.isEmpty ? localModel : localVisionModel,
          'stream': false,
          // It thinks by default: minutes for each vote.
          'think': false,
          'messages': [
            {'role': 'system', 'content': system},
            {
              'role': 'user',
              'content': prompt,
              if (images.isNotEmpty) 'images': images,
            },
          ],
          'options': {
            'num_ctx': windowFor(system + prompt, images: images.length),
          },
        }),
      ).timeout(patience);
    } on IOException catch (error) {
      throw ModelUnavailable('local model unavailable: $error');
    } on TimeoutException {
      throw const ModelUnavailable('local model unavailable: timed out');
    } on FormatException catch (error) {
      throw ModelUnavailable('local model unavailable: $error');
    } finally {
      client.close(force: true);
    }
    return parseAnswer(pythonStrOf(content), localModel);
  }

  Future<Object?> _post(HttpClient client, String body) async {
    final request = await client.postUrl(Uri.parse('http://$host/api/chat'));
    request.headers.contentType = ContentType.json;
    request.add(utf8.encode(body));
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('HTTP Error ${response.statusCode}');
    }
    final reply = jsonDecode(text);
    final message = reply is Map ? reply['message'] : null;
    if (message is! Map || !message.containsKey('content')) {
      throw const FormatException('a reply without a message');
    }
    return message['content'];
  }
}
