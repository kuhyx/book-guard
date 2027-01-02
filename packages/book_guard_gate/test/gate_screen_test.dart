/// What the lock shows, and that it fits on every monitor.
library;

import 'dart:async';

import 'package:book_guard_gate/src/bits.dart';
import 'package:book_guard_gate/src/gate_screen.dart';
import 'package:book_guard_gate/src/gate_state.dart';
import 'package:book_guard_pc/gate_window.dart';
import 'package:design_system/testing.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gatelock_window/gatelock_window.dart';
import 'package:material_ui/material_ui.dart';

import 'support.dart';

const _tick = Duration(milliseconds: 10);

void main() {
  setUpAll(loadFonts);

  late GateBench bench;
  late GateState state;
  late GateWindow window;
  late int ended;

  Future<void> open(
    WidgetTester tester, {
    List<Monitor>? on,
    int sessions = 3,
    bool isDemo = false,
    bool isEvening = false,
  }) async {
    final monitors = on ?? [monitorOf(1366, 768)];
    final last = monitors.last.area;
    tester.view
      ..physicalSize = Size(
        (last.left + last.width).toDouble(),
        last.height.toDouble(),
      )
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    bench = GateBench(isEvening: isEvening);
    if (sessions > 0) bench.seedSessions(sessions);
    ended = 0;
    await tester.runAsync(() async {
      final (:snap, isOpen: _) = await bench.check.look();
      state = GateState(bench.check, bench.jobs, snap, close: () {});
      window = GateWindow(
        screen: FakeScreen()..on = monitors,
        arbiter: Arbiter(
          'book_guard',
          lockRank,
          grab: 'global',
          disableVt: false,
          runtimeDir: bench.runtime,
        ),
        vt: quietVt([]),
        // No beat: the test ends with no timer left.
        repeat: (pause, body) => _Still(),
      );
      await window.open(wait: false);
    });
    await tester.pumpWidget(
      GateApp(
        window: window,
        surface: (context, at) => GateScreen(
          state: state,
          window: window,
          at: at,
          isDemo: isDemo,
          onEnd: isEvening ? () => ended++ : null,
        ),
      ),
    );
    await tester.pump();
  }

  /// How far the screen can be scrolled; 0 when all of it is seen.
  double hidden(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(GateScroll),
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position
      .maxScrollExtent;

  Future<void> close(WidgetTester tester) =>
      tester.pumpWidget(const SizedBox());

  Finder sign(Picto picto) => find.bySemanticsLabel(picto.spoken);

  for (final (width, height) in [
    (1366, 768),
    (1920, 1080),
    (3840, 2160),
    (1080, 1920),
  ]) {
    for (final isEvening in [false, true]) {
      testWidgets('it fits $width x $height, evening: $isEvening', (
        tester,
      ) async {
        await open(
          tester,
          on: [monitorOf(width, height)],
          isEvening: isEvening,
        );
        expect(hidden(tester), 0);
        expect(tester.takeException(), isNull);
        await close(tester);
      });
    }
  }

  for (final (width, height) in [(1366, 768), (3840, 2160)]) {
    for (final (name, sessions, isDemo, isEvening) in [
      ('by day', 3, false, false),
      ('in the evening', 3, false, true),
      ('as a demo', 6, true, false),
      ('without a book', 0, false, false),
    ]) {
      testWidgets('$name, $width x $height, it holds WCAG AAA', (tester) async {
        await open(
          tester,
          on: [monitorOf(width, height)],
          sessions: sessions,
          isDemo: isDemo,
          isEvening: isEvening,
        );
        await expectWcagAaa(tester);
        await close(tester);
      });
    }
  }

  testWidgets('the book, the counts, what to do, the last sessions', (
    tester,
  ) async {
    await open(tester, sessions: 6);
    expect(sign(Picto.lock), findsOneWidget);
    expect(find.textContaining('▤912'), findsOneWidget);
    for (final gauge in state.snap.gauges) {
      expect(find.text('${gauge.value}/${gauge.total}'), findsWidgets);
      expect(sign(gauge.icon), findsOneWidget);
    }
    expect(find.textContaining('◷'), findsNWidgets(4));
    expect(find.text(state.snap.chores.first.number), findsWidgets);
    await close(tester);
  });

  testWidgets('without a book there is a question mark', (tester) async {
    await open(tester, sessions: 0);
    expect(find.text('?'), findsWidgets);
    await close(tester);
  });

  testWidgets('the evening counts its bonus, and can be ended', (tester) async {
    await open(tester, isEvening: true);
    final bonus = state.snap.pace.bonusAt;
    expect(bonus, greaterThan(0));
    expect(find.text('0/$bonus'), findsOneWidget);
    expect(sign(Picto.moon), findsOneWidget);
    expect(sign(Picto.debt), findsNothing);
    await tester.tap(sign(Picto.end));
    expect(ended, 1);
    expect(find.bySemanticsLabel('Close'), findsNothing);
    await close(tester);
  });

  testWidgets('by day it cannot be ended or closed; the demo closes', (
    tester,
  ) async {
    await open(tester);
    expect(sign(Picto.end), findsNothing);
    expect(find.bySemanticsLabel('Close'), findsNothing);
    await close(tester);
    await open(tester, isDemo: true);
    await tester.tap(find.bySemanticsLabel('Close'));
    var isClosed = false;
    unawaited(window.closed.then((_) => isClosed = true));
    for (var i = 0; i < 100 && !isClosed; i++) {
      await tester.runAsync(() => Future<void>.delayed(_tick));
      await tester.pump(_tick);
    }
    expect(isClosed, isTrue);
    await close(tester);
  });

  testWidgets('the keys start in the summary, and Ctrl+Enter sends it', (
    tester,
  ) async {
    await open(tester);
    final sent = <String>[];
    bench.grade = (_, text) async {
      sent.add(text);
      return (passed: false, missing: ['the ants']);
    };
    tester.testTextInput.enterText('a' * (minSummaryChars - 1));
    await tester.pump();
    final ticks = sign(Picto.ok).evaluate().length;
    tester.testTextInput.enterText('a' * minSummaryChars);
    await tester.pump();
    expect(sign(Picto.ok).evaluate().length, ticks + 1);
    await tester.runAsync(() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(sent, ['a' * minSummaryChars]);
    expect(find.text('- the ants'), findsOneWidget);
    expect(find.bySemanticsLabel('Refused\n- the ants'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a wrong sentence shows the right one', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField).last, 'skip it');
    await tester.runAsync(() async {
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();
    expect(find.text(escapePhrase), findsOneWidget);
    expect(hidden(tester), 0);
    await close(tester);
  });

  testWidgets('all monitors show what is typed', (tester) async {
    await open(
      tester,
      on: [monitorOf(1920, 1080), monitorOf(1366, 768, left: 1920)],
    );
    await tester.enterText(find.byType(TextField).first, 'the same');
    await tester.pump();
    expect(find.text('the same'), findsNWidgets(2));
    await close(tester);
  });
}

/// A timer that never ticks.
class _Still implements Timer {
  @override
  bool isActive = true;

  @override
  int get tick => 0;

  @override
  void cancel() => isActive = false;
}
