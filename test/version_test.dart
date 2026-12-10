import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/core/updater.dart';
import 'package:tripletv/state/app_state.dart';

void main() {
  test('kAppVersion matches pubspec.yaml', () {
    final m = RegExp(r'^version:\s*([0-9.]+)', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync());
    expect(m?.group(1), kAppVersion);
  });

  test('version comparison', () {
    expect(Updater.isNewer('1.0.1', '1.0.0'), isTrue);
    expect(Updater.isNewer('v1.10.0', '1.9.9'), isTrue);
    expect(Updater.isNewer('1.0.0', '1.0.0'), isFalse);
    expect(Updater.isNewer('0.9.0', '1.0.0'), isFalse);
    expect(Updater.isNewer('2.0', '1.9.9'), isTrue);
  });
}
