import '../addon.dart';
import '../remote/stremio_addon.dart';

/// The opensubtitles.org catalogue through the public "OpenSubtitles v3"
/// service of the Stremio ecosystem. Its own XML-RPC API closed to third-party
/// apps in January 2026; this one needs no key, only an IMDb id (which
/// [AddonManager.enrich] obtains from TMDB, OMDb or OpenSubtitles.com).
class OpenSubtitlesOrgAddon extends StremioAddon {
  static const url = 'https://opensubtitles-v3.strem.io/manifest.json';

  OpenSubtitlesOrgAddon()
    : super(url, const {
        'id': 'org.stremio.opensubtitlesv3',
        'name': 'OpenSubtitles.org',
        'version': '1.0.0',
        'resources': ['subtitles'],
        'types': ['movie', 'series'],
        'idPrefixes': ['tt'],
      });

  @override
  String get id => 'builtin.opensubtitles_org';
  @override
  String get name => 'OpenSubtitles.org';
  @override
  String get description => 'Catálogo de opensubtitles.org, sin registro (vía OpenSubtitles v3)';
  @override
  bool get builtin => true;

  @override
  bool supports(ContentInfo content) => content.kind != ContentKind.live;
}
