import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/state/channel_numbers.dart';
import 'package:tripletv/xtream/epg.dart';
import 'package:tripletv/xtream/models.dart';
import 'package:tripletv/xtream/xtream_client.dart';

void main() {
  test('EPG listings: base64 titles, timestamps, sorted and de-duplicated', () {
    String b64(String s) => base64.encode(utf8.encode(s));
    final list = EpgProgram.listFrom([
      {
        'title': b64('Telediario'),
        'description': b64('Noticias del día'),
        'start_timestamp': '2000',
        'stop_timestamp': '3800',
      },
      {'title': b64('El tiempo'), 'start_timestamp': 3800, 'stop_timestamp': 4400},
      {'title': b64('Telediario'), 'start_timestamp': '2000', 'stop_timestamp': '3800'},
      {'title': 'Cine', 'start': '2026-12-09 22:00:00', 'end': '2026-12-09 23:30:00'},
    ]);
    expect(list.map((p) => p.title), ['Telediario', 'El tiempo', 'Cine']);
    expect(list.first.description, 'Noticias del día');
    expect(list.last.end.difference(list.last.start), const Duration(minutes: 90));
    expect(decodeEpgText('News'), 'News'); // plain word that looks like base64
  });

  test('channel numbers: one number per channel, numbers move between channels', () async {
    SharedPreferences.setMockInitialValues({});
    final n = ChannelNumbers(await SharedPreferences.getInstance())..setProfile('p');
    const la1 = LiveChannel(id: 1, name: 'La 1'), la2 = LiveChannel(id: 2, name: 'La 2');
    await n.assign(1, la1);
    await n.assign(2, la2);
    await n.assign(1, la2); // La 2 takes the 1 and leaves the 2
    expect(n.channelFor(1)?.name, 'La 2');
    expect(n.channelFor(2), isNull);
    expect(n.numberOf(la1), isNull);
    expect(n.firstFree, 2);
    n.setProfile('other');
    expect(n.entries, isEmpty);
    n.setProfile('p');
    expect(n.numberOf(la2), 1);
  });

  test('catalogue is cached on disk and used when the server is down', () async {
    final dir = Directory.systemTemp.createTempSync('tripletv_cache');
    var calls = 0;
    var online = true;
    final mock = MockClient((req) async {
      calls++;
      if (!online) throw const SocketException('offline');
      return http.Response(
        jsonEncode([
          {'category_id': '7', 'category_name': 'Cine'},
        ]),
        200,
      );
    });
    const profile = XtreamProfile(id: '1', name: 'x', server: 'http://srv', username: 'u', password: 'p');
    final a = XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock);
    expect((await a.vodCategories()).single.name, 'Cine');
    expect(calls, 1);
    // A new session reads the fresh disk copy without asking the server.
    final b = XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock);
    expect((await b.vodCategories()).single.name, 'Cine');
    expect(calls, 1);
    // Stale copy + server down: still works (the refresh behind fails quietly).
    void age() {
      for (final f in dir.listSync()) {
        (f as File).setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
      }
    }

    age();
    online = false;
    final c = XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock);
    expect((await c.vodCategories()).single.name, 'Cine');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, 2);
    // Stale copy + server up: the copy at once, a fresh one saved for next time.
    age();
    online = true;
    final d = XtreamClient(profile, userAgent: 't', cacheDir: dir, client: mock);
    expect((await d.vodCategories()).single.name, 'Cine');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(calls, 3);
    final file = dir.listSync().whereType<File>().single;
    expect(DateTime.now().difference(file.lastModifiedSync()).inMinutes, lessThan(1));
  });

  test('one download for loads asked at once; categories out of the full list', () async {
    var calls = 0;
    final mock = MockClient((req) async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return http.Response(
        jsonEncode([
          {'stream_id': 1, 'name': 'A', 'category_id': '7'},
          {'stream_id': 2, 'name': 'B', 'category_id': '8'},
          {'stream_id': 3, 'name': 'C', 'category_id': '7'},
        ]),
        200,
      );
    });
    const profile = XtreamProfile(id: '1', name: 'x', server: 'http://srv', username: 'u', password: 'p');
    final client = XtreamClient(profile, userAgent: 't', client: mock);
    final both = await Future.wait([client.vodItems(null), client.vodItems(null)]);
    expect(calls, 1);
    expect(both[0].length, 3);
    expect((await client.vodItems('7')).map((m) => m.id), [1, 3]);
    expect(calls, 1);
  });
}
