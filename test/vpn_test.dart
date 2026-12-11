import 'package:flutter_test/flutter_test.dart';
import 'package:tripletv/core/vpn.dart';

const _conf = '''
[Interface]
PrivateKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8tMTI=
Address = 10.2.0.2/32
DNS = 10.2.0.1

[Peer]
PublicKey = aGVsbG8taGVsbG8taGVsbG8taGVsbG8taGVsbG8tMTI=
AllowedIPs = 0.0.0.0/0
Endpoint = 185.159.158.1:51820
''';

void main() {
  test('validate accepts a wg-quick config and names what is missing', () {
    expect(Vpn.validate(_conf), isNull);
    expect(Vpn.validate('hola'), isNotNull);
    expect(Vpn.validate(_conf.replaceFirst(RegExp(r'Endpoint.*'), '')), contains('endpoint'));
  });

  test('endpoints that are already IPs are left alone', () async {
    expect(await Vpn.resolveEndpoints(_conf), _conf.trimRight());
  });
}
