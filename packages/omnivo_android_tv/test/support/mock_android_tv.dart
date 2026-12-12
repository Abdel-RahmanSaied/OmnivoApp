/// Loopback mock of an Android TV "Android TV Remote Service" (pairing port
/// + remote port), for deterministic tests. Certificates are generated at
/// test time (see [TestIdentities]); no private key is committed.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:omnivo_android_tv/omnivo_android_tv.dart';
import 'package:pointycastle/digests/sha256.dart';

/// Lazily generated, process-wide test identities (RSA keygen once).
abstract final class TestIdentities {
  static final TlsIdentity client = generateSelfSignedIdentity();
  static final TlsIdentity server = generateSelfSignedIdentity(
    commonName: 'atvremote/mock/mock/Mock Google TV/aa:bb:cc:dd:ee:01',
  );

  /// A different TV (different key, different MAC) for trust tests.
  static final TlsIdentity otherServer = generateSelfSignedIdentity(
    commonName: 'atvremote/other/other/Other TV/aa:bb:cc:dd:ee:02',
  );
  static final TlsIdentity otherClient = generateSelfSignedIdentity();
}

const allFeatures = 1 | 2 | 4 | 32 | 64 | 512; // ping key ime power volume app_link

final class MockAndroidTv {
  MockAndroidTv._(this.serverIdentity, this.remoteIdentity, this.trustedClients);

  final TlsIdentity serverIdentity;

  /// Certificate on the remote port (same as [serverIdentity] by default).
  final TlsIdentity remoteIdentity;
  final List<TlsIdentity> trustedClients;
  late final SecureServerSocket _pairServer;
  late final SecureServerSocket _remoteServer;
  final List<SecureSocket> _sockets = [];

  int get pairingPort => _pairServer.port;
  int get remotePort => _remoteServer.port;

  // ---- behaviour knobs
  int features = allFeatures;
  bool sendStart = true;
  bool started = true;
  int volumeLevel = 7;

  /// When true the TV answers volume keys with an unchanged level push.
  bool volumeStuck = false;
  int volumeMax = 15;
  bool muted = false;
  String currentApp = 'com.google.android.youtube.tv';

  /// When false the mock does not push state after key presses.
  bool reactToKeys = true;

  /// Fixed 2-byte nonce for deterministic codes; random when null.
  List<int>? fixedNonce;

  /// Reply STATUS_BAD_SECRET to any secret.
  bool rejectSecret = false;

  // ---- observations
  final Set<String> pairedClients = {};
  final List<String> clientNames = [];
  String? lastCode;
  int secretsReceived = 0;
  int pairingConnections = 0;
  int remoteConnections = 0;
  final List<int> keys = [];
  final List<String> appLinks = [];
  final List<String> texts = [];
  final List<int> pingResponses = [];
  final List<int> clientConfigureFeatures = [];
  final List<SecureSocket> _remoteSessions = [];

  static Future<MockAndroidTv> start({
    TlsIdentity? server,
    TlsIdentity? remoteServer,
    List<TlsIdentity>? trustedClients,
    bool rejectRemoteAtTls = false,
  }) async {
    final id = server ?? TestIdentities.server;
    final tv = MockAndroidTv._(id, remoteServer ?? id, trustedClients ?? [TestIdentities.client]);
    SecurityContext ctx({required bool trust, required TlsIdentity identity}) {
      final c = SecurityContext(withTrustedRoots: false)
        ..useCertificateChainBytes(identity.certificatePem.codeUnits)
        ..usePrivateKeyBytes(identity.privateKeyPem.codeUnits);
      if (trust) {
        for (final id in tv.trustedClients) {
          c.setTrustedCertificatesBytes(id.certificatePem.codeUnits);
        }
      }
      return c;
    }

    tv._pairServer = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      ctx(trust: true, identity: tv.serverIdentity),
      requestClientCertificate: true,
    );
    tv._remoteServer = await SecureServerSocket.bind(
      InternetAddress.loopbackIPv4,
      0,
      ctx(trust: !rejectRemoteAtTls, identity: tv.remoteIdentity),
      requestClientCertificate: true,
    );
    tv._pairServer.listen(tv._onPairing, onError: (Object _) {});
    tv._remoteServer.listen(tv._onRemote, onError: (Object _) {});
    return tv;
  }

  static String _sha(List<int> der) => sha256Hex(der);

  // ------------------------------------------------------------ pairing --

  void _onPairing(SecureSocket s) {
    pairingConnections++;
    _sockets.add(s);
    s.done.then<void>((_) {}, onError: (Object _) {});
    final framer = MessageFramer();
    final peer = s.peerCertificate;
    s.listen(
      (chunk) {
        for (final body in framer.add(chunk)) {
          final m = ProtoMessage.decode(body);
          _handlePolo(s, m, peer);
        }
      },
      onError: (Object _) {},
      cancelOnError: true,
    );
  }

  void _sendPolo(SecureSocket s, void Function(ProtoWriter w) body, {int status = 200}) {
    final w = ProtoWriter()
      ..varint(1, 2)
      ..varint(2, status);
    body(w);
    s.add(MessageFramer.frame(w.toBytes()));
  }

  Uint8List? _expectedSecret;

  void _handlePolo(SecureSocket s, ProtoMessage m, X509Certificate? peer) {
    if (m.has(10)) {
      clientNames.add(m.message(10)!.string(2) ?? '');
      _sendPolo(s, (w) => w.message(11, ProtoWriter()..string(1, 'Mock Google TV')));
    } else if (m.has(20)) {
      _sendPolo(
        s,
        (w) => w.message(
          20,
          ProtoWriter()
            ..message(
              1,
              ProtoWriter()
                ..varint(1, 3)
                ..varint(2, 6),
            )
            ..varint(3, 1),
        ),
      );
    } else if (m.has(30)) {
      // Compute the code exactly as the TV would and "show" it.
      final client = parseCertificate(peer!.der);
      final server = parseCertificatePem(serverIdentity.certificatePem);
      final nonce = fixedNonce ?? [DateTime.now().microsecond & 0xff, DateTime.now().millisecond & 0xff];
      final d = SHA256Digest();
      for (final p in [
        unsignedBytes(client.modulus),
        unsignedBytes(client.exponent),
        unsignedBytes(server.modulus),
        unsignedBytes(server.exponent),
        nonce,
      ]) {
        d.update(Uint8List.fromList(p), 0, p.length);
      }
      final out = Uint8List(32);
      d.doFinal(out, 0);
      _expectedSecret = out;
      String h(int b) => b.toRadixString(16).padLeft(2, '0').toUpperCase();
      lastCode = '${h(out[0])}${h(nonce[0])}${h(nonce[1])}';
      _sendPolo(s, (w) => w.message(31, ProtoWriter()));
    } else if (m.has(40)) {
      secretsReceived++;
      final got = m.message(40)!.bytes(1);
      final ok = !rejectSecret && got != null && _eq(got, _expectedSecret!);
      if (ok) {
        pairedClients.add(_sha(peer!.der));
        _sendPolo(s, (w) => w.message(41, ProtoWriter()..bytes(1, got)));
      } else {
        _sendPolo(s, (w) {}, status: 402);
      }
    }
  }

  static bool _eq(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  // ------------------------------------------------------------- remote --

  void _onRemote(SecureSocket s) {
    remoteConnections++;
    _sockets.add(s);
    s.done.then<void>((_) {}, onError: (Object _) {});
    final peer = s.peerCertificate;
    if (peer == null || !pairedClients.contains(_sha(peer.der))) {
      s.destroy(); // TLS 1.3-style silent rejection after the handshake
      return;
    }
    _remoteSessions.add(s);
    final framer = MessageFramer();
    s.listen(
      (chunk) {
        for (final body in framer.add(chunk)) {
          _handleRemote(s, ProtoMessage.decode(body));
        }
      },
      onError: (Object _) {},
      onDone: () => _remoteSessions.remove(s),
      cancelOnError: true,
    );
    _sendRm(
      s,
      1,
      ProtoWriter()
        ..varint(1, features)
        ..message(
          2,
          ProtoWriter()
            ..string(1, 'Mock Model')
            ..string(2, 'Omnivo Test')
            ..string(6, '6.0.0'),
        ),
    );
  }

  void _sendRm(SecureSocket s, int field, ProtoWriter body) {
    try {
      s.add(MessageFramer.frame((ProtoWriter()..message(field, body)).toBytes()));
    } on Object {
      // closed
    }
  }

  void _pushVolume(SecureSocket s) => _sendRm(
    s,
    50,
    ProtoWriter()
      ..string(3, 'mock')
      ..varint(6, volumeMax)
      ..varint(7, volumeLevel)
      ..boolean(8, muted),
  );

  void _pushStart(SecureSocket s) => _sendRm(s, 40, ProtoWriter()..boolean(1, started));

  void _handleRemote(SecureSocket s, ProtoMessage m) {
    if (m.has(1)) {
      clientConfigureFeatures.add(m.message(1)!.int32(1));
      _sendRm(s, 2, ProtoWriter()..varint(1, 1));
    } else if (m.has(2)) {
      if (!sendStart) return;
      _pushStart(s);
      if (features & 64 != 0) _pushVolume(s);
      _sendRm(
        s,
        20,
        ProtoWriter()
          ..message(
            1,
            ProtoWriter()
              ..varint(1, 3)
              ..string(12, currentApp),
          )
          ..message(2, ProtoWriter()..varint(1, 9)),
      );
    } else if (m.has(9)) {
      pingResponses.add(m.message(9)!.int32(1));
    } else if (m.has(10)) {
      final k = m.message(10)!;
      final code = k.int32(1);
      keys.add(code);
      if (!reactToKeys) return;
      switch (code) {
        case 24:
          if (volumeLevel < volumeMax && !volumeStuck) volumeLevel++;
          _pushVolume(s);
        case 25:
          if (volumeLevel > 0) volumeLevel--;
          _pushVolume(s);
        case 164:
          muted = !muted;
          _pushVolume(s);
        case 26:
          started = !started;
          _pushStart(s);
      }
    } else if (m.has(21)) {
      final e = m.message(21)!.repeatedMessages(3);
      texts.add(e.isEmpty ? '' : (e.first.message(2)?.string(3) ?? ''));
    } else if (m.has(90)) {
      appLinks.add(m.message(90)!.string(1) ?? '');
    }
  }

  // ----------------------------------------------------------- controls --

  /// Sends a keepalive ping to every remote session.
  void ping(int val1) {
    for (final s in List.of(_remoteSessions)) {
      _sendRm(
        s,
        8,
        ProtoWriter()
          ..varint(1, val1)
          ..varint(2, 1),
      );
    }
  }

  /// Writes raw bytes (no framing added) to every remote session.
  void sendRawToRemote(List<int> bytes) {
    for (final s in List.of(_remoteSessions)) {
      s.add(bytes);
    }
  }

  void pushVolumeToAll() {
    for (final s in List.of(_remoteSessions)) {
      _pushVolume(s);
    }
  }

  int get openRemoteSessions => _remoteSessions.length;

  /// Drops every connection (simulates the TV going away).
  void dropAll() {
    for (final s in List.of(_sockets)) {
      s.destroy();
    }
    _remoteSessions.clear();
  }

  Future<void> close() async {
    dropAll();
    await _pairServer.close();
    await _remoteServer.close();
  }
}
