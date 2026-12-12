/// Deterministic mock Samsung Tizen TV for tests (loopback only).
///
/// Serves the REST device info and the remote-control channel over plain
/// ws (2016–2017 role) and over TLS wss with a test-time certificate (2018+
/// role). Behaviour is scripted per test and modelled on the reference
/// implementations cited in PROTOCOL-NOTES.md; it is NOT evidence of real
/// device behaviour.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'test_certs.dart';

enum MockPrompt { approve, deny, silent, channelTimeOut }

class MockSamsungTv {
  MockSamsungTv._(this._plain, this._secure, this.secureCert);

  final HttpServer _plain;
  HttpServer _secure;
  TestCert secureCert;

  int get plainPort => _plain.port;
  int get securePort => _secure.port;

  // ---- REST ----
  String duid = 'uuid:be9554b9-c9fb-41f4-8920-22da015376a4';
  bool tokenAuth = true;
  String modelName = 'UE43LS003';
  String modelCode = '18_KANTM2_UHD';
  String? powerState = 'on';
  String? wifiMac = 'aa:bb:cc:dd:ee:01';
  bool frameTv = false;
  bool restEnabled = true;

  /// Overrides the REST body verbatim when non-null.
  String? restBodyOverride;
  int restHits = 0;

  // ---- channel ----
  MockPrompt prompt = MockPrompt.approve;
  Duration promptDelay = const Duration(milliseconds: 20);
  String issuedToken = '11223344';
  final Set<String> validTokens = {};
  bool plainApproved = false;

  /// When set, a valid token is answered with this new token (rotation).
  String? rotateTokenTo;

  /// Events sent before the handshake reply (e.g. ignorable startup events).
  List<String> preConnectEvents = const [];

  /// Refuse the WebSocket upgrade with HTTP 403.
  bool refuseUpgrade = false;

  /// Reply to ed.installedApp.get.
  bool answerAppList = true;
  List<Map<String, Object?>> apps = [
    {'appId': '111299001912', 'app_type': 2, 'icon': '/opt/share/x.png', 'is_lock': 0, 'name': 'YouTube'},
    {'appId': 'org.tizen.browser', 'app_type': 4, 'icon': '/opt/share/y.png', 'is_lock': 0, 'name': 'Internet'},
  ];

  int prompts = 0;
  int secureUpgrades = 0;
  int plainUpgrades = 0;
  int secureRequests = 0;

  /// Query parameters of every channel upgrade (secure and plain).
  final List<Map<String, String>> upgradeQueries = [];
  final List<Map<String, Object?>> received = [];
  final List<WebSocket> _sessions = [];

  static Future<MockSamsungTv> start(TestCert cert, {int securePort = 0}) async {
    final plain = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final secure = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, securePort, cert.context());
    final m = MockSamsungTv._(plain, secure, cert);
    plain.listen((r) => m._onRequest(r, secure: false));
    secure.listen((r) => m._onRequest(r, secure: true));
    return m;
  }

  /// Rebinds the TLS port (same number) with another certificate.
  Future<void> swapSecureCert(TestCert cert) async {
    final port = _secure.port;
    await _secure.close(force: true);
    _secure = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, port, cert.context());
    secureCert = cert;
    _secure.listen((r) => _onRequest(r, secure: true));
  }

  Iterable<Map<String, Object?>> get remoteParams => received
      .where((m) => m['method'] == 'ms.remote.control')
      .map((m) => (m['params'] as Map).cast<String, Object?>());

  List<String> get keys => [
    for (final p in remoteParams)
      if (p['TypeOfRemote'] == 'SendRemoteKey') p['DataOfCmd'] as String,
  ];

  Iterable<Map<String, Object?>> get emits =>
      received.where((m) => m['method'] == 'ms.channel.emit').map((m) => (m['params'] as Map).cast<String, Object?>());

  int get sessionCount => _sessions.length;

  Map<String, Object?> deviceInfoJson() => {
    'id': duid,
    'name': '[TV] Mock',
    'type': 'Samsung SmartTV',
    'version': '2.0.25',
    'uri': 'https://192.0.2.1:8002/api/v2/',
    'device': {
      'type': 'Samsung SmartTV',
      'duid': duid,
      'id': duid,
      'name': '[TV] Mock',
      'modelName': modelName,
      'model': modelCode,
      'OS': 'Tizen',
      'TokenAuthSupport': tokenAuth ? 'true' : 'false',
      'FrameTVSupport': frameTv ? 'true' : 'false',
      'PowerState': ?powerState,
      'wifiMac': ?wifiMac,
      'networkType': 'wired',
    },
  };

  Future<void> _onRequest(HttpRequest req, {required bool secure}) async {
    if (secure) secureRequests++;
    if (!secure && req.method == 'GET' && req.uri.path == '/api/v2/') {
      restHits++;
      if (!restEnabled) {
        req.response.statusCode = 404;
        await req.response.close();
        return;
      }
      req.response.headers.contentType = ContentType.json;
      req.response.write(restBodyOverride ?? jsonEncode(deviceInfoJson()));
      await req.response.close();
      return;
    }
    if (req.uri.path != '/api/v2/channels/samsung.remote.control' || !WebSocketTransformer.isUpgradeRequest(req)) {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    upgradeQueries.add(Map.of(req.uri.queryParameters));
    if (refuseUpgrade) {
      req.response.statusCode = 403;
      await req.response.close();
      return;
    }
    secure ? secureUpgrades++ : plainUpgrades++;
    final ws = await WebSocketTransformer.upgrade(req);
    _sessions.add(ws);
    ws.listen((f) => _onFrame(ws, f), onDone: () => _sessions.remove(ws), onError: (Object _) => _sessions.remove(ws));
    for (final e in preConnectEvents) {
      _send(ws, {'event': e, 'data': <String, Object?>{}});
    }
    final token = req.uri.queryParameters['token'];
    final known = secure ? (token != null && validTokens.contains(token)) : plainApproved;
    if (known) {
      _send(ws, _connectEvent(secure ? (rotateTokenTo ?? token) : null));
      if (secure && rotateTokenTo != null) validTokens.add(rotateTokenTo!);
      return;
    }
    prompts++;
    Future<void>.delayed(promptDelay, () {
      if (!_sessions.contains(ws)) return;
      switch (prompt) {
        case MockPrompt.approve:
          if (secure) {
            validTokens.add(issuedToken);
          } else {
            plainApproved = true;
          }
          _send(ws, _connectEvent(secure ? issuedToken : null));
        case MockPrompt.deny:
          _send(ws, {'event': 'ms.channel.unauthorized'});
        case MockPrompt.channelTimeOut:
          _send(ws, {'event': 'ms.channel.timeOut'});
        case MockPrompt.silent:
          break;
      }
    });
  }

  Map<String, Object?> _connectEvent(String? token) => {
    'event': 'ms.channel.connect',
    'data': {'id': 'client-1', 'clients': <Object?>[], 'token': ?token},
  };

  void _onFrame(WebSocket ws, Object? f) {
    final m = jsonDecode(f as String) as Map<String, Object?>;
    received.add(m);
    final params = m['params'];
    if (m['method'] == 'ms.channel.emit' &&
        params is Map &&
        params['event'] == 'ed.installedApp.get' &&
        answerAppList) {
      _send(ws, {
        'event': 'ed.installedApp.get',
        'from': 'host',
        'data': {'data': apps},
      });
    }
  }

  void _send(WebSocket ws, Map<String, Object?> msg) => sendRaw(jsonEncode(msg), to: ws);

  /// Sends a raw frame to every open session (or [to]).
  void sendRaw(Object frame, {WebSocket? to}) {
    for (final ws in to == null ? List.of(_sessions) : [to]) {
      try {
        ws.add(frame);
      } on Object {
        // closed concurrently
      }
    }
  }

  void sendEvent(String event, [Map<String, Object?>? data]) => sendRaw(jsonEncode({'event': event, 'data': ?data}));

  /// Drops every channel session (simulates the TV going away).
  Future<void> dropSessions() async {
    for (final ws in List.of(_sessions)) {
      await ws.close();
    }
    _sessions.clear();
  }

  Future<void> close() async {
    await dropSessions();
    await _plain.close(force: true);
    await _secure.close(force: true);
  }
}
