import 'dart:async';

import 'package:flutter/foundation.dart';

/// "Apagado": closes what is playing after a while, or when it ends. It
/// lives outside the player, so the time goes on when another film or
/// channel is opened.
class SleepTimer extends ChangeNotifier {
  static final instance = SleepTimer();

  /// The choices offered, in minutes.
  static const choices = [15, 30, 45, 60, 90, 120];

  /// How long before the end it is announced.
  static const warning = 60;

  Timer? _timer;
  DateTime? _end;
  int? _secondsLeft;
  bool _atEnd = false;

  /// Closes the player; set by the one on screen.
  VoidCallback? onSleep;

  bool get active => _atEnd || _end != null;

  /// Waiting for the film or episode to finish.
  bool get atEnd => _atEnd;

  /// The last minute, counted down on screen; null before.
  int? get secondsLeft => _secondsLeft;

  /// Whole minutes left, rounded up; null without a time.
  int? get minutesLeft {
    final end = _end;
    if (end == null) return null;
    final s = end.difference(DateTime.now()).inSeconds;
    return s <= 0 ? 0 : (s / 60).ceil();
  }

  void start(Duration time) {
    _reset();
    _end = DateTime.now().add(time);
    _timer = Timer(time - const Duration(seconds: warning), _lastMinute);
    notifyListeners();
  }

  void startAtEnd() {
    _reset();
    _atEnd = true;
    notifyListeners();
  }

  void cancel() {
    if (!active) return;
    _reset();
    notifyListeners();
  }

  void _reset() {
    _timer?.cancel();
    _timer = null;
    _end = null;
    _secondsLeft = null;
    _atEnd = false;
  }

  void _lastMinute() {
    _secondsLeft = warning;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      _secondsLeft = _secondsLeft! - 1;
      if (_secondsLeft! > 0) {
        notifyListeners();
      } else {
        _reset();
        notifyListeners();
        onSleep?.call();
      }
    });
    notifyListeners();
  }
}
