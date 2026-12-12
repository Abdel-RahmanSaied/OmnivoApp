/// Shared DeviceConnection contract against the Android TV adapter and the
/// loopback mock TV (pairing supplies the PIN shown by the mock).
library;

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_device_contract/omnivo_device_contract.dart';

import 'support/harness.dart';
import 'support/mock_android_tv.dart';

void main() {
  deviceConnectionContract('Android TV adapter (mock TV)', () async {
    final tv = await MockAndroidTv.start();
    final a = adapterFor(tv, InMemoryCredentialStore(), stateConfirmTimeout: const Duration(milliseconds: 200));
    return ContractHarness(
      create: () async => a.createConnection(a.descriptorForManualHost('127.0.0.1')!),
      pair: (c) => c.pairing!.pair(pin: pinFrom(tv)),
      tearDown: tv.close,
    );
  });
}
