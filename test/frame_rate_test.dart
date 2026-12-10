import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/player/player_screen.dart';

void main() {
  test('measured frame rates snap to the standard ones', () {
    expect(snapFrameRate(23.81), 23.976); // mpv's first estimate on a 23.976 episode
    expect(snapFrameRate(23.98), 23.976);
    expect(snapFrameRate(24.0), 24.0);
    expect(snapFrameRate(24.6), 25.0);
    expect(snapFrameRate(50.1), 50.0);
    expect(snapFrameRate(59.9), 59.94);
    expect(snapFrameRate(0), isNull);
    expect(snapFrameRate(15), isNull);
  });
}
