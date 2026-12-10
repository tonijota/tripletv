import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tripletv/state/app_state.dart';
import 'package:tripletv/state/backup.dart';

void main() {
  test('a Windows backup restores the Xtream list on a device that has another one', () async {
    final tmp = Directory.systemTemp.createTempSync('tripletv_backup');
    // Same keys and types as the real Windows preferences (fake values).
    SharedPreferences.setMockInitialValues({
      'profiles': '[{"id":"1796817688942673","name":"Mi lista","server":"http://srv:8080","username":"u","password":"p"}]',
      'addon.builtin.opensubtitles.enabled': true,
      'addon.builtin.omdb.apiKey': 'abc1234',
      'filters.1796817688942673': '{"scripts":["arabic"],"prefixes":[],"patterns":[],"hidden":{},"items":true}',
      'settings': '{"audioLangs":["es"]}',
      'addon.builtin.podnapisi.enabled': false,
      'pins.1796817688942673.live': <String>['12', '7'],
      'pins.1796817688942673.series': <String>['3'],
      'lastProfile': '1796817688942673',
    });
    final source = await SharedPreferences.getInstance();
    final backup = await Backup.create(source, dataDir: tmp);
    expect(backup.profiles, 1);
    final travelled = Backup.fromBytes(backup.toBytes());

    // The TV: a dummy list and nothing else.
    SharedPreferences.setMockInitialValues({
      'profiles': '[{"id":"999","name":"aaAaaa","server":"https://caca.com","username":"x","password":"y"}]',
    });
    final tv = await SharedPreferences.getInstance();
    await travelled.restore(tv, dataDir: tmp);

    final app = AppState(tv)..load();
    expect(app.profiles.map((p) => p.name), ['Mi lista']);
    expect(app.lastProfileId, '1796817688942673');
    expect(tv.getStringList('pins.1796817688942673.live'), ['12', '7']);
  });
}
