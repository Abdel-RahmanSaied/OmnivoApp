/// Discovery (SSDP via a loopback responder + REST confirmation), probeHost
/// and destination validation. No packet leaves the loopback interface.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:omnivo_samsung_tizen/omnivo_samsung_tizen.dart';
import 'package:test/test.dart';

import 'support/harness.dart';
import 'support/mock_samsung_tv.dart';
import 'support/test_certs.dart';

/// Answers every M-SEARCH with the given USNs (loopback only).
Future<RawDatagramSocket> ssdpResponder(List<String> usns, {List<String> sts = const []}) async {
  final s = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
  s.listen((e) {
    if (e != RawSocketEvent.read) return;
    final d = s.receive();
    if (d == null || !ascii.decode(d.data).startsWith('M-SEARCH')) return;
    for (final usn in usns) {
      final reply =
          'HTTP/1.1 200 OK\r\n'
          'CACHE-CONTROL: max-age=1800\r\n'
          'LOCATION: http://127.0.0.1:7676/smp_7_\r\n'
          'SERVER: SHP, UPnP/1.0, Samsung UPnP SDK/1.0\r\n'
          'ST: ${SamsungTizenAdapter.ssdpSearchTarget}\r\n'
          'USN: $usn\r\n\r\n';
      s.send(ascii.encode(reply), d.address, d.port);
    }
  });
  return s;
}

void main() {
  late TestCerts certs;
  late MockSamsungTv tv;
  setUpAll(() async => certs = await TestCerts.generate());
  tearDownAll(() async => certs.dispose());
  setUp(() async => tv = await MockSamsungTv.start(certs.a));
  tearDown(() async => tv.close());

  group('SSDP discovery', () {
    test('finds the TV and uses the REST duid (not the SSDP UDN) as id; duplicates collapse', () async {
      final responder = await ssdpResponder([
        'uuid:068e7781-006e-1000-bbbf-84a4668d8423::urn:samsung.com:device:RemoteControlReceiver:1',
        'uuid:068e7781-006e-1000-bbbf-84a4668d8424::urn:samsung.com:device:RemoteControlReceiver:1',
      ]);
      addTearDown(responder.close);
      final a = buildAdapter(
        tv: tv,
        ssdp: SsdpClient(target: InternetAddress.loopbackIPv4, port: responder.port, sends: 1),
      );
      expect(a.discoveryProviders.single.id, 'ssdp');
      final found = await a.discoveryProviders.single.discover(timeout: const Duration(milliseconds: 600)).toList();
      expect(found, hasLength(1));
      final d = found.single.descriptor;
      expect(d.id.toString(), 'samsung-tizen:be9554b9-c9fb-41f4-8920-22da015376a4');
      expect(d.model, 'UE43LS003');
      expect(d.transport.host, '127.0.0.1');
      expect(d.transport.port, tv.securePort, reason: 'TokenAuthSupport → TLS port');
      expect(found.single.source, 'ssdp');
    });

    test('an H/J responder is reported as an unsupported generation, not yielded', () async {
      tv
        ..tokenAuth = false
        ..modelName = 'UE48JU6400';
      final responder = await ssdpResponder(['uuid:1::urn:samsung.com:device:RemoteControlReceiver:1']);
      addTearDown(responder.close);
      final a = buildAdapter(
        tv: tv,
        ssdp: SsdpClient(target: InternetAddress.loopbackIPv4, port: responder.port, sends: 1),
      );
      final errors = <DeviceError>[];
      final found = await a.discoveryProviders.single
          .discover(timeout: const Duration(milliseconds: 600), onError: errors.add)
          .toList();
      expect(found, isEmpty);
      expect(errors.whereType<ProtocolFailure>().single.message, contains('2014–2015'));
    });

    test('a responder without Samsung REST is ignored', () async {
      tv.restEnabled = false;
      final responder = await ssdpResponder(['uuid:1::x']);
      addTearDown(responder.close);
      final a = buildAdapter(
        tv: tv,
        ssdp: SsdpClient(target: InternetAddress.loopbackIPv4, port: responder.port, sends: 1),
      );
      expect(await a.discoveryProviders.single.discover(timeout: const Duration(milliseconds: 500)).toList(), isEmpty);
    });

    test('cancellation ends discovery', () async {
      final a = buildAdapter(tv: tv);
      final cancel = CancellationToken();
      final sw = Stopwatch()..start();
      final f = a.discoveryProviders.single.discover(timeout: const Duration(seconds: 10), cancel: cancel).toList();
      cancel.cancel();
      expect(await f, isEmpty);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });
  });

  group('probeHost', () {
    test('recognises the TV via REST only (no WebSocket, no prompt)', () async {
      final rec = Recorder();
      final a = buildAdapter(tv: tv, rec: rec);
      final d = await a.probeHost('127.0.0.1');
      expect(d, isNotNull);
      expect(d!.id.localId, 'be9554b9-c9fb-41f4-8920-22da015376a4');
      expect(d.adapterId, 'samsung-tizen');
      expect(d.name, '[TV] Mock');
      expect(rec.socketUris, isEmpty);
      expect(tv.prompts, 0);
      expect(rec.restUris.single.path, '/api/v2/');
    });

    test('works through AdapterRegistry', () async {
      final a = buildAdapter(tv: tv);
      final r = await AdapterRegistry([a]).probeHost('127.0.0.1');
      expect(r.single.adapterId, 'samsung-tizen');
    });

    test('non-Samsung / garbage REST → null', () async {
      tv.restBodyOverride = '{"device":{"type":"Roku"}}';
      expect(await buildAdapter(tv: tv).probeHost('127.0.0.1'), isNull);
      tv.restBodyOverride = 'x' * 40000;
      expect(await buildAdapter(tv: tv).probeHost('127.0.0.1'), isNull);
      tv.restBodyOverride = null;
      tv.restEnabled = false;
      expect(await buildAdapter(tv: tv).probeHost('127.0.0.1'), isNull);
    });

    test('2014–2015 H/J TV → null from probeHost, typed result from identify', () async {
      tv
        ..tokenAuth = false
        ..modelName = 'UE48JU6400';
      final a = buildAdapter(tv: tv);
      expect(await a.probeHost('127.0.0.1'), isNull);
      expect(await a.identify('127.0.0.1'), isA<SamsungUnsupportedGeneration>());
    });

    test('honours timeout against a TV that never answers', () async {
      final hang = Completer<String?>();
      final a = buildAdapter(tv: tv, fetcher: (u, t) => hang.future);
      final sw = Stopwatch()..start();
      expect(await a.probeHost('127.0.0.1', timeout: const Duration(milliseconds: 200)), isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
    });

    test('honours cancellation', () async {
      final hang = Completer<String?>();
      final a = buildAdapter(tv: tv, fetcher: (u, t) => hang.future);
      final cancel = CancellationToken();
      final f = a.probeHost('127.0.0.1', timeout: const Duration(seconds: 10), cancel: cancel);
      cancel.cancel();
      expect(await f.timeout(const Duration(seconds: 2)), isNull);
    });
  });

  group('destination validation', () {
    test('public IP literals are refused before any network use', () async {
      final rec = Recorder();
      final a = buildAdapter(tv: tv, rec: rec);
      expect(a.descriptorForManualHost('8.8.8.8'), isNull);
      expect(a.descriptorForManualHost('100.64.0.1'), isNull, reason: 'CGNAT is not local');
      expect(a.descriptorForManualHost('not a host!'), isNull);
      expect(a.descriptorForManualHost('192.168.1.20'), isNotNull);
      expect(await a.probeHost('8.8.8.8'), isNull);
      expect(await a.identify('8.8.8.8'), isA<SamsungNotRecognised>());

      // A hand-built descriptor pointing at a public address is refused too.
      final c = a.createConnection(
        DeviceDescriptor(
          id: DeviceId('samsung-tizen', 'host-8.8.8.8'),
          adapterId: 'samsung-tizen',
          type: DeviceType.tv,
          name: 'x',
          transport: const ConnectionTransport(kind: TransportKind.lan, host: '8.8.8.8', port: 8001),
        ),
      );
      await c.connect();
      expect(c.state.connection, ConnectionStatus.failed);
      expect(c.state.lastError, isA<InvalidInputFailure>());
      expect(await c.execute(const PowerOn()), isA<CommandUnsupported>());
      expect(rec.restUris, isEmpty);
      expect(rec.socketUris, isEmpty);
      expect(rec.wakes, isEmpty);
      await c.dispose();
    });

    test('a hostname resolving to a public address is refused (DNS rebinding guard)', () async {
      final rec = Recorder();
      final a = buildAdapter(tv: tv, rec: rec);
      final c = a.createConnection(a.descriptorForManualHost('public.example')!);
      await c.connect();
      expect(c.state.lastError, isA<InvalidInputFailure>());
      expect(rec.lookups, greaterThan(0));
      expect(rec.restUris, isEmpty);
      await c.dispose();
    });

    test('a local hostname is resolved and connected by address', () async {
      final rec = Recorder();
      final a = buildAdapter(tv: tv, rec: rec);
      final c = a.createConnection(a.descriptorForManualHost('localhost')!);
      await c.connect();
      expect(c.state.connection, ConnectionStatus.connected);
      expect(rec.restUris.single.host, '127.0.0.1');
      await c.dispose();
    });
  });
}
