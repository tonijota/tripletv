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
}
