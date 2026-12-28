import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../core/json_utils.dart';
import 'models.dart';

/// The full lists on disk, with only what the app uses of them.
///
/// Panels answer tens of MB of JSON; keeping that text meant decoding all of
/// it on every start. Here each field is written once in binary, repeated
/// values (categories, the folder of the images) once per file.

/// How one kind of item is read from the panel, written and read back. Its
/// functions are top level: they run in a background isolate.
class ListCodec<T> {
  final T Function(Map<String, dynamic>) parse;
  final void Function(CatalogWriter, T) write;
  final T Function(CatalogReader) read;
  const ListCodec(this.parse, this.write, this.read);
}

const liveCodec = ListCodec<LiveChannel>(LiveChannel.fromJson, _writeLive, _readLive);
const vodCodec = ListCodec<VodItem>(VodItem.fromJson, _writeVod, _readVod);
const seriesCodec = ListCodec<SeriesItem>(SeriesItem.fromJson, _writeSeries, _readSeries);

void _writeLive(CatalogWriter w, LiveChannel c) => w
  ..number(c.id)
  ..text(c.name)
  ..number(c.number)
  ..url(c.logo)
  ..shared(c.categoryId)
  ..text(c.epgChannelId);

LiveChannel _readLive(CatalogReader r) => LiveChannel(
  id: r.number()!,
  name: r.text() ?? '',
  number: r.number(),
  logo: r.url(),
  categoryId: r.shared(),
  epgChannelId: r.text(),
);

void _writeVod(CatalogWriter w, VodItem m) => w
  ..number(m.id)
  ..text(m.name)
  ..url(m.cover)
  ..shared(m.categoryId)
  ..shared(m.extension)
  ..real(m.rating)
  ..text(m.tmdbId)
  ..date(m.added)
  ..number(m.year);

VodItem _readVod(CatalogReader r) => VodItem(
  id: r.number()!,
  name: r.text() ?? '',
  cover: r.url(),
  categoryId: r.shared(),
  extension: r.shared(),
  rating: r.real(),
  tmdbId: r.text(),
  added: r.date(),
  year: r.number(),
);

void _writeSeries(CatalogWriter w, SeriesItem s) => w
  ..number(s.id)
  ..text(s.name)
  ..url(s.cover)
  ..shared(s.categoryId)
  ..text(s.plot)
  ..shared(s.genre)
  ..url(s.backdrop)
  ..real(s.rating)
  ..text(s.tmdbId)
  ..date(s.added)
  ..number(s.year);

SeriesItem _readSeries(CatalogReader r) => SeriesItem(
  id: r.number()!,
  name: r.text() ?? '',
  cover: r.url(),
  categoryId: r.shared(),
  plot: r.text(),
  genre: r.shared(),
  backdrop: r.url(),
  rating: r.real(),
  tmdbId: r.text(),
  added: r.date(),
  year: r.number(),
);

/// Raised when the fields written above change: older files are then ignored
/// and the list is downloaded again.
const _version = 1;
const _magic = [0x54, 0x54, 0x56, 0x43]; // TTVC

/// A list, and the size of the panel's answer it came from (to tell whether
/// a new answer is different without comparing them).
typedef StoredList<T> = ({List<T> items, int sourceLength});

/// Turns the panel's answer into the compact form.
Uint8List encodeList<T>(Uint8List json, ListCodec<T> codec) {
  final body = CatalogWriter();
  var count = 0;
  eachObject(json, (o) {
    codec.write(body, codec.parse(asMap(o)));
    count++;
  });
  final head = CatalogWriter();
  _magic.forEach(head.byte);
  head
    ..byte(_version)
    ..number(json.length)
    ..number(count);
  return (BytesBuilder(copy: false)
        ..add(head.bytes)
        ..add(body.bytes))
      .takeBytes();
}

/// Reads [encodeList]'s result; throws a [FormatException] when it is not one
/// (another version, a damaged file).
StoredList<T> decodeList<T>(Uint8List data, ListCodec<T> codec) {
  final r = CatalogReader(data);
  try {
    for (final m in _magic) {
      if (r.byte() != m) throw const FormatException('Not a catalogue');
    }
    if (r.byte() != _version) throw const FormatException('Another version');
    final sourceLength = r.number()!;
    final count = r.number()!;
    final items = [for (var i = 0; i < count; i++) codec.read(r)];
    if (!r.atEnd) throw const FormatException('Data left over');
    return (items: items, sourceLength: sourceLength);
  } on FormatException {
    rethrow;
  } catch (_) {
    // Cut short: an index out of range, a null where there is always a value.
    throw const FormatException('Damaged catalogue');
  }
}

/// Reads a list saved with [importList].
Future<StoredList<T>> readList<T>(String path, ListCodec<T> codec) =>
    Isolate.run(() => decodeList(File(path).readAsBytesSync(), codec));

/// Turns the panel's answer saved at [jsonPath] into the compact file [path]
/// and deletes it. The list comes back too, unless the answer is as long as
/// [known], the one already in use (null then).
Future<List<T>?> importList<T>(String jsonPath, String path, ListCodec<T> codec, {int? known, DateTime? date}) =>
    Isolate.run(() {
      final source = File(jsonPath);
      final json = source.readAsBytesSync();
      final data = encodeList(json, codec);
      try {
        // Whole or nothing: a half-written copy must never be read.
        final tmp = File('$jsonPath.part')..writeAsBytesSync(data, flush: true);
        if (date != null) tmp.setLastModifiedSync(date);
        tmp.renameSync(path);
        source.deleteSync();
      } on FileSystemException {
        // A full disk: the list still works this session.
      }
      return json.length == known ? null : decodeList(data, codec).items;
    });

/// The same without a disk copy.
Future<List<T>> parseList<T>(Uint8List json, ListCodec<T> codec) =>
    Isolate.run(() => decodeList(encodeList(json, codec), codec).items);

final _jsonDecoder = const Utf8Decoder(allowMalformed: true).fuse(const JsonDecoder());

/// Calls [use] with every object of a JSON array, decoding them one at a
/// time: decoded whole, a list of 180,000 films takes hundreds of MB, more
/// than small TV sticks have.
void eachObject(Uint8List json, void Function(Object?) use) {
  const quote = 0x22, backslash = 0x5C, open = 0x5B, close = 0x5D, openObject = 0x7B, closeObject = 0x7D;
  final n = json.length;
  var i = n >= 3 && json[0] == 0xEF && json[1] == 0xBB && json[2] == 0xBF ? 3 : 0; // BOM
  while (i < n && json[i] <= 0x20) {
    i++;
  }
  if (i >= n || json[i] != open) {
    // Some panels answer an object with the items as its values.
    asList(_jsonDecoder.convert(json)).forEach(use);
    return;
  }
  var depth = 0, start = 0;
  for (i++; i < n; i++) {
    final c = json[i];
    if (c == quote) {
      i++;
      while (i < n && json[i] != quote) {
        i += json[i] == backslash ? 2 : 1;
      }
    } else if (c == openObject || c == open) {
      if (depth++ == 0) start = i;
    } else if (c == closeObject || c == close) {
      if (depth == 0) return; // the end of the list
      if (--depth == 0 && c == closeObject) use(_jsonDecoder.convert(Uint8List.sublistView(json, start, i + 1)));
    }
  }
  throw const FormatException('Unfinished list');
}

class CatalogWriter {
  Uint8List _data = Uint8List(1 << 16);
  int _length = 0;
  final _shared = <String, int>{};
  final _real = ByteData(8);

  Uint8List get bytes => Uint8List.sublistView(_data, 0, _length);

  void _room(int more) {
    if (_length + more <= _data.length) return;
    var size = _data.length * 2;
    while (size < _length + more) {
      size *= 2;
    }
    _data = Uint8List(size)..setRange(0, _length, _data);
  }

  void byte(int v) {
    _room(1);
    _data[_length++] = v;
  }

  void _unsigned(int v) {
    _room(10);
    while (v > 0x7F || v < 0) {
      _data[_length++] = v & 0x7F | 0x80;
      v >>>= 7;
    }
    _data[_length++] = v;
  }

  /// A flag for null first; the sign goes in the lowest bit.
  void number(int? v) {
    if (v == null) return byte(0);
    byte(1);
    _unsigned(v << 1 ^ v >> 63);
  }

  void date(DateTime? v) => number(v == null ? null : v.millisecondsSinceEpoch ~/ 1000);

  void real(double? v) {
    if (v == null) return byte(0);
    byte(1);
    _real.setFloat64(0, v, Endian.little);
    _room(8);
    for (var i = 0; i < 8; i++) {
      _data[_length++] = _real.getUint8(i);
    }
  }

  /// 0 for null; else the length + 1, with the lowest bit telling plain ASCII
  /// (much quicker to read back) from UTF-8.
  void text(String? s) {
    if (s == null) return byte(0);
    final n = s.length;
    var ascii = true;
    for (var i = 0; i < n && ascii; i++) {
      ascii = s.codeUnitAt(i) < 0x80;
    }
    if (ascii) {
      _unsigned((n + 1) << 1);
      _room(n);
      for (var i = 0; i < n; i++) {
        _data[_length++] = s.codeUnitAt(i);
      }
    } else {
      final b = utf8.encode(s);
      _unsigned((b.length + 1) << 1 | 1);
      _room(b.length);
      _data.setRange(_length, _length += b.length, b);
    }
  }

  /// A text many items repeat: whole the first time, its number afterwards.
  void shared(String? s) {
    if (s == null) return byte(0);
    final known = _shared[s];
    if (known != null) return _unsigned(known);
    _unsigned(_shared[s] = _shared.length + 1);
    text(s);
  }

  /// The folder is shared by thousands of images; the file name is not.
  void url(String? s) {
    final cut = s == null ? 0 : s.lastIndexOf('/') + 1;
    shared(s?.substring(0, cut));
    if (s != null) text(s.substring(cut));
  }
}

class CatalogReader {
  final Uint8List _data;
  final ByteData _view;
  int _at = 0;
  final _shared = <String>[];

  CatalogReader(this._data) : _view = ByteData.sublistView(_data);

  bool get atEnd => _at == _data.length;

  int byte() => _data[_at++];

  int _unsigned() {
    var v = 0, shift = 0;
    while (true) {
      final b = _data[_at++];
      v |= (b & 0x7F) << shift;
      if (b < 0x80) return v;
      shift += 7;
    }
  }

  int? number() {
    if (byte() == 0) return null;
    final v = _unsigned();
    return v >>> 1 ^ -(v & 1);
  }

  DateTime? date() {
    final v = number();
    return v == null ? null : DateTime.fromMillisecondsSinceEpoch(v * 1000);
  }

  double? real() {
    if (byte() == 0) return null;
    final v = _view.getFloat64(_at, Endian.little);
    _at += 8;
    return v;
  }

  String? text() {
    final head = _unsigned();
    if (head == 0) return null;
    final start = _at;
    _at += (head >> 1) - 1;
    if (_at > _data.length) throw const FormatException('Cut short');
    return head & 1 == 0
        ? String.fromCharCodes(_data, start, _at)
        : utf8.decode(Uint8List.sublistView(_data, start, _at), allowMalformed: true);
  }

  String? shared() {
    final i = _unsigned();
    if (i == 0) return null;
    if (i > _shared.length) _shared.add(text()!);
    return _shared[i - 1];
  }

  String? url() {
    final folder = shared();
    return folder == null ? null : folder + text()!;
  }
}
