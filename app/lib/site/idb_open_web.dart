import 'package:book_guard_app/site/idb_store.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:idb_shim/idb_browser.dart';

/// The browser's own database.
Future<LocalStore> openSiteStore() =>
    IdbStore.open(idbFactoryBrowser, 'book-guard');
