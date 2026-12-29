import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:book_guard_app/src/backup_store.dart';
import 'package:book_guard_app/src/ebook_ref.dart';
import 'package:book_guard_app/src/ebook_store.dart';
import 'package:book_guard_app/src/guard_api.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/ebook_fixture.dart';
import '../support/fake_api.dart';
import '../support/fake_share.dart';

const _list = 'ebooks/$ebookIsbn.images.json';
const _one = 'ebooks/$ebookIsbn/one.jpg';
const _two = 'ebooks/$ebookIsbn/two.jpg';

Uint8List _images({String? textSha, List<Object?>? images}) => utf8.encode(
  jsonEncode({
    'text_sha': textSha ?? shaOf(ebookText),
    'images':
        images ??
        [
          {'at': 0, 'file': _one, 'width': 300, 'height': 200},
          {'at': 40, 'file': _two, 'width': 90, 'height': 90},
        ],
  }),
);

/// [FakeApi]'s files, but the connection drops at the list of pictures.
class _ListFails extends FakeApi {
  new(FakeApi from) {
    files.addAll(from.files);
  }

  @override
  Future<Uint8List?> fetchBytes(String path) async =>
      path == _list ? throw const SocketException('gone') : files[path];
}

void main() {
  late FakeApi api;
  const ref = EbookRef(
    map: 'ebooks/$ebookIsbn.map.json',
    text: 'ebooks/$ebookIsbn.txt',
    textSha: '',
    images: _list,
    imagesSha: 'v1',
  );

  setUp(() {
    api = FakeApi()
      ..files.addAll(ebookFiles())
      ..files[_list] = _images()
      ..files[_one] = Uint8List.fromList([1])
      ..files[_two] = Uint8List.fromList([2]);
  });

  GuardApi offline() =>
      GuardApi((FakeShare()..down = true).dav(), store: api.store);

  test('the pictures are kept for reading with the PC gone', () async {
    final book = await api.syncEbook(ebookIsbn, ref);
    expect(book!.pictures.map((p) => p.at), [0, 40]);
    await api.keepPictures(book);
    final kept = await offline().cachedEbook(ebookIsbn);
    expect(kept!.pictures, hasLength(2));
    expect(await offline().loadPicture(ebookIsbn, kept.pictures.last), [2]);
    api.fetched.clear();
    await api.keepPictures(book);
    expect(api.fetched, isEmpty, reason: 'nothing twice');
  });

  test('a picture not there yet is no error, and comes later', () async {
    final book = (await api.syncEbook(ebookIsbn, ref))!;
    expect(await offline().loadPicture(ebookIsbn, book.pictures.first), isNull);
    final late = api.files.remove(_one)!;
    await api.keepPictures(book);
    expect(api.fetched, isNot(contains(_two)), reason: 'stops at a gap');
    api.files[_one] = late;
    await api.keepPictures(book);
    expect(await offline().loadPicture(ebookIsbn, book.pictures.last), [2]);
  });

  test('the text is there without the list', () async {
    api.files.remove(_list);
    final book = await api.syncEbook(ebookIsbn, ref);
    expect(book!.text, ebookText);
    expect(book.pictures, isEmpty);
  });

  test('the PC gone between the text and the list: the text stays', () async {
    final book = await _ListFails(api).syncEbook(ebookIsbn, ref);
    expect(book!.text, ebookText);
    expect(book.pictures, isEmpty);
  });

  test('a list for another text, or a broken entry, shows nothing', () async {
    api.files[_list] = _images(textSha: 'other');
    expect((await api.syncEbook(ebookIsbn, ref))!.pictures, isEmpty);
    api.files[_list] = _images(
      images: [
        'x',
        {'at': 1, 'file': _one, 'width': 0, 'height': 5},
      ],
    );
    expect((await api.syncEbook(ebookIsbn, ref))!.pictures, isEmpty);
  });

  test('new pictures are a new version of the same map', () {
    EbookRef of(Map<String, Object?> json) => EbookRef.fromJson(json)!;
    final before = of({'map': 'm', 'generated_at': 't'});
    final after = of({
      'map': 'm',
      'generated_at': 't',
      'images': _list,
      'images_sha': 'v1',
    });
    expect(before.images, isEmpty);
    expect(after.images, _list);
    expect(after.version, isNot(before.version));
  });

  test('pictures stay out of the backup: the PC sends them again', () {
    expect(MirroredStore.mirrors('ebook/$ebookIsbn/one.jpg'), isFalse);
    expect(MirroredStore.mirrors('ebook/$ebookIsbn.images.json'), isFalse);
    expect(MirroredStore.mirrors('ebook/$ebookIsbn.pos'), isTrue);
  });
}
