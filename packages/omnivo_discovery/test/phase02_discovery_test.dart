import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:test/test.dart';

DiscoveredDevice _d(String adapter, String local, String? host) => DiscoveredDevice(
  descriptor: DeviceDescriptor(
    id: DeviceId(adapter, local),
    adapterId: adapter,
    type: DeviceType.tv,
    name: '$adapter $local',
    transport: ConnectionTransport(kind: TransportKind.lan, host: host),
  ),
  source: 'test',
  seenAt: DateTime(2026),
);

void main() {
  group('isLocalAddress', () {
    for (final ok in [
      '10.1.2.3',
      '172.16.0.1',
      '172.31.255.255',
      '192.168.1.226',
      '127.0.0.1',
      '169.254.1.1',
      '::1',
      'fe80::1',
      'fd12:3456::1',
      '::ffff:192.168.1.2',
    ]) {
      test('local: $ok', () => expect(isLocalAddress(InternetAddress(ok)), isTrue));
    }
    for (final bad in [
      '8.8.8.8',
      '172.32.0.1',
      '100.64.0.1',
      '1.1.1.1',
      '2001:4860:4860::8888',
      '::ffff:8.8.8.8',
      '224.0.0.1',
    ]) {
      test('not local: $bad', () => expect(isLocalAddress(InternetAddress(bad)), isFalse));
    }
  });

  group('resolveLocalDestination', () {
    test('private literal allowed without lookup', () async {
      final r = await resolveLocalDestination('192.168.1.20', lookup: (_) => throw StateError('no lookup'));
      expect(r.allowed, isTrue);
      expect(r.address!.address, '192.168.1.20');
    });

    test('public literal refused', () async {
      final r = await resolveLocalDestination('8.8.8.8');
      expect(r.allowed, isFalse);
      expect(r.error, isA<InvalidInputFailure>());
    });

    test('hostname resolving only to local addresses is allowed (IPv4 preferred)', () async {
      final r = await resolveLocalDestination(
        'tv.local',
        lookup: (_) async => [InternetAddress('fd00::5'), InternetAddress('192.168.1.5')],
      );
      expect(r.address!.address, '192.168.1.5');
    });

    test('hostname with any public address is refused (DNS rebinding)', () async {
      final r = await resolveLocalDestination(
        'evil.example',
        lookup: (_) async => [InternetAddress('192.168.1.5'), InternetAddress('93.184.216.34')],
      );
      expect(r.allowed, isFalse);
    });

    test('lookup failure and garbage input are typed, never thrown', () async {
      expect(
        (await resolveLocalDestination('tv.lan', lookup: (_) async => throw const SocketException('x'))).error,
        isA<ConnectionFailure>(),
      );
      expect((await resolveLocalDestination('http://x y')).error, isA<InvalidInputFailure>());
    });
  });

  group('mDNS TXT parsing', () {
    test('bounded key=value parsing, keys lower-cased', () {
      expect(parseTxt('BT=AA:BB\nfn=Living Room\nflag'), {'bt': 'AA:BB', 'fn': 'Living Room', 'flag': ''});
      expect(parseTxt('${'k' * 300}=v'), isEmpty);
      expect(parseTxt(List.generate(50, (i) => 'k$i=v').join('\n')).length, 32);
    });

    test('invalid service type is rejected without touching the network', () async {
      final errors = <DeviceError>[];
      final out = await MulticastDnsBrowser()
          .browse('not a type', timeout: const Duration(milliseconds: 10), onError: errors.add)
          .toList();
      expect(out, isEmpty);
      expect(errors.single, isA<InvalidInputFailure>());
    });
  });

  group('cross-protocol deduplication', () {
    test('same host from two adapters → one physical device with both endpoints', () {
      final snap = DiscoverySnapshot([
        _d('lg-webos', 'u1', '192.168.1.10'),
        _d('android-tv', 'x', '192.168.1.20'),
        _d('roku', 'r', '192.168.1.10'),
        _d('fake', 'sim', null),
      ], running: false);
      final groups = snap.physicalDevices;
      expect(groups, hasLength(3));
      expect(groups.first.adapterIds, {'lg-webos', 'roku'});
      expect(groups.first.primary.descriptor.adapterId, 'lg-webos');
      expect(groups.last.host, isNull);
    });
  });
}
