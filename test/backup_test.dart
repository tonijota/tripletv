import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/state/backup.dart';

void main() {
  test('codes are 10 unambiguous characters', () {
    final c = CodeTransfer.newCode();
    expect(c, matches(RegExp(r'^[A-Z2-9]{4}-[A-Z2-9]{4}-[A-Z2-9]{2}$')));
    expect(c, isNot(matches(RegExp('[01IO]'))));
    expect(CodeTransfer.normalize(' k7q2 m9xa-4t '), 'K7Q2M9XA4T');
  });

  test('backup bytes round trip (gzip json)', () {
    final b = Backup({
      'app': 'TripleTV',
      'at': 0,
      'prefs': {
        'profiles': {'t': 's', 'v': '[{"id":"1"}]'},
      },
      'files': {'my_list.json': '{}'},
    });
    final back = Backup.fromBytes(b.toBytes());
    expect(back.profiles, 1);
    expect(back.data['files']['my_list.json'], '{}');
  });
}
