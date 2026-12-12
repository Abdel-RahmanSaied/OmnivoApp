/// Deterministic mock LG webOS SSAP server for tests.
///
/// Speaks real TLS (test-only self-signed certs in test/fixtures) and the
/// SSAP subset Omnivo uses. Behaviour is scripted per test. Responses are
/// modelled on the reference implementation and on frames observed from the
/// physical TV; they are NOT evidence of real-device behaviour.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

enum MockPairing { approve, reject, cancelError, silent }

class MockWebOsServer {
  MockWebOsServer._(this._server, this.certName);

  final HttpServer _server;
  final String certName;

  int get port => _server.port;

  String uuid = 'aaaaaaaa-bbbb-cccc-dddd-000000000001';
  MockPairing pairing = MockPairing.approve;
  Duration promptDelay = const Duration(milliseconds: 30);
  bool rejectSignedManifest = false;
  String issuedKey = '0123456789abcdef0123456789abcdef';
  final Set<String> validKeys = {};

  /// uri (without ssap://) → error string to return.
  final Map<String, String> errors = {};

  /// uris that never get a reply.
  final Set<String> silent = {};

  /// Override for getPointerInputSocket.socketPath.
  String? pointerSocketPath;

  final List<Map<String, Object?>> received = [];
  final List<String> pointerFrames = [];
  int prompts = 0;
  final List<WebSocket> _main = [];
  final List<WebSocket> _pointer = [];
  final Map<String, (WebSocket, String)> _subscriptions = {};

  static Future<MockWebOsServer> start({String cert = 'a', int port = 0}) async {
    final ctx = SecurityContext()
      ..useCertificateChain('test/fixtures/mock_tv_$cert.cert.pem')
      ..usePrivateKey('test/fixtures/mock_tv_$cert.key.pem');
    final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, port, ctx);
    final mock = MockWebOsServer._(server, cert);
    server.listen(mock._onRequest);
    return mock;
  }

  Iterable<Map<String, Object?>> ofType(String t) => received.where((m) => m['type'] == t);
  Iterable<String> get requestedUris => received.where((m) => m['type'] == 'request').map((m) => m['uri'] as String);
  int countUri(String uri) => requestedUris.where((u) => u == 'ssap://$uri').length;

  Future<void> _onRequest(HttpRequest req) async {
    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = 400;
      await req.response.close();
      return;
    }
    final ws = await WebSocketTransformer.upgrade(req);
    if (req.uri.path.startsWith('/resources/')) {
      _pointer.add(ws);
      ws.listen((f) => pointerFrames.add(f as String), onDone: () => _pointer.remove(ws));
      return;
    }
    _main.add(ws);
    var registered = false;
    ws.listen((frame) {
      final m = jsonDecode(frame as String) as Map<String, Object?>;
      received.add(m);
      final id = m['id'];
      final payload = (m['payload'] as Map<String, Object?>?) ?? const {};
      void reply(Map<String, Object?> msg) {
        if (ws.closeCode != null || !_main.contains(ws)) return; // client went away
        try {
          ws.add(jsonEncode({'id': id, ...msg}));
        } on StateError {
          // sink closed concurrently
        }
      }

      switch (m['type']) {
        case 'hello':
          // Real TV omits the id on the hello reply (physically observed).
          ws.add(
            jsonEncode({
              'type': 'hello',
              'payload': {
                'protocolVersion': 1,
                'deviceType': 'tv',
                'deviceOS': 'webOS',
                'deviceOSVersion': '4.1.0',
                'deviceOSReleaseVersion': '11.2.0',
                'deviceUUID': uuid,
                'pairingTypes': ['PIN', 'PROMPT', 'COMBINED'],
              },
            }),
          );
        case 'register':
          final manifest = payload['manifest'] as Map<String, Object?>;
          if (rejectSignedManifest && manifest.containsKey('signatures')) {
            reply({'type': 'error', 'error': '403 Pairing rejected: blacklisted certificate detected', 'payload': {}});
            return;
          }
          final key = payload['client-key'];
          if (key is String && validKeys.contains(key)) {
            registered = true;
            reply({
              'type': 'registered',
              'payload': {'client-key': key},
            });
            return;
          }
          prompts++;
          reply({
            'type': 'response',
            'payload': {'pairingType': 'PROMPT', 'returnValue': true},
          });
          Timer(promptDelay, () {
            switch (pairing) {
              case MockPairing.approve:
                validKeys.add(issuedKey);
                registered = true;
                reply({
                  'type': 'registered',
                  'payload': {'client-key': issuedKey},
                });
              case MockPairing.reject:
                reply({'type': 'error', 'error': '403 User denied access', 'payload': {}});
              case MockPairing.cancelError:
                reply({'type': 'error', 'error': '409 pairing cancelled', 'payload': {}});
              case MockPairing.silent:
                break;
            }
          });
        case 'request' || 'subscribe':
          final uri = (m['uri'] as String).replaceFirst('ssap://', '');
          if (m['type'] == 'subscribe') _subscriptions[uri] = (ws, id as String);
          if (silent.contains(uri)) return;
          if (!registered && uri != 'system/getSystemInfo') {
            reply({'type': 'error', 'error': '401 insufficient permissions', 'payload': {}});
            return;
          }
          final err = errors[uri];
          if (err != null) {
            reply({'type': 'error', 'error': err, 'payload': {}});
            return;
          }
          reply({
            'type': 'response',
            'payload': {'returnValue': true, ..._handle(uri)},
          });
        case 'unsubscribe':
          break;
      }
    }, onDone: () => _main.remove(ws));
  }

  Map<String, Object?> _handle(String uri) => switch (uri) {
    'system/getSystemInfo' => {
      'modelName': 'MOCK55',
      'features': {'3d': false},
    },
    'com.webos.service.update/getCurrentSWInformation' => {
      'product_name': 'webOSTV mock',
      'model_name': 'HE_DTV_MOCK',
      'major_ver': '33',
      'minor_ver': '22.65',
      'device_id': 'aa:bb:cc:dd:ee:01',
    },
    'audio/getVolume' => {
      'volumeStatus': {'volume': 12, 'muteStatus': false},
    },
    'tv/getExternalInputList' => {
      'devices': [
        {'id': 'HDMI_1', 'label': 'HDMI 1', 'appId': 'com.webos.app.hdmi1'},
        {'id': 'HDMI_2', 'label': 'HDMI 2', 'appId': 'com.webos.app.hdmi2'},
        {'bogus': true},
      ],
    },
    'com.webos.applicationManager/getForegroundAppInfo' => {'appId': 'com.webos.app.hdmi1'},
    'com.webos.applicationManager/listLaunchPoints' => {
      'launchPoints': [
        {'id': 'netflix', 'title': 'Netflix'},
        {'id': 'youtube.leanback.v4', 'title': 'YouTube'},
      ],
    },
    'com.webos.service.connectionmanager/getinfo' => {
      'wiredInfo': {'macAddress': 'aa:bb:cc:dd:ee:01'},
      'wifiInfo': {'macAddress': 'AA-BB-CC-DD-EE-02'},
    },
    'com.webos.service.tvpower/power/getPowerState' => {'state': 'Active'},
    'api/getServiceList' => {
      'services': [
        {'name': 'audio', 'version': 1},
        {'name': 'tv', 'version': 1},
      ],
    },
    'com.webos.service.networkinput/getPointerInputSocket' => {
      'socketPath': pointerSocketPath ?? 'wss://127.0.0.1:$port/resources/abc123/netinput.pointer.sock',
    },
    _ => {},
  };

  /// Pushes a subscription update (as the TV does on volume change).
  void push(String uri, Map<String, Object?> payload) {
    final s = _subscriptions[uri];
    if (s == null) throw StateError('no subscription for $uri');
    s.$1.add(
      jsonEncode({
        'type': 'response',
        'id': s.$2,
        'payload': {'returnValue': true, ...payload},
      }),
    );
  }

  void injectRaw(Object frame) {
    for (final ws in _main) {
      ws.add(frame);
    }
  }

  Future<void> dropAll() async {
    final all = [..._main, ..._pointer];
    _main.clear();
    _pointer.clear();
    _subscriptions.clear();
    for (final ws in all) {
      await ws.close(WebSocketStatus.goingAway);
    }
  }

  Future<void> close() async {
    await dropAll();
    await _server.close(force: true);
  }
}
