import 'dart:convert';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_lg_webos/omnivo_lg_webos.dart';
import 'package:test/test.dart';

SsapMessage msg(Map<String, Object?> m) => parseSsapMessage(jsonEncode(m));

void main() {
  group('parseSsapMessage', () {
    test('parses the real hello frame captured from the TV', () {
      const real =
          '{"type":"hello","payload":{"protocolVersion":1,"deviceType":"tv","deviceOS":"webOS",'
          '"deviceOSVersion":"4.1.0","deviceOSReleaseVersion":"11.2.0",'
          '"deviceUUID":"11111111-2222-4333-8444-555555555555",'
          '"pairingTypes":["PIN","PROMPT","COMBINED","LGSWITCH-PIN"]}}';
      final m = parseSsapMessage(real);
      expect(m.type, 'hello');
      expect(m.id, isNull);
      expect(m.payload['deviceUUID'], '11111111-2222-4333-8444-555555555555');
    });

    test('accepts integer ids', () {
      expect(parseSsapMessage('{"type":"response","id":7}').id, '7');
    });

    test('rejects malformed frames', () {
      for (final bad in <Object?>[
        [1, 2, 3], // binary
        'not json',
        '[]',
        '"str"',
        '{}',
        '{"type":""}',
        '{"type":5}',
        '{"type":"${'x' * 40}"}',
        '{"type":"response","id":{"a":1}}',
        '{"type":"response","payload":[1]}',
        '{"type":"error","error":42}',
      ]) {
        expect(() => parseSsapMessage(bad), throwsA(isA<SsapParseException>()), reason: '$bad');
      }
    });

    test('enforces size limit', () {
      final big = '{"type":"response","payload":{"x":"${'a' * 100}"}}';
      expect(() => parseSsapMessage(big, maxChars: 50), throwsA(isA<SsapParseException>()));
    });

    test('error classification', () {
      final e401 = msg({'type': 'error', 'error': '401 insufficient permissions'});
      expect(e401.isError, isTrue);
      expect(e401.errorCode, 401);
      expect(isCapabilityRejection(e401), isTrue);
      expect(deviceErrorFrom(e401), isA<AuthorizationFailure>());
      final e404 = msg({'type': 'error', 'error': '404 no such service or method'});
      expect(isCapabilityRejection(e404), isTrue);
      final e500 = msg({'type': 'error', 'error': '500 Application error'});
      expect(isCapabilityRejection(e500), isFalse);
      expect(deviceErrorFrom(e500), isA<DeviceRejected>());
      final rvFalse = msg({
        'type': 'response',
        'payload': {'returnValue': false, 'errorText': 'nope'},
      });
      expect(rvFalse.isError, isTrue);
      expect(rvFalse.errorText, 'nope');
      expect(msg({'type': 'error', 'error': 'x' * 500}).errorText.length, 200);
    });

    test('encodeSsap omits null uri/payload', () {
      expect(jsonDecode(encodeSsap(type: 'hello', id: 'h')), {'type': 'hello', 'id': 'h'});
    });
  });

  group('manifest', () {
    test('signed manifest carries LG signature block', () {
      final m = buildManifest(ManifestKind.signed);
      expect(m['signatures'], isNotNull);
      expect((m['signed'] as Map)['appId'], 'com.lge.test');
    });
    test('unsigned manifest has no signature and the union of permissions', () {
      final m = buildManifest(ManifestKind.unsigned);
      expect(m.containsKey('signatures'), isFalse);
      expect(m.containsKey('signed'), isFalse);
      final perms = m['permissions'] as List;
      expect(perms, containsAll(['CONTROL_AUDIO', 'READ_UPDATE_INFO', 'CONTROL_POWER']));
      expect(perms.toSet().length, perms.length);
    });
  });

  group('RegistrationMachine', () {
    RegistrationMachine m({bool prompt = true, String? key, ManifestKind k = ManifestKind.signed}) =>
        RegistrationMachine(manifest: k, allowPrompt: prompt, existingClientKey: key);
    const key = '0123456789abcdef0123456789abcdef';

    test('stored key accepted directly', () {
      final r = m(key: key).onMessage(
        msg({
          'type': 'registered',
          'payload': {'client-key': key},
        }),
      );
      expect((r as Registered).clientKey, key);
    });
    test('registered without key keeps existing key', () {
      expect((m(key: key).onMessage(msg({'type': 'registered'})) as Registered).clientKey, key);
    });
    test('prompt → approve', () {
      final machine = m();
      expect(
        machine.onMessage(
          msg({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT', 'returnValue': true},
          }),
        ),
        isNull,
      );
      expect(machine.phase, RegistrationPhase.awaitingUserApproval);
      // duplicate prompt frame is harmless
      expect(
        machine.onMessage(
          msg({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT'},
          }),
        ),
        isNull,
      );
      final r = machine.onMessage(
        msg({
          'type': 'registered',
          'payload': {'client-key': key},
        }),
      );
      expect(r, isA<Registered>());
      expect(machine.isDone, isTrue);
    });
    test('prompt → reject', () {
      final machine = m()
        ..onMessage(
          msg({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT'},
          }),
        );
      expect(machine.onMessage(msg({'type': 'error', 'error': '403 User denied access'})), isA<UserRejected>());
    });
    test('prompt → TV cancel → timed out', () {
      final machine = m()
        ..onMessage(
          msg({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT'},
          }),
        );
      expect(machine.onMessage(msg({'type': 'error', 'error': '409 pairing cancelled'})), isA<ApprovalTimedOut>());
    });
    test('prompt when not allowed', () {
      expect(
        m(prompt: false, key: key).onMessage(
          msg({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT'},
          }),
        ),
        isA<PromptNotAllowed>(),
      );
    });
    test('signed manifest blacklisted → retry unsigned; unsigned 403 → failed', () {
      final e = msg({'type': 'error', 'error': '403 Pairing rejected: blacklisted certificate detected'});
      expect(m().onMessage(e), isA<RetryUnsigned>());
      expect(m(k: ManifestKind.unsigned).onMessage(e), isA<RegistrationFailed>());
    });
    test('invalid client keys are refused', () {
      for (final bad in ['', 'a\nb', 'x' * 200, 42]) {
        final r = m().onMessage(
          msg({
            'type': 'registered',
            'payload': {'client-key': bad},
          }),
        );
        expect(r, isA<RegistrationFailed>(), reason: '$bad');
      }
    });
    test('local timeouts', () {
      expect(m().onTimeout(const Duration(seconds: 1)), isA<RegistrationFailed>());
      final machine = m()
        ..onMessage(
          msg({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT'},
          }),
        );
      expect(machine.onTimeout(const Duration(seconds: 1)), isA<ApprovalTimedOut>());
    });
    test('terminal state ignores later messages', () {
      final machine = m();
      final first = machine.onMessage(
        msg({
          'type': 'registered',
          'payload': {'client-key': key},
        }),
      );
      expect(machine.onMessage(msg({'type': 'error', 'error': '500'})), same(first));
    });
    test('unknown informational frames ignored', () {
      final machine = m();
      expect(
        machine.onMessage(
          msg({
            'type': 'response',
            'payload': {'returnValue': true},
          }),
        ),
        isNull,
      );
      expect(machine.onMessage(msg({'type': 'weird'})), isNull);
      expect(machine.isDone, isFalse);
    });
  });

  group('LgPairingRecord', () {
    const r = LgPairingRecord(
      deviceUuid: 'u1',
      clientKey: '0123456789abcdef0123456789abcdef',
      certSha256: 'aa:bb',
      manifest: ManifestKind.unsigned,
      macAddresses: ['aa:bb:cc:dd:ee:ff'],
    );
    test('round-trips', () {
      final d = LgPairingRecord.decode(r.encode())!;
      expect(d.clientKey, r.clientKey);
      expect(d.manifest, ManifestKind.unsigned);
      expect(d.macAddresses, ['aa:bb:cc:dd:ee:ff']);
    });
    test('corrupt or foreign data decodes to null', () {
      for (final bad in [
        null,
        '',
        'x',
        '{}',
        '{"v":2}',
        '{"v":1,"uuid":"u","key":"bad key","cert":"c","manifest":"signed"}',
        '{"v":1,"uuid":"u","key":"abc","cert":"c","manifest":"other"}',
      ]) {
        expect(LgPairingRecord.decode(bad), isNull, reason: bad);
      }
    });
    test('repository uses namespaced keys in the CredentialStore', () async {
      final store = InMemoryCredentialStore();
      final repo = LgCredentialRepository(store);
      await repo.save(r);
      expect(store.keys, ['omnivo.lg-webos.pairing.u1']);
      expect((await repo.load('u1'))!.certSha256, 'aa:bb');
      await repo.delete('u1');
      expect(await repo.load('u1'), isNull);
    });
  });

  group('pointer socket', () {
    test('validates socketPath strictly', () {
      Uri? v(String p) => validatePointerSocketPath(p, host: '192.168.1.226', port: 3001);
      expect(v('wss://192.168.1.226:3001/resources/abc/netinput.pointer.sock'), isNotNull);
      expect(v('ws://192.168.1.226:3000/resources/abc/netinput.pointer.sock'), isNull);
      expect(v('wss://10.0.0.1:3001/resources/abc'), isNull);
      expect(v('wss://192.168.1.226:4444/x'), isNull);
      expect(v('wss://user:pw@192.168.1.226:3001/x'), isNull);
      expect(validatePointerSocketPath(42, host: 'h', port: 1), isNull);
      expect(validatePointerSocketPath('wss://h:1/${'x' * 600}', host: 'h', port: 1), isNull);
    });
    test('frames', () {
      expect(buttonFrame('UP'), 'type:button\nname:UP\n\n');
      expect(() => buttonFrame('UP\ntype:click'), throwsArgumentError);
      expect(moveFrame(5, -3), 'type:move\ndx:5\ndy:-3\ndown:0\n\n');
      expect(moveFrame(99999, 0), contains('dx:500'));
      expect(scrollFrame(0, 2), 'type:scroll\ndx:0\ndy:2\n\n');
      expect(clickFrame, 'type:click\n\n');
    });
  });

  group('Wake-on-LAN', () {
    test('normalizes MACs', () {
      expect(normalizeMac('AA-BB-CC-DD-EE-FF'), 'aa:bb:cc:dd:ee:ff');
      expect(normalizeMac('aabbccddeeff'), 'aa:bb:cc:dd:ee:ff');
      expect(normalizeMac('zz:bb:cc:dd:ee:ff'), isNull);
      expect(normalizeMac('00:00:00:00:00:00'), isNull);
      expect(normalizeMac('ff:ff:ff:ff:ff:ff'), isNull);
    });
    test('magic packet layout', () {
      final p = buildMagicPacket('01:02:03:04:05:06');
      expect(p.length, 102);
      expect(p.sublist(0, 6), List.filled(6, 0xff));
      for (var i = 0; i < 16; i++) {
        expect(p.sublist(6 + i * 6, 12 + i * 6), [1, 2, 3, 4, 5, 6]);
      }
      expect(() => buildMagicPacket('nope'), throwsArgumentError);
    });
    test('targets: limited + directed broadcast + unicast for IPv4', () {
      expect(wakeOnLanTargets('192.168.1.226').map((a) => a.address), [
        '255.255.255.255',
        '192.168.1.255',
        '192.168.1.226',
      ]);
      expect(wakeOnLanTargets('fe80::1').map((a) => a.address), ['255.255.255.255']);
      expect(wakeOnLanTargets(null), hasLength(1));
    });
  });
}
