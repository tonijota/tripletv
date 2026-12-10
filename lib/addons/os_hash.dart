import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// OpenSubtitles hash of a remote file, computed with two HTTP Range requests
/// (first and last 64 KiB). Returns null if the server does not allow ranges
/// (live streams, some panels).
class RemoteHash {
  final String hash;
  final int size;
  const RemoteHash(this.hash, this.size);
}

const _chunk = 65536;

Future<RemoteHash?> computeRemoteOsHash(http.Client client, String url, String userAgent) async {
  try {
    final head = await _range(client, url, userAgent, 0, _chunk - 1);
    if (head == null) return null;
    final size = head.total;
    if (size == null || size < _chunk * 2) return null;
    final tail = await _range(client, url, userAgent, size - _chunk, size - 1);
    if (tail == null || tail.bytes.length < _chunk) return null;

    var hash = size;
    for (final buf in [head.bytes, tail.bytes]) {
      final bd = ByteData.sublistView(buf, 0, _chunk);
      for (var i = 0; i < _chunk; i += 8) {
        hash += bd.getUint64(i, Endian.little); // wraps around at 64 bits
      }
    }
    final hex = BigInt.from(hash).toUnsigned(64).toRadixString(16).padLeft(16, '0');
    return RemoteHash(hex, size);
  } catch (_) {
    return null;
  }
}

class _Part {
  final Uint8List bytes;
  final int? total;
  _Part(this.bytes, this.total);
}

Future<_Part?> _range(http.Client client, String url, String ua, int start, int end) async {
  final req = http.Request('GET', Uri.parse(url))
    ..headers['Range'] = 'bytes=$start-$end'
    ..headers['User-Agent'] = ua;
  final res = await client.send(req).timeout(const Duration(seconds: 15));
  if (res.statusCode != 206) {
    // Server ignored the range: do not download the whole movie.
    unawaited(res.stream.listen(null).cancel());
    return null;
  }
  final cr = res.headers['content-range']; // bytes 0-65535/123456789
  final total = cr == null ? null : int.tryParse(cr.split('/').last);
  final builder = BytesBuilder(copy: false);
  final want = end - start + 1;
  await for (final chunk in res.stream.timeout(const Duration(seconds: 20))) {
    builder.add(chunk);
    if (builder.length >= want) break;
  }
  final bytes = builder.takeBytes();
  return _Part(bytes.length > want ? Uint8List.sublistView(bytes, 0, want) : bytes, total);
}
