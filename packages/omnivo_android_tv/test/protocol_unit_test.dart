/// Pure unit tests: protobuf codec, framing, message encode/decode, pairing
/// secret (independent vector), X.509 parsing, key map, validation, mDNS.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omnivo_android_tv/omnivo_android_tv.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';
import 'package:test/test.dart';

import 'support/mock_android_tv.dart';

String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
Uint8List unhex(String s) =>
    Uint8List.fromList([for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)]);

void main() {
  group('varint', () {
    test('round-trips boundary values', () {
      for (final v in [
        0,
        1,
        127,
        128,
        300,
        16383,
        16384,
        0x7fffffff,
        0xffffffff,
        1 << 40,
        0x7fffffffffffffff,
        -1,
        -2,
      ]) {
        final enc = encodeVarint(v);
        final dec = decodeVarint(enc, 0)!;
        expect(dec.value, v, reason: '$v');
        expect(dec.length, enc.length);
      }
      expect(encodeVarint(300), [0xac, 0x02]);
      expect(encodeVarint(-1).length, 10);
    });

    test('truncated input returns null; overlong / overflowing throws', () {
      expect(decodeVarint([0x80, 0x80], 0), isNull);
      expect(() => decodeVarint(List.filled(11, 0x80), 0), throwsA(isA<ProtoFormatException>()));
      expect(() => decodeVarint([...List.filled(9, 0xff), 0x02], 0), throwsA(isA<ProtoFormatException>()));
    });
  });

  group('ProtoMessage', () {
    test('writer/reader round-trip with nested and empty messages', () {
      final w = ProtoWriter()
        ..varint(1, 2)
        ..string(3, 'héllo')
        ..message(31, ProtoWriter())
        ..message(40, ProtoWriter()..boolean(1, false))
        ..bytes(5, [1, 2, 3]);
      final m = ProtoMessage.decode(w.toBytes());
      expect(m.int64(1), 2);
      expect(m.string(3), 'héllo');
      expect(m.has(31), isTrue, reason: 'empty submessage presence by field number');
      expect(m.message(40)!.boolean(1), isFalse);
      expect(m.bytes(5), [1, 2, 3]);
      expect(m.has(99), isFalse);
    });

    test('negative int32 is sign-extended', () {
      final m = ProtoMessage.decode((ProtoWriter()..varint(1, -5)).toBytes());
      expect(m.int32(1), -5);
    });

    test('malformed inputs throw ProtoFormatException', () {
      for (final bad in [
        [0x0a, 0x05, 0x01], // length exceeds message
        [0x0b], // group start (wire type 3)
        [0x08], // truncated varint
        [0x00, 0x01], // field number 0
        [0x09, 1, 2, 3], // truncated fixed64
        [0x0d, 1], // truncated fixed32
        [0x0a, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x7f], // varint overflow
      ]) {
        expect(() => ProtoMessage.decode(bad), throwsA(isA<ProtoFormatException>()), reason: hex(bad));
      }
      expect(() => ProtoMessage.decode(Uint8List(maxMessageBytes + 1)), throwsA(isA<ProtoFormatException>()));
      final many = [
        for (var i = 0; i < maxFieldsPerMessage + 1; i++) ...[0x08, 0x01],
      ];
      expect(() => ProtoMessage.decode(many), throwsA(isA<ProtoFormatException>()));
    });

    test('type confusion is rejected', () {
      final m = ProtoMessage.decode((ProtoWriter()..string(1, 'x')).toBytes());
      expect(() => m.int64(1), throwsA(isA<ProtoFormatException>()));
    });

    test('long strings are cut to the bound', () {
      final m = ProtoMessage.decode((ProtoWriter()..string(1, 'a' * 5000)).toBytes());
      expect(m.string(1)!.length, maxStringLength);
    });
  });

  group('MessageFramer', () {
    test('splits arbitrary chunking, including inside the prefix', () {
      final a = Uint8List.fromList(List.generate(200, (i) => i & 0xff)); // 2-byte prefix
      final b = Uint8List.fromList([9, 9]);
      final stream = [...MessageFramer.frame(a), ...MessageFramer.frame(b), ...MessageFramer.frame([])];
      for (var split = 0; split <= stream.length; split++) {
        final f = MessageFramer();
        final out = [...f.add(stream.sublist(0, split)), ...f.add(stream.sublist(split))];
        expect(out.map(hex).toList(), [hex(a), hex(b), ''], reason: 'split $split');
        expect(f.bufferedLength, 0);
      }
    });

    test('oversize or corrupt length prefix throws (no resync)', () {
      expect(
        () => MessageFramer(maxMessageLength: 10).add([11, ...List.filled(11, 0)]),
        throwsA(isA<ProtoFormatException>()),
      );
      expect(() => MessageFramer().add(encodeVarint(maxMessageBytes + 1)), throwsA(isA<ProtoFormatException>()));
      expect(() => MessageFramer().add(List.filled(11, 0xff)), throwsA(isA<ProtoFormatException>()));
    });
  });

  group('pairing messages (polo.proto)', () {
    test('PairingRequest wire bytes', () {
      // protocol_version=2, status=200, pairing_request{service_name="atvremote", client_name="Omnivo"}
      expect(
        hex(encodePairingRequest(clientName: 'Omnivo')),
        '0802'
        '10c801'
        '5213'
        '0a0961747672656d6f7465'
        '12064f6d6e69766f',
      );
    });

    test('Options / Configuration / Secret wire bytes', () {
      // options{input_encodings{type=HEX(3), symbol_length=6}, preferred_role=INPUT(1)}
      expect(
        hex(encodePairingOptions()),
        '0802'
        '10c801'
        'a20108'
        '0a0408031006'
        '1801',
      );
      // configuration{encoding{3,6}, client_role=1}
      expect(
        hex(encodePairingConfiguration()),
        '0802'
        '10c801'
        'f20108'
        '0a0408031006'
        '1001',
      );
      expect(
        hex(encodePairingSecret([0xaa, 0xbb])),
        '0802'
        '10c801'
        'c20204'
        '0a02aabb',
      );
    });

    test('decodes acks, including empty ConfigurationAck, and error status', () {
      final ack = PoloMessage.decode(
        unhex(
          '0802'
          '10c801'
          '5a06'
          '0a044d6f636b',
        ),
      );
      expect(ack.kind, PoloKind.pairingRequestAck);
      expect(ack.serverName, 'Mock');
      expect(
        PoloMessage.decode(
          unhex(
            '0802'
            '10c801'
            'fa0100',
          ),
        ).kind,
        PoloKind.configurationAck,
      );
      final bad = PoloMessage.decode(
        unhex(
          '0802'
          '109203',
        ),
      );
      expect(bad.ok, isFalse);
      expect(bad.status, Polo.statusBadSecret);
      expect(() => PoloMessage.decode(unhex('0802')), throwsA(isA<ProtoFormatException>()), reason: 'no status');
    });
  });

  group('remote messages (remotemessage.proto)', () {
    test('key inject wire bytes for every supported key command', () {
      final cmds = <DeviceCommand, int>{
        for (final k in NavigationKey.values) Navigate(k): navigationKeyCodes[k]!,
        for (final a in MediaAction.values) MediaControl(a): mediaKeyCodes[a]!,
        const VolumeStep(StepDirection.up): 24,
        const VolumeStep(StepDirection.down): 25,
        const ChannelStep(StepDirection.up): 166,
        const ChannelStep(StepDirection.down): 167,
        const ToggleMute(): 164,
        const TogglePower(): 26,
        const SendEnter(): 66,
      };
      const expected = {
        'nav.up': 19, 'nav.down': 20, 'nav.left': 21, 'nav.right': 22, 'nav.ok': 23, 'nav.back': 4, //
        'nav.home': 3, 'nav.menu': 82, 'media.play': 126, 'media.pause': 127, 'media.stop': 86,
        'media.rewind': 89, 'media.fastForward': 90, 'media.playPause': 85,
      };
      for (final e in cmds.entries) {
        expect(keyCodeFor(e.key), e.value, reason: e.key.name);
        if (expected.containsKey(e.key.name)) expect(e.value, expected[e.key.name], reason: e.key.name);
        final bytes = encodeKeyInject(e.value);
        // remote_key_inject (field 10) { key_code=1: code, direction=2: SHORT(3) }
        final m = ProtoMessage.decode(bytes).message(10)!;
        expect(m.int32(1), e.value);
        expect(m.int32(2), KeyDirection.short);
      }
      expect(
        hex(encodeKeyInject(19)),
        '5204'
        '0813'
        '1003',
      );
      expect(
        hex(encodeKeyInject(164)),
        '5205'
        '08a401'
        '1003',
      );
      expect(keyCodeFor(SetVolume(3)), isNull);
      expect(keyCodeFor(const PowerOn()), isNull);
    });

    test('configure, set_active, ping response, app link, IME', () {
      final cfg = ProtoMessage.decode(encodeRemoteConfigure(features: 0x267)).message(1)!;
      expect(cfg.int32(1), 0x267);
      expect(cfg.message(2)!.string(5), 'atvremote');
      expect(
        hex(encodeRemoteSetActive(0x267)),
        '1203'
        '08e704',
      );
      expect(
        hex(encodePingResponse(7)),
        '4a02'
        '0807',
      );
      expect(
        ProtoMessage.decode(encodeAppLinkLaunch('https://www.youtube.com')).message(90)!.string(1),
        'https://www.youtube.com',
      );
      final ime = ProtoMessage.decode(encodeImeInsert('hé', imeCounter: 3, fieldCounter: 9)).message(21)!;
      expect(ime.int32(1), 3);
      expect(ime.int32(2), 9);
      final edit = ime.repeatedMessages(3).single;
      expect(edit.int32(1), 1);
      expect(edit.message(2)!.int32(1), 2);
      expect(edit.message(2)!.string(3), 'hé');
    });

    test('decodes inbound messages', () {
      Uint8List rm(int f, ProtoWriter w) => (ProtoWriter()..message(f, w)).toBytes();
      expect((RemoteInbound.decode(rm(8, ProtoWriter()..varint(1, 42))) as RemotePing).val1, 42);
      expect((RemoteInbound.decode(rm(40, ProtoWriter())) as RemoteStartIn).started, isFalse);
      expect((RemoteInbound.decode(rm(40, ProtoWriter()..boolean(1, true))) as RemoteStartIn).started, isTrue);
      final v = RemoteInbound.decode(
        rm(
          50,
          ProtoWriter()
            ..varint(6, 100)
            ..varint(7, 30)
            ..boolean(8, true),
        ),
      ) as RemoteVolumeIn;
      expect((v.level, v.max, v.muted), (30, 100, true));
      final c = RemoteInbound.decode(
        rm(
          1,
          ProtoWriter()
            ..varint(1, 0x26f)
            ..message(
              2,
              ProtoWriter()
                ..string(1, 'SHIELD')
                ..string(2, 'NVIDIA'),
            ),
        ),
      ) as RemoteConfigureIn;
      expect((c.features, c.model, c.vendor), (0x26f, 'SHIELD', 'NVIDIA'));
      final ime = RemoteInbound.decode(
        rm(
          20,
          ProtoWriter()
            ..message(
              1,
              ProtoWriter()
                ..varint(1, 4)
                ..string(12, 'com.netflix.ninja'),
            )
            ..message(2, ProtoWriter()..varint(1, 8)),
        ),
      ) as RemoteImeKeyInjectIn;
      expect((ime.appPackage, ime.imeCounter, ime.fieldCounter), ('com.netflix.ninja', 4, 8));
      expect(RemoteInbound.decode(rm(31, ProtoWriter())), isA<RemoteOther>());
      expect(() => RemoteInbound.decode([0x42, 0x05, 0x08]), throwsA(isA<ProtoFormatException>()));
    });
  });

  group('pairing secret', () {
    // Vector derived independently with Python hashlib (see PROTOCOL-NOTES.md):
    //   cn = 2**2047 + 12345, ce = 65537, sn = 3 * 2**2046 + 67891, se = 3
    //   sha256(b(cn) + b(ce) + b(sn) + b(se) + bytes.fromhex(nonce))
    final client = RsaPublicNumbers((BigInt.one << 2047) + BigInt.from(12345), BigInt.from(65537));
    final server = RsaPublicNumbers((BigInt.from(3) << 2046) + BigInt.from(67891), BigInt.from(3));

    test('matches the known vector', () {
      expect(
        hex(pairingSecretFor(client: client, server: server, code: '5BABCD')!),
        '5bddc889896e49c0dcdd697382fdb5eb4102a121f21502fc97ad5c964a06b6c9',
      );
      expect(
        hex(pairingSecretFor(client: client, server: server, code: '950042')!),
        '957ab90d7b6867e5793c600dc5886afaba420023b01d16e4826ce19016b96db7',
      );
      expect(
        pairingSecretFor(client: client, server: server, code: ' 5babcd '),
        isNotNull,
        reason: 'case-insensitive',
      );
    });

    test('a mistyped code fails the local check byte', () {
      expect(pairingSecretFor(client: client, server: server, code: '5CABCD'), isNull);
      expect(pairingSecretFor(client: client, server: server, code: '5BABCE'), isNull);
      expect(pairingSecretFor(client: client, server: server, code: '5BABC'), isNull);
      expect(pairingSecretFor(client: client, server: server, code: 'ZZABCD'), isNull);
    });

    test('integers are minimal big-endian (no DER sign byte)', () {
      expect(unsignedBytes(BigInt.from(65537)), [1, 0, 1]);
      expect(unsignedBytes(BigInt.from(0x80)), [0x80]);
      expect(unsignedBytes(BigInt.zero), isEmpty);
    });
  });

  group('X.509', () {
    test('generated identity parses (RSA-2048, CN) and PEM round-trips', () {
      final id = TestIdentities.client;
      final info = parseCertificatePem(id.certificatePem);
      expect(info.modulus.bitLength, 2048);
      expect(info.exponent, BigInt.from(65537));
      expect(info.commonName, 'atvremote');
      expect(id.toString(), isNot(contains('PRIVATE')));
      expect(pemDecode(id.privateKeyPem, 'RSA PRIVATE KEY'), isNotNull);
      // Usable by dart:io TLS.
      SecurityContext(withTrustedRoots: false)
        ..useCertificateChainBytes(id.certificatePem.codeUnits)
        ..usePrivateKeyBytes(id.privateKeyPem.codeUnits);
    });

    test('Android TV subject: name and MAC (androidtvremote2 examples)', () {
      final info = parseCertificatePem(TestIdentities.server.certificatePem);
      final s = parseAndroidTvSubject(info);
      expect(s.name, 'Mock Google TV');
      expect(s.mac, 'aa:bb:cc:dd:ee:01');
      expect(
        parseAndroidTvSubject(PeerCertificateInfo(modulus: BigInt.one, exponent: BigInt.one, commonName: 'atvremote'))
            .mac,
        isNull,
      );
      expect(
        parseAndroidTvSubject(
          PeerCertificateInfo(
            modulus: BigInt.one,
            exponent: BigInt.one,
            commonName: 'atvremote/AA:BB:CC:00:11:22',
            dnQualifier: 'fugu/fugu/Nexus Player/',
          ),
        ).mac,
        'aa:bb:cc:00:11:22',
      );
    });

    test('malformed / truncated certificates are rejected', () {
      final der = TestIdentities.server.certificateDer;
      for (final cut in [0, 1, 10, der.length ~/ 2, der.length - 1]) {
        expect(() => parseCertificate(Uint8List.sublistView(der, 0, cut)), throwsFormatException, reason: 'cut $cut');
      }
      expect(() => parseCertificate(Uint8List.fromList([...der, 0])), throwsFormatException);
      expect(() => parseCertificate(Uint8List.fromList([0x30, 0x84, 0xff, 0xff, 0xff, 0xff])), throwsFormatException);
      expect(() => parseCertificate(Uint8List(maxCertificateDerBytes + 1)), throwsFormatException);
    });

    test('normalizeMac', () {
      expect(normalizeMac('AA-BB-CC-DD-EE-FF'), 'aa:bb:cc:dd:ee:ff');
      expect(normalizeMac('aabbccddeeff'), 'aa:bb:cc:dd:ee:ff');
      expect(normalizeMac('00:00:00:00:00:00'), isNull);
      expect(normalizeMac('zz:bb:cc:dd:ee:ff'), isNull);
      expect(normalizeMac(null), isNull);
    });
  });

  group('app link validation', () {
    test('accepts package ids and safe links, refuses the rest', () {
      for (final ok in [
        'com.google.android.youtube.tv',
        'https://www.youtube.com/watch?v=x',
        'market://launch?id=com.netflix.ninja',
      ]) {
        expect(AndroidTvConnection.validateAppLink(ok), ok, reason: ok);
      }
      for (final bad in [
        '',
        'netflix',
        'file:///etc/passwd',
        'javascript:alert(1)',
        'intent://x#Intent;end',
        'content://x',
        'https:///nohost',
        'com.example app',
        'a' * 2000,
        'https://x\n.com',
        'vnd.youtube://',
        'tel:123',
        'sms:123',
        'smb://host/share',
        'market://launch?id=not a package',
        'https://user:pw@example.com',
      ]) {
        expect(AndroidTvConnection.validateAppLink(bad), isNull, reason: bad);
      }
    });
  });

  group('device ids and credentials', () {
    test('MAC-based id is stable, hashed, and IP-independent', () {
      final a = AndroidTvAdapter.localIdForMac('aa:bb:cc:dd:ee:01');
      expect(a, startsWith('mac-'));
      expect(a, isNot(contains('aa:bb')));
      expect(AndroidTvAdapter.localIdFromCertificate(TestIdentities.server.certificateDer), a);
      expect(AndroidTvAdapter.localIdFromCertificate(TestIdentities.client.certificateDer), startsWith('cert-'));
    });

    test('device record round-trip and corrupt records ignored', () {
      final r = AndroidTvDeviceRecord(pairingPin: 'a' * 64, name: 'TV');
      final d = AndroidTvDeviceRecord.decode(r.encode())!;
      expect((d.pairingPin, d.name), ('a' * 64, 'TV'));
      for (final bad in [null, '', '{', '{"v":2,"pair":"${'a' * 64}"}', '{"v":1,"pair":"xyz"}', 'x' * 5000]) {
        expect(AndroidTvDeviceRecord.decode(bad), isNull);
      }
    });

    test('client identity is generated once (single-flight) and stored namespaced', () async {
      final store = InMemoryCredentialStore();
      var generated = 0;
      final creds = AndroidTvCredentials(
        store,
        generator: () async {
          generated++;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          return TestIdentities.client;
        },
      );
      final ids = await Future.wait([creds.ensureClientIdentity(), creds.ensureClientIdentity()]);
      expect(generated, 1);
      expect(ids[0].certificatePem, ids[1].certificatePem);
      expect(await creds.ensureClientIdentity(), isA<TlsIdentity>());
      expect(generated, 1);
      expect(store.keys, ['omnivo.android-tv.client-identity']);
      final raw = jsonDecode((await store.read(AndroidTvCredentials.clientIdentityKey))!) as Map;
      expect(raw['v'], 1);
      expect(() => AndroidTvCredentials.deviceKey('../x y'), throwsArgumentError);
    });
  });

  group('mDNS discovery', () {
    final adapter = AndroidTvAdapter(credentials: InMemoryCredentialStore(), mdns: _FakeMdns([]));
    final provider = adapter.discoveryProviders.single as AndroidTvMdnsDiscoveryProvider;

    MdnsService svc(String name, String ip, {Map<String, String> txt = const {}, int port = 6466}) => MdnsService(
      instanceName: name,
      serviceType: '_androidtvremote2._tcp',
      address: InternetAddress(ip),
      port: port,
      txt: txt,
    );

    test('maps a record with bt (MAC) to the same id as a certificate probe', () {
      final d = provider.descriptorFor(svc('Living Room TV', '192.168.1.20', txt: {'bt': 'AA:BB:CC:DD:EE:01'}))!;
      expect(d.id.localId, AndroidTvAdapter.localIdForMac('aa:bb:cc:dd:ee:01'));
      expect(d.name, 'Living Room TV');
      expect(d.transport.host, '192.168.1.20');
      expect(d.transport.port, 6466);
      expect(d.adapterId, 'android-tv');
    });

    test('refuses public addresses, bad ports, empty names; falls back without bt', () {
      expect(provider.descriptorFor(svc('TV', '8.8.8.8')), isNull);
      expect(provider.descriptorFor(svc('TV', '192.168.1.2', port: 0)), isNull);
      expect(provider.descriptorFor(svc('\u0000\u0001', '192.168.1.2')), isNull);
      expect(
        provider.descriptorFor(svc('TV', '192.168.1.2', txt: {'bt': 'nonsense'}))!.id.localId,
        startsWith('mdns-'),
      );
      expect(provider.descriptorFor(svc('T' * 300, '10.0.0.2'))!.name.length, 64);
    });

    test('discover() streams via the injected browser and de-duplicates', () async {
      final fake = _FakeMdns([
        svc('A', '192.168.1.20', txt: {'bt': 'aa:bb:cc:dd:ee:01'}),
        svc('A again', '192.168.1.21', txt: {'bt': 'aa:bb:cc:dd:ee:01'}),
        svc('Public', '1.1.1.1'),
        svc('B', '10.0.0.5'),
      ]);
      final t = DateTime.utc(2026, 1, 1);
      final a = AndroidTvAdapter(credentials: InMemoryCredentialStore(), mdns: fake, clock: () => t);
      final found = await a.discoveryProviders.single.discover(timeout: const Duration(seconds: 1)).toList();
      expect(fake.browsed, ['_androidtvremote2._tcp']);
      expect(found.map((d) => d.descriptor.name), ['A', 'B']);
      expect(found.first.seenAt, t);
      expect(found.first.source, 'mdns');
    });
  });
}

final class _FakeMdns implements MdnsBrowser {
  _FakeMdns(this.services);
  final List<MdnsService> services;
  final List<String> browsed = [];
  @override
  Stream<MdnsService> browse(
    String serviceType, {
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) {
    browsed.add(serviceType);
    return Stream.fromIterable(services);
  }
}
