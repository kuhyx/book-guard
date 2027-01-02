/// The commands for other programs: the other PCs, and Claude.
library;

import 'dart:io';

import 'package:book_guard_pc/src/cli/command_line.dart';
import 'package:book_guard_pc/src/cli/program.dart';
import 'package:book_guard_pc/src/mcp/book_mcp_server.dart';
import 'package:book_guard_pc/src/mcp/book_tools.dart';
import 'package:book_guard_pc/src/publish.dart';
import 'package:book_guard_pc/src/snapshot.dart';
import 'package:dart_mcp/stdio.dart';
import 'package:python_compat/arguments.dart';

/// Them.
extension LinkVerbs on Program {
  /// By name.
  Map<String, Verb> get linkVerbs => {
    'sync': (
      use: "push the ledger, take the other PCs' rows",
      takes: const Arguments(),
      run: (_) async {
        final done = await ledgerSync.run();
        home.warn(done.reason);
        // At once: the app must not show the old number until the next photo.
        if (done.merged > 0) await home.publish(await home.snapshot(pools));
        return done.ok ? 0 : 1;
      },
    ),
    'mcp': (
      use: 'answer Claude over the standard input and output (reads only)',
      takes: const Arguments(),
      run: (_) async {
        await BookMcpServer(
          stdioChannel(input: stdin, output: stdout),
          BookTools(home, pools: pools, embed: embed),
        ).done;
        return 0;
      },
    ),
  };
}
