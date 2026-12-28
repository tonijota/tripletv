import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/state/content_filter.dart';
import 'package:tripletv/xtream/models.dart';

void main() {
  test('country prefixes', () {
    expect(countryPrefix('AR | MBC Drama'), 'AR');
    expect(countryPrefix('|TR| Kanal D'), 'TR');
    expect(countryPrefix('[FR] Films'), 'FR');
    expect(countryPrefix('DE: Sport'), 'DE');
    expect(countryPrefix('HBO Max'), isNull); // a word, not a tag
    expect(countryPrefix('Películas 2024'), isNull);
  });

  test('detects repeated prefixes only', () {
    final d = ContentFilter.detectPrefixes(['AR | A', 'AR | B', 'TR: C', 'TR: D', 'TR: E', 'FR | solo']);
    expect(d, {'TR': 3, 'AR': 2});
  });

  test('simple patterns and regex', () {
    expect(compilePattern('AR*')!.hasMatch('ar | mbc'), isTrue);
    expect(compilePattern('AR*')!.hasMatch('MARVEL'), isFalse);
    expect(compilePattern('*adult*')!.hasMatch('XXX ADULT 18+'), isTrue);
    expect(compilePattern(r'/^(TR|IN)\b/')!.hasMatch('IN Hindi'), isTrue);
    expect(compilePattern('/[/'), isNull);
  });

  test('hides by script, prefix, pattern and by hand', () async {
    SharedPreferences.setMockInitialValues({});
    final f = ContentFilter(await SharedPreferences.getInstance())..setProfile('p');
    await f.update(const FilterConfig(scripts: {'arabic'}, prefixes: {'TR'}, patterns: ['*XXX*']));
    expect(f.hidesName('قناة الجزيرة'), isTrue);
    expect(f.hidesName('TR: Show TV'), isTrue);
    expect(f.hidesName('XXX Channel'), isTrue);
    expect(f.hidesName('ES | La 1'), isFalse);

    await f.toggleCategory(CatalogKind.live, '7', true);
    final cats = f.categories(CatalogKind.live, const [Category('7', 'ES | Deportes'), Category('8', 'ES | Cine')]);
    expect(cats.map((c) => c.id), ['8']);
  });

  test('tags with several parts count by their country', () async {
    SharedPreferences.setMockInitialValues({});
    final f = ContentFilter(await SharedPreferences.getInstance())..setProfile('p');
    await f.update(const FilterConfig(prefixes: {'DE', 'IN', 'AR', 'FR', 'BE'}));
    for (final n in ['4K-DE - Dark', 'IN-KD - X', 'AR-SUBS - Dune', '4K-FR-HDR - Lupin', '[BE-NL] X', 'DE-JO: X']) {
      expect(f.hidesName(n), isTrue, reason: n);
    }
    for (final n in [
      '4K-ES - Dune',
      'NF-DO - X',
      'EN-CAM - X',
      'IN THE HEIGHTS - EN VIVO',
      'Spider-Man: X',
      'X-MEN - 2',
    ]) {
      expect(f.hidesName(n), isFalse, reason: n);
    }
  });

  test('titles in a category hidden by its name are left out of the whole list', () async {
    SharedPreferences.setMockInitialValues({});
    final f = ContentFilter(await SharedPreferences.getInstance())..setProfile('p');
    await f.update(const FilterConfig(prefixes: {'IN'}, scripts: {'arabic'}));
    const cats = [Category('1', 'IN - TAMIL'), Category('2', 'ES - CINE'), Category('3', 'أفلام')];
    const all = [
      VodItem(id: 1, name: 'EN - Leo', categoryId: '1'),
      VodItem(id: 2, name: 'EN - Dune', categoryId: '2'),
      VodItem(id: 3, name: 'EN - Alien', categoryId: '3'),
      VodItem(id: 4, name: 'Sin categoría'),
    ];
    final left = await f.itemsAsync(CatalogKind.movies, all, (m) => m.name, (m) => m.categoryId, categories: cats);
    expect(left.map((m) => m.id), [2, 4]);
  });

  test('productions by original language', () async {
    SharedPreferences.setMockInitialValues({});
    final f = ContentFilter(await SharedPreferences.getInstance())..setProfile('p');
    expect(f.hidesLanguage('ko'), isFalse);
    await f.update(const FilterConfig(prefixes: {'IN', 'KR', 'FR'}));
    expect(['hi', 'ta', 'ko'].every(f.hidesLanguage), isTrue);
    // "FR" hides copies dubbed into French, not French films.
    expect(['fr', 'en', 'es', 'ja', null].any(f.hidesLanguage), isFalse);
    await f.update(const FilterConfig(scripts: {'cjk'}));
    expect(['ko', 'ja', 'zh', 'cn'].every(f.hidesLanguage), isTrue);
  });
}
