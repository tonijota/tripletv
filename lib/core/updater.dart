import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/app_state.dart' show kAppName, kAppVersion;

/// GitHub repository the releases are published to.
const kRepo = 'tonijota/tripletv';
const kRepoUrl = 'https://github.com/$kRepo';

class UpdateInfo {
  final String version;
  final String notes;
  final String pageUrl;
  final String? assetUrl;
  final int? assetSize;
  const UpdateInfo(this.version, this.notes, this.pageUrl, this.assetUrl, this.assetSize);
}

/// Updates from the GitHub releases (the app is not in any store).
///
/// Release assets are named by the release workflow:
/// `tripletv-<version>-android-arm64.apk`, `…-android-armv7.apk` and
/// `…-windows-x64.zip` and `…-linux-x86_64.AppImage`.
class Updater {
  static const _channel = MethodChannel('tripletv/update');
  static const _lastCheckKey = 'update.lastCheck';
  static const _skipKey = 'update.skip';

  /// Version comparison: true when [a] is newer than [b] ("1.10.0" > "1.9.2").
  static bool isNewer(String a, String b) {
    List<int> parts(String v) =>
        v.replaceFirst(RegExp(r'^v'), '').split(RegExp(r'[.+-]')).take(3).map((p) => int.tryParse(p) ?? 0).toList();
    final x = parts(a), y = parts(b);
    for (var i = 0; i < 3; i++) {
      final xi = i < x.length ? x[i] : 0, yi = i < y.length ? y[i] : 0;
      if (xi != yi) return xi > yi;
    }
    return false;
  }

  /// Name suffix of the asset for this device, or null (no self-update).
  static String? get assetSuffix {
    if (Platform.isWindows) return '-windows-x64.zip';
    // Linux updates itself only when it runs as an AppImage (the runtime sets
    // APPIMAGE to the file's path); a plain bundle just links to the release.
    if (Platform.isLinux) return appImagePath != null ? '-linux-x86_64.AppImage' : null;
    if (Platform.isAndroid) {
      return switch (Abi.current()) {
        Abi.androidArm64 => '-android-arm64.apk',
        Abi.androidArm => '-android-armv7.apk',
        Abi.androidX64 => '-android-x64.apk',
        _ => null,
      };
    }
    return null;
  }

  /// Path of the running AppImage, if this is one.
  static String? get appImagePath {
    final p = Platform.environment['APPIMAGE'];
    return p != null && p.isNotEmpty ? p : null;
  }

  /// The latest release if it is newer than this build. [automatic]: at most
  /// once a day and not for a version the user chose to skip.
  static Future<UpdateInfo?> check({bool automatic = false}) async {
    final prefs = await SharedPreferences.getInstance();
    if (automatic) {
      final last = prefs.getInt(_lastCheckKey) ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - last < const Duration(hours: 20).inMilliseconds) return null;
    }
    final r = await http
        .get(
          Uri.parse('https://api.github.com/repos/$kRepo/releases/latest'),
          headers: {'Accept': 'application/vnd.github+json', 'User-Agent': '$kAppName/$kAppVersion'},
        )
        .timeout(const Duration(seconds: 15));
    await prefs.setInt(_lastCheckKey, DateTime.now().millisecondsSinceEpoch);
    if (r.statusCode == 404) return null; // no release yet
    if (r.statusCode != 200) throw HttpException('GitHub respondió ${r.statusCode}');
    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final version = (j['tag_name'] as String? ?? '').replaceFirst(RegExp(r'^v'), '');
    if (!isNewer(version, kAppVersion)) return null;
    if (automatic && prefs.getString(_skipKey) == version) return null;
    final suffix = assetSuffix;
    final asset = suffix == null
        ? null
        : (j['assets'] as List? ?? const [])
            .cast<Map<String, dynamic>>()
            .where((a) => (a['name'] as String? ?? '').endsWith(suffix))
            .firstOrNull;
    return UpdateInfo(
      version,
      (j['body'] as String? ?? '').trim(),
      j['html_url'] as String? ?? kRepoUrl,
      asset?['browser_download_url'] as String?,
      (asset?['size'] as num?)?.toInt(),
    );
  }

  static Future<void> skip(String version) async =>
      (await SharedPreferences.getInstance()).setString(_skipKey, version);

  /// Downloads the asset; [progress] gets 0..1.
  static Future<File> download(UpdateInfo u, void Function(double) progress) async {
    final dir = Directory('${(await getTemporaryDirectory()).path}${Platform.pathSeparator}updates');
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    await dir.create(recursive: true);
    final name = Uri.parse(u.assetUrl!).pathSegments.last;
    final file = File('${dir.path}${Platform.pathSeparator}$name');
    final client = http.Client();
    try {
      final res = await client.send(http.Request('GET', Uri.parse(u.assetUrl!)));
      if (res.statusCode != 200) throw HttpException('Descarga: ${res.statusCode}');
      final total = res.contentLength ?? u.assetSize ?? 0;
      final sink = file.openWrite();
      var got = 0;
      await for (final chunk in res.stream) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) progress(got / total);
      }
      await sink.close();
      if (total > 0 && got != total) throw const HttpException('Descarga incompleta');
    } finally {
      client.close();
    }
    return file;
  }

  /// Android: opens the installer ("started") or the permission screen
  /// ("permission"). Windows and Linux (AppImage): replace the app and
  /// restart (do not return).
  static Future<String> install(File file) async {
    if (Platform.isAndroid) {
      return await _channel.invokeMethod<String>('installApk', file.path) ?? 'started';
    }
    if (Platform.isWindows) {
      await _installWindows(file);
      return 'started';
    }
    if (Platform.isLinux && appImagePath != null) {
      await _installAppImage(file, appImagePath!);
      return 'started';
    }
    throw UnsupportedError('Plataforma sin actualización automática');
  }

  /// Unzips next to the download, then a small script waits for this process
  /// to exit, copies the new files over the app folder and starts it again.
  static Future<void> _installWindows(File zip) async {
    final staging = Directory('${zip.parent.path}\\new');
    await staging.create(recursive: true);
    final archive = ZipDecoder().decodeBytes(await zip.readAsBytes());
    // The zip holds the Release folder's contents, maybe inside one top folder.
    final names = archive.files.where((f) => f.isFile).map((f) => f.name).toList();
    final top = names.every((n) => n.contains('/')) && names.map((n) => n.split('/').first).toSet().length == 1
        ? '${names.first.split('/').first}/'
        : '';
    for (final f in archive.files) {
      if (!f.isFile) continue;
      final rel = f.name.substring(top.length).replaceAll('/', '\\');
      if (rel.isEmpty || rel.contains('..')) continue;
      final out = File('${staging.path}\\$rel');
      await out.parent.create(recursive: true);
      await out.writeAsBytes(f.content);
    }
    final exe = Platform.resolvedExecutable;
    final appDir = File(exe).parent.path;
    final script = File('${zip.parent.path}\\update.cmd');
    await script.writeAsString([
      '@echo off',
      ':wait',
      'tasklist /FI "PID eq $pid" 2>NUL | find "$pid" >NUL && (timeout /t 1 /nobreak >NUL & goto wait)',
      'robocopy "${staging.path}" "$appDir" /E /R:5 /W:1 /NFL /NDL /NJH /NJS >NUL',
      'start "" "$exe"',
      '',
    ].join('\r\n'));
    await Process.start('cmd', ['/c', script.path], mode: ProcessStartMode.detached);
    exit(0);
  }

  /// Puts the new AppImage in place of the running one (a rename next to it,
  /// so it is atomic; the running process keeps its open file) and starts it.
  static Future<void> _installAppImage(File downloaded, String target) async {
    final tmp = File('$target.new');
    try {
      await downloaded.copy(tmp.path);
    } on FileSystemException {
      throw const FileSystemException('No se puede escribir junto al AppImage: muévelo a una carpeta tuya');
    }
    final chmod = await Process.run('chmod', ['755', tmp.path]);
    if (chmod.exitCode != 0) throw FileSystemException('chmod: ${chmod.stderr}', tmp.path);
    await tmp.rename(target);
    await Process.start(target, const [], mode: ProcessStartMode.detached);
    exit(0);
  }
}
