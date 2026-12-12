import 'package:omnivo_android_tv/omnivo_android_tv.dart';
import 'package:omnivo_core/omnivo_core.dart';

import 'mock_android_tv.dart';

/// Adapter wired to [tv] on loopback with short, deterministic timeouts.
AndroidTvAdapter adapterFor(
  MockAndroidTv tv,
  CredentialStore store, {
  TlsIdentity? client,
  AtvSocketFactory? socketFactory,
  Duration idleTimeout = const Duration(seconds: 16),
  Duration stateConfirmTimeout = const Duration(milliseconds: 500),
  Duration pinEntryTimeout = const Duration(seconds: 5),
  DiagnosticLog? log,
}) => AndroidTvAdapter(
  credentials: store,
  remotePort: tv.remotePort,
  pairingPort: tv.pairingPort,
  identityGenerator: () async => client ?? TestIdentities.client,
  socketFactory: socketFactory,
  connectTimeout: const Duration(seconds: 2),
  handshakeTimeout: const Duration(seconds: 2),
  pairingStepTimeout: const Duration(seconds: 2),
  pinEntryTimeout: pinEntryTimeout,
  idleTimeout: idleTimeout,
  stateConfirmTimeout: stateConfirmTimeout,
  log: log,
);

/// PIN provider that types the code the mock TV is "showing".
PinProvider pinFrom(MockAndroidTv tv) =>
    (_) async => tv.lastCode;
