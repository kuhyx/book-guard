import 'dart:convert';
import 'dart:typed_data';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/phone_pages.dart';
import 'package:book_guard_app/src/screens/phone_feedback.dart';
import 'package:book_guard_app/src/screens/summary_panel.dart';
import 'package:book_guard_app/src/summary_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:phone_claude/phone_claude.dart';
import 'package:phone_claude/testing.dart';

import '../../support/fake_api.dart';
import '../../support/fake_share.dart';
import '../../support/finders_read.dart';

Uint8List _b(String text) => Uint8List.fromList(utf8.encode(text));

void main() {
  Future<void> note(FakeApi api, String id, Map<String, Object?> json) async {
    await api.markGrading(id);
    await api.store.write('$phoneNotePrefix$id', _b(jsonEncode(json)));
  }

  testWidgets('every note says it is provisional and credits nothing', (
    tester,
  ) async {
    final api = FakeApi();
    await note(api, 'a', {
      'span': 'p. 1-2',
      'verdict': 'ok',
      'by': 'phoneClaude',
    });
    await note(api, 'b', {'span': 'p. 3-4', 'error': 'no_pages'});
    await note(api, 'c', {'span': 'p. 5-6', 'error': 'something_new'});
    await pumpTab(
      tester,
      SingleChildScrollView(child: PhoneFeedback(api: api)),
    );
    await settle(tester);
    expect(
      find.textContaining('Provisional, from the phone'),
      findsNWidgets(3),
    );
    expect(find.textContaining('Not credited'), findsNWidgets(3));
    expect(find.textContaining('looks like the pages'), findsOneWidget);
    expect(find.textContaining('no copy of these pages'), findsOneWidget);
    expect(find.text('The phone could not check it.'), findsOneWidget);
    expect(find.text('Answered by Claude on the phone'), findsOneWidget);

    // The PC grades one: its note goes at the next rebuild.
    await api.doneGrading('a');
    await pumpTab(
      tester,
      SingleChildScrollView(child: PhoneFeedback(api: api)),
    );
    await settle(tester);
    expect(find.textContaining('looks like the pages'), findsNothing);
  });

  testWidgets('the small model claims no match; an open question shows', (
    tester,
  ) async {
    final api = FakeApi();
    await note(api, 'a', {
      'span': 'p. 1-2',
      'verdict': 'ok',
      'by': 'phoneModel',
    });
    await note(api, 'b', {'span': 'p. 3-4', 'ask': 'open-question'});
    await pumpTab(
      tester,
      SingleChildScrollView(child: PhoneFeedback(api: api)),
    );
    await settle(tester);
    expect(find.textContaining('saw nothing against it'), findsOneWidget);
    expect(find.textContaining('looks like the pages'), findsNothing);
    expect(find.text('Asking the phone…'), findsOneWidget);
  });

  testWidgets('a summary the PC cannot take is shown to the phone', (
    tester,
  ) async {
    final share = FakeShare()..down = true;
    final api = GuardApi(share.dav(), store: MemoryStore());
    PhoneClaude.instance = FakePhoneClaude(
      answer: const PhoneAnswer(data: {'verdict': 'other_text'}),
    );
    final session = SessionInfo.fromJson(const {
      'id': 'session:ebook-x',
      'start_page': 1,
      'end_page': 5,
      'status': 'needs-quiz',
      'estimated': true,
    });
    await api.store.write('$phoneTextPrefix${session.id}', _b('Ala ma kota.'));
    await pumpTab(
      tester,
      SingleChildScrollView(
        child: Column(
          children: [
            PhoneFeedback(api: api),
            SummaryPanel(api: api, session: session, onChanged: () async {}),
          ],
        ),
      ),
    );
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'x' * 160);
    await tester.tap(spoken('Submit summary'));
    await settle(tester);
    expect(find.textContaining('another book'), findsOneWidget);
    expect(await api.gradingSince(session.id), isNotNull);
    expect(share.files, isEmpty);
  });
}
