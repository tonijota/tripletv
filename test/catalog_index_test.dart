import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/state/catalog_index.dart';
import 'package:tripletv/xtream/models.dart';

void main() {
  final movies = [
    const VodItem(id: 1, name: 'ES - Matrix (1999) [4K]'),
    const VodItem(id: 2, name: 'El Niño (2014)'),
    const VodItem(id: 3, name: 'Origen', tmdbId: '27205', year: 2010),
    const VodItem(id: 4, name: 'Matrix (2021)'),
  ];

  test('search ignores accents and case', () async {
    final idx = await CatalogIndex.buildIndex(movies, (m) => m.name, (m) => m.tmdbId, (m) => m.year);
    expect(idx.search('nino').map((m) => m.id), [2]);
    expect(idx.search('MATRIX').map((m) => m.id), [1, 4]);
  });

  test('match by tmdb id, then by title and year', () async {
    final idx = await CatalogIndex.buildIndex(movies, (m) => m.name, (m) => m.tmdbId, (m) => m.year);
    expect(idx.match(tmdbId: '27205', titles: ['Inception'])?.id, 3);
    expect(idx.match(titles: ['The Matrix', 'Matrix'], year: 1999)?.id, 1);
    expect(idx.match(titles: ['Matrix'], year: 2021)?.id, 4);
    expect(idx.match(titles: ['Matrix'], year: 2005), isNull);
  });

  test('big catalogues are prepared in a background isolate', () async {
    final big = [for (var i = 0; i < 5000; i++) VodItem(id: i, name: 'Película número $i')];
    final idx = await CatalogIndex.buildIndex(big, (m) => m.name, (m) => m.tmdbId, (m) => m.year);
    expect(idx.length, 5000);
    expect(idx.search('pelicula numero 4999').single.id, 4999);
  });
}
