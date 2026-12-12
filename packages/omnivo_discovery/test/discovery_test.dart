import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:test/test.dart';

/// Verbatim response captured from the physical LG OLED55B46LA (2026-12-09).
const realLgResponse =
    'HTTP/1.1 200 OK\r\n'
    'Location: http://192.168.1.226:1853/\r\n'
    'Cache-Control: max-age=1800\r\n'
    'Server: WebOS/4.1.0 UPnP/1.0\r\n'
    'EXT: \r\n'
    'USN: uuid:11111111-2222-4333-8444-555555555555::urn:lge-com:service:webos-second-screen:1\r\n'
    'ST: urn:lge-com:service:webos-second-screen:1\r\n'
    'Date: Wed, 09 Dec 2026 16:33:10 GMT\r\n'
    '\r\n';

const realDescriptionExcerpt = '''<?xml version="1.0" encoding="UTF-8"?>
<root xmlns="urn:schemas-upnp-org:device-1-0">
  <device>
    <deviceType>urn:schemas-upnp-org:device:Basic:1</deviceType>
    <friendlyName>[LG] webOS TV OLED55B46LA</friendlyName>
    <manufacturer>LG Electronics</manufacturer>
    <modelName>LG Smart TV</modelName>
    <modelNumber>OLED55B46LA.DMVQLWE</modelNumber>
    <UDN>uuid:11111111-2222-4333-8444-555555555555</UDN>
    <bluetoothMac>00:00:00:00:00:00</bluetoothMac>
    <serviceList><service>
      <serviceType>urn:lge-com:service:webos-second-screen:1</serviceType>
    </service></serviceList>
  </device>
</root>''';

final tv = InternetAddress('192.168.1.226');

void main() {
  group('parseSsdpResponse', () {
    test('parses the real LG response', () {
      final r = parseSsdpResponse(ascii.encode(realLgResponse), tv)!;
      expect(r.location, Uri.parse('http://192.168.1.226:1853/'));
      expect(r.st, 'urn:lge-com:service:webos-second-screen:1');
      expect(r.uuid, '11111111-2222-4333-8444-555555555555');
      expect(r.maxAgeSeconds, 1800);
      expect(r.server, contains('WebOS'));
    });

    test('accepts LF-only line endings and header case variations', () {
      final text = realLgResponse.replaceAll('\r\n', '\n').replaceAll('Location', 'LOCATION');
      expect(parseSsdpResponse(ascii.encode(text), tv), isNotNull);
    });

    test('rejects LOCATION pointing to another host (redirection)', () {
      final text = realLgResponse.replaceAll('192.168.1.226:1853', '10.0.0.5:80');
      expect(parseSsdpResponse(ascii.encode(text), tv), isNull);
    });

    test('rejects non-http LOCATION', () {
      final text = realLgResponse.replaceAll('http://', 'file://');
      expect(parseSsdpResponse(ascii.encode(text), tv), isNull);
    });

    test('rejects malformed, oversized, non-200 and non-ASCII datagrams', () {
      expect(parseSsdpResponse([], tv), isNull);
      expect(parseSsdpResponse(ascii.encode('garbage'), tv), isNull);
      expect(parseSsdpResponse(ascii.encode(realLgResponse.replaceFirst('200 OK', '404 Not Found')), tv), isNull);
      expect(parseSsdpResponse(ascii.encode(realLgResponse.replaceFirst(RegExp('USN:.*\r\n'), '')), tv), isNull);
      expect(parseSsdpResponse(List.filled(maxSsdpDatagramBytes + 1, 65), tv), isNull);
      expect(parseSsdpResponse([0xff, 0xfe, ...ascii.encode(realLgResponse)], tv), isNull);
      final flood = StringBuffer('HTTP/1.1 200 OK\r\n');
      for (var i = 0; i < 40; i++) {
        flood.write('X-$i: y\r\n');
      }
      expect(parseSsdpResponse(ascii.encode(flood.toString()), tv), isNull);
    });
  });

  test('buildMSearch rejects header injection', () {
    expect(buildMSearch('urn:x').contains('ST: urn:x\r\n'), isTrue);
    expect(() => buildMSearch('urn:x\r\nEVIL: 1'), throwsArgumentError);
  });

  group('parseUpnpDescription', () {
    test('extracts fields from the real LG description and drops MAC', () {
      final d = parseUpnpDescription(realDescriptionExcerpt)!;
      expect(d.friendlyName, '[LG] webOS TV OLED55B46LA');
      expect(d.manufacturer, 'LG Electronics');
      expect(d.modelNumber, 'OLED55B46LA.DMVQLWE');
      expect(d.udn, 'uuid:11111111-2222-4333-8444-555555555555');
      expect(d.serviceTypes, ['urn:lge-com:service:webos-second-screen:1']);
    });
    test('unescapes entities and rejects junk/oversized docs', () {
      expect(parseUpnpDescription('<device><friendlyName>A &amp; B</friendlyName></device>')!.friendlyName, 'A & B');
      expect(parseUpnpDescription('not xml'), isNull);
      expect(parseUpnpDescription('<device>${'x' * (maxDescriptionBytes + 1)}'), isNull);
    });
  });

  group('fetchUpnpDescription', () {
    test('a spoofed SSDP LOCATION outside the LAN is never fetched', () async {
      final errors = <DeviceError>[];
      for (final u in [
        'http://8.8.8.8/desc.xml', // public literal
        'http://tv.example.com/desc.xml', // hostname (would need DNS)
        'https://192.168.1.5/desc.xml', // not plain http
        'http://[2001:4860::8888]/d.xml', // public IPv6
      ]) {
        expect(await fetchUpnpDescription(Uri.parse(u), onError: errors.add), isNull, reason: u);
      }
      expect(errors, hasLength(4));
      expect(errors, everyElement(isA<InvalidInputFailure>()));
    });

    test('fetches over loopback, enforces size limit and timeout', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        switch (req.uri.path) {
          case '/ok':
            req.response.write(realDescriptionExcerpt);
          case '/big':
            req.response.write('<device>${'x' * (maxDescriptionBytes + 10)}');
          case '/slow':
            await Future<void>.delayed(const Duration(seconds: 2));
          case '/drip':
            req.response.bufferOutput = false;
            req.response.write('<device>');
            for (var i = 0; i < 20; i++) {
              await Future<void>.delayed(const Duration(milliseconds: 150));
              try {
                req.response.write('x');
                await req.response.flush();
              } catch (_) {
                return;
              }
            }
          default:
            req.response.statusCode = 404;
        }
        await req.response.close();
      });
      final base = 'http://127.0.0.1:${server.port}';
      expect((await fetchUpnpDescription(Uri.parse('$base/ok')))!.manufacturer, 'LG Electronics');
      final errors = <DeviceError>[];
      expect(await fetchUpnpDescription(Uri.parse('$base/big'), onError: errors.add), isNull);
      expect(await fetchUpnpDescription(Uri.parse('$base/404'), onError: errors.add), isNull);
      expect(
        await fetchUpnpDescription(
          Uri.parse('$base/slow'),
          timeout: const Duration(milliseconds: 200),
          onError: errors.add,
        ),
        isNull,
      );
      expect(errors.map((e) => e.code), ['protocol', 'protocol', 'timeout']);
      // Slow-drip body (each chunk inside the idle timeout) is still bounded.
      final sw = Stopwatch()..start();
      expect(await fetchUpnpDescription(Uri.parse('$base/drip'), timeout: const Duration(milliseconds: 600)), isNull);
      expect(sw.elapsed, lessThan(const Duration(milliseconds: 1500)));
      await server.close(force: true);
    });
  });

  group('SsdpClient (loopback responder)', () {
    late RawDatagramSocket responder;
    late List<String> received;

    setUp(() async {
      received = [];
      responder = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
      responder.listen((e) {
        if (e != RawSocketEvent.read) return;
        final d = responder.receive();
        if (d == null) return;
        received.add(ascii.decode(d.data));
        final reply = realLgResponse.replaceAll('192.168.1.226', '127.0.0.1');
        // Reply twice + junk: client must dedup and ignore junk.
        responder.send(ascii.encode(reply), d.address, d.port);
        responder.send(ascii.encode(reply), d.address, d.port);
        responder.send(ascii.encode('junk'), d.address, d.port);
      });
    });
    tearDown(() => responder.close());

    SsdpClient client({int sends = 2}) => SsdpClient(
      target: InternetAddress.loopbackIPv4,
      port: responder.port,
      bind: () => RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0),
      sends: sends,
      resendInterval: const Duration(milliseconds: 50),
    );

    test('sends bounded M-SEARCHes, dedups responses, ends at timeout', () async {
      final sw = Stopwatch()..start();
      final results = await client()
          .search('urn:lge-com:service:webos-second-screen:1', timeout: const Duration(milliseconds: 400))
          .toList();
      expect(results, hasLength(1));
      expect(results.single.uuid, '11111111-2222-4333-8444-555555555555');
      expect(received, hasLength(2));
      expect(received.first, startsWith('M-SEARCH * HTTP/1.1'));
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('cancellation ends the stream early', () async {
      final cancel = CancellationToken();
      final sw = Stopwatch()..start();
      final f = client(sends: 1).search('x', timeout: const Duration(seconds: 10), cancel: cancel).toList();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      cancel.cancel();
      await f;
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('bind failure is reported, stream ends gracefully', () async {
      final errors = <DeviceError>[];
      final c = SsdpClient(bind: () => throw const SocketException('no network'));
      final r = await c.search('x', timeout: const Duration(seconds: 1), onError: errors.add).toList();
      expect(r, isEmpty);
      expect(errors.single, isA<ConnectionFailure>());
    });
  });

  group('normalizeManualHost', () {
    test('accepts IPv4, IPv6 and hostnames', () {
      expect(normalizeManualHost(' 192.168.1.226 '), '192.168.1.226');
      expect(normalizeManualHost('[fe80::1]'), 'fe80::1');
      expect(normalizeManualHost('fd00::abcd'), 'fd00::abcd');
      expect(normalizeManualHost('LivingRoom-TV.local'), 'livingroom-tv.local');
    });
    test('rejects junk, multicast, broadcast and injection attempts', () {
      for (final bad in [
        '',
        '   ',
        '239.255.255.250',
        '255.255.255.255',
        '0.0.0.0',
        'a b',
        'http://x',
        'x/../y',
        'host:3000',
        '-bad',
        'ff02::1',
      ]) {
        expect(normalizeManualHost(bad), isNull, reason: bad);
      }
    });
  });

  group('DiscoveryAggregator', () {
    DeviceDescriptor d(String id, String host, [String name = 'TV']) => DeviceDescriptor(
      id: DeviceId('t', id),
      adapterId: 't',
      type: DeviceType.tv,
      name: name,
      transport: ConnectionTransport(kind: TransportKind.lan, host: host),
    );

    test('dedups across providers; latest sighting wins (DHCP change)', () async {
      final agg = DiscoveryAggregator([
        FakeDiscoveryProvider([d('a', '10.0.0.2'), d('b', '10.0.0.3', 'B')]),
        FakeDiscoveryProvider([d('a', '10.0.0.9')], delay: const Duration(milliseconds: 20)),
      ]);
      final snaps = await agg.run(timeout: const Duration(seconds: 1)).toList();
      final last = snaps.last;
      expect(last.running, isFalse);
      expect(last.devices, hasLength(2));
      expect(last.devices.firstWhere((x) => x.descriptor.id.localId == 'a').descriptor.transport.host, '10.0.0.9');
    });

    test('new run cancels the previous one', () async {
      final agg = DiscoveryAggregator([
        FakeDiscoveryProvider([d('a', '1.1.1.1'), d('b', '1.1.1.2')], delay: const Duration(milliseconds: 200)),
      ]);
      final first = agg.run().toList();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final second = agg.run().toList();
      final firstSnaps = await first;
      expect(firstSnaps.last.running, isFalse);
      expect(firstSnaps.last.devices, isEmpty);
      expect((await second).last.devices, hasLength(2));
    });

    test('collects provider errors without failing', () async {
      final agg = DiscoveryAggregator([_ErrorProvider()]);
      final snaps = await agg.run().toList();
      expect(snaps.last.errors.single.code, 'connection');
      expect(snaps.last.running, isFalse);
    });

    test('no providers completes immediately', () async {
      final snaps = await DiscoveryAggregator([]).run().toList();
      expect(snaps.single.running, isFalse);
    });
  });
}

class _ErrorProvider implements DeviceDiscoveryProvider {
  @override
  String get id => 'err';
  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    onError?.call(const ConnectionFailure('down'));
  }
}
