import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

/// Android video output: mpv renders into a native SurfaceView (platform view,
/// hybrid composition) instead of a Flutter texture. media_kit's texture
/// output stays black on some TVs (NVIDIA Shield) with current Flutter
/// renderers; a SurfaceView is what Kodi and mpv-android use.
class AndroidVideoSurface extends StatefulWidget {
  final Player player;

  /// Extra bottom space for the subtitles (the player's controls are shown).
  final double subtitleLift;
  const AndroidVideoSurface({super.key, required this.player, this.subtitleLift = 0});

  /// mpv options for this output. Call before the first open().
  static Future<void> configure(Player player) async {
    final p = player.platform;
    if (p is! NativePlayer) return;
    for (final e in const {
      'vo': 'null', // until the surface exists
      'gpu-context': 'android',
      'opengl-es': 'yes',
      'hwdec': 'mediacodec-copy',
      'hwdec-codecs': 'h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1',
      'force-window': 'yes',
      'keepaspect': 'yes',
    }.entries) {
      await p.setProperty(e.key, e.value);
    }
  }

  @override
  State<AndroidVideoSurface> createState() => _AndroidVideoSurfaceState();
}

class _AndroidVideoSurfaceState extends State<AndroidVideoSurface> {
  static const _channel = MethodChannel('tripletv/video_surface');
  static const _viewType = 'tripletv/video_surface';
  int? _viewId;

  @override
  void initState() {
    super.initState();
    _channel.setMethodCallHandler(_onCall);
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    _detach();
    super.dispose();
  }

  Future<void> _onCall(MethodCall call) async {
    if (call.method != 'surface') return;
    final a = Map<String, Object?>.from(call.arguments as Map);
    if (a['view'] != _viewId) return;
    final wid = (a['wid'] as num).toInt();
    if (wid == 0) return _detach();
    await _attach(wid, (a['width'] as num).toInt(), (a['height'] as num).toInt());
  }

  Future<void> _attach(int wid, int width, int height) async {
    final p = widget.player.platform;
    if (p is! NativePlayer) return;
    debugPrint('[video] surface ${width}x$height');
    // Order matters: vo must be re-created after the surface and its size.
    await p.setProperty('vo', 'null');
    await p.setProperty('android-surface-size', '${width}x$height');
    await p.setProperty('wid', '$wid');
    await p.setProperty('vo', 'gpu');
    await p.setProperty('vid', 'auto');
  }

  Future<void> _detach() async {
    final p = widget.player.platform;
    if (p is! NativePlayer) return;
    try {
      await p.setProperty('vo', 'null');
      await p.setProperty('wid', '0');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) => ExcludeFocus(
    child: Stack(
      fit: StackFit.expand,
      children: [
        PlatformViewLink(
          viewType: _viewType,
          surfaceFactory: (context, controller) => AndroidViewSurface(
            controller: controller as AndroidViewController,
            gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{},
            hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          ),
          onCreatePlatformView: (params) {
            _viewId = params.id;
            // Hybrid composition: required for a real SurfaceView.
            return PlatformViewsService.initExpensiveAndroidView(
                id: params.id,
                viewType: _viewType,
                layoutDirection: TextDirection.ltr,
                creationParamsCodec: const StandardMessageCodec(),
              )
              ..addOnPlatformViewCreatedListener(params.onPlatformViewCreated)
              ..create();
          },
        ),
        _Subtitles(player: widget.player, lift: widget.subtitleLift),
      ],
    ),
  );
}

/// Subtitles from mpv's text output, drawn by Flutter (as on desktop).
class _Subtitles extends StatelessWidget {
  final Player player;
  final double lift;
  const _Subtitles({required this.player, this.lift = 0});

  @override
  Widget build(BuildContext context) => StreamBuilder<List<String>>(
    stream: player.stream.subtitle,
    initialData: player.state.subtitle,
    builder: (context, snap) {
      final text = (snap.data ?? const []).where((l) => l.trim().isNotEmpty).join('\n').trim();
      if (text.isEmpty) return const SizedBox.shrink();
      return Align(
        alignment: Alignment.bottomCenter,
        child: AnimatedPadding(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: EdgeInsets.fromLTRB(48, 0, 48, 56 + lift),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 40,
              color: Colors.white,
              height: 1.3,
              shadows: [
                Shadow(blurRadius: 6, color: Colors.black),
                Shadow(blurRadius: 2, color: Colors.black),
              ],
            ),
          ),
        ),
      );
    },
  );
}
