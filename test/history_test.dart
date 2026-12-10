import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/addons/addon.dart';
import 'package:tripletv/player/play_item.dart';
import 'package:tripletv/state/watch_history.dart';
import 'package:tripletv/core/text_norm.dart';

PlayItem movie(String id) => PlayItem(
      id: id,
      url: 'http://x/$id.mkv',
      title: 'Peli $id',
      content: ContentInfo(kind: ContentKind.movie, title: 'Peli', streamUrl: 'http://x/$id.mkv'),
    );

void main() {
  const min = Duration(minutes: 1);

  test('progress, resume point and watched threshold', () {
    final h = WatchHistory()..setProfile('p1');
    final m = movie('m:1');
    h.record(m, min * 30, min * 100);
    expect(h.isInProgress('m:1'), isTrue);
    expect(h.resumePoint('m:1'), min * 30);
    expect(h.progress('m:1'), closeTo(0.3, 0.001));

    h.record(m, min * 95, min * 100); // past 92 %
    expect(h.isWatched('m:1'), isTrue);
    expect(h.resumePoint('m:1'), isNull);
  });

  test('history is per profile and can be removed or cleared', () {
    final h = WatchHistory()..setProfile('p1');
    h.record(movie('m:1'), min * 10, min * 100);
    h.record(movie('m:2'), min * 10, min * 100);
    h.setProfile('p2');
    expect(h.entries, isEmpty);
    h.setProfile('p1');
    expect(h.entries.length, 2);
    h.remove('m:1');
    expect(h.entries.map((e) => e.item.id), ['m:2']);
    h.clear();
    expect(h.entries, isEmpty);
  });

  test('play item json round trip', () {
    final m = movie('m:9');
    final back = PlayItem.fromJson(m.toJson());
    expect(back.id, 'm:9');
    expect(back.content.kind, ContentKind.movie);
  });

  test('search ignores accents and case', () {
    expect(normalizeText('El Niño Ártico'), 'el nino artico');
  });
}
