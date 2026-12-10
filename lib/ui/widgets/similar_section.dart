import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../addons/addon.dart';
import '../../addons/addon_manager.dart';
import '../../addons/ratings_service.dart';
import '../../state/catalog_index.dart';
import '../../xtream/models.dart';
import '../catalog.dart';

/// "Similar en tu lista": rows of related movies/series that exist in the
/// user's catalogue, one row per criterion (recommended, director, actors...).
class SimilarSection extends StatefulWidget {
  final SimilarQuery query;

  /// Catalogue id of the item being viewed, so it is not suggested to itself.
  final int selfId;
  const SimilarSection({super.key, required this.query, required this.selfId});

  @override
  State<SimilarSection> createState() => _SimilarSectionState();
}

class _Row {
  final String label;
  final String criterion;
  final List<Object> items; // VodItem or SeriesItem
  const _Row(this.label, this.criterion, this.items);
}

class _SimilarSectionState extends State<SimilarSection> {
  List<_Row>? _rows;
  String? _error;
  int _found = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final provider = context.read<AddonManager>().similarProvider;
    if (provider == null) {
      setState(() => _rows = const []);
      return;
    }
    final index = context.read<CatalogIndex>();
    final ratings = context.read<RatingsService>();
    try {
      final groups = await provider.similar(widget.query);
      final movies = groups.any((g) => g.items.any((i) => !i.series)) ? await index.movies() : null;
      final series = groups.any((g) => g.items.any((i) => i.series)) ? await index.series() : null;
      final rows = <_Row>[];
      var found = 0;
      for (final g in groups) {
        found += g.items.length;
        final seen = <String>{};
        final matched = <Object>[];
        for (final it in g.items) {
          final titles = [it.title, ?it.originalTitle];
          final Object? hit = it.series
              ? series?.match(tmdbId: it.tmdbId, titles: titles, year: it.year)
              : movies?.match(tmdbId: it.tmdbId, titles: titles, year: it.year);
          if (hit == null) continue;
          final id = hit is VodItem ? 'm${hit.id}' : 's${(hit as SeriesItem).id}';
          if (id == (widget.query.series ? 's${widget.selfId}' : 'm${widget.selfId}')) continue;
          if (seen.add(id)) matched.add(hit);
        }
        if (matched.isEmpty) continue;
        if (g.criterion == 'rating') {
          // Order by IMDb when known; ask for the missing ratings.
          RatingRequest req(Object o) => o is VodItem ? vodRatingRequest(o) : seriesRatingRequest(o as SeriesItem);
          ratings.prefetch(matched.map(req));
          matched.sort((a, b) => (ratings.cached(req(b)) ?? 0).compareTo(ratings.cached(req(a)) ?? 0));
        }
        rows.add(_Row(g.label, g.criterion, matched));
      }
      if (mounted) {
        setState(() {
          _rows = rows;
          _found = found;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
    }
  }

  static IconData _icon(String criterion) => switch (criterion) {
    'recommended' => Icons.auto_awesome,
    'director' => Icons.movie_creation_outlined,
    'actor' => Icons.person_outline,
    'company' => Icons.business,
    'style' => Icons.palette_outlined,
    'rating' => Icons.star_outline,
    _ => Icons.label_outline,
  };

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final title = Text('Similar en tu lista', style: Theme.of(context).textTheme.titleLarge);
    if (_error != null) {
      return Padding(
        padding: const EdgeInsets.only(top: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(color: Colors.white60)),
          ],
        ),
      );
    }
    if (rows == null) {
      return const Padding(
        padding: EdgeInsets.only(top: 32),
        child: Row(
          children: [
            SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            SizedBox(width: 12),
            Text('Buscando contenido similar en tu lista…'),
          ],
        ),
      );
    }
    if (rows.isEmpty) {
      if (_found == 0) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 32),
        child: Text(
          'Hay $_found títulos parecidos, pero ninguno está en tu lista.',
          style: const TextStyle(color: Colors.white60),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          title,
          for (final r in rows) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
              child: Row(
                children: [
                  Icon(_icon(r.criterion), size: 20, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      r.label,
                      style: Theme.of(context).textTheme.titleMedium,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${r.items.length}', style: const TextStyle(color: Colors.white54)),
                ],
              ),
            ),
            SizedBox(
              height: 300,
              child: FocusTraversalGroup(
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: r.items.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 16),
                  itemBuilder: (_, i) {
                    final o = r.items[i];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      child: SizedBox(width: 160, child: o is VodItem ? MoviePoster(o) : SeriesPoster(o as SeriesItem)),
                    );
                  },
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
