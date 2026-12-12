/// Builds adapters wired ONLY to loopback: injected Wake-on-LAN recorder,
/// loopback SSDP target, host lookup and recording socket factory. The
/// production defaults (real broadcast/multicast) are never used in tests.
library;

import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:omnivo_samsung_tizen/omnivo_samsung_tizen.dart';

import 'mock_samsung_tv.dart';

final class Recorder {
  final List<Uri> socketUris = [];
  final List<Uri> restUris = [];
  final List<(String, String)> wakes = [];
  int lookups = 0;
}

SamsungTizenAdapter buildAdapter({
  required MockSamsungTv tv,
  CredentialStore? store,
  Recorder? rec,
  DiagnosticLog? log,
  Duration pairingTimeout = const Duration(seconds: 2),
  Duration storedPairingTimeout = const Duration(milliseconds: 600),
  Duration requestTimeout = const Duration(milliseconds: 800),
  Duration wakeConfirmTimeout = const Duration(milliseconds: 300),
  int maxFrameLength = samsungMaxFrameLength,
  int maxMalformedFrames = 20,
  int floodMaxFrames = 200,
  Duration floodWindow = const Duration(seconds: 1),
  SsdpClient? ssdp,
  DeviceInfoFetcher? fetcher,
  SamsungSocketFactory? socketFactory,
}) {
  final r = rec ?? Recorder();
  return SamsungTizenAdapter(
    credentials: store ?? InMemoryCredentialStore(),
    log: log,
    restPort: tv.plainPort,
    plainPort: tv.plainPort,
    tlsPort: tv.securePort,
    socketFactory: (uri, trust, timeout) {
      r.socketUris.add(uri);
      return (socketFactory ?? IoSamsungSocket.connect)(uri, trust, timeout);
    },
    deviceInfoFetcher: (uri, timeout) {
      r.restUris.add(uri);
      return (fetcher ?? fetchDeviceInfoBody)(uri, timeout);
    },
    hostLookup: (host) async {
      r.lookups++;
      if (host == 'localhost') return [InternetAddress.loopbackIPv4];
      if (host == 'public.example') return [InternetAddress('8.8.8.8')];
      throw const SocketException('lookup disabled in tests');
    },
    ssdp: ssdp ?? SsdpClient(target: InternetAddress.loopbackIPv4, port: 9, sends: 1),
    wakeOnLan: (mac, host) async => r.wakes.add((mac, host)),
    restTimeout: const Duration(milliseconds: 800),
    connectTimeout: const Duration(seconds: 2),
    requestTimeout: requestTimeout,
    pairingTimeout: pairingTimeout,
    storedPairingTimeout: storedPairingTimeout,
    wakeConfirmTimeout: wakeConfirmTimeout,
    wakeProbeInterval: const Duration(milliseconds: 50),
    maxFrameLength: maxFrameLength,
    maxMalformedFrames: maxMalformedFrames,
    floodMaxFrames: floodMaxFrames,
    floodWindow: floodWindow,
  );
}

SamsungTizenConnection manualConnection(SamsungTizenAdapter a, [String host = '127.0.0.1']) =>
    a.createConnection(a.descriptorForManualHost(host)!);

/// Waits until [cond] holds (polling, bounded).
Future<void> eventually(bool Function() cond, {Duration timeout = const Duration(seconds: 3)}) async {
  final end = DateTime.now().add(timeout);
  while (!cond()) {
    if (DateTime.now().isAfter(end)) throw StateError('condition not met in time');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
