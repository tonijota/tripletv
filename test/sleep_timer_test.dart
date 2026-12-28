import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/player/sleep_timer.dart';

void main() {
  testWidgets('warns in the last minute, then closes once', (t) async {
    final s = SleepTimer();
    var closed = 0;
    s.onSleep = () => closed++;
    s.start(const Duration(minutes: 30));
    expect(s.minutesLeft, 30);
    await t.pump(const Duration(minutes: 28, seconds: 59));
    expect(s.secondsLeft, isNull);
    await t.pump(const Duration(seconds: 1));
    expect(s.secondsLeft, 60);
    for (var i = 0; i < 59; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect((s.secondsLeft, closed), (1, 0));
    await t.pump(const Duration(seconds: 1));
    expect((closed, s.active), (1, false));
    await t.pump(const Duration(hours: 1));
    expect(closed, 1);
  });

  testWidgets('more time in the last minute starts again; cancelled, nothing closes', (t) async {
    final s = SleepTimer();
    var closed = 0;
    s.onSleep = () => closed++;
    s.start(const Duration(minutes: 15));
    await t.pump(const Duration(minutes: 14, seconds: 1));
    s.start(const Duration(minutes: 30));
    expect(s.secondsLeft, isNull);
    await t.pump(const Duration(minutes: 20));
    expect(closed, 0);
    s.cancel();
    await t.pump(const Duration(hours: 1));
    expect((closed, s.active), (0, false));
    s.startAtEnd();
    expect((s.active, s.atEnd, s.minutesLeft), (true, true, null));
    await t.pump(const Duration(hours: 5));
    expect(closed, 0);
  });
}
