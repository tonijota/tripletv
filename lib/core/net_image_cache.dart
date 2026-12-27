import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:path_provider/path_provider.dart';

/// Posters and logos kept on disk: Flutter's own network images live only in
/// memory, so every start (and every poster pushed out of memory) downloaded
/// them again. Downloads go through a small queue, newest first: moving fast
/// along a row asks for many posters, and the ones on screen now should not
/// wait behind the ones already scrolled past.
class NetImageCache {
  static const _parallel = 6;

  /// Waiting downloads beyond this are dropped, oldest first: those cards
  /// are long gone (they load again if they come back).
  static const _maxWaiting = 80;

  static Future<Directory?>? _dir;
  static final _waiting = ListQueue<_Job>();
  static int _running = 0;
  static final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..maxConnectionsPerHost = _parallel;

  static Future<Directory?> _folder() => _dir ??= () async {
    try {
      final d = Directory('${(await getApplicationCacheDirectory()).path}${Platform.pathSeparator}img');
      await d.create(recursive: true);
      unawaited(_trim(d));
      return d;
    } catch (_) {
      return null;
    }
  }();

  /// Keeps the folder under a size (a TV box has little room): the files used
  /// longest ago go first.
  static Future<void> _trim(Directory d) async {
    try {
      final limit = (Platform.isAndroid ? 200 : 500) * 1024 * 1024;
      final files = <(File, DateTime, int)>[];
      var total = 0;
      await for (final e in d.list()) {
        if (e is! File) continue;
        final st = await e.stat();
        files.add((e, st.modified, st.size));
        total += st.size;
      }
      if (total <= limit) return;
      files.sort((a, b) => a.$2.compareTo(b.$2));
      for (final (f, _, size) in files) {
        if (total <= limit * 0.8) break;
        try {
          await f.delete();
          total -= size;
        } catch (_) {}
      }
    } catch (_) {}
  }

  static String _name(String url) => sha1.convert(url.codeUnits).toString();

  static final _inFlight = <String, Future<Uint8List>>{};

  /// The image's bytes: from disk, else downloaded (and saved). The same
  /// poster at two sizes is fetched once.
  static Future<Uint8List> load(String url) =>
      // A block, not an arrow: whenComplete waits for a future its callback
      // returns, and remove() returns this very future (it never completed).
      _inFlight[url] ??= (loaderForTesting ?? _load)(url).whenComplete(() {
        _inFlight.remove(url);
      });

  /// Instead of disk and network, in tests.
  @visibleForTesting
  static Future<Uint8List> Function(String url)? loaderForTesting;

  static Future<Uint8List> _load(String url) async {
    final dir = await _folder();
    final file = dir == null ? null : File('${dir.path}${Platform.pathSeparator}${_name(url)}');
    if (file != null) {
      try {
        final bytes = await file.readAsBytes();
        if (bytes.isNotEmpty) {
          // Used now: last to go when the folder is trimmed.
          unawaited(file.setLastModified(DateTime.now()).catchError((_) {}));
          return bytes;
        }
      } catch (_) {}
    }
    final job = _Job(url);
    _waiting.addLast(job);
    while (_waiting.length > _maxWaiting) {
      _waiting.removeFirst().done.completeError(const _Dropped());
    }
    _pump();
    final bytes = await job.done.future;
    if (file != null) {
      try {
        final tmp = File('${file.path}.part');
        await tmp.writeAsBytes(bytes, flush: true);
        await tmp.rename(file.path);
      } catch (_) {}
    }
    return bytes;
  }

  /// A saved copy that does not decode is thrown away.
  static Future<void> forget(String url) async {
    final dir = await _folder();
    if (dir == null) return;
    try {
      await File('${dir.path}${Platform.pathSeparator}${_name(url)}').delete();
    } catch (_) {}
  }

  static void _pump() {
    while (_running < _parallel && _waiting.isNotEmpty) {
      final job = _waiting.removeLast(); // newest first
      _running++;
      _download(job.url).then(job.done.complete, onError: job.done.completeError).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  static Future<Uint8List> _download(String url) async {
    final req = await _http.getUrl(Uri.parse(url)).timeout(const Duration(seconds: 15));
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      await res.drain<void>().catchError((_) {});
      throw HttpException('HTTP ${res.statusCode}');
    }
    final type = res.headers.contentType?.primaryType;
    if (type != null && type != 'image' && type != 'application') {
      await res.drain<void>().catchError((_) {});
      throw const HttpException('not an image');
    }
    final bytes = await consolidateHttpClientResponseBytes(res).timeout(const Duration(seconds: 30));
    if (bytes.isEmpty) throw const HttpException('empty');
    return bytes;
  }
}

class _Job {
  final String url;
  final done = Completer<Uint8List>();
  _Job(this.url);
}

class _Dropped implements Exception {
  const _Dropped();
}

/// An image from the web through [NetImageCache].
@immutable
class CachedNetImage extends ImageProvider<CachedNetImage> {
  final String url;

  const CachedNetImage(this.url);

  @override
  Future<CachedNetImage> obtainKey(ImageConfiguration configuration) => SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(CachedNetImage key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _codec(decode), scale: 1, debugLabel: url);

  Future<ui.Codec> _codec(ImageDecoderCallback decode) async {
    final bytes = await NetImageCache.load(url);
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      await NetImageCache.forget(url);
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is CachedNetImage && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'CachedNetImage($url)';
}
