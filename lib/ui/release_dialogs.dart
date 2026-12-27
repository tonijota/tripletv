import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../addons/addon.dart';
import '../core/tv_home.dart';
import '../state/releases.dart';
import 'screens/movie_detail_screen.dart';
import 'screens/series_detail_screen.dart';
import 'widgets/focusable.dart';

/// A title that is not in the list yet: what it is, when it is released, and
/// "Avísame" for when it arrives.
Future<void> showUpcoming(BuildContext context, ReleaseTitle t) => showDialog<void>(
  context: context,
  builder: (context) {
    final releases = context.read<Releases>();
    final followed = releases.isFollowed(t);
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Text(t.title),
      content: SizedBox(
        width: 620,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(width: 110, height: 165, child: NetImage(t.poster, fallback: Icons.movie)),
            ),
            const SizedBox(width: 18),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${t.series ? 'Serie' : 'Película'} · Estreno: ${releaseDay(t.date, DateTime.now())}',
                    style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.primary),
                  ),
                  if (t.overview != null) ...[
                    const SizedBox(height: 8),
                    Text(t.overview!, maxLines: 7, overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: 10),
                  Text(
                    followed
                        ? 'Te avisaremos al abrir TripleTV cuando esté en tu lista.'
                        : 'Todavía no está en tu lista.',
                    style: theme.textTheme.bodySmall?.copyWith(color: Colors.white60),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar')),
        FilledButton.icon(
          autofocus: true,
          icon: Icon(followed ? Icons.notifications_off_outlined : Icons.notifications_active_outlined),
          label: Text(followed ? 'Quitar aviso' : 'Avísame cuando llegue'),
          onPressed: () {
            releases.toggleFollow(t);
            Navigator.pop(context);
          },
        ),
      ],
    );
  },
);

/// The titles waited for that are now in the list. False when something else
/// is open (a film playing): it is offered again later.
bool showArrivals(List<Arrival> arrivals) {
  final nav = TvHome.navigatorKey.currentState;
  final ctx = TvHome.navigatorKey.currentContext;
  if (nav == null || ctx == null || !ctx.mounted || nav.canPop()) return false;
  showDialog<void>(
    context: ctx,
    builder: (context) => AlertDialog(
      icon: const Icon(Icons.new_releases, size: 36),
      title: Text(arrivals.length == 1 ? 'Ya está en tu lista' : 'Ya están en tu lista'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final (i, a) in arrivals.indexed)
                ListTile(
                  autofocus: i == 0,
                  leading: SizedBox(width: 40, height: 60, child: NetImage(a.title.poster, cacheWidth: 120)),
                  title: Text(a.title.title),
                  subtitle: const Text('Ver ficha'),
                  trailing: const Icon(Icons.chevron_right),
                  // On top of the notice: going back shows the rest.
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          a.movie != null ? MovieDetailScreen(item: a.movie!) : SeriesDetailScreen(item: a.series!),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cerrar'))],
    ),
  );
  return true;
}
