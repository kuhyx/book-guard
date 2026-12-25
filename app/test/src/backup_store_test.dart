import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:book_guard_app/src/backup_mirror_io.dart';
import 'package:book_guard_app/src/backup_store.dart';
import 'package:book_guard_app/src/local_store.dart';
import 'package:book_guard_app/src/login_store.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _b(String s) => Uint8List.fromList(utf8.encode(s));

Future<String?> _s(LocalStore store, String name) async {
  final raw = await store.read(name);
  return raw == null ? null : utf8.decode(raw);
}

/// A mirror that fails every call, like an unmounted card.
class _Broken implements LocalStore {
  @override
  Future<Uint8List?> read(String name) async =>
      throw const FileSystemException();

  @override
  Future<void> write(String name, Uint8List bytes) async =>
      throw const FileSystemException();

  @override
  Future<void> delete(String name) async => throw const FileSystemException();

  @override
  Future<List<String>> list(String prefix) async =>
      throw const FileSystemException();
}

/// A mirror whose folder cannot be listed.
class _ListFails extends MemoryStore {
  new(this.inner);

  final MemoryStore inner;

  @override
  Future<Uint8List?> read(String name) => inner.read(name);

  @override
  Future<void> write(String name, Uint8List bytes) => inner.write(name, bytes);

  @override
  Future<List<String>> list(String prefix) async =>
      throw const FileSystemException();
}

/// A mirror like shared storage: a name with `:` is refused.
class _NoColon extends MemoryStore {
  @override
  Future<void> write(String name, Uint8List bytes) async {
    if (name.contains(':')) throw const FileSystemException('errno 1');
    await super.write(name, bytes);
  }
}

void main() {
  test('a session id with ":" is backed up and restored', () async {
    const id = 'session:8caa-38fc';
    final mirror = _NoColon();
    final store = MirroredStore(MemoryStore(), mirror);
    await store.restore();
    await store.write('drafts/$id', _b('my draft'));
    await store.write('ebook/978.pos', _b('5'));
    expect(await mirror.list('drafts/'), ['drafts/session%3A8caa-38fc']);
    // The sync pass finds nothing wrong either, so later changes still copy.
    final again = MirroredStore(MemoryStore(), mirror);
    await again.restore();
    expect(await _s(again, 'drafts/$id'), 'my draft');
    await again.write('ebook/978.pos', _b('6'));
    expect(await _s(mirror, 'ebook/978.pos'), '6');
    await again.delete('drafts/$id');
    expect(await mirror.list('drafts/'), isEmpty);
  });

  test(
    'what the user made is kept on both sides, what the PC re-sends is not',
    () async {
      final primary = MemoryStore();
      final mirror = MemoryStore();
      final store = MirroredStore(primary, mirror);
      await store.restore();
      await store.write('ebook/978.pos', _b('1234'));
      await store.write('ebook/font', _b('18'));
      await store.write('drafts/s1', _b('my summary'));
      await store.write('outbox/1.body', _b('jpeg'));
      await store.write('outbox/1.path', _b('p.jpg'));
      await store.write('ebook/978.txt', _b('a whole book'));
      await store.write('ebook/978.map.json', _b('{}'));
      await store.write('state.json', _b('{}'));
      await store.write('photos/x.jpg', _b('jpeg'));
      await store.write('errors.jsonl', _b('e'));
      expect(await mirror.list(''), [
        'drafts/s1',
        'ebook/978.pos',
        'ebook/font',
        'outbox/1.body',
        'outbox/1.path',
        // The PC re-sends it too, but only once there is a network.
        'state.json',
      ]);
      expect(await store.list('ebook/'), hasLength(4));
      await store.delete('outbox/1.body');
      await store.delete('outbox/1.path');
      await store.delete('state.json');
      expect(await mirror.list('outbox/'), isEmpty);
    },
  );

  test('a reinstall gets everything back, once, without overwriting', () async {
    final mirror = MemoryStore();
    final old = MirroredStore(MemoryStore(), mirror);
    await old.restore();
    await old.write('ebook/978.pos', _b('1234'));
    await old.write('drafts/s1', _b('typed before the uninstall'));
    await old.write('outbox/1.body', _b('jpeg'));
    await old.write('outbox/1.path', _b('p.jpg'));
    await mirror.write('login.json', _b('{"password":"x"}'));

    // The uninstall: a new, empty primary over the same mirror.
    final fresh = MemoryStore();
    await fresh.write('drafts/s1', _b('typed since'));
    final store = MirroredStore(fresh, mirror);
    await store.restore();
    expect(await _s(store, 'ebook/978.pos'), '1234');
    expect(await _s(store, 'drafts/s1'), 'typed since');
    expect(await _s(store, 'outbox/1.body'), 'jpeg');
    expect(await _s(store, 'outbox/1.path'), 'p.jpg');
    expect(await store.read('login.json'), isNull); // the login is not store's
    expect(await _s(mirror, 'drafts/s1'), 'typed since');
    expect(await _s(mirror, 'login.json'), isNotNull);

    // Sent after the reinstall: gone from the phone and the backup, and a
    // later start does not bring it back.
    await store.delete('outbox/1.body');
    await store.delete('outbox/1.path');
    final again = MirroredStore(fresh, mirror);
    await again.restore();
    expect(await again.list('outbox/'), isEmpty);
  });

  test('an unchanged snapshot is not copied out again', () async {
    final mirror = MemoryStore();
    final store = MirroredStore(MemoryStore(), mirror);
    await store.restore();
    await store.write('state.json', _b('{}'));
    await mirror.delete('state.json');
    await store.write('state.json', _b('{}'));
    expect(await mirror.list(''), isEmpty);
    await store.write('state.json', _b('{"a":1}'));
    expect(await _s(mirror, 'state.json'), '{"a":1}');
  });

  test('a start catches the mirror up with the phone', () async {
    final primary = MemoryStore();
    final mirror = MemoryStore();
    await MirroredStore(primary, mirror).restore();
    await primary.write('ebook/978.pos', _b('77')); // written unmirrored
    await primary.write('ebook/1.pos', _b('5'));
    await mirror.write('ebook/1.pos', _b('4'));
    await mirror.write('drafts/gone', _b('x'));
    await MirroredStore(primary, mirror).restore();
    expect(await _s(mirror, 'ebook/978.pos'), '77');
    expect(await _s(mirror, 'ebook/1.pos'), '5');
    expect(await mirror.read('drafts/gone'), isNull);
  });

  test('an unreadable backup is never written over', () async {
    final inner = MemoryStore();
    await inner.write('ebook/978.pos', _b('1234'));
    final primary = MemoryStore();
    final store = MirroredStore(primary, _ListFails(inner));
    await store.restore(); // cannot list the backup: no restore, no marker
    await store.write('ebook/978.pos', _b('1'));
    expect(await _s(primary, 'ebook/978.pos'), '1');
    expect(await primary.read(MirroredStore.restoredMarker), isNull);
    expect(await _s(inner, 'ebook/978.pos'), '1234');
  });

  test('a mirror that fails later never fails the write', () async {
    final primary = MemoryStore();
    final mirror = MemoryStore();
    final store = MirroredStore(primary, mirror);
    await store.restore();
    final broken = MirroredStore(primary, _Broken());
    await broken.write('drafts/s', _b('x')); // not ready: skipped, no throw
    expect(await _s(primary, 'drafts/s'), 'x');
    expect(await _s(store, 'drafts/s'), 'x');
  });

  test('mirrorIn makes the folder and refuses one it cannot write', () async {
    final root = Directory.systemTemp.createTempSync('book_guard_mirror');
    addTearDown(() => root.deleteSync(recursive: true));
    final mirror = await mirrorIn(Directory('${root.path}/BookGuard'));
    await mirror!.write('ebook/a.pos', _b('1'));
    expect(await mirror.list(''), ['ebook/a.pos']);
    File('${root.path}/file').writeAsStringSync('x');
    expect(await mirrorIn(Directory('${root.path}/file/sub')), isNull);
  });

  group('login', () {
    const login = DufsLogin(url: 'https://h', user: 'u', password: 'p');

    test('save copies out; an emptied keystore takes it back', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final mirror = MemoryStore();
      await LoginStore(mirror: mirror).save(login);
      expect(await mirror.read('login.json'), isNotNull);

      FlutterSecureStorage.setMockInitialValues({}); // the uninstall
      final store = LoginStore(mirror: mirror);
      expect(await store.load(), login);
      FlutterSecureStorage.setMockInitialValues({});
      // The keystore itself got it back, so no copy is needed any more.
      expect(await LoginStore().load(), isNot(login));
    });

    test('the restore also lands in the keystore', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final mirror = MemoryStore();
      await LoginStore(mirror: mirror).save(login);
      FlutterSecureStorage.setMockInitialValues({});
      await LoginStore(mirror: mirror).load();
      expect(await LoginStore().load(), login);
    });

    test('an install from before the backup copies its login out', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await LoginStore().save(login);
      final mirror = MemoryStore();
      expect(await LoginStore(mirror: mirror).load(), login);
      expect(await _s(mirror, 'login.json'), contains('"password":"p"'));
    });

    test('a junk or incomplete or broken copy changes nothing', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final mirror = MemoryStore();
      await mirror.write('login.json', _b('not json'));
      expect((await LoginStore(mirror: mirror).load()).complete, isFalse);
      await mirror.write('login.json', _b('[1]'));
      expect((await LoginStore(mirror: mirror).load()).complete, isFalse);
      await mirror.write('login.json', _b('{"url":"u"}'));
      expect((await LoginStore(mirror: mirror).load()).complete, isFalse);
      final broken = LoginStore(mirror: _Broken());
      expect((await broken.load()).complete, isFalse);
      await broken.save(login); // the keystore still gets it
      expect(await LoginStore().load(), login);
    });

    test('equal logins are equal', () {
      expect(
        login.hashCode,
        const DufsLogin(url: 'https://h', user: 'u', password: 'p').hashCode,
      );
    });
  });
}
