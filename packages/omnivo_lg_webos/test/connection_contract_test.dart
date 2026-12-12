/// Shared DeviceConnection contract (package:omnivo_device_contract), run
/// against the fake adapter, the fake PIN-pairing adapter and the LG adapter
/// with the mock TV.
library;

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_device_contract/omnivo_device_contract.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';

import 'support/mock_webos_server.dart';

void main() {
  deviceConnectionContract('fake adapter', () async {
    final a = FakeDeviceAdapter();
    return ContractHarness(create: () async => a.createConnection(FakeDeviceAdapter.simulatedTv));
  });

  deviceConnectionContract('fake adapter (PIN pairing)', () async {
    final a = FakeDeviceAdapter(pairingScript: FakePairingScript.pin);
    return ContractHarness(
      create: () async => a.createConnection(FakeDeviceAdapter.simulatedTv),
      pair: (c) => c.pairing!.pair(pin: (_) async => '1234'),
    );
  });

  deviceConnectionContract('LG webOS adapter (mock TV)', () async {
    final tv = await MockWebOsServer.start();
    final a = LgWebOsAdapter(
      credentials: InMemoryCredentialStore(),
      port: tv.port,
      requestTimeout: const Duration(milliseconds: 800),
      powerOffAckTimeout: const Duration(milliseconds: 200),
      wakeOnLan: (mac, host) async {},
      wakeConfirmTimeout: const Duration(milliseconds: 300),
    );
    return ContractHarness(
      create: () async => a.createConnection(a.descriptorForManualHost('127.0.0.1')!),
      tearDown: tv.close,
    );
  });
}
