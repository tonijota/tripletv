import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// VPN modes (AppSettings.vpnMode).
const kVpnModes = {
  'off': 'Desactivada',
  'auto': 'Automática: solo si falla la conexión',
  'always': 'Siempre',
};

/// WireGuard tunnel for the app's own traffic.
///
/// The tunnel is `tvtunnel` (tool/tunnel), a user-space WireGuard with a local
/// HTTP proxy: Dart's HttpClient (lists, images, addons) and mpv go through
/// it, nothing else on the device does. No driver, no admin rights, no Android
/// VPN permission. The process exits by itself when the app does.
///
/// The WireGuard config (any provider's `.conf`, or Cloudflare WARP
/// registered from the app) is kept in the preferences, so it travels with
/// the code sync: import it on the PC, receive it on the TV.
class Vpn extends ChangeNotifier {
  Vpn._();
  static final instance = Vpn._();

  static const _prefKey = 'wireguard';
  static const _prefName = 'wireguardName';

  SharedPreferences? _prefs;
  String _mode = 'off';
  Process? _proc;
  String? _proxy; // host:port while the tunnel is up
  Future<bool>? _starting;
  String? lastError;

  /// Whether traffic is going through the tunnel now.
  bool get active => _proxy != null;
  String? get proxy => _proxy;
  String get mode => _mode;

  String? get config => _prefs?.getString(_prefKey);
  String? get configName => _prefs?.getString(_prefName);
  bool get configured => config != null;

  void init(SharedPreferences prefs, String mode) {
    _prefs = prefs;
    HttpOverrides.global = _VpnHttpOverrides(this);
    setMode(mode);
  }

  /// Applies the mode from the settings: "always" starts the tunnel, "off"
  /// stops it; "auto" leaves it as it is (it starts on a connection failure).
  void setMode(String mode) {
    _mode = mode;
    if (mode == 'always' && configured) {
      start();
    } else if (mode == 'off') {
      stop();
    }
  }

  Future<void> saveConfig(String text, String name) async {
    final err = validate(text);
    if (err != null) throw FormatException(err);
    await _prefs!.setString(_prefKey, text.trim());
    await _prefs!.setString(_prefName, name);
    await restart();
  }

  Future<void> clearConfig() async {
    await stop();
    await _prefs!.remove(_prefKey);
    await _prefs!.remove(_prefName);
    notifyListeners();
  }

  /// Picks up a config restored from a backup.
  Future<void> reload(String mode) async {
    await stop();
    setMode(mode);
    notifyListeners();
  }

  Future<void> restart() async {
    final was = active;
    await stop();
    if (was || _mode == 'always') await start();
    notifyListeners();
  }

  /// Called after a connection failure. In automatic mode it brings the tunnel
  /// up and returns true when the caller should retry through it.
  Future<bool> recover() async {
    if (_mode != 'auto' || !configured || active) return false;
    return start();
  }

  /// Starts the tunnel and checks that it works. Returns false on failure,
  /// with the reason in [lastError].
  Future<bool> start() => _starting ??= _start().whenComplete(() => _starting = null);

  Future<bool> _start() async {
    if (active) return true;
    final text = config;
    if (text == null) return false;
    lastError = null;
    try {
      final bin = await binaryPath();
      if (bin == null) throw 'El túnel no está disponible en esta plataforma';
      final dir = await dataDir();
      final conf = File('${dir.path}${Platform.pathSeparator}wireguard.conf');
      await conf.writeAsString(await resolveEndpoints(text), flush: true);
      final p = await Process.start(bin, ['-config', conf.path, '-listen', '127.0.0.1:0']);
      final err = StringBuffer();
      p.stderr.transform(utf8.decoder).listen(err.write);
      final listen = Completer<String?>();
      p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((l) {
        if (l.startsWith('LISTEN ') && !listen.isCompleted) listen.complete(l.substring(7).trim());
      }, onDone: () => listen.isCompleted ? null : listen.complete(null));
      final addr = await listen.future.timeout(const Duration(seconds: 10), onTimeout: () => null);
      if (addr == null) {
        p.kill();
        final e = err.toString().replaceFirst('ERROR ', '').trim();
        throw e.isEmpty ? 'El túnel no arrancó' : e;
      }
      _proc = p;
      _proxy = addr;
      p.exitCode.then((_) {
        if (_proc == p) {
          _proc = null;
          _proxy = null;
          notifyListeners();
        }
      });
      if (!await _probe()) {
        await stop();
        throw 'El servidor VPN no responde';
      }
      notifyListeners();
      return true;
    } catch (e) {
      lastError = '$e';
      notifyListeners();
      return false;
    }
  }

  /// A request through the tunnel: proves the handshake and the route.
  Future<bool> _probe() async {
    final c = HttpClient()..findProxy = (_) => 'PROXY $_proxy';
    c.connectionTimeout = const Duration(seconds: 8);
    try {
      for (var i = 0; i < 2; i++) {
        try {
          final req = await c.getUrl(Uri.parse('http://cp.cloudflare.com/generate_204'));
          final res = await req.close().timeout(const Duration(seconds: 8));
          await res.drain<void>();
          if (res.statusCode < 400) return true;
        } catch (_) {}
      }
      return false;
    } finally {
      c.close(force: true);
    }
  }

  Future<void> stop() async {
    final p = _proc;
    _proc = null;
    if (_proxy != null) {
      _proxy = null;
      notifyListeners();
    }
    if (p != null) {
      await p.stdin.close().catchError((_) {});
      p.kill();
    }
  }

  /// `tvtunnel` next to the executable (desktop), or the copy Android
  /// extracts with the app's native libraries.
  static Future<String?> binaryPath() async {
    String? path = binaryOverride;
    if (path != null) {
      // set by tests
    } else if (Platform.isAndroid) {
      final dir = await const MethodChannel('tripletv/display').invokeMethod<String>('nativeLibraryDir');
      if (dir != null) path = '$dir/libtvtunnel.so';
    } else if (Platform.isWindows || Platform.isLinux) {
      final dir = File(Platform.resolvedExecutable).parent.path;
      path = '$dir${Platform.pathSeparator}tvtunnel${Platform.isWindows ? '.exe' : ''}';
    }
    return path != null && File(path).existsSync() ? path : null;
  }

  @visibleForTesting
  static String? binaryOverride;

  /// Where the resolved config is written for the tunnel to read.
  @visibleForTesting
  static Future<Directory> Function() dataDir = getApplicationSupportDirectory;

  static Future<bool> get supported async => await binaryPath() != null;

  /// Null when [text] looks like a usable WireGuard config, else the problem.
  static String? validate(String text) {
    final t = text.toLowerCase();
    if (!t.contains('[interface]') || !t.contains('[peer]')) return 'No es una configuración de WireGuard';
    for (final k in ['privatekey', 'address', 'publickey', 'endpoint']) {
      if (!RegExp('^\\s*$k\\s*=', multiLine: true).hasMatch(t)) return 'Falta $k en la configuración';
    }
    return null;
  }

  /// Endpoint host names become IPs: the tunnel binary has no DNS resolver
  /// of its own on Android.
  static Future<String> resolveEndpoints(String text) async {
    final out = <String>[];
    for (final line in const LineSplitter().convert(text)) {
      final m = RegExp(r'^(\s*Endpoint\s*=\s*)(.+):(\d+)\s*$', caseSensitive: false).firstMatch(line);
      final host = m?.group(2)?.replaceAll(RegExp(r'[\[\]]'), '');
      if (m == null || host == null || InternetAddress.tryParse(host) != null) {
        out.add(line);
        continue;
      }
      final ips = await InternetAddress.lookup(host);
      final ip = ips.firstWhere((a) => a.type == InternetAddressType.IPv4, orElse: () => ips.first);
      final h = ip.type == InternetAddressType.IPv6 ? '[${ip.address}]' : ip.address;
      out.add('${m.group(1)}$h:${m.group(3)}');
    }
    return out.join('\n');
  }

  /// Registers a free Cloudflare WARP device (no account) and returns its
  /// WireGuard config. Uses the API of Cloudflare's own app: unofficial, it
  /// may stop working.
  static Future<String> registerWarp() async {
    final algo = X25519();
    final kp = await algo.newKeyPair();
    final priv = base64.encode(await kp.extractPrivateKeyBytes());
    final pub = base64.encode((await kp.extractPublicKey()).bytes);
    final c = HttpClient();
    try {
      final req = await c.postUrl(Uri.parse('https://api.cloudflareclient.com/v0a2158/reg'));
      req.headers
        ..set('User-Agent', 'okhttp/3.12.1')
        ..set('CF-Client-Version', 'a-6.10-2158')
        ..contentType = ContentType.json;
      req.write(jsonEncode({
        'key': pub,
        'install_id': '',
        'fcm_token': '',
        'tos': DateTime.now().toUtc().toIso8601String(),
        'model': 'PC',
        'serial_number': '',
        'locale': 'es_ES',
      }));
      final res = await req.close().timeout(const Duration(seconds: 20));
      final body = await res.transform(utf8.decoder).join();
      if (res.statusCode >= 300) throw 'Cloudflare respondió ${res.statusCode}';
      final cfg = (jsonDecode(body) as Map<String, dynamic>)['config'] as Map<String, dynamic>;
      final peer = (cfg['peers'] as List).first as Map<String, dynamic>;
      final addr = (cfg['interface'] as Map<String, dynamic>)['addresses'] as Map<String, dynamic>;
      final host = (peer['endpoint'] as Map<String, dynamic>)['host'] as String? ?? 'engage.cloudflareclient.com:2408';
      return '[Interface]\n'
          'PrivateKey = $priv\n'
          'Address = ${addr['v4']}/32, ${addr['v6']}/128\n'
          'DNS = 1.1.1.1, 1.0.0.1\n'
          'MTU = 1280\n'
          '\n'
          '[Peer]\n'
          'PublicKey = ${peer['public_key']}\n'
          'AllowedIPs = 0.0.0.0/0, ::/0\n'
          'Endpoint = $host\n';
    } finally {
      c.close(force: true);
    }
  }
}

/// Every HttpClient of the app asks [Vpn] which way to go, per request.
class _VpnHttpOverrides extends HttpOverrides {
  final Vpn vpn;
  _VpnHttpOverrides(this.vpn);

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final c = super.createHttpClient(context);
    c.findProxy = (uri) {
      final p = vpn._proxy;
      if (p == null || uri.host == 'localhost' || uri.host == '127.0.0.1') return 'DIRECT';
      return 'PROXY $p';
    };
    return c;
  }
}
