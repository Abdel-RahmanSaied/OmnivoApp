/// Shared DeviceConnection contract (package:omnivo_device_contract) run
/// against the Samsung adapter and the loopback mock TV, in both firmware
/// roles: 2018+ (wss + token) and 2016–2017 (plain ws).
library;

import 'package:omnivo_device_contract/omnivo_device_contract.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/mock_samsung_tv.dart';
import 'support/test_certs.dart';

void main() {
  late TestCerts certs;
  setUpAll(() async => certs = await TestCerts.generate());
  tearDownAll(() async => certs.dispose());

  for (final tokenAuth in [true, false]) {
    deviceConnectionContract('Samsung Tizen adapter (mock TV, ${tokenAuth ? '2018+ wss' : '2016 ws'})', () async {
      final tv = await MockSamsungTv.start(certs.a);
      tv.tokenAuth = tokenAuth;
      if (!tokenAuth) tv.modelName = 'UN55KU6290';
      final a = buildAdapter(tv: tv);
      return ContractHarness(create: () async => manualConnection(a), tearDown: tv.close);
    });
  }
}
