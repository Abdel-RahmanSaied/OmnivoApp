import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';
import 'package:test/test.dart';

InternetAddress ip(String s) => InternetAddress(s);

void main() {
  group('sweep bounds', () {
    test('only RFC 1918 addresses are private', () {
      for (final a in ['10.1.2.3', '172.16.0.1', '172.31.9.9', '192.168.1.10']) {
        expect(isPrivateIPv4(ip(a)), isTrue, reason: a);
      }
      for (final a in ['8.8.8.8', '172.32.0.1', '169.254.1.1', '100.64.0.1', '127.0.0.1']) {
        expect(isPrivateIPv4(ip(a)), isFalse, reason: a);
      }
    });

    test('candidates: own /24 only, excludes self, network and broadcast; public interfaces ignored', () {
      final c = sweepCandidates([ip('192.168.1.42'), ip('8.8.8.8')]).map((a) => a.address).toList();
      expect(c, hasLength(253));
      expect(c, isNot(contains('192.168.1.42')));
      expect(c, isNot(contains('192.168.1.0')));
      expect(c, isNot(contains('192.168.1.255')));
      expect(c.every((a) => a.startsWith('192.168.1.')), isTrue);
    });

    test('respects concurrency limit and cancellation', () async {
      var inFlight = 0, maxInFlight = 0, probed = 0;
      final cancel = CancellationToken();
      final hits = sweepOpenPort(
        1853,
        deadline: const Duration(seconds: 5),
        concurrency: 8,
        localAddresses: () async => [ip('10.0.0.1')],
        probe: (h, p, t) async {
          inFlight++;
          probed++;
          maxInFlight = inFlight > maxInFlight ? inFlight : maxInFlight;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          inFlight--;
          if (probed == 40) cancel.cancel();
          return false;
        },
        cancel: cancel,
      );
      expect(await hits.toList(), isEmpty);
      expect(maxInFlight, lessThanOrEqualTo(8));
      expect(probed, lessThan(60), reason: 'stops soon after cancel');
    });
  });

  group('LG LAN-sweep provider', () {
    const lgDesc = UpnpDescription(
      friendlyName: '[LG] webOS TV OLED55B46LA',
      manufacturer: 'LG Electronics',
      modelNumber: 'OLED55B46LA',
      udn: 'uuid:11111111-2222-4333-8444-555555555555',
      serviceTypes: ['urn:lge-com:service:webos-second-screen:1'],
    );

    /// [open]: hosts with port 3001 open → their hello UUID (null = not webOS).
    /// Everything is injected: no real sockets.
    LgLanSweepDiscoveryProvider provider(Map<String, String?> open, Map<String, UpnpDescription> desc) {
      final a = LgWebOsAdapter(credentials: InMemoryCredentialStore());
      final p = LgLanSweepDiscoveryProvider(
        a,
        localAddresses: () async => [ip('192.168.1.42')],
        probe: (h, p, t) async => p == 3001 && open.containsKey(h.address),
      );
      p.identify = (h) async => open[h];
      p.fetchDescription = (u) async => desc[u.host];
      return p;
    }

    test('finds the LG TV via hello, ignores non-webOS hosts, uses the SSDP-compatible id', () async {
      final found = await provider(
        {'192.168.1.226': '11111111-2222-4333-8444-555555555555', '192.168.1.50': null},
        {'192.168.1.226': lgDesc},
      ).discover(timeout: const Duration(seconds: 3)).toList();
      expect(found, hasLength(1));
      final d = found.single.descriptor;
      expect(d.id, DeviceId(LgWebOsAdapter.id, '11111111-2222-4333-8444-555555555555'));
      expect(d.transport.host, '192.168.1.226');
      expect(d.name, '[LG] webOS TV OLED55B46LA');
      expect(found.single.source, 'lan-sweep');
    });

    test('TV found even when the UPnP description is not served (name falls back)', () async {
      final found = await provider({
        '192.168.1.226': 'abc-123',
      }, {}).discover(timeout: const Duration(seconds: 2)).toList();
      expect(found.single.descriptor.id, DeviceId(LgWebOsAdapter.id, 'abc-123'));
      expect(found.single.descriptor.name, 'LG webOS TV');
    });

    test('identifyHost returns null when the endpoint is not reachable/webOS', () async {
      final a = LgWebOsAdapter(
        credentials: InMemoryCredentialStore(),
        socketFactory: (_, _, _) async => throw const DeviceException(NotConnectedFailure()),
      );
      expect(await a.identifyHost('192.168.1.9'), isNull);
    });

    test('adapter exposes both SSDP and LAN-sweep providers', () {
      final ids = LgWebOsAdapter(credentials: InMemoryCredentialStore()).discoveryProviders.map((p) => p.id);
      expect(ids, ['ssdp', 'lan-sweep']);
    });
  });
}
