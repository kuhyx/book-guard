/// Where the app opens: its tab, and what the device already knows to draw it.
library;

import 'dart:convert';

import 'package:book_guard_app/src/guard_api.dart';
import 'package:book_guard_app/src/guard_state.dart';
import 'package:book_guard_app/src/local_session.dart';
import 'package:book_guard_app/src/screens/home_nav_bar.dart';
import 'package:book_guard_app/src/screens/phone_view.dart';

/// The home tabs, in the order of the bar.
enum HomeTab {
  /// The pace and the lock.
  status,

  /// The reading session.
  read,

  /// The current book.
  book,

  /// Every book ever read.
  library,
}

/// What the home screen opens with. State and phone are the last snapshot
/// and the phone's own view of it: the Read tab's first frame must already
/// offer the right step, as a tap on it opens the camera.
typedef HomeStart = ({HomeTab tab, GuardState? state, PhoneView? phone});

/// Where the last tab used is kept.
const tabFile = 'tab';

/// Whether the current book is begun and not read to its last page (as the
/// Library's `reading`), or a session still owes a stop or a summary.
bool bookInProgress(GuardState? state, PhoneView phone) {
  final local = localView(state, phone.journal);
  if (readStepFor(local, state, phone.grading) != null) return true;
  final book = state?.book;
  final latest = book?.latestPage;
  if (book == null || latest == null) return false;
  final pages = book.pages;
  return pages == null || latest < pages;
}

/// The tab to open on, kept on the device.
extension StartTab on GuardApi {
  /// Remembers [tab] as the last one used; never throws.
  Future<void> keepTab(HomeTab tab) async {
    try {
      await store.write(tabFile, utf8.encode(tab.name));
    } on Exception catch (error) {
      await errors.log('tab', '$error');
    }
  }

  /// The Read tab while a book is in progress, else the last tab used. Asks
  /// no network and never throws: the app opens on Status at worst.
  Future<HomeStart> homeStart() async {
    try {
      final state = await cachedState();
      final phone = await phoneView(this, state);
      final last = utf8.decode(await store.read(tabFile) ?? const []);
      return (
        tab: bookInProgress(state, phone)
            ? HomeTab.read
            : HomeTab.values.asNameMap()[last] ?? HomeTab.status,
        state: state,
        phone: phone,
      );
      // A snapshot of another shape fails its casts, which are Errors.
    } on Object catch (error) {
      await errors.log('tab', '$error');
      return (tab: HomeTab.status, state: null, phone: null);
    }
  }
}
