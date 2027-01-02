/// The sign-in of the ledger sync.
///
/// The account takes a Google sign-in only, so each app lives on a session
/// file of its own, `~/.config/APP/firebase_auth.json`. On a new PC there is
/// none for this app; its first sync makes one with the refresh token of
/// another app. The file of another app is read, never written.
library;

import 'dart:io';

import 'package:crdt_sync/crdt_sync.dart';
import 'package:crdt_sync/crdt_sync_io.dart';
import 'package:gatelock/gatelock.dart';

const _app = 'book_guard';
const _file = 'firebase_auth.json';
const _timeout = Duration(seconds: 10);

/// Asked in one run: a PC with no live session must not ask twenty.
const _mostDonors = 3;

/// Makes a session of our own from the refresh token of another app.
typedef Exchange = Future<FirebaseCredentials> Function(String refreshToken);

/// Signs in with the files of a config folder.
class SyncSession {
  /// Creates it for [config], the folder `~/.config`.
  new(this.config, {required this.warn, this._exchange});

  /// The folder with one folder an app.
  final String config;

  /// Where a warning goes.
  final GateLog warn;

  final Exchange? _exchange;

  /// The address and the key of the database; none means no sync here.
  File get settings => File('$config/crdt-sync/firebase.json');

  /// The passphrase that all apps share; empty if it can not be read.
  String get passphrase {
    final file = File('$config/crdt-sync/password');
    try {
      return file.readAsStringSync().trim();
    } on FileSystemException catch (error) {
      warn('crdt-sync passphrase unreadable: ${error.osError}');
      return '';
    }
  }

  FileCredentialStore get _own =>
      FileCredentialStore(File('$config/$_app/$_file'));

  /// The signed-in store.
  ///
  /// Throws a [ConfigException] for bad settings, and a [FirebaseAuthError]
  /// when neither a session of ours nor one of another app works.
  Future<RemoteStore> connect() async {
    if (await _own.load() == null) {
      final donor = await adopt();
      if (donor == null) {
        throw FirebaseAuthError(
          'no session for $_app and no other app under $config has a live one',
        );
      }
      warn('made the session of $_app from the one of $donor');
    }
    return await firebaseClientForApp(
      _app,
      config: await loadFirebaseConfig(file: settings),
      store: _own,
      timeout: _timeout,
    );
  }

  /// Makes our session from that of another app; its name, or null if none
  /// works. The newest files come first.
  Future<String?> adopt() async {
    final donors = <(DateTime, File)>[
      for (final folder in Directory(config).listSync().whereType<Directory>())
        if (_nameOf(folder) != _app)
          if (File('${folder.path}/$_file') case final file
              when file.existsSync())
            (file.lastModifiedSync(), file),
    ]..sort((one, other) => other.$1.compareTo(one.$1));
    for (final (_, file) in donors.take(_mostDonors)) {
      final name = _nameOf(file.parent);
      final borrowed = await FileCredentialStore(file).load();
      if (borrowed == null) {
        warn('${file.path} holds no readable session');
        continue;
      }
      try {
        await _own.save(await (_exchange ?? _mint)(borrowed.refreshToken));
        return name;
      } on FirebaseAuthError catch (error) {
        warn('the session of $name was refused: ${error.message}');
      }
    }
    return null;
  }

  static String _nameOf(Directory folder) => folder.path.split('/').last;

  Future<FirebaseCredentials> _mint(String refreshToken) async {
    final store = InMemoryCredentialStore();
    await store.save(
      FirebaseCredentials(
        idToken: '',
        refreshToken: refreshToken,
        expiresAt: DateTime.utc(1970),
      ),
    );
    final client = syncHttpClient(timeout: _timeout);
    try {
      await FirebaseTokenProvider(
        apiKey: (await loadFirebaseConfig(file: settings)).apiKey,
        store: store,
        httpClient: client,
      ).idToken();
    } finally {
      client.close();
    }
    return await store.load() ??
        (throw FirebaseAuthError('no session after the exchange'));
  }
}
