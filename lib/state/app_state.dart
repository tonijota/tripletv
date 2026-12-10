import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../xtream/models.dart';
import '../xtream/xtream_client.dart';

const kAppName = 'TripleTV';
/// Must match `version:` in pubspec.yaml (checked by test/version_test.dart).
const kAppVersion = '1.0.0';

class AppSettings {
  /// Preferred audio languages, in order (ISO 639-1).
  final List<String> audioLangs;

  /// Preferred subtitle languages, in order (ISO 639-1).
  final List<String> subtitleLangs;

  /// Search subtitles in the addons automatically when a movie/episode has none
  /// in a preferred language.
  final bool autoSubtitles;

  /// Container for live channels: `ts` or `m3u8`.
  final String liveFormat;

  final String userAgent;

  /// Audio output: `auto` (as the stream comes), `stereo` (downmix 5.1/7.1 to
  /// 2.0 keeping the centre/dialogue channel) or `voice` (stereo with the
  /// dialogue boosted).
  final String audioOutput;

  /// Compress the dynamic range: quieter explosions, clearer dialogue.
  final bool nightMode;

  /// Space background id (see kSpaceStyles) or "none".
  final String background;

  /// Android TV: switch the screen's refresh rate to the video's frame rate
  /// (smooth 23.976/25 fps playback instead of judder at 60 Hz).
  final bool matchFrameRate;

  const AppSettings({
    this.audioLangs = const ['es'],
    this.subtitleLangs = const ['es'],
    this.autoSubtitles = true,
    this.liveFormat = 'ts',
    this.userAgent = '$kAppName/$kAppVersion',
    this.audioOutput = 'auto',
    this.nightMode = false,
    this.background = 'nebula',
    this.matchFrameRate = true,
  });

  AppSettings copyWith({
    List<String>? audioLangs,
    List<String>? subtitleLangs,
    bool? autoSubtitles,
    String? liveFormat,
    String? userAgent,
    String? audioOutput,
    bool? nightMode,
    String? background,
    bool? matchFrameRate,
  }) => AppSettings(
    audioLangs: audioLangs ?? this.audioLangs,
    subtitleLangs: subtitleLangs ?? this.subtitleLangs,
    autoSubtitles: autoSubtitles ?? this.autoSubtitles,
    liveFormat: liveFormat ?? this.liveFormat,
    userAgent: userAgent ?? this.userAgent,
    audioOutput: audioOutput ?? this.audioOutput,
    nightMode: nightMode ?? this.nightMode,
    background: background ?? this.background,
    matchFrameRate: matchFrameRate ?? this.matchFrameRate,
  );

  Map<String, dynamic> toJson() => {
    'audioLangs': audioLangs,
    'subtitleLangs': subtitleLangs,
    'autoSubtitles': autoSubtitles,
    'liveFormat': liveFormat,
    'userAgent': userAgent,
    'audioOutput': audioOutput,
    'nightMode': nightMode,
    'background': background,
    'matchFrameRate': matchFrameRate,
  };

  factory AppSettings.fromJson(Map<String, dynamic> j) {
    const d = AppSettings();
    List<String>? l(dynamic v) => v is List ? v.map((e) => e.toString()).toList() : null;
    return AppSettings(
      audioLangs: l(j['audioLangs']) ?? d.audioLangs,
      subtitleLangs: l(j['subtitleLangs']) ?? d.subtitleLangs,
      autoSubtitles: j['autoSubtitles'] as bool? ?? d.autoSubtitles,
      liveFormat: j['liveFormat'] as String? ?? d.liveFormat,
      userAgent: j['userAgent'] as String? ?? d.userAgent,
      audioOutput: j['audioOutput'] as String? ?? d.audioOutput,
      nightMode: j['nightMode'] as bool? ?? d.nightMode,
      background: j['background'] as String? ?? d.background,
      matchFrameRate: j['matchFrameRate'] as bool? ?? d.matchFrameRate,
    );
  }
}

enum ConnectionStatus { idle, connecting, connected, error }

class AppState extends ChangeNotifier {
  final SharedPreferences prefs;

  AppState(this.prefs);

  List<XtreamProfile> profiles = [];
  AppSettings settings = const AppSettings();
  XtreamClient? client;
  XtreamProfile? active;
  ConnectionStatus status = ConnectionStatus.idle;
  String? error;
  Map<String, dynamic>? userInfo;

  void load() {
    profiles = [];
    settings = const AppSettings();
    final raw = prefs.getString('profiles');
    if (raw != null) {
      profiles = (jsonDecode(raw) as List)
          .map((e) => XtreamProfile.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    final s = prefs.getString('settings');
    if (s != null) settings = AppSettings.fromJson(jsonDecode(s) as Map<String, dynamic>);
  }

  String? get lastProfileId => prefs.getString('lastProfile');

  Future<void> _saveProfiles() => prefs.setString('profiles', jsonEncode(profiles.map((p) => p.toJson()).toList()));

  Future<void> saveProfile(XtreamProfile p) async {
    final i = profiles.indexWhere((e) => e.id == p.id);
    if (i >= 0) {
      profiles[i] = p;
    } else {
      profiles.add(p);
    }
    await _saveProfiles();
    notifyListeners();
  }

  Future<void> deleteProfile(XtreamProfile p) async {
    profiles.removeWhere((e) => e.id == p.id);
    await _saveProfiles();
    notifyListeners();
  }

  Future<bool> connect(XtreamProfile p) async {
    status = ConnectionStatus.connecting;
    error = null;
    notifyListeners();
    final support = await getApplicationSupportDirectory();
    final c = XtreamClient(
      p,
      userAgent: settings.userAgent,
      cacheDir: Directory('${support.path}${Platform.pathSeparator}catalog${Platform.pathSeparator}${p.id}'),
    );
    try {
      userInfo = await c.authenticate();
      client?.dispose();
      client = c;
      active = p;
      status = ConnectionStatus.connected;
      await prefs.setString('lastProfile', p.id);
      notifyListeners();
      return true;
    } catch (e) {
      c.dispose();
      status = ConnectionStatus.error;
      error = e.toString();
      notifyListeners();
      return false;
    }
  }

  /// Leaves the current list without forgetting it (used after restoring a
  /// backup, before connecting to the restored list).
  void dropConnection() {
    client?.dispose();
    client = null;
    active = null;
    userInfo = null;
    status = ConnectionStatus.idle;
    notifyListeners();
  }

  Future<void> disconnect() async {
    client?.dispose();
    client = null;
    active = null;
    userInfo = null;
    status = ConnectionStatus.idle;
    await prefs.remove('lastProfile');
    notifyListeners();
  }

  Future<void> updateSettings(AppSettings s) async {
    settings = s;
    await prefs.setString('settings', jsonEncode(s.toJson()));
    notifyListeners();
  }
}

const kAudioOutputs = {
  'auto': 'Automática (como viene el stream)',
  'stereo': 'Estéreo: mezcla 5.1/7.1 a 2.0 con la voz incluida',
  'voice': 'Estéreo con voz realzada (+5 dB en diálogos)',
};
