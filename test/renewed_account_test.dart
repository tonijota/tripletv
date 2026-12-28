import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/player/play_item.dart';
import 'package:tripletv/xtream/models.dart';
import 'package:tripletv/xtream/xtream_client.dart';

void main() {
  test('what the history saved plays with the user and password of now', () {
    const renewed = XtreamProfile(id: '1', name: 'x', server: 'http://new', username: 'u 2', password: 'p2');
    final c = XtreamClient(renewed, userAgent: 't');
    expect(c.currentUrl('m:15', 'http://old:80/movie/u1/p1/15.mkv'), 'http://new/movie/u%202/p2/15.mkv');
    expect(c.currentUrl('e:7', 'http://old/series/u1/p1/7.mp4'), 'http://new/series/u%202/p2/7.mp4');
    expect(c.currentUrl('l:3', 'http://old/live/u1/p1/3.ts'), 'http://new/live/u%202/p2/3.ts');
    // Not this list's: another item, a source's link.
    for (final url in ['http://old/movie/u1/p1/16.mkv', 'https://debrid.example/d/ABC/15.mkv', '']) {
      expect(c.currentUrl('m:15', url), url);
    }
  });

  test('changing the address keeps the rest, for playing and for subtitles by hash', () {
    const item = PlayItem(
      id: 'm:15',
      url: 'http://old/movie/u1/p1/15.mkv',
      title: 'A',
      logo: 'l',
      content: ContentInfo(kind: ContentKind.movie, title: 'A', streamUrl: 'http://old/movie/u1/p1/15.mkv'),
    );
    final now = item.withUrl('http://new/movie/u2/p2/15.mkv');
    expect((now.url, now.content.streamUrl), ('http://new/movie/u2/p2/15.mkv', 'http://new/movie/u2/p2/15.mkv'));
    expect((now.id, now.title, now.logo), ('m:15', 'A', 'l'));
  });
}
