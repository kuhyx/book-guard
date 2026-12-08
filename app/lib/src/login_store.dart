import 'dart:convert';

import 'package:book_guard_app/src/backup_store.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// The public dufs URL the phone uploads to (same host every kuhy app uses).
const kDefaultDufsUrl = 'https://kuhy-cloud.duckdns.org';

/// The dufs login `add_dufs_login.sh bookguard /Reading rw` creates.
const kDefaultDufsUser = 'bookguard';

/// Where the desktop wrapper proxies WebDAV; same origin, no credentials.
const kWrapperDavPath = '/dav';

/// A dufs login: where, and as whom.
@immutable
class DufsLogin {
  /// Creates a login.
  const new({required this.url, required this.user, required this.password});

  /// Share root without a trailing slash.
  final String url;

  /// dufs user.
  final String user;

  /// dufs password.
  final String password;

  @override
  bool operator ==(Object other) =>
      other is DufsLogin &&
      other.url == url &&
      other.user == user &&
      other.password == password;

  @override
  int get hashCode => Object.hash(url, user, password);

  /// Whether every field is filled in.
  bool get complete => url.isNotEmpty && user.isNotEmpty && password.isNotEmpty;
}

/// Keeps the phone's dufs login in the OS keystore, and a copy in the
/// backup folder on shared storage.
///
/// A keystore entry dies with an uninstall, so without the copy every
/// reinstall meant typing the password again. The copy is plain text on
/// the BookGuard folder on shared storage -- readable by any app with all-files access or over
/// USB -- the price of a first launch that needs no typing (the same
/// trade-off the workout app makes for its sync token).
///
/// Never used by the desktop web build: there the wrapper holds the login
/// and the browser never sees it (a browser has no real keystore).
class LoginStore {
  /// Creates a store over [storage], copying to [mirror] when there is one.
  new({FlutterSecureStorage? storage, this.mirror})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Where the copy that survives an uninstall goes; null where none can.
  final LocalStore? mirror;

  static const _urlKey = 'dufs_url';
  static const _userKey = 'dufs_user';
  static const _passwordKey = 'dufs_password';

  /// The saved login, with defaults for anything never saved. A keystore
  /// with no login (a fresh install) takes the backup copy's, if any.
  Future<DufsLogin> load() async {
    final kept = DufsLogin(
      url: await _storage.read(key: _urlKey) ?? kDefaultDufsUrl,
      user: await _storage.read(key: _userKey) ?? kDefaultDufsUser,
      password: await _storage.read(key: _passwordKey) ?? '',
    );
    final mirror = this.mirror;
    if (mirror == null) return kept;
    try {
      if (kept.complete) {
        // Also an install from before the backup existed: copy it out.
        if (await _copy(mirror) != kept) await _copyOut(mirror, kept);
        return kept;
      }
      final saved = await _copy(mirror);
      if (saved == null || !saved.complete) return kept;
      await _keep(saved);
      return saved;
    } on Exception catch (error) {
      debugPrint('book-guard: login backup unusable ($error)');
      return kept;
    }
  }

  /// Saves [login].
  Future<void> save(DufsLogin login) async {
    final trimmed = DufsLogin(
      url: login.url.trim(),
      user: login.user.trim(),
      password: login.password.trim(),
    );
    await _keep(trimmed);
    final mirror = this.mirror;
    if (mirror == null) return;
    try {
      await _copyOut(mirror, trimmed);
    } on Exception catch (error) {
      debugPrint('book-guard: login not backed up ($error)');
    }
  }

  Future<void> _keep(DufsLogin login) async {
    await _storage.write(key: _urlKey, value: login.url);
    await _storage.write(key: _userKey, value: login.user);
    await _storage.write(key: _passwordKey, value: login.password);
  }

  Future<DufsLogin?> _copy(LocalStore mirror) async {
    final raw = await mirror.read(MirroredStore.loginFile);
    if (raw == null) return null;
    final json = jsonDecode(utf8.decode(raw));
    if (json is! Map<String, dynamic>) return null;
    return DufsLogin(
      url: json['url'] as String? ?? '',
      user: json['user'] as String? ?? '',
      password: json['password'] as String? ?? '',
    );
  }

  Future<void> _copyOut(LocalStore mirror, DufsLogin login) => mirror.write(
    MirroredStore.loginFile,
    Uint8List.fromList(
      utf8.encode(
        jsonEncode({
          'url': login.url,
          'user': login.user,
          'password': login.password,
        }),
      ),
    ),
  );
}
