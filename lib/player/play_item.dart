import '../addons/addon.dart';

class PlayItem {
  /// Stable id within a list: `m:<streamId>`, `e:<episodeId>` or `l:<streamId>`.
  final String id;
  final String url;
  final String title;
  final String? logo;
  final ContentInfo content;

  /// For episodes: the series they belong to (history marks it "in progress").
  final int? seriesId;

  const PlayItem({
    required this.id,
    required this.url,
    required this.title,
    required this.content,
    this.logo,
    this.seriesId,
  });

  bool get isLive => content.kind == ContentKind.live;

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'title': title,
    'logo': logo,
    'seriesId': seriesId,
    'content': content.toJson(),
  };

  factory PlayItem.fromJson(Map<String, dynamic> j) => PlayItem(
    id: j['id'] as String,
    url: j['url'] as String,
    title: j['title'] as String,
    logo: j['logo'] as String?,
    seriesId: j['seriesId'] as int?,
    content: ContentInfo.fromJson(Map<String, dynamic>.from(j['content'] as Map)),
  );
}
