import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:tripletv/xtream/catalog_store.dart';
import 'package:tripletv/xtream/models.dart';
import 'package:tripletv/xtream/xtream_client.dart';

Uint8List _json(Object? o) => Uint8List.fromList(utf8.encode(jsonEncode(o)));

const _films = [
  {
    'stream_id': 1,
    'name': 'ES: Señal "ñ" {1} [4K] \\',
    'stream_icon': 'https://img/t/p/a.jpg',
    'category_id': '7',
    'container_extension': 'mkv',
    'rating': '7.4',
    'tmdb': 603,
    'added': '1766000000',
    'year': '1999',
  },
  {'stream_id': '2', 'name': 'فيلم 🎬', 'stream_icon': 'https://img/t/p/b.jpg', 'category_id': 7, 'rating': null},
  {'stream_id': -3, 'name': '', 'stream_icon': 'no-folder.png', 'rating': 0},
];

void main() {
  test('films, channels and series come back as the panel gave them', () {
    void same<T>(List<Map<String, dynamic>> source, ListCodec<T> codec, Map<String, dynamic> Function(T) json) {
      final bytes = _json(source);
      final back = decodeList(encodeList(bytes, codec), codec);
      expect(back.sourceLength, bytes.length);
      expect(back.items.map(json).toList(), [for (final m in source) json(codec.parse(m))]);
    }

    same(_films, vodCodec, (m) => m.toJson());
    same(
      [
        {'stream_id': 5, 'name': 'La 1', 'num': 3, 'stream_icon': 'http://x/l.png', 'epg_channel_id': 'la1.es'},
        {'stream_id': 6, 'name': 'Canal'},
      ],
      liveCodec,
      (c) => c.toJson(),
    );
    same(
      [
        {
          'series_id': 9,
          'name': 'Serie',
          'cover': 'http://x/c.jpg',
          'plot': 'Años después…',
          'genre': 'Drama',
          'backdrop_path': ['http://x/b.jpg'],
          'last_modified': '1766000001',
        },
      ],
      seriesCodec,
      (s) => s.toJson(),
    );
  });

  test('odd answers: empty, spaced, an object of items, cut short, not JSON', () {
    List<int> ids(String s) =>
        decodeList(encodeList(Uint8List.fromList(utf8.encode(s)), vodCodec), vodCodec).items.map((m) => m.id).toList();
    expect(ids('[]'), isEmpty);
    expect(ids('\uFEFF [ {"stream_id":1, "x":[{"a":"]}"}]} , {"stream_id":2} ] '), [1, 2]);
    expect(ids('{"0":{"stream_id":4}}'), [4]);
    expect(() => ids('[{"stream_id":1},{"stream_'), throwsFormatException);
    expect(() => ids('<html>Error</html>'), throwsFormatException);
  });

  test('a damaged file is told, never half read', () {
    final data = encodeList(_json(_films), vodCodec);
    for (var cut = 0; cut < data.length; cut++) {
      expect(() => decodeList(Uint8List.sublistView(data, 0, cut), vodCodec), throwsFormatException);
    }
  });

  group('on disk', () {
    const profile = XtreamProfile(id: '1', name: 'x', server: 'http://srv', username: 'u', password: 'p');
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('tripletv_store'));
    tearDown(() => dir.deleteSync(recursive: true));
    List<String> files() => [for (final f in dir.listSync()) f.uri.pathSegments.last]..sort();

    test('the copy of 1.2.0 is converted, with its date, without downloading', () async {
      final old = File('${dir.path}/action-get_vod_streams.json')..writeAsBytesSync(_json(_films));
      final date = DateTime.now().subtract(const Duration(hours: 5));
      old.setLastModifiedSync(date);
      final client = XtreamClient(
        profile,
        userAgent: 't',
        cacheDir: dir,
        client: MockClient((_) async => throw const SocketException('offline')),
      );
      expect((await client.vodItems(null)).length, 3);
      expect(files(), ['action-get_vod_streams.bin']);
      expect((await client.catalogDate())!.difference(date).inMinutes.abs(), 0);
    });

    test('a damaged copy is downloaded again; an answer that is not a list is not saved', () async {
      final bin = File('${dir.path}/action-get_vod_streams.bin')..writeAsBytesSync([1, 2, 3]);
      var body = '<html>';
      final mock = MockClient((_) async => http.Response(body, 200));
      XtreamClient client() => XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock);
      await expectLater(client().vodItems(null), throwsA(isA<XtreamException>()));
      expect(bin.lengthSync(), 3);
      expect(files(), ['action-get_vod_streams.bin']);
      body = '[{"stream_id":1,"name":"A"}]';
      expect((await client().vodItems(null)).single.name, 'A');
      body = '[]';
      expect((await client().vodItems(null)).single.name, 'A'); // from disk
    });

    test('with nowhere to save it, the list works all the same', () async {
      final file = File('${dir.path}/taken')..writeAsStringSync('x');
      final client = XtreamClient(
        profile,
        userAgent: 't',
        cacheDir: Directory('${file.path}/catalog'),
        client: MockClient((_) async => http.Response('[{"stream_id":1,"name":"A"}]', 200)),
      );
      expect((await client.vodItems(null)).single.name, 'A');
    });
  });
}
