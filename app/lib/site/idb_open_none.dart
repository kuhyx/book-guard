import 'package:book_guard_app/src/local_store.dart';

/// Off the web (never shipped): memory.
Future<LocalStore> openSiteStore() async => MemoryStore();
