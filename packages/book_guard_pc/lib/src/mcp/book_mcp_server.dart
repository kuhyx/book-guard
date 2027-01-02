/// Offers the [BookTools] to Claude over the standard input and output.
library;

import 'dart:convert';

import 'package:book_guard_pc/src/mcp/book_tools.dart';
import 'package:dart_mcp/server.dart';

// So a client runs them without a question. A tool that writes must not get
// this.
final _readOnly = ToolAnnotations(
  readOnlyHint: true,
  idempotentHint: true,
  openWorldHint: false,
);

const _statusHelp = '''
Pace, the current book, recent sessions and what is pending.

The same JSON the app reads (state.json), computed fresh.''';

const _searchHelp = '''
Passages of the current book's attached ebook most similar to the query.

Multilingual: a Polish query finds the English passage and vice versa. Returns an error string when no book or no book file is attached.''';

const _sessionHelp = '''
The book text between one session's start and end photos.

Exactly what the grader reads. "reason" says why it is empty when the photos could not be found in the book file.''';

/// The server; it ends when the input does.
base class BookMcpServer extends MCPServer with ToolsSupport {
  /// Serves [tools] on [channel].
  new(super.channel, BookTools tools)
    : super.fromStreamChannel(
        implementation: Implementation(name: 'book-guard', version: '1.0.0'),
      ) {
    void read(
      String name,
      String title,
      String help,
      ObjectSchema takes,
      Future<Map<String, Object?>> Function(Map<String, Object?> given) ask,
    ) => registerTool(
      Tool(
        name: name,
        title: title,
        description: help,
        inputSchema: takes,
        annotations: _readOnly,
      ),
      (request) async => _result(await ask(request.arguments ?? const {})),
    );
    read(
      'get_status',
      'Reading gate status',
      _statusHelp,
      ObjectSchema(),
      (_) => tools.status(),
    );
    read(
      'search_book',
      'Search the current book',
      _searchHelp,
      ObjectSchema(
        properties: {'query': StringSchema(), 'top': IntegerSchema()},
        required: ['query'],
      ),
      (given) => tools.search(
        given['query']! as String,
        top: (given['top'] as num? ?? 5).toInt(),
      ),
    );
    read(
      'session_text',
      'Book text a session covers',
      _sessionHelp,
      ObjectSchema(
        properties: {'session_id': StringSchema()},
        required: ['session_id'],
      ),
      (given) => tools.sessionText(given['session_id']! as String),
    );
  }

  static CallToolResult _result(Map<String, Object?> answer) => CallToolResult(
    content: [
      TextContent(text: const JsonEncoder.withIndent('  ').convert(answer)),
    ],
    structuredContent: answer,
  );
}
