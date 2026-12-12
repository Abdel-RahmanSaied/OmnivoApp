/// Pure protocol tests: serialization, strict parsing, device info,
/// credentials, Wake-on-LAN. Fixtures in test/fixtures are copied from Home
/// Assistant's samsungtv tests (Apache-2.0, see NOTICE).
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_samsung_tizen/omnivo_samsung_tizen.dart';
import 'package:test/test.dart';

String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

Map<String, Object?> decode(String s) => jsonDecode(s) as Map<String, Object?>;

void main() {
  group('outbound serialization', () {
    test('key click matches the samsungtvws wire format (Option is the string "false")', () {
      expect(decode(encodeKeyClick('KEY_VOLUP')), {
        'method': 'ms.remote.control',
        'params': {'Cmd': 'Click', 'DataOfCmd': 'KEY_VOLUP', 'Option': 'false', 'TypeOfRemote': 'SendRemoteKey'},
      });
    });

    test('every mapped key is a well-formed KEY_ code', () {
      for (final k in [
        ...navigationKeyCodes.values,
        ...mediaKeyCodes.values,
        ...sourceKeyCodes.values,
        SamsungKeys.power,
        SamsungKeys.mute,
        SamsungKeys.volUp,
        SamsungKeys.volDown,
        SamsungKeys.chUp,
        SamsungKeys.chDown,
      ]) {
        expect(() => encodeKeyClick(k), returnsNormally, reason: k);
      }
      expect(navigationKeyCodes.keys.toSet(), NavigationKey.values.toSet());
      expect(mediaKeyCodes.containsKey(MediaAction.playPause), isFalse, reason: 'no sourced toggle key');
    });

    test('key injection is impossible', () {
      expect(() => encodeKeyClick('KEY_UP","x":"y'), throwsArgumentError);
      expect(() => encodeKeyClick('POWER'), throwsArgumentError);
    });

    test('text is base64 UTF-8 SendInputString; end is SendInputEnd', () {
      final m = decode(encodeInputString('héllo'));
      expect(m['method'], 'ms.remote.control');
      final p = m['params'] as Map;
      expect(p['TypeOfRemote'], 'SendInputString');
      expect(p['DataOfCmd'], 'base64');
      expect(utf8.decode(base64.decode(p['Cmd'] as String)), 'héllo');
      expect(decode(encodeInputEnd())['params'], {'TypeOfRemote': 'SendInputEnd'});
    });

    test('installed apps request and app launch (DEEP_LINK for app_type 2/unknown, NATIVE_LAUNCH otherwise)', () {
      expect(decode(encodeInstalledAppsRequest()), {
        'method': 'ms.channel.emit',
        'params': {'event': 'ed.installedApp.get', 'to': 'host'},
      });
      Map<String, Object?> data(String s) => ((decode(s)['params'] as Map)['data'] as Map).cast();
      expect(data(encodeAppLaunch('111299001912')), {
        'action_type': 'DEEP_LINK',
        'appId': '111299001912',
        'metaTag': '',
      });
      expect(data(encodeAppLaunch('111299001912'))['action_type'], 'DEEP_LINK');
      expect(data(encodeAppLaunch('org.tizen.browser'))['action_type'], 'DEEP_LINK');
      expect(() => encodeAppLaunch('a"b'), throwsArgumentError);
    });

    test('channel URI: base64 name; token only ever on wss', () {
      final ws = remoteChannelUri(host: '192.168.1.5', port: 8001, secure: false, clientName: 'Omnivo');
      expect(ws.toString(), 'ws://192.168.1.5:8001/api/v2/channels/samsung.remote.control?name=T21uaXZv');
      final wss = remoteChannelUri(
        host: '192.168.1.5',
        port: 8002,
        secure: true,
        clientName: 'Omnivo',
        token: '11223344',
      );
      expect(wss.scheme, 'wss');
      expect(wss.queryParameters['token'], '11223344');
      expect(
        () => remoteChannelUri(host: 'h', port: 8001, secure: false, clientName: 'x', token: '1'),
        throwsArgumentError,
      );
      expect(
        () => remoteChannelUri(host: 'h', port: 8002, secure: true, clientName: 'x', token: 'a&b=c'),
        throwsArgumentError,
      );
    });
  });

  group('inbound frames', () {
    test('accepts a well-formed event and extracts the token', () {
      final m = parseSamsungFrame('{"event":"ms.channel.connect","data":{"id":"x","token":"12345678"}}');
      expect(m.event, SamsungEvents.channelConnect);
      expect(m.token, '12345678');
    });

    test('implausible tokens are ignored', () {
      expect(parseSamsungFrame('{"event":"ms.channel.connect","data":{"token":"a b"}}').token, isNull);
      expect(parseSamsungFrame('{"event":"ms.channel.connect","data":{"token":5}}').token, isNull);
    });

    test('rejects binary, oversized, non-JSON, non-object and event-less frames', () {
      final bad = <Object?>[
        [1, 2, 3],
        'x' * 300,
        '{not json',
        '[1,2]',
        '{"data":{}}',
        '{"event":5}',
        '{"event":"bad event with spaces"}',
      ];
      for (final f in bad) {
        expect(() => parseSamsungFrame(f, maxLength: 256), throwsA(isA<SamsungParseException>()), reason: '$f');
      }
    });

    test('installed apps (HA fixture) parse; malformed entries skipped; list bounded', () {
      final apps = parseInstalledApps(parseSamsungFrame(fixture('ws_installed_app_event.json')));
      expect(apps.map((a) => a.appId), ['111299001912', '3201608010191', '3201606009684']);
      expect(apps.first.name, 'YouTube');
      expect(apps.first.appType, 2);
      final many = jsonEncode({
        'event': 'ed.installedApp.get',
        'data': {
          'data': [
            {'appId': 'bad id!', 'name': 'x'},
            {'name': 'no id'},
            'junk',
            for (var i = 0; i < 400; i++) {'appId': 'app$i', 'name': 'A$i'},
          ],
        },
      });
      final parsed = parseInstalledApps(parseSamsungFrame(many));
      expect(parsed.length, maxApps);
      expect(parsed.first.appId, 'app0');
    });
  });

  group('REST device info', () {
    test('2017 Frame (UE43LS003, TokenAuthSupport) → token generation, duid id, invalid MAC dropped', () {
      final i = parseSamsungDeviceInfo(fixture('device_info_UE43LS003.json'))!;
      expect(i.deviceId, 'be9554b9-c9fb-41f4-8920-22da015376a4');
      expect(i.generation, SamsungGeneration.tizenToken);
      expect(i.frameTv, isTrue);
      expect(i.modelYear, 2017);
      expect(i.wifiMac, isNull, reason: 'fixture MAC "aa:ee:tt:hh:ee:rr" is not hex');
      expect(i.power, isNull, reason: 'no PowerState in this reply');
    });

    test('2016 KU (no TokenAuthSupport) → plain generation', () {
      final i = parseSamsungDeviceInfo(fixture('device_info_UN55KU6290.json'))!;
      expect(i.generation, SamsungGeneration.tizenPlain);
      expect(i.modelYear, 2016);
      expect(i.wifiMac, 'aa:bb:aa:aa:aa:aa');
    });

    test('2015 JU (UE48JU6400) → explicitly unsupported encrypted generation', () {
      final i = parseSamsungDeviceInfo(fixture('device_info_UE48JU6400.json'))!;
      expect(i.generation, SamsungGeneration.encryptedHJ);
    });

    test('PowerState mapping', () {
      expect(mapSamsungPowerState('on'), PowerState.on);
      expect(mapSamsungPowerState('standby'), PowerState.standby);
      expect(mapSamsungPowerState('Standby'), PowerState.standby);
      expect(mapSamsungPowerState('weird'), isNull);
      expect(mapSamsungPowerState(null), isNull);
    });

    test('rejects non-Samsung, malformed ids, garbage and oversized bodies', () {
      expect(parseSamsungDeviceInfo('{"device":{"type":"Roku","duid":"uuid:abc"}}'), isNull);
      expect(parseSamsungDeviceInfo('{"device":{"type":"Samsung SmartTV","duid":"uuid:../../x"}}'), isNull);
      expect(parseSamsungDeviceInfo('<html>'), isNull);
      expect(parseSamsungDeviceInfo('[]'), isNull);
      expect(parseSamsungDeviceInfo(' ' * (maxDeviceInfoBytes + 1)), isNull);
    });

    test('diagnostics never include MAC', () {
      final i = parseSamsungDeviceInfo(fixture('device_info_UN55KU6290.json'))!;
      expect(i.diagnostics.values.join(), isNot(contains('aa:bb')));
    });
  });

  group('pairing record', () {
    final der = Uint8List.fromList([1, 2, 3, 4]);

    test('round-trips and is namespaced per device', () {
      final r = SamsungPairingRecord(
        deviceId: 'abc-1',
        secure: true,
        token: '1234',
        certDer: der,
        mac: 'aa:bb:cc:dd:ee:ff',
      );
      final back = SamsungPairingRecord.decode(r.encode())!;
      expect(back.token, '1234');
      expect(back.certDer, der);
      expect(back.mac, 'aa:bb:cc:dd:ee:ff');
      expect(SamsungPairingRecord.storageKey('abc-1'), 'omnivo.samsung-tizen.abc-1');
    });

    test('rejects inconsistent or corrupt records', () {
      expect(SamsungPairingRecord.decode('{"v":1,"id":"a","secure":true,"token":"1"}'), isNull, reason: 'no pin');
      expect(SamsungPairingRecord.decode('{"v":1,"id":"a","secure":false,"token":"1"}'), isNull, reason: 'plain token');
      expect(SamsungPairingRecord.decode('{"v":2,"id":"a","secure":false}'), isNull);
      expect(SamsungPairingRecord.decode('garbage'), isNull);
      expect(SamsungPairingRecord.decode('{"v":1,"id":"a","secure":true,"cert":"AQID","token":"a b"}'), isNull);
    });

    test('repository ignores a record stored under another TV key', () async {
      final store = InMemoryCredentialStore();
      final repo = SamsungCredentialRepository(store);
      await store.write(
        SamsungPairingRecord.storageKey('tv-b'),
        SamsungPairingRecord(deviceId: 'tv-a', secure: true, token: '1', certDer: der).encode(),
      );
      expect(await repo.load('tv-b'), isNull);
    });
  });

  group('Wake-on-LAN', () {
    test('magic packet layout', () {
      final p = buildSamsungMagicPacket('AA-BB-CC-DD-EE-FF');
      expect(p.length, 102);
      expect(p.sublist(0, 6), List.filled(6, 0xff));
      expect(p.sublist(96), [0xaa, 0xbb, 0xcc, 0xdd, 0xee, 0xff]);
      expect(() => buildSamsungMagicPacket('aa:ee:tt:hh:ee:rr'), throwsArgumentError);
      expect(normalizeSamsungMac('00:00:00:00:00:00'), isNull);
    });

    test('targets', () {
      expect(samsungWakeTargets('192.168.1.20').map((a) => a.address), [
        '255.255.255.255',
        '192.168.1.255',
        '192.168.1.20',
      ]);
    });
  });
}
