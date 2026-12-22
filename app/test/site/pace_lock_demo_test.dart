import 'package:book_guard_app/site/pace_lock_demo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('20 passed pages open the demo lock', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPaceLockDemo(context),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 4; i++) {
      expect(find.byIcon(Icons.lock), findsOneWidget);
      await tester.tap(find.text('Pretend 5 pages passed'));
      await tester.pump();
    }
    expect(find.byIcon(Icons.lock_open), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1200));
    await tester.pumpAndSettle();
    expect(find.text('open'), findsOneWidget);
  });
}
