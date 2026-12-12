/// Android TV / Google TV Remote Protocol v2 implementation of the Omnivo
/// core. See PROTOCOL-NOTES.md for sources and the message flow.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';

import 'channel.dart';
import 'credentials.dart';
import 'keys.dart';
import 'messages.dart';
import 'pairing_secret.dart';
import 'polo_session.dart';
import 'protobuf.dart';
import 'transport.dart';
import 'x509.dart';

final class AndroidTvAdapter implements DeviceAdapter {
  AndroidTvAdapter({
    required CredentialStore credentials,
    DiagnosticLog? log,
    this.remotePort = 6466,
    this.pairingPort = 6467,
    AtvSocketFactory? socketFactory,
    MdnsBrowser? mdns,
    IdentityGenerator? identityGenerator,
    this.hostLookup,
    DateTime Function()? clock,
    this.clientName = 'Omnivo',
    this.connectTimeout = const Duration(seconds: 5),
    this.handshakeTimeout = const Duration(seconds: 8),
    this.pairingStepTimeout = const Duration(seconds: 10),
    this.pinEntryTimeout = const Duration(minutes: 2),
    this.idleTimeout = const Duration(seconds: 16),
    this.stateConfirmTimeout = const Duration(milliseconds: 1200),
    this.maxPinAttempts = 3,
    this.maxMalformedMessages = 5,
  }) : credentials = AndroidTvCredentials(credentials, generator: identityGenerator),
       log = log ?? DiagnosticLog(),
       socketFactory = socketFactory ?? IoAtvSocket.connect,
       mdns = mdns ?? MulticastDnsBrowser(),
       clock = clock ?? DateTime.now;

  static const id = 'android-tv';
  static const mdnsServiceType = '_androidtvremote2._tcp';
  static const manualPrefix = 'host-';

  final AndroidTvCredentials credentials;
  final DiagnosticLog log;

  /// Remote-control port (mDNS SRV port when discovered; 6466 by default).
  final int remotePort;

  /// Pairing (polo) port. Not advertised over mDNS; 6467 per the reference.
  final int pairingPort;
  final AtvSocketFactory socketFactory;
  final MdnsBrowser mdns;
  final HostLookup? hostLookup;
  final DateTime Function() clock;

  /// Shown on the TV while pairing.
  final String clientName;
  final Duration connectTimeout;

  /// Remote handshake (configure → set_active → start) deadline.
  final Duration handshakeTimeout;

  /// Per-step pairing deadline (the TV answers each step itself; reference: 10 s).
  final Duration pairingStepTimeout;

  /// How long the user has to type the code shown on the TV.
  final Duration pinEntryTimeout;

  /// The TV pings every ~5 s; no inbound message for this long closes the
  /// session (reference: 16 s, i.e. ~3 missed pings).
  final Duration idleTimeout;

  /// How long a command waits for the TV to push the resulting state before
  /// reporting delivery as `sent` instead of `confirmed`.
  final Duration stateConfirmTimeout;

  /// Bounded re-prompts for a code that fails the local check byte.
  final int maxPinAttempts;
  final int maxMalformedMessages;

  @override
  String get adapterId => id;

  @override
  String get displayName => 'Android TV / Google TV';

  @override
  List<DeviceDiscoveryProvider> get discoveryProviders => [AndroidTvMdnsDiscoveryProvider(this)];

  // ------------------------------------------------------------ identity --

  /// Stable id for a MAC (from mDNS `bt` TXT or the certificate CN). The MAC
  /// itself is hashed so ids, logs and storage keys never contain it.
  static String localIdForMac(String mac) =>
      'mac-${sha256Hex('omnivo.android-tv.mac:$mac'.codeUnits).substring(0, 24)}';

  /// Fallback id when the certificate carries no MAC.
  static String localIdForCertificate(Uint8List der) => 'cert-${sha256Hex(der).substring(0, 24)}';

  /// Last-resort id for an mDNS record without `bt` (cannot be matched with
  /// a probe result; see PROTOCOL-NOTES.md).
  static String localIdForServiceName(String name) =>
      'mdns-${sha256Hex('omnivo.android-tv.mdns:$name'.codeUnits).substring(0, 24)}';

  /// IP-independent id derived from the TV's TLS certificate: the MAC in the
  /// subject CN when present (same id as mDNS discovery), else the cert hash.
  static String? localIdFromCertificate(Uint8List der) {
    try {
      final mac = parseAndroidTvSubject(parseCertificate(der)).mac;
      return mac != null ? localIdForMac(mac) : localIdForCertificate(der);
    } on FormatException {
      return null;
    }
  }

  @override
  DeviceDescriptor? descriptorForManualHost(String input) {
    final host = normalizeManualHost(input);
    if (host == null) return null;
    return DeviceDescriptor(
      id: DeviceId(id, '$manualPrefix$host'),
      adapterId: id,
      type: DeviceType.tv,
      name: 'Android TV ($host)',
      transport: ConnectionTransport(kind: TransportKind.lan, host: host, port: remotePort),
    );
  }

  /// Unauthenticated identification: TLS handshake to the pairing port
  /// presenting NO client certificate and sending no application data. The
  /// server certificate is observed in the verification callback and the
  /// handshake is then refused by us, so no session is ever established.
  @override
  Future<DeviceDescriptor?> probeHost(
    String input, {
    Duration timeout = const Duration(seconds: 4),
    CancellationToken? cancel,
  }) async {
    try {
      final dest = await resolveLocalDestination(input, lookup: hostLookup, timeout: timeout);
      if (!dest.allowed || (cancel?.isCancelled ?? false)) return null;
      final trust = AtvTlsTrust(address: dest.address!, port: pairingPort, observeOnly: true);
      final attempt = socketFactory(AtvEndpoint(trust: trust, timeout: timeout));
      unawaited(attempt.then((s) => s.close(), onError: (Object _) {}));
      await raceCancel(attempt.then((_) {}, onError: (Object _) {}), cancel, timeout);
      final der = trust.observedDer;
      if (der == null || (cancel?.isCancelled ?? false)) return null;
      final info = parseCertificate(der);
      final cn = (info.commonName ?? '').toLowerCase();
      if (!cn.contains('atvremote') && info.dnQualifier == null) return null;
      final subject = parseAndroidTvSubject(info);
      final localId = localIdFromCertificate(der)!;
      log.info('android-tv', 'Probe: Android TV remote service found at ${dest.host}');
      return DeviceDescriptor(
        id: DeviceId(id, localId),
        adapterId: id,
        type: DeviceType.tv,
        name: _cleanName(subject.name) ?? 'Android TV',
        transport: ConnectionTransport(kind: TransportKind.lan, host: dest.host, port: remotePort),
      );
    } on Object {
      return null;
    }
  }

  @override
  AndroidTvConnection createConnection(DeviceDescriptor device) {
    if (device.adapterId != id) throw ArgumentError('Not an Android TV device: ${device.id}');
    return AndroidTvConnection._(this, device);
  }
}

String? _cleanName(String? raw) {
  if (raw == null) return null;
  final s = raw.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '').trim();
  if (s.isEmpty) return null;
  return s.length > 64 ? s.substring(0, 64) : s;
}

/// Completes when [f] completes, [cancel] fires, or [timeout] elapses
/// (whichever first). Never throws for cancel/timeout.
Future<void> raceCancel(Future<void> f, CancellationToken? cancel, Duration timeout) =>
    Future.any([f, Future<void>.delayed(timeout), if (cancel != null) cancel.whenCancelled]);

/// mDNS / DNS-SD discovery of `_androidtvremote2._tcp`.
final class AndroidTvMdnsDiscoveryProvider implements DeviceDiscoveryProvider {
  AndroidTvMdnsDiscoveryProvider(this._adapter);
  final AndroidTvAdapter _adapter;

  @override
  String get id => 'mdns';

  /// Pure mapping from one mDNS record to a descriptor (null when refused).
  DeviceDescriptor? descriptorFor(MdnsService s) {
    if (s.serviceType != AndroidTvAdapter.mdnsServiceType) return null;
    if (!isLocalAddress(s.address)) return null;
    if (s.port <= 0 || s.port > 65535) return null;
    final name = _cleanName(s.instanceName);
    if (name == null) return null;
    final mac = normalizeMac(s.txt['bt']);
    return DeviceDescriptor(
      id: DeviceId(
        AndroidTvAdapter.id,
        mac != null ? AndroidTvAdapter.localIdForMac(mac) : AndroidTvAdapter.localIdForServiceName(name),
      ),
      adapterId: AndroidTvAdapter.id,
      type: DeviceType.tv,
      name: name,
      transport: ConnectionTransport(kind: TransportKind.lan, host: s.address.address, port: s.port),
    );
  }

  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    final seen = <DeviceId>{};
    await for (final s in _adapter.mdns.browse(
      AndroidTvAdapter.mdnsServiceType,
      timeout: timeout,
      cancel: cancel,
      onError: onError,
    )) {
      if (cancel?.isCancelled ?? false) return;
      final d = descriptorFor(s);
      if (d == null || !seen.add(d.id)) continue;
      _adapter.log.info('discovery', 'mDNS: Android TV at ${s.address.address}');
      yield DiscoveredDevice(descriptor: d, source: id, seenAt: _adapter.clock());
    }
  }
}

// ======================================================================
// Connection
// ======================================================================

final class _StateWaiter {
  _StateWaiter(this.test);
  final bool Function(RemoteInbound m) test;
  final Completer<bool> done = Completer();
}

final class AndroidTvConnection implements DeviceConnection, PairingProvider {
  AndroidTvConnection._(this._adapter, this.device);

  final AndroidTvAdapter _adapter;
  @override
  final DeviceDescriptor device;

  final _events = StreamController<DeviceEvent>.broadcast(sync: true);
  DeviceState _state = const DeviceState();
  CapabilitySet _caps = CapabilitySet();
  bool _disposed = false;
  Future<void>? _connecting;
  Future<PairingStatus>? _pairingFuture;

  /// Remote (6466) session, when paired and connected.
  MessageChannel? _remote;

  /// Pairing (6467) session, when connected but not paired.
  MessageChannel? _pairChan;
  PoloReader? _polo;
  AtvTlsTrust? _pairTrust;
  InternetAddress? _address;
  Timer? _idle;

  int _features = 0;
  int? _volumeMax;
  int _imeCounter = 0;
  int _fieldCounter = 0;
  bool _hasImeCounter = false;
  bool _hasFieldCounter = false;
  final List<_StateWaiter> _waiters = [];

  /// Keepalive pings answered in this session (diagnostics/tests).
  int pingsAnswered = 0;

  /// Session generation, bumped on every teardown (see LG adapter).
  int _session = 0;
  bool _isStale(int gen) => gen != _session || _disposed;

  DiagnosticLog get _log => _adapter.log;
  String get _host => device.transport.host!;
  String get _localId => device.id.localId;
  int get _remotePort => device.transport.port ?? _adapter.remotePort;

  /// Feature bits both sides enabled (RemoteConfigure.code1), once connected.
  int get negotiatedFeatures => _features;

  @override
  DeviceState get state => _state;
  @override
  CapabilitySet get capabilities => _caps;
  @override
  Stream<DeviceEvent> get events => _events.stream;
  @override
  PairingProvider get pairing => this;
  @override
  PairingStatus get pairingStatus => _state.pairing;
  @override
  Set<PairingMethod> get methods => const {PairingMethod.certificate, PairingMethod.pin};

  // ---------------------------------------------------------------- state --

  void _emit(DeviceEvent e) {
    if (!_events.isClosed) _events.add(e);
  }

  void _set(DeviceState s) {
    _state = s;
    _emit(StateChanged(s));
  }

  void _setCaps(CapabilitySet c) {
    _caps = c;
    _emit(CapabilitiesChanged(c));
  }

  void _setConnection(ConnectionStatus s, [DeviceError? error]) {
    _set(
      _state.copyWith(connection: s, lastError: error, clearError: error == null && s == ConnectionStatus.connected),
    );
    _emit(ConnectionChanged(s, error));
  }

  void _setPairing(PairingStatus s, [DeviceError? error]) {
    _set(_state.copyWith(pairing: s, lastError: error));
    _emit(PairingChanged(s, error));
  }

  // ------------------------------------------------------------ lifecycle --

  @override
  Future<void> connect({CancellationToken? cancel}) {
    if (_disposed) throw StateError('Connection disposed');
    if (_state.connection == ConnectionStatus.connected) return Future.value();
    return _connecting ??= _connect(cancel).whenComplete(() => _connecting = null);
  }

  Future<void> _fail(int gen, DeviceError e) async {
    if (_isStale(gen)) return;
    _log.warning('android-tv', 'Connect failed: $e');
    await _closeChannels();
    _setConnection(ConnectionStatus.failed, e);
  }

  /// Validates the destination (local-only) and caches the address.
  Future<InternetAddress> _resolve() async {
    final dest = await resolveLocalDestination(_host, lookup: _adapter.hostLookup, timeout: _adapter.connectTimeout);
    if (!dest.allowed) throw AtvException(dest.error ?? const InvalidInputFailure('Destination not allowed'));
    return _address = dest.address!;
  }

  Future<T> _cancellable<T>(Future<T> f, CancellationToken? cancel, {void Function(T v)? orphan}) {
    if (cancel == null) return f;
    if (cancel.isCancelled) {
      f.then((v) => orphan?.call(v), onError: (Object _) {});
      throw const AtvException(CancelledFailure());
    }
    final c = Completer<T>();
    f.then(
      (v) => c.isCompleted ? orphan?.call(v) : c.complete(v),
      onError: (Object e, StackTrace st) {
        if (!c.isCompleted) c.completeError(e, st);
      },
    );
    cancel.whenCancelled.then((_) {
      if (!c.isCompleted) c.completeError(const AtvException(CancelledFailure()));
    });
    return c.future;
  }

  Future<void> _connect(CancellationToken? cancel) async {
    final gen = _session;
    _setConnection(ConnectionStatus.connecting);
    try {
      final address = await _resolve();
      if (_isStale(gen)) return;
      if (cancel?.isCancelled ?? false) throw const AtvException(CancelledFailure());
      final identity = await _identity();
      final record = await _adapter.credentials.loadDevice(_localId);
      if (_isStale(gen)) return;
      if (record == null) {
        await _openPairingChannel(gen, address, identity, null, cancel);
        if (_isStale(gen)) return;
        _setCaps(CapabilitySet());
        _setConnection(ConnectionStatus.connected);
        if (_state.pairing != PairingStatus.unpaired) _setPairing(PairingStatus.unpaired);
        _log.info('android-tv', 'Connected to pairing service (not paired). Capabilities unknown until pairing.');
        return;
      }
      await _openRemote(gen, address, identity, record, cancel: cancel);
    } on AtvException catch (e) {
      await _fail(gen, e.error);
    } on Object catch (e) {
      // e.g. secure storage failure: never leave the state at `connecting`.
      await _fail(gen, ConnectionFailure('Connect aborted (${e.runtimeType})'));
    }
  }

  Future<TlsIdentity> _identity() async {
    try {
      return await _adapter.credentials.ensureClientIdentity();
    } on AtvException {
      rethrow;
    } on Object catch (e) {
      throw AtvException(ProtocolFailure('Could not create the client certificate (${e.runtimeType})'));
    }
  }

  /// Checks that the certificate belongs to the device this descriptor
  /// names (mac-/cert- ids). Manual/mDNS-name ids cannot be checked here.
  void _checkIdentity(Uint8List? der) {
    if (der == null) throw const AtvException(TrustFailure('TV presented no certificate'));
    final local = _localId;
    if (!local.startsWith('mac-') && !local.startsWith('cert-')) return;
    final actual = AndroidTvAdapter.localIdFromCertificate(der);
    if (actual == null) throw const AtvException(ProtocolFailure('TV certificate is not a usable RSA certificate'));
    if (actual != local) throw const AtvException(TrustFailure('A different device now answers at this address'));
  }

  Future<void> _openPairingChannel(
    int gen,
    InternetAddress address,
    TlsIdentity identity,
    String? pin,
    CancellationToken? cancel,
  ) async {
    final trust = AtvTlsTrust(address: address, port: _adapter.pairingPort, pinnedSha256: pin);
    final socket = await _cancellable(
      _adapter.socketFactory(AtvEndpoint(trust: trust, timeout: _adapter.connectTimeout, clientIdentity: identity)),
      cancel,
      orphan: (s) => s.close(),
    );
    if (_isStale(gen)) {
      await socket.close();
      throw const AtvException(CancelledFailure());
    }
    final chan = MessageChannel(socket, maxMalformed: _adapter.maxMalformedMessages);
    try {
      _checkIdentity(trust.observedDer);
    } on AtvException {
      await chan.close();
      rethrow;
    }
    _pairChan = chan;
    _pairTrust = trust;
    _polo = PoloReader(chan);
    chan.done.then((reason) => _onChannelClosed(chan, reason));
  }

  Future<void> _openRemote(
    int gen,
    InternetAddress address,
    TlsIdentity identity,
    AndroidTvDeviceRecord record, {
    CancellationToken? cancel,
  }) async {
    if (_state.connection != ConnectionStatus.connecting) _setConnection(ConnectionStatus.connecting);
    // The remote port must present the certificate pinned at pairing (the one
    // whose key the pairing secret authenticated). No TOFU on 6466.
    final trust = AtvTlsTrust(address: address, port: _remotePort, pinnedSha256: record.pairingPin);
    _log.info('android-tv', 'Connecting to remote service on port $_remotePort');
    final AtvSocket socket;
    try {
      socket = await _cancellable(
        _adapter.socketFactory(AtvEndpoint(trust: trust, timeout: _adapter.connectTimeout, clientIdentity: identity)),
        cancel,
        orphan: (s) => s.close(),
      );
    } on AtvException catch (e) {
      if (e.handshakeRejected) {
        _markUnpaired();
        throw const AtvException(notAcceptedFailure);
      }
      rethrow;
    }
    if (_isStale(gen)) {
      await socket.close();
      return;
    }
    final chan = MessageChannel(socket, maxMalformed: _adapter.maxMalformedMessages);
    _resetSessionValues();
    _remote = chan;
    final ready = Completer<void>();
    chan.listen((body) => _onRemoteMessage(chan, body, ready));
    chan.done.then((reason) {
      if (!ready.isCompleted) {
        // Only a close by the TV before its first message means "client not
        // accepted" (TLS 1.3 rejects after the handshake). Our own closes
        // (cancel, timeout, disconnect) report null and map to nothing else.
        ready.completeError(
          AtvException(
            reason == null
                ? const CancelledFailure('Connection closed locally')
                : chan.received == 0
                ? notAcceptedFailure
                : reason,
          ),
        );
      }
      _onChannelClosed(chan, reason);
    });
    _armIdle(chan);
    try {
      await _cancellable(
        ready.future.timeout(
          _adapter.handshakeTimeout,
          onTimeout: () => throw AtvException(
            TimeoutFailure('TV did not finish the remote handshake', timeout: _adapter.handshakeTimeout),
          ),
        ),
        cancel,
      );
    } on AtvException catch (e) {
      if (identical(_remote, chan)) _remote = null;
      await chan.close();
      if (identical(e.error, notAcceptedFailure)) _markUnpaired();
      rethrow;
    }
    if (_isStale(gen)) return;
    _setConnection(ConnectionStatus.connected);
    if (_state.pairing != PairingStatus.paired) _setPairing(PairingStatus.paired);
    _setCaps(_capabilitiesFor(_features));
    _log.info('android-tv', 'Remote session ready (features 0x${_features.toRadixString(16)})');
  }

  static const notAcceptedFailure = AuthorizationFailure(
    'The TV did not accept this app\'s certificate. Pair again (the pairing may have been removed on the TV).',
  );

  void _markUnpaired() {
    if (_state.pairing == PairingStatus.paired) _setPairing(PairingStatus.unpaired);
  }

  void _resetSessionValues() {
    _features = 0;
    _volumeMax = null;
    _imeCounter = 0;
    _fieldCounter = 0;
    _hasImeCounter = false;
    _hasFieldCounter = false;
    pingsAnswered = 0;
  }

  void _armIdle(MessageChannel chan) {
    _idle?.cancel();
    _idle = Timer(_adapter.idleTimeout, () {
      if (identical(chan, _remote)) {
        chan.abort(TimeoutFailure('No keepalive from the TV', timeout: _adapter.idleTimeout));
      }
    });
  }

  void _onChannelClosed(MessageChannel chan, DeviceError? reason) {
    final isRemote = identical(chan, _remote);
    final isPair = identical(chan, _pairChan);
    if (!isRemote && !isPair) return; // stale or intentional
    if (isRemote) _remote = null;
    if (isPair) {
      _pairChan = null;
      _polo = null;
    }
    if (_state.connection != ConnectionStatus.connected) return; // handshake path reports itself
    _teardownSession();
    _log.warning('android-tv', 'Connection lost: ${reason ?? 'closed'}');
    _state = _state.withoutLiveValues();
    _setCaps(_caps.markUnavailable('Disconnected'));
    _setConnection(ConnectionStatus.disconnected, reason);
  }

  void _teardownSession() {
    _session++;
    _idle?.cancel();
    _idle = null;
    for (final w in _waiters) {
      if (!w.done.isCompleted) w.done.complete(false);
    }
    _waiters.clear();
  }

  Future<void> _closeChannels() async {
    final r = _remote, p = _pairChan;
    _remote = null;
    _pairChan = null;
    _polo = null;
    _idle?.cancel();
    await r?.close();
    await p?.close();
  }

  @override
  Future<void> disconnect() async {
    _teardownSession();
    await _closeChannels();
    if (_state.connection != ConnectionStatus.disconnected) {
      _state = _state.withoutLiveValues();
      _setCaps(_caps.markUnavailable('Disconnected'));
      _setConnection(ConnectionStatus.disconnected);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    await disconnect();
    _disposed = true;
    await _events.close();
  }

  // -------------------------------------------------------------- pairing --

  @override
  Future<PairingStatus> pair({CancellationToken? cancel, PinProvider? pin}) =>
      _pairingFuture ??= _pair(cancel, pin).whenComplete(() => _pairingFuture = null);

  Future<PairingStatus> _pairFailed(PairingStatus s, DeviceError e) async {
    _log.warning('android-tv', 'Pairing ended: ${s.name} ($e)');
    final p = _pairChan;
    _pairChan = null;
    _polo = null;
    await p?.close();
    if (_state.connection == ConnectionStatus.connected && _remote == null) {
      _teardownSession();
      _setConnection(ConnectionStatus.disconnected, e);
    }
    _setPairing(s, e);
    return s;
  }

  Future<PairingStatus> _pair(CancellationToken? cancel, PinProvider? pinProvider) async {
    if (_disposed) return PairingStatus.failed;
    if (_state.pairing == PairingStatus.paired && _remote != null) return PairingStatus.paired;
    if (pinProvider == null) {
      _setPairing(PairingStatus.failed, const InvalidInputFailure('Android TV pairing needs a PIN provider'));
      return PairingStatus.failed;
    }
    final gen = _session;
    try {
      final address = _address ?? await _resolve();
      final identity = await _identity();
      final existing = await _adapter.credentials.loadDevice(_localId);
      if (_pairChan == null || _pairChan!.isClosed) {
        // Re-pairing over an existing record keeps the pin: a changed TV
        // certificate needs forgetPairing() first (no silent downgrade).
        await _openPairingChannel(gen, address, identity, existing?.pairingPin, cancel);
      } else if (existing != null && _pairTrust?.observedSha256 != existing.pairingPin) {
        throw const AtvException(pinMismatchFailure);
      }
      final chan = _pairChan!;
      final polo = _polo!;
      final trust = _pairTrust!;
      final step = _adapter.pairingStepTimeout;
      _log.info('android-tv', 'Starting pairing');

      Future<PoloMessage> exchange(Uint8List msg, PoloKind reply) {
        chan.send(msg);
        return _cancellable(polo.expect(reply, step), cancel);
      }

      final ack = await exchange(encodePairingRequest(clientName: _adapter.clientName), PoloKind.pairingRequestAck);
      await exchange(encodePairingOptions(), PoloKind.options);
      await exchange(encodePairingConfiguration(), PoloKind.configurationAck);

      final serverDer = trust.observedDer ?? chan.peerCertificateDer;
      if (serverDer == null) throw const AtvException(TrustFailure('No TV certificate observed'));
      final server = parseCertificate(serverDer);
      final client = parseCertificatePem(identity.certificatePem);
      _setPairing(PairingStatus.awaitingPin);
      _log.info('android-tv', 'TV is showing a 6-character code — waiting for the user');

      Uint8List? secret;
      for (var attempt = 1; attempt <= _adapter.maxPinAttempts && secret == null; attempt++) {
        final request = PinRequest(length: 6, hex: true, attempt: attempt);
        final String? entered;
        try {
          entered = await _cancellable(
            Future.any<String?>([
              pinProvider(request),
              chan.done.then<String?>((r) => throw AtvException(r ?? const ConnectionFailure('Pairing closed'))),
            ]).timeout(
              _adapter.pinEntryTimeout,
              onTimeout: () =>
                  throw AtvException(TimeoutFailure('Code not entered in time', timeout: _adapter.pinEntryTimeout)),
            ),
            cancel,
          );
        } on AtvException catch (e) {
          if (e.error is TimeoutFailure) return await _pairFailed(PairingStatus.timedOut, e.error);
          rethrow;
        }
        if (entered == null) {
          return await _pairFailed(PairingStatus.failed, const CancelledFailure('Pairing cancelled'));
        }
        final code = request.normalize(entered);
        if (code == null) {
          _log.info('android-tv', 'Code malformed (attempt $attempt)');
          continue;
        }
        secret = pairingSecretFor(
          client: RsaPublicNumbers(client.modulus, client.exponent),
          server: RsaPublicNumbers(server.modulus, server.exponent),
          code: code,
        );
        if (secret == null) _log.info('android-tv', 'Code rejected locally (attempt $attempt); nothing sent');
      }
      if (secret == null) {
        return await _pairFailed(
          PairingStatus.failed,
          const AuthorizationFailure('The code did not match the one shown on the TV'),
        );
      }
      await exchange(encodePairingSecret(secret), PoloKind.secretAck);

      // Paired: persist the TV pin, then open the remote session.
      final subject = parseAndroidTvSubject(server);
      final record = AndroidTvDeviceRecord(
        pairingPin: trust.observedSha256!,
        name: _cleanName(subject.name ?? ack.serverName),
      );
      await _adapter.credentials.saveDevice(_localId, record);
      _pairChan = null;
      _polo = null;
      await chan.close();
      _setPairing(PairingStatus.paired);
      _log.info('android-tv', 'Paired. TV certificate pinned; client key kept in secure storage.');
      final remoteGen = _session;
      try {
        await _openRemote(remoteGen, address, identity, record, cancel: cancel);
      } on AtvException catch (e) {
        await _fail(remoteGen, e.error);
        if (_state.pairing != PairingStatus.paired) return _state.pairing;
      }
      return PairingStatus.paired;
    } on AtvException catch (e) {
      final s = e.error is TimeoutFailure ? PairingStatus.timedOut : PairingStatus.failed;
      if (e.error is AuthorizationFailure && _state.pairing == PairingStatus.awaitingPin) {
        return await _pairFailed(PairingStatus.rejected, e.error);
      }
      return await _pairFailed(s, e.error);
    } on ProtoFormatException {
      return await _pairFailed(PairingStatus.failed, const ProtocolFailure('Malformed pairing message'));
    } on FormatException {
      return await _pairFailed(
        PairingStatus.failed,
        const ProtocolFailure('TV certificate is not a usable RSA certificate'),
      );
    } on Object catch (e) {
      // e.g. the PIN provider threw. Never let pairing escape as an exception.
      return await _pairFailed(PairingStatus.failed, ConnectionFailure('Pairing aborted (${e.runtimeType})'));
    }
  }

  @override
  Future<void> forgetPairing() async {
    await disconnect();
    await _adapter.credentials.deleteDevice(_localId);
    _setCaps(CapabilitySet());
    _setPairing(PairingStatus.unpaired);
    _log.info('android-tv', 'Pairing removed for this TV (client certificate kept for other TVs)');
  }

  // ------------------------------------------------------- remote inbound --

  static final _packagePattern = RegExp(r'^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$');

  void _onRemoteMessage(MessageChannel chan, Uint8List body, Completer<void> ready) {
    if (!identical(chan, _remote)) return;
    _armIdle(chan);
    final m = RemoteInbound.decode(body); // ProtoFormatException → counted by channel
    switch (m) {
      case RemotePing(:final val1):
        _sendRaw(chan, encodePingResponse(val1));
        pingsAnswered++;
      case RemoteConfigureIn(:final features, :final model, :final vendor, :final appVersion):
        _features = features & AtvFeature.requested;
        _sendRaw(chan, encodeRemoteConfigure(features: _features));
        _set(
          _state.copyWith(
            info: DeviceInfo(
              name: _state.info.name ?? device.name,
              model: model ?? device.model,
              softwareVersion: _state.info.softwareVersion,
              extra: {
                ..._state.info.extra,
                'vendor': ?vendor,
                'remoteServiceVersion': ?appVersion,
                'features': '0x${features.toRadixString(16)}',
              },
            ),
          ),
        );
      case RemoteSetActiveIn():
        _sendRaw(chan, encodeRemoteSetActive(_features));
      case RemoteStartIn(:final started):
        _set(
          _state.copyWith(
            power: started ? PowerState.on : PowerState.standby,
            powerState: started ? 'started' : 'not started',
          ),
        );
        if (!ready.isCompleted) ready.complete();
      case RemoteVolumeIn(:final level, :final max, :final muted):
        final muteWasUnknown = _state.muted == null;
        var changedMax = false;
        if (max > 0 && max <= 1000 && level <= max) {
          changedMax = _volumeMax != max;
          _volumeMax = max;
          _set(_state.copyWith(volume: level, muted: muted));
        } else {
          _set(_state.copyWith(muted: muted));
        }
        if ((changedMax || muteWasUnknown) && ready.isCompleted) _setCaps(_capabilitiesFor(_features));
      case RemoteImeKeyInjectIn(:final appPackage, :final imeCounter, :final fieldCounter):
        if (appPackage != null && appPackage.length <= 255 && _packagePattern.hasMatch(appPackage)) {
          _set(_state.copyWith(currentAppId: appPackage));
        }
        _imeCounter = imeCounter;
        _fieldCounter = fieldCounter;
        _hasImeCounter = imeCounter != 0;
        _hasFieldCounter = fieldCounter != 0;
      case RemoteImeShowIn(:final fieldCounter):
        if (fieldCounter != null) {
          _fieldCounter = fieldCounter;
          _hasFieldCounter = true;
        }
      case RemoteImeBatchEditIn(:final imeCounter, :final fieldCounter):
        if (!_hasImeCounter) _imeCounter = imeCounter;
        if (!_hasFieldCounter) _fieldCounter = fieldCounter;
      case RemoteErrorIn():
        _log.warning('android-tv', 'TV reported an error for a previous message');
      case RemoteOther():
        break;
    }
    for (final w in List.of(_waiters)) {
      if (!w.done.isCompleted && w.test(m)) {
        w.done.complete(true);
        _waiters.remove(w);
      }
    }
  }

  /// Sends on the remote channel and re-arms the idle watchdog: the TV only
  /// pings while no command is sent (S1 remote.py resets on every send).
  void _out(MessageChannel chan, Uint8List body) {
    chan.send(body);
    _armIdle(chan);
  }

  void _sendRaw(MessageChannel chan, Uint8List body) {
    try {
      _out(chan, body);
    } on AtvException {
      // channel closing; reported through done
    }
  }

  // --------------------------------------------------------- capabilities --

  CapabilitySet _capabilitiesFor(int f) {
    const adv = CapabilityEvidence.deviceAdvertised;
    const proto = CapabilityEvidence.protocolDefault;
    CapabilityState sup({
      String? reason,
      List<CapabilityConstraint> constraints = const [],
      CapabilityEvidence e = adv,
    }) => CapabilityState(SupportStatus.supported, evidence: e, reason: reason, constraints: constraints);
    CapabilityState unsup(String reason, [CapabilityEvidence e = proto]) =>
        CapabilityState(SupportStatus.unsupported, evidence: e, reason: reason);
    final key = f & AtvFeature.key != 0;
    final ime = f & AtvFeature.ime != 0;
    final volume = f & AtvFeature.volume != 0;
    final appLink = f & AtvFeature.appLink != 0;
    const noKeys = 'The TV did not enable key injection (RemoteConfigure feature KEY missing)';
    CapabilityState keyCap({String? reason, List<CapabilityConstraint> constraints = const []}) =>
        key ? sup(reason: reason, constraints: constraints) : unsup(noKeys, adv);
    final max = _volumeMax;
    final range = max == null ? const <CapabilityConstraint>[] : [RangeConstraint(0, max)];
    return CapabilitySet({
      DeviceCapability.navigation: keyCap(constraints: [OptionsConstraint(NavigationKey.values.map((k) => k.name))]),
      DeviceCapability.mediaPlayback: keyCap(
        reason: 'Media keys are delivered to the foreground app; effect depends on the app',
        constraints: [OptionsConstraint(MediaAction.values.map((a) => a.name))],
      ),
      DeviceCapability.volumeStep: keyCap(
        reason: max == null ? 'Volume range not reported yet' : 'Range reported by the TV',
        constraints: range,
      ),
      DeviceCapability.muteToggle: keyCap(),
      DeviceCapability.channelStep: keyCap(reason: 'Only effective where the foreground app handles channel keys'),
      DeviceCapability.powerToggle: keyCap(reason: 'KEYCODE_POWER toggles on/standby; state reported by the TV'),
      DeviceCapability.textDelete: keyCap(reason: 'Backspace key; only effective in a focused text field'),
      DeviceCapability.textInput: ime
          ? sup(
              reason: 'IME batch edit; only appears if a text field is focused. No acknowledgement.',
              constraints: const [MaxLengthConstraint(maxTextLength)],
            )
          : unsup('The TV did not enable the IME feature', adv),
      DeviceCapability.appLaunch: appLink
          ? sup(reason: 'By app link (URL / deep link) or package id; no acknowledgement')
          : unsup('The TV did not enable app links', adv),
      DeviceCapability.mute: volume && key && _state.muted != null
          ? sup(
              reason: 'Sends the mute toggle only when the reported mute state differs',
              constraints: const [],
              e: CapabilityEvidence.observedResponse,
            )
          : volume && key
          ? const CapabilityState(SupportStatus.unknown, reason: 'Mute state not reported yet')
          : unsup('The TV does not report volume state', adv),
      DeviceCapability.volumeSet: unsup(
        'No sourced set-volume request: reference clients only read RemoteSetVolumeLevel',
      ),
      DeviceCapability.powerOn: unsup('The protocol has only a power toggle; use the power toggle'),
      DeviceCapability.powerOff: unsup('The protocol has only a power toggle; use the power toggle'),
      DeviceCapability.inputSwitch: unsup('No input-selection request in the protocol'),
      DeviceCapability.inputList: unsup('No input list in the protocol'),
      DeviceCapability.appList: unsup('No app list in the protocol'),
      DeviceCapability.pointer: unsup('No pointer/mouse messages in the protocol'),
      DeviceCapability.wakeOnLan: unsup('Not implemented for Android TV'),
      DeviceCapability.deviceInfo: sup(
        reason: 'Model/vendor from RemoteConfigure; values are pushed, not requested',
        e: CapabilityEvidence.observedResponse,
      ),
      DeviceCapability.stateSubscription: sup(
        reason: 'The TV pushes power, volume and foreground app',
        e: CapabilityEvidence.observedResponse,
      ),
    });
  }

  static const maxTextLength = 256;

  // ------------------------------------------------------------- commands --

  /// Accepts a package id (`com.example.app`), an `http(s)` link with a host,
  /// or a Play Store `market://launch|details?id=<package>` link. Everything
  /// else (tel:, sms:, smb:, vendor schemes, intent:, file: ...) is refused:
  /// an allow-list, not a deny-list. Returns the link to send, or null.
  static String? validateAppLink(String raw) {
    final s = raw.trim();
    if (s.isEmpty || s.length > 1024 || RegExp(r'[\s\x00-\x1f\x7f]').hasMatch(s)) return null;
    if (_packagePattern.hasMatch(s) && s.length <= 255) return s;
    final uri = Uri.tryParse(s);
    if (uri == null || !uri.hasScheme) return null;
    switch (uri.scheme.toLowerCase()) {
      case 'http' || 'https':
        return uri.host.isEmpty || uri.userInfo.isNotEmpty ? null : s;
      case 'market':
        final id = uri.queryParameters['id'];
        final okHost = uri.host == 'launch' || uri.host == 'details';
        return okHost && id != null && _packagePattern.hasMatch(id) ? s : null;
      default:
        return null;
    }
  }

  @override
  Future<CommandResult> execute(DeviceCommand command) async {
    final chan = _remote;
    if (_disposed || _state.connection != ConnectionStatus.connected) {
      return const CommandFailed(NotConnectedFailure());
    }
    if (chan == null || _state.pairing != PairingStatus.paired) {
      return CommandUnsupported(
        command.requiredCapability,
        const CapabilityState(SupportStatus.unknown, reason: 'Pair with the TV first'),
      );
    }
    final gate = checkCapability(_caps, command);
    if (gate != null) return gate;
    _log.info('cmd', '→ ${command.name}');
    try {
      final r = await _dispatch(chan, command);
      _log.info('cmd', '← ${command.name}: $r');
      return r;
    } on AtvException catch (e) {
      _log.warning('cmd', '← ${command.name}: ${e.error}');
      return CommandFailed(e.error);
    }
  }

  static const _sentDetail = 'Sent; the protocol has no acknowledgement for key presses';

  Future<CommandResult> _dispatch(MessageChannel chan, DeviceCommand command) async {
    switch (command) {
      case VolumeStep(:final direction):
        // Confirmed only when the reported level moved the requested way (or
        // sits at the limit). Any volume push is not proof of this key press.
        final before = _state.volume;
        final up = direction == StepDirection.up;
        if (before == null) return _sendKey(chan, keyCodeFor(command)!, 'Sent; previous volume unknown');
        return _keyAndObserve(
          chan,
          keyCodeFor(command)!,
          (m) =>
              m is RemoteVolumeIn && (up ? (m.level > before || m.level >= m.max) : (m.level < before || m.level <= 0)),
          'volume',
        );
      case ToggleMute():
        final before = _state.muted;
        if (before == null) return _sendKey(chan, AndroidKey.volumeMute, 'Sent; previous mute state unknown');
        return _keyAndObserve(
          chan,
          AndroidKey.volumeMute,
          (m) => m is RemoteVolumeIn && m.muted != before,
          'mute state',
        );
      case SetMute(:final muted):
        if (_state.muted == muted) {
          // Mute is a toggle key, so sending would flip it. The cached state
          // may be stale, so this is not reported as `confirmed`.
          return const CommandSucceeded(
            delivery: DeliveryLevel.acknowledged,
            detail: 'TV last reported this mute state; nothing sent',
          );
        }
        return _keyAndObserve(
          chan,
          AndroidKey.volumeMute,
          (m) => m is RemoteVolumeIn && m.muted == muted,
          'mute state',
        );
      case TogglePower():
        final before = _state.power;
        if (before == null) return _sendKey(chan, AndroidKey.power, 'Sent; previous power state unknown');
        return _keyAndObserve(
          chan,
          AndroidKey.power,
          (m) => m is RemoteStartIn && (m.started ? PowerState.on : PowerState.standby) != before,
          'power state',
        );
      case SendEnter() when _features & AtvFeature.key == 0:
        // Gated on textInput (IME) by core, but it is a key press.
        return CommandUnsupported(
          DeviceCapability.textInput,
          const CapabilityState(
            SupportStatus.unsupported,
            evidence: CapabilityEvidence.deviceAdvertised,
            reason: 'The TV did not enable key injection (needed for Enter)',
          ),
        );
      case Navigate() || MediaControl() || ChannelStep() || SendEnter():
        _out(chan, encodeKeyInject(keyCodeFor(command)!));
        return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: _sentDetail);
      case DeleteText(:final count):
        for (var i = 0; i < count; i++) {
          _out(chan, encodeKeyInject(AndroidKey.del));
        }
        return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: _sentDetail);
      case SendText(:final text):
        if (text.isEmpty || text.runes.length > maxTextLength || RegExp(r'[\x00-\x08\x0b-\x1f\x7f]').hasMatch(text)) {
          return const CommandFailed(InvalidInputFailure('Text must be 1–256 printable characters'));
        }
        _out(chan, encodeImeInsert(text, imeCounter: _imeCounter, fieldCounter: _fieldCounter));
        return const CommandSucceeded(
          delivery: DeliveryLevel.sent,
          detail: 'Sent to the TV input method; only appears if a text field is focused',
        );
      case LaunchApp(:final appId):
        final link = validateAppLink(appId);
        if (link == null) return const CommandFailed(InvalidInputFailure('Not a package id or allowed app link'));
        _out(chan, encodeAppLinkLaunch(link));
        return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: 'App link sent; no acknowledgement');
      case RefreshState():
        return const CommandSucceeded(
          delivery: DeliveryLevel.acknowledged,
          detail: 'Android TV pushes its state; the current snapshot is the latest the TV reported',
        );
      case PowerOn() ||
          PowerOff() ||
          SetVolume() ||
          SwitchInput() ||
          PointerMove() ||
          PointerClick() ||
          PointerScroll():
        // Gated as unsupported above; kept exhaustive and never sent.
        return CommandUnsupported(command.requiredCapability, _caps[command.requiredCapability]);
    }
  }

  /// Sends one key, then waits briefly for the TV to push matching state:
  /// `confirmed` when observed, else `sent`. Never re-sends.
  CommandResult _sendKey(MessageChannel chan, int keyCode, String detail) {
    _out(chan, encodeKeyInject(keyCode));
    return CommandSucceeded(delivery: DeliveryLevel.sent, detail: detail);
  }

  Future<CommandResult> _keyAndObserve(
    MessageChannel chan,
    int keyCode,
    bool Function(RemoteInbound m) test,
    String what,
  ) async {
    final w = _StateWaiter(test);
    _waiters.add(w);
    try {
      _out(chan, encodeKeyInject(keyCode));
    } on AtvException {
      _waiters.remove(w);
      rethrow;
    }
    final seen = await w.done.future.timeout(_adapter.stateConfirmTimeout, onTimeout: () => false);
    _waiters.remove(w);
    return seen
        ? CommandSucceeded(delivery: DeliveryLevel.confirmed, detail: 'TV reported the new $what')
        : CommandSucceeded(delivery: DeliveryLevel.sent, detail: 'Sent; the TV did not report a $what change in time');
  }
}
