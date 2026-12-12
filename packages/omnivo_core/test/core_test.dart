import 'package:omnivo_core/omnivo_core.dart';
import 'package:test/test.dart';

void main() {
  group('DeviceId', () {
    test('round-trips through toString/parse', () {
      final id = DeviceId('lg-webos', 'abc:def');
      expect(DeviceId.parse(id.toString()), id);
    });
    test('rejects invalid input', () {
      expect(() => DeviceId('', 'x'), throwsArgumentError);
      expect(() => DeviceId('a:b', 'x'), throwsArgumentError);
      expect(() => DeviceId('a', ''), throwsArgumentError);
      expect(() => DeviceId.parse('nocolon'), throwsFormatException);
      expect(() => DeviceId.parse('a:'), throwsFormatException);
    });
  });

  group('ConnectionTransport', () {
    test('brackets IPv6 literals for URIs', () {
      expect(const ConnectionTransport(kind: TransportKind.lan, host: 'fe80::1').uriHost, '[fe80::1]');
      expect(const ConnectionTransport(kind: TransportKind.lan, host: '192.168.1.2').uriHost, '192.168.1.2');
    });
  });

  group('CapabilitySet', () {
    test('missing capabilities are unknown, not unsupported', () {
      final caps = CapabilitySet();
      for (final c in DeviceCapability.values) {
        expect(caps[c].status, SupportStatus.unknown);
        expect(caps.supports(c), isFalse);
      }
    });

    test('distinguishes all four support states', () {
      final caps = CapabilitySet({
        DeviceCapability.volumeStep: const CapabilityState(SupportStatus.supported),
        DeviceCapability.channelStep: const CapabilityState(SupportStatus.unsupported),
        DeviceCapability.pointer: const CapabilityState(SupportStatus.temporarilyUnavailable),
      });
      expect(caps.supports(DeviceCapability.volumeStep), isTrue);
      expect(caps[DeviceCapability.channelStep].status, SupportStatus.unsupported);
      expect(caps[DeviceCapability.pointer].status, SupportStatus.temporarilyUnavailable);
      expect(caps[DeviceCapability.mute].status, SupportStatus.unknown);
    });

    test('markUnavailable / restoreAvailable only touch supported entries', () {
      final caps = CapabilitySet({
        DeviceCapability.volumeStep: const CapabilityState(
          SupportStatus.supported,
          evidence: CapabilityEvidence.observedResponse,
        ),
        DeviceCapability.channelStep: const CapabilityState(SupportStatus.unsupported),
      });
      final down = caps.markUnavailable('offline');
      expect(down[DeviceCapability.volumeStep].status, SupportStatus.temporarilyUnavailable);
      expect(down[DeviceCapability.volumeStep].evidence, CapabilityEvidence.observedResponse);
      expect(down[DeviceCapability.channelStep].status, SupportStatus.unsupported);
      final up = down.restoreAvailable();
      expect(up[DeviceCapability.volumeStep].status, SupportStatus.supported);
      expect(up[DeviceCapability.channelStep].status, SupportStatus.unsupported);
    });

    test('checkCapability gates commands', () {
      final caps = CapabilitySet({DeviceCapability.mute: const CapabilityState(SupportStatus.supported)});
      expect(checkCapability(caps, const SetMute(true)), isNull);
      final r = checkCapability(caps, const ChannelStep(StepDirection.up));
      expect(r, isA<CommandUnsupported>());
      expect(r!.capability, DeviceCapability.channelStep);
      expect(r.state.status, SupportStatus.unknown);
    });
  });

  group('DeviceCommand', () {
    test('SetVolume validates range', () {
      expect(() => SetVolume(-1), throwsRangeError);
      expect(() => SetVolume(101), throwsRangeError);
      expect(SetVolume(0).level, 0);
    });
    test('disruptive and idempotent flags', () {
      expect(const PowerOff().disruptive, isTrue);
      expect(const SwitchInput('HDMI_1').disruptive, isTrue);
      expect(const VolumeStep(StepDirection.up).disruptive, isFalse);
      expect(const VolumeStep(StepDirection.up).idempotent, isFalse);
      expect(SetVolume(3).idempotent, isTrue);
    });
    test('names never include user payloads', () {
      expect(const SendText('my secret text').name, isNot(contains('secret')));
      expect(const LaunchApp('netflix').name, 'app.launch');
    });
  });

  test('DeviceState.withoutLiveValues clears live readings, keeps static info', () {
    const s = DeviceState(
      connection: ConnectionStatus.connected,
      powerState: 'Active',
      volume: 5,
      muted: false,
      currentAppId: 'a',
      inputs: [NamedItem('HDMI_1', 'HDMI 1')],
      info: DeviceInfo(model: 'M'),
    );
    final d = s.withoutLiveValues();
    expect([d.powerState, d.volume, d.muted, d.currentAppId], [null, null, null, null]);
    expect(d.inputs, hasLength(1));
    expect(d.info.model, 'M');
  });

  group('Redactor', () {
    const r = Redactor();
    test('redacts client keys in JSON and key=value forms', () {
      const key = '0123456789abcdef0123456789abcdef';
      final out = r.redact('{"type":"registered","payload":{"client-key":"$key"}}');
      expect(out, isNot(contains(key)));
      expect(out, contains(Redactor.replacement));
      expect(r.redact('client_key=$key other=1'), isNot(contains(key)));
      expect(r.redact("'clientKey': 'abc'"), isNot(contains('abc')));
    });
    test('redacts bare long hex tokens', () {
      expect(r.redact('key is deadbeefdeadbeefdeadbeefdeadbeef ok'), isNot(contains('deadbeef')));
    });
    test('redacts a full SSAP register payload and non-hex long keys', () {
      const reg =
          '{"type":"register","id":"register_3","payload":{"forcePairing":false,'
          '"pairingType":"PROMPT","client-key":"Zx9_aaaaBBBBccccDDDDeeeeFFFFgggg12",'
          '"manifest":{"signatures":[{"signature":"eyJhbGciOi.sig"}]}}}';
      final out = r.redact(reg);
      expect(out, isNot(contains('Zx9_aaaa')));
      expect(out, isNot(contains('eyJhbGciOi')));
      expect(r.redact('token Zx9_aaaaBBBBccccDDDDeeeeFFFFgggg12 end'), isNot(contains('Zx9_')));
      // UUIDs and fingerprints remain readable.
      expect(r.redact('uuid 11111111-2222-4333-8444-555555555555'), contains('11111111-2222'));
      expect(r.redact('fp 11:c5:b1:c5:90:77'), contains('11:c5:b1'));
    });

    test('keeps ordinary diagnostics', () {
      const msg = 'connected to 192.168.1.226 volume=12 uuid 11111111-2222-4333';
      expect(r.redact(msg), msg);
    });
    test('redactJson walks nested structures', () {
      final out = r.redactJson({
        'payload': {
          'client-key': 'abc',
          'manifest': {
            'signatures': [
              {'signature': 'xyz'},
            ],
          },
          'pin': '1234',
          'ok': 'keep',
        },
      });
      expect(out.toString(), isNot(contains('abc')));
      expect(out.toString(), isNot(contains('xyz')));
      expect(out.toString(), isNot(contains('1234')));
      expect(out.toString(), contains('keep'));
    });
    test('redactJsonString handles malformed JSON', () {
      expect(r.redactJsonString('{"client-key":"abc"'), isNot(contains('abc')));
    });
  });

  group('DiagnosticLog', () {
    test('redacts on write, bounds capacity and message length', () {
      final log = DiagnosticLog(capacity: 3, maxMessageLength: 50);
      log.info('t', '{"client-key":"0123456789abcdef0123456789abcdef"}');
      expect(log.entries.single.message, isNot(contains('0123456789abcdef')));
      for (var i = 0; i < 5; i++) {
        log.info('t', 'm$i');
      }
      expect(log.entries.map((e) => e.message), ['m2', 'm3', 'm4']);
      log.info('t', 'x' * 200);
      expect(log.entries.last.message.length, lessThan(100));
    });
  });

  group('CancellationToken', () {
    test('completes once', () async {
      final t = CancellationToken();
      expect(t.isCancelled, isFalse);
      t.cancel();
      t.cancel();
      expect(t.isCancelled, isTrue);
      await t.whenCancelled;
    });
  });

  group('InMemoryCredentialStore', () {
    test('read/write/delete', () async {
      final s = InMemoryCredentialStore();
      expect(await s.read('k'), isNull);
      await s.write('k', 'v');
      expect(await s.read('k'), 'v');
      await s.delete('k');
      expect(await s.read('k'), isNull);
    });
  });
}
