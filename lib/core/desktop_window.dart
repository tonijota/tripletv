import 'dart:io';

import 'package:window_manager/window_manager.dart';

/// Thin wrapper over window_manager (nativeapi) for the desktop window.
/// Everything is a no-op on Android.
class DesktopWindow {
  static Window? get _w => (Platform.isWindows || Platform.isLinux) ? WindowManager.instance.getCurrent() : null;

  static void setTitle(String title) => _w?.title = title;

  static bool get isFullScreen => _w?.isFullScreen ?? false;

  static void setFullScreen(bool value) {
    final w = _w;
    if (w != null && w.isFullScreen != value) w.isFullScreen = value;
  }
}
