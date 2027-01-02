/// The server for Claude: the same tools and the same answers as in Python.
library;

import 'dart:async';
import 'dart:convert';

import 'package:book_guard_pc/src/book_files.dart';
import 'package:book_guard_pc/src/mcp/book_mcp_server.dart';
import 'package:book_guard_pc/src/mcp/book_tools.dart';
import 'package:stream_channel/stream_channel.dart';
import 'package:test/test.dart';

import 'reader.dart';
import 'steps.dart';
import 'words.dart';

/// No two of its best passages score the same: numpy orders equal ones as it
/// likes.
const _asked = 'strona7 słowo388';

/// A client of the server over the tools of [both].
class _Client {
  new(Steps both) {
    _server = BookMcpServer(
      _pipe.foreign,
      BookTools(both.home, pools: both.pools, embed: wordVectors),
    );
  }

  final _pipe = StreamChannelController<String>();
  late final BookMcpServer _server;
  late final StreamIterator<String> _answers = StreamIterator(
    _pipe.local.stream,
  );
  var _id = 0;

  void _send(Map<String, Object?> message) =>
      _pipe.local.sink.add(jsonEncode({'jsonrpc': '2.0', ...message}));

  Future<Map<String, Object?>> ask(String method, Object params) async {
    _send({'id': ++_id, 'method': method, 'params': params});
    expect(await _answers.moveNext(), isTrue);
    final answer = jsonDecode(_answers.current) as Map<String, Object?>;
    return answer['result']! as Map<String, Object?>;
  }

  Future<void> greet() async {
    await ask('initialize', {
      'protocolVersion': '2025-06-18',
      'capabilities': <String, Object?>{},
      'clientInfo': {'name': 'test', 'version': '1'},
    });
    _send({'method': 'notifications/initialized'});
  }

  Future<void> close() async {
    await _pipe.local.sink.close();
    await _server.done;
  }
}

void main() {
  test('the server lists and answers as in Python', () async {
    final both = Steps();
    final client = _Client(both);
    await client.greet();

    Future<void> call(
      String name, [
      Map<String, Object?> given = const {},
    ]) => both.step('tool', {'name': name, 'given': given}, () async {
      final said = await client.ask('tools/call', {
        'name': name,
        'arguments': given,
      });
      final text = (said['content']! as List).single as Map<String, Object?>;
      // A client may read either one.
      expect(jsonDecode(text['text']! as String), said['structuredContent']);
      return said['structuredContent'];
    });

    both.now = DateTime.utc(2026, 12, 11, 7);
    await both.step('tools', {}, () async {
      final listed = await client.ask('tools/list', <String, Object?>{});
      return [
        for (final tool in listed['tools']! as List)
          if (tool case {
            'name': final name,
            'title': final title,
            'annotations': {'readOnlyHint': final hint},
            'inputSchema': final Map<String, Object?> takes,
          })
            [
              name,
              title,
              hint,
              takes['required'] ?? <Object>[],
              {
                for (final MapEntry(:key, :value)
                    in (takes['properties'] as Map? ?? {}).entries)
                  key: (value as Map)['type'],
              },
            ],
      ];
    });
    await call('get_status');
    await call('search_book', {'query': _asked});
    await call('session_text', {'session_id': "it's none"});

    final sessions = await seedReader(both);
    both.putText('Reading/books/book.txt', readerBook);
    await both.step('index', {}, () async {
      return [
        await both.home.markWaiting(),
        await both.home.indexBooks(embed: wordVectors),
      ];
    });
    await call('get_status');
    for (final top in [null, 1, 3, 0, 99]) {
      await call('search_book', {'query': _asked, 'top': ?top});
    }
    for (final id in [...sessions, 'session:none']) {
      await call('session_text', {'session_id': id});
    }
    final said = await both.compare([]);
    expect(said[2], {'error': contains('no book file attached')});
    expect(
      said.whereType<Map<String, Object?>>().where(
        (one) => '${one['text'] ?? ''}'.contains('strona12'),
      ),
      isNotEmpty,
      reason: 'a session has its text',
    );
    await client.close();
  });
}
