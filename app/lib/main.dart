import 'dart:async';

import 'package:book_guard_app/site/site_app.dart';
import 'package:book_guard_app/site/site_root.dart';
import 'package:book_guard_app/src/app.dart';
import 'package:book_guard_app/src/backup_mirror.dart';
import 'package:book_guard_app/src/login_store.dart';
import 'package:book_guard_app/src/page_reader.dart';
import 'package:book_guard_app/src/self_test.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (siteApp) {
    runApp(const SiteRoot());
    return;
  }
  // Before the first screen: a reinstall's login and state come back from
  // the BookGuard folder on shared storage, so nothing is typed again.
  final backup = await openBackupMirror();
  // The phone reads page numbers itself; the desktop web build leaves that
  // to the PC it runs on.
  final reader = kIsWeb ? null : createPageReader();
  unawaited(runSelfTestIfAsked(reader));
  runApp(
    BookGuardApp(
      // The desktop build runs from the local wrapper, which proxies WebDAV
      // at /dav with the login attached; only the phone keeps a login.
      desktop: kIsWeb,
      loginStore: LoginStore(mirror: backup),
      pageReader: reader,
    ),
  );
}
