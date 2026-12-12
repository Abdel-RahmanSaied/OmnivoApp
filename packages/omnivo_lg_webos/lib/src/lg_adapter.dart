/// LG webOS (SSAP over wss://:3001) implementation of the Omnivo core.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';

import 'credentials.dart';
import 'endpoints.dart';
import 'manifest.dart';
import 'pointer.dart';
import 'registration.dart';
import 'ssap_client.dart';
import 'ssap_message.dart';
import 'tls_trust.dart';
import 'transport.dart';
import 'wake_on_lan.dart';

typedef WakeOnLanSender = Future<void> Function(String mac, String host);

final class LgWebOsAdapter implements DeviceAdapter {
  LgWebOsAdapter({
    required CredentialStore credentials,
    DiagnosticLog? log,
    this.port = 3001,
    SsapSocketFactory? socketFactory,
    this.connectTimeout = const Duration(seconds: 5),
    this.requestTimeout = const Duration(seconds: 8),
    this.pairingTimeout = const Duration(seconds: 130),
    this.powerOffAckTimeout = const Duration(seconds: 3),
    SsdpClient? ssdp,
    WakeOnLanSender? wakeOnLan,
    this.wakeConfirmTimeout = const Duration(seconds: 25),
    this.wakeProbeInterval = const Duration(seconds: 2),
  }) : credentials = LgCredentialRepository(credentials),
       log = log ?? DiagnosticLog(),
       socketFactory = socketFactory ?? IoWebSocketSsapSocket.connect,
       ssdp = ssdp ?? SsdpClient(),
       wakeOnLan = wakeOnLan ?? ((mac, host) => sendWakeOnLan(mac, host: host));

  static const id = 'lg-webos';
  static const ssdpSearchTarget = 'urn:lge-com:service:webos-second-screen:1';
  static const manualPrefix = 'host-';

  final LgCredentialRepository credentials;
  final DiagnosticLog log;
  final int port;
  final SsapSocketFactory socketFactory;
  final Duration connectTimeout;
  final Duration requestTimeout;

  /// The TV cancels its prompt after ~120 s (reference implementation).
  final Duration pairingTimeout;
  final Duration powerOffAckTimeout;
  final SsdpClient ssdp;
  final WakeOnLanSender wakeOnLan;

  /// After Wake-on-LAN, how long to wait for the TV to answer again before
  /// reporting the power-on as only `sent` (Phase 01-A: ~11 s observed).
  final Duration wakeConfirmTimeout;
  final Duration wakeProbeInterval;

  @override
  String get adapterId => id;

  @override
  String get displayName => 'LG webOS TV';

  @override
  List<DeviceDiscoveryProvider> get discoveryProviders => [
    LgSsdpDiscoveryProvider(this),
    LgLanSweepDiscoveryProvider(this, localAddresses: sweepLocalAddresses, probe: sweepProbe),
  ];

  /// Destination policy (injectable for tests). Default: local addresses only.
  Future<LocalDestination> Function(String host) destinationCheck = resolveLocalDestination;

  /// Injectable for tests (defaults: real interfaces / real TCP connect).
  LocalAddressSource sweepLocalAddresses = defaultLocalAddresses;
  PortProbe sweepProbe = defaultPortProbe;

  /// Unauthenticated identity check: opens wss to [host], reads the SSAP
  /// `hello` (deviceUUID) and closes. Sends no key; TLS is observed, not
  /// trusted for anything else. Returns null for anything that is not a
  /// webOS TV.
  Future<String?> identifyHost(String host) async {
    SsapClient? client;
    try {
      final dest = await destinationCheck(host);
      if (!dest.allowed) return null;
      // Connect to the validated address, never re-resolve the name (R-7).
      final peer = dest.address!.address;
      final trust = LgTlsTrust(host: peer, port: port);
      final socket = await socketFactory(Uri(scheme: 'wss', host: peer, port: port), trust, const Duration(seconds: 3));
      client = SsapClient(socket, requestTimeout: const Duration(seconds: 3));
      final hello = await client.hello();
      final uuid = hello.payload['deviceUUID'];
      if (hello.type != 'hello' || uuid is! String || !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(uuid)) return null;
      return uuid.toLowerCase();
    } on Object {
      return null;
    } finally {
      await client?.close();
    }
  }

  /// LG webOS serves its UPnP description on this port (observed physically).
  static const upnpDescriptionPort = 1853;

  @override
  DeviceDescriptor? descriptorForManualHost(String input) {
    final host = normalizeManualHost(input);
    if (host == null) return null;
    // Public IP literals are refused up front (hostnames are checked when
    // the connection resolves them).
    final literal = InternetAddress.tryParse(host);
    if (literal != null && !isLocalAddress(literal)) return null;
    return DeviceDescriptor(
      id: DeviceId(id, '$manualPrefix$host'),
      adapterId: id,
      type: DeviceType.tv,
      name: 'LG webOS TV ($host)',
      manufacturer: 'LG Electronics',
      transport: ConnectionTransport(kind: TransportKind.lan, host: host, port: port),
    );
  }

  @override
  Future<DeviceDescriptor?> probeHost(String input, {Duration? timeout, CancellationToken? cancel}) async {
    final host = normalizeManualHost(input);
    if (host == null || (cancel?.isCancelled ?? false)) return null;
    final uuid = await identifyHost(host);
    if (uuid == null || (cancel?.isCancelled ?? false)) return null;
    return DeviceDescriptor(
      id: DeviceId(id, uuid),
      adapterId: id,
      type: DeviceType.tv,
      name: 'LG webOS TV',
      manufacturer: 'LG Electronics',
      transport: ConnectionTransport(kind: TransportKind.lan, host: host, port: port),
    );
  }

  @override
  LgWebOsConnection createConnection(DeviceDescriptor device) {
    if (device.adapterId != id) throw ArgumentError('Not an LG webOS device: ${device.id}');
    return LgWebOsConnection._(this, device);
  }
}

/// SSDP discovery for `urn:lge-com:service:webos-second-screen:1`.
final class LgSsdpDiscoveryProvider implements DeviceDiscoveryProvider {
  LgSsdpDiscoveryProvider(this._adapter);
  final LgWebOsAdapter _adapter;

  @override
  String get id => 'ssdp';

  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    final responses = _adapter.ssdp.search(
      LgWebOsAdapter.ssdpSearchTarget,
      timeout: timeout,
      cancel: cancel,
      onError: onError,
    );
    await for (final r in responses) {
      final uuid = r.uuid;
      if (uuid == null || (cancel?.isCancelled ?? false)) continue;
      // SSDP is unauthenticated: only a sender on the user's own network can
      // become a device entry (the connection re-validates it too, R-7).
      if (!isLocalAddress(r.from)) continue;
      final desc = await Future.any([
        fetchUpnpDescription(r.location, timeout: const Duration(seconds: 2), onError: onError),
        if (cancel != null) cancel.whenCancelled.then((_) => null),
      ]);
      if (cancel?.isCancelled ?? false) return;
      _adapter.log.info('discovery', 'SSDP: LG webOS at ${r.from.address} (${desc?.modelNumber ?? 'model unknown'})');
      yield DiscoveredDevice(
        descriptor: DeviceDescriptor(
          id: DeviceId(LgWebOsAdapter.id, uuid),
          adapterId: LgWebOsAdapter.id,
          type: DeviceType.tv,
          name: desc?.friendlyName ?? 'LG webOS TV',
          manufacturer: desc?.manufacturer ?? 'LG Electronics',
          model: desc?.modelNumber,
          transport: ConnectionTransport(kind: TransportKind.lan, host: r.from.address, port: _adapter.port),
        ),
        source: id,
        seenAt: DateTime.now(),
      );
    }
  }
}

/// Multicast-free discovery for platforms without multicast (iOS without
/// Apple's multicast entitlement): TCP-probes the SSAP port (3001) on the
/// phone's own private /24, then confirms each hit with the SSAP `hello`
/// handshake, which identifies the TV (deviceUUID) without sending any key.
/// The UPnP description (port 1853, not always served) is only used,
/// best-effort, for a friendly name.
final class LgLanSweepDiscoveryProvider implements DeviceDiscoveryProvider {
  LgLanSweepDiscoveryProvider(this._adapter, {required this.localAddresses, required this.probe})
    : identify = _adapter.identifyHost;
  final LgWebOsAdapter _adapter;
  final LocalAddressSource localAddresses;
  final PortProbe probe;

  /// Injectable for tests: returns the TV's deviceUUID or null.
  Future<String?> Function(String host) identify;

  /// Injectable for tests; defaults to the bounded UPnP fetch.
  Future<UpnpDescription?> Function(Uri location) fetchDescription = (u) =>
      fetchUpnpDescription(u, timeout: const Duration(milliseconds: 1500));

  @override
  String get id => 'lan-sweep';

  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    final hosts = sweepOpenPort(
      _adapter.port,
      deadline: timeout,
      localAddresses: localAddresses,
      probe: probe,
      cancel: cancel,
    );
    await for (final host in hosts) {
      if (cancel?.isCancelled ?? false) return;
      final uuid = await identify(host.address);
      if (uuid == null || (cancel?.isCancelled ?? false)) continue;
      final desc = await fetchDescription(
        Uri(scheme: 'http', host: host.address, port: LgWebOsAdapter.upnpDescriptionPort, path: '/'),
      );
      _adapter.log.info(
        'discovery',
        'LAN sweep: LG webOS at ${host.address} (${desc?.modelNumber ?? 'model unknown'})',
      );
      yield DiscoveredDevice(
        descriptor: DeviceDescriptor(
          id: DeviceId(LgWebOsAdapter.id, uuid), // same id as SSDP → deduplicated
          adapterId: LgWebOsAdapter.id,
          type: DeviceType.tv,
          name: desc?.friendlyName ?? 'LG webOS TV',
          manufacturer: desc?.manufacturer ?? 'LG Electronics',
          model: desc?.modelNumber,
          transport: ConnectionTransport(kind: TransportKind.lan, host: host.address, port: _adapter.port),
        ),
        source: id,
        seenAt: DateTime.now(),
      );
    }
  }
}

final class LgWebOsConnection implements DeviceConnection, PairingProvider, ItemIconSource {
  LgWebOsConnection._(this._adapter, this.device);

  final LgWebOsAdapter _adapter;
  @override
  final DeviceDescriptor device;

  final _events = StreamController<DeviceEvent>.broadcast(sync: true);
  DeviceState _state = const DeviceState();
  CapabilitySet _caps = CapabilitySet();
  SsapClient? _client;
  LgTlsTrust? _trust;
  LgPairingRecord? _record;
  String? _uuid;
  PointerChannel? _pointer;
  Future<PointerChannel>? _pointerOpening;
  final List<StreamSubscription<SsapMessage>> _subs = [];
  bool _disposed = false;
  Future<PairingStatus>? _pairingFuture;
  Future<void>? _connecting;

  /// Session generation. Bumped on every teardown, so async work started for
  /// an older session (connect, pointer open, refresh) can detect that it was
  /// overtaken by disconnect/dispose and must not touch state or keep sockets.
  int _session = 0;
  bool _isStale(int gen) => gen != _session || _disposed;

  DiagnosticLog get _log => _adapter.log;
  String get _host => device.transport.host!;

  /// The validated address of the current session (R-7). Sockets, TLS trust
  /// and TV-supplied URLs use this, so a hostname is never re-resolved after
  /// the local-destination check. Storage keys keep using [_host].
  String? _peerHost;
  String get _connectHost => _peerHost ?? _host;

  /// Device UUID reported by the TV in `hello`, once connected.
  String? get deviceUuid => _uuid;

  /// TLS fingerprint pinned (paired) or observed (unpaired).
  String? get tlsFingerprint => _record?.certSha256 ?? _trust?.observedSha256;

  /// Which manifest variant the TV accepted, once paired.
  ManifestKind? get manifestKind => _record?.manifest;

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

  void _refine(DeviceCapability c, SupportStatus s, CapabilityEvidence e, [String? reason]) {
    // Keep known constraints (e.g. volume range) when evidence changes.
    _setCaps(_caps.withState(c, CapabilityState(s, evidence: e, reason: reason, constraints: _caps[c].constraints)));
  }

  /// Capabilities assumed for any paired webOS TV, from protocol evidence.
  /// Upgraded to observedResponse / downgraded to unsupported by real replies.
  CapabilitySet _protocolDefaults() {
    const d = CapabilityEvidence.protocolDefault;
    CapabilityState sup([String? r]) => CapabilityState(SupportStatus.supported, evidence: d, reason: r);
    final macs = _record?.macAddresses ?? const [];
    return CapabilitySet({
      // Parameterized capabilities (Phase 02): what the UI may offer.
      DeviceCapability.volumeSet: const CapabilityState(
        SupportStatus.supported,
        evidence: d,
        constraints: [RangeConstraint(0, 100)],
      ),
      DeviceCapability.mediaPlayback: CapabilityState(
        SupportStatus.supported,
        evidence: d,
        constraints: [
          OptionsConstraint(['play', 'pause', 'stop', 'rewind', 'fastForward']),
        ],
      ),
      DeviceCapability.navigation: CapabilityState(
        SupportStatus.supported,
        evidence: d,
        constraints: [OptionsConstraint(navigationButtonNames.keys.map((k) => k.name))],
      ),
      for (final c in [
        DeviceCapability.powerOff,
        DeviceCapability.volumeStep,
        DeviceCapability.mute,
        DeviceCapability.channelStep,
        DeviceCapability.appLaunch,
        DeviceCapability.appList,
        DeviceCapability.inputSwitch,
        DeviceCapability.inputList,
        DeviceCapability.textInput,
        DeviceCapability.textDelete,
        DeviceCapability.pointer,
        DeviceCapability.deviceInfo,
        DeviceCapability.stateSubscription,
      ])
        c: sup(),
      DeviceCapability.wakeOnLan: macs.isEmpty
          ? const CapabilityState(SupportStatus.unknown, reason: 'TV MAC address not yet known')
          : sup('Requires "Turn on via Wi-Fi/LAN" enabled on the TV; no acknowledgement'),
      DeviceCapability.powerOn: macs.isEmpty
          ? const CapabilityState(SupportStatus.unknown, reason: 'Power-on uses Wake-on-LAN; MAC unknown')
          : sup('Via Wake-on-LAN; unconfirmed delivery'),
    });
  }

  // ------------------------------------------------------------ lifecycle --

  @override
  Future<void> connect({CancellationToken? cancel}) {
    if (_disposed) throw StateError('Connection disposed');
    if (_state.connection == ConnectionStatus.connected) return Future.value();
    return _connecting ??= _connect(cancel).whenComplete(() => _connecting = null);
  }

  Future<void> _connect(CancellationToken? cancel) async {
    final gen = _session;
    _setConnection(ConnectionStatus.connecting);
    final port = _adapter.port;
    _log.info('lg', 'Connecting to wss://${device.transport.uriHost}:$port');

    Future<void> abort(DeviceError e) async {
      if (_isStale(gen)) return; // disconnect()/dispose() already tore down
      _log.warning('lg', 'Connect aborted: $e');
      final c = _client;
      _client = null;
      await c?.close();
      _setConnection(ConnectionStatus.failed, e);
    }

    // Local-only integration: refuse public destinations, including
    // hostnames that resolve (even partly) outside the LAN (R-7, Phase 02).
    final dest = await _adapter.destinationCheck(_host);
    if (_isStale(gen)) return;
    if (!dest.allowed) return abort(dest.error ?? const InvalidInputFailure('Destination not allowed'));
    _peerHost = dest.address!.address;
    final trust = LgTlsTrust(host: _peerHost!, port: port);
    _trust = trust;
    final uri = Uri(scheme: 'wss', host: _peerHost, port: port);

    final SsapClient client;
    try {
      final socket = await _adapter.socketFactory(uri, trust, _adapter.connectTimeout);
      client = SsapClient(socket, requestTimeout: _adapter.requestTimeout, log: _log);
    } on DeviceException catch (e) {
      return abort(e.error);
    }
    if (_isStale(gen)) {
      _log.info('lg', 'Connect overtaken by disconnect; closing new socket');
      await client.close();
      return;
    }
    _client = client;
    client.done.then((reason) => _onClientClosed(client, reason));
    if (cancel?.isCancelled ?? false) return abort(const CancelledFailure());

    // 1. hello — identifies the TV without revealing anything.
    final SsapMessage hello;
    try {
      hello = await client.hello();
    } on DeviceException catch (e) {
      return abort(e.error);
    }
    if (_isStale(gen)) return;
    final uuid = hello.payload['deviceUUID'];
    if (hello.type != 'hello' || uuid is! String || !RegExp(r'^[A-Za-z0-9-]{1,64}$').hasMatch(uuid)) {
      return abort(const ProtocolFailure('Unexpected hello reply: not an LG webOS TV?'));
    }
    final expected = device.id.localId.startsWith(LgWebOsAdapter.manualPrefix) ? null : device.id.localId;
    if (expected != null && expected.toLowerCase() != uuid.toLowerCase()) {
      return abort(const TrustFailure('A different TV now answers at this address'));
    }
    _uuid = uuid.toLowerCase();
    _set(
      _state.copyWith(
        info: _mergeInfo({
          'osVersion': _str(hello.payload['deviceOSVersion']),
          'osReleaseVersion': _str(hello.payload['deviceOSReleaseVersion']),
          'protocolVersion': _str(hello.payload['protocolVersion']),
          'pairingTypes': (hello.payload['pairingTypes'] is List)
              ? (hello.payload['pairingTypes'] as List).join(',')
              : null,
          'deviceUUID': _uuid,
          'tlsSha256': trust.observedSha256,
        }),
      ),
    );
    _log.info(
      'lg',
      'hello: webOS ${hello.payload['deviceOSVersion']} / release ${hello.payload['deviceOSReleaseVersion']}',
    );

    // 2. Pre-registration system info (reference impl: newer firmware wants it).
    try {
      final r = await client.request(Endpoints.getSystemInfo, timeout: const Duration(seconds: 3));
      _log.info('lg', 'pre-registration getSystemInfo: ${r.isError ? 'error ${r.errorText}' : 'ok'}');
    } on DeviceException catch (e) {
      _log.info('lg', 'pre-registration getSystemInfo: ${e.error.code}');
    }
    if (_isStale(gen)) return;
    if (cancel?.isCancelled ?? false) return abort(const CancelledFailure());

    // 3. Stored credentials? Verify pin BEFORE sending the client key.
    final record = await _adapter.credentials.load(_uuid!);
    if (_isStale(gen)) return;
    if (record == null) {
      _record = null;
      _setCaps(CapabilitySet());
      _setConnection(ConnectionStatus.connected);
      if (_state.pairing != PairingStatus.unpaired) _setPairing(PairingStatus.unpaired);
      _log.info('lg', 'Connected (not paired). Capabilities unknown until pairing.');
      return;
    }
    if (record.certSha256 != trust.observedSha256) {
      return abort(
        const TrustFailure(
          'TV certificate differs from the one pinned at pairing; client key NOT sent. '
          'Forget the device and pair again if this is expected (e.g. after a firmware update).',
        ),
      );
    }
    final (outcome, kind) = await _register(
      client,
      allowPrompt: false,
      key: record.clientKey,
      manifest: record.manifest,
      cancel: cancel,
    );
    if (_isStale(gen)) return;
    switch (outcome) {
      case Registered(:final clientKey):
        _record = clientKey == record.clientKey
            ? record
            : LgPairingRecord(
                deviceUuid: record.deviceUuid,
                clientKey: clientKey,
                certSha256: record.certSha256,
                manifest: kind,
                macAddresses: record.macAddresses,
              );
        if (!identical(_record, record)) await _adapter.credentials.save(_record!);
        await _adapter.credentials.saveHostAlias(_host, _record!.deviceUuid);
        if (_isStale(gen)) return;
        _setConnection(ConnectionStatus.connected);
        _setPairing(PairingStatus.paired);
        _log.info('lg', 'Connected and registered with stored credentials (${kind.name} manifest)');
        await _afterPaired();
      case PromptNotAllowed():
        // Closing the socket withdraws the prompt the TV just raised.
        await _adapter.credentials.delete(_uuid!);
        await _adapter.credentials.deleteHostAlias(_host);
        _record = null;
        await abort(const AuthorizationFailure('Stored pairing is no longer accepted by the TV. Pair again.'));
        _setPairing(PairingStatus.unpaired);
      case RegistrationFailed(:final error):
        await abort(error);
      case UserRejected(:final reason):
        await abort(AuthorizationFailure(reason));
      case ApprovalTimedOut():
        await abort(const TimeoutFailure('Registration timed out'));
      case RetryUnsigned():
        await abort(const ProtocolFailure('Unexpected registration state'));
    }
  }

  Future<(RegistrationOutcome, ManifestKind)> _register(
    SsapClient client, {
    required bool allowPrompt,
    required String? key,
    required ManifestKind manifest,
    CancellationToken? cancel,
  }) async {
    final machine = RegistrationMachine(manifest: manifest, allowPrompt: allowPrompt, existingClientKey: key);
    final done = Completer<RegistrationOutcome>();
    Timer? timer;
    void arm(Duration d) {
      timer?.cancel();
      timer = Timer(d, () {
        if (!done.isCompleted) done.complete(machine.onTimeout(d));
      });
    }

    final sub = client
        .register({
          'forcePairing': false,
          'pairingType': 'PROMPT',
          'manifest': buildManifest(manifest),
          'client-key': ?key,
        })
        .listen(
          (m) {
            final before = machine.phase;
            final o = machine.onMessage(m);
            if (o != null) {
              if (!done.isCompleted) done.complete(o);
            } else if (before != machine.phase && machine.phase == RegistrationPhase.awaitingUserApproval) {
              _log.info('lg', 'TV is showing the pairing prompt — waiting for the user');
              _setPairing(PairingStatus.awaitingUserApproval);
              arm(_adapter.pairingTimeout);
            }
          },
          onError: (Object e) {
            if (!done.isCompleted) {
              done.complete(RegistrationFailed(e is DeviceException ? e.error : ProtocolFailure('$e')));
            }
          },
        );
    arm(_adapter.requestTimeout);
    cancel?.whenCancelled.then((_) {
      if (!done.isCompleted) done.complete(const RegistrationFailed(CancelledFailure()));
    });
    final outcome = await done.future;
    timer?.cancel();
    await sub.cancel();
    if (outcome is RetryUnsigned && manifest == ManifestKind.signed) {
      _log.warning('lg', 'TV refused signed manifest (${outcome.reason}); retrying once with unsigned manifest');
      return _register(client, allowPrompt: allowPrompt, key: key, manifest: ManifestKind.unsigned, cancel: cancel);
    }
    return (outcome, manifest);
  }

  /// Concurrent callers share the in-flight attempt (and its final status).
  /// PROMPT pairing (the TV also advertises PIN; not used yet — ADR-023).
  @override
  Set<PairingMethod> get methods => const {PairingMethod.userApproval};

  @override
  Future<PairingStatus> pair({CancellationToken? cancel, PinProvider? pin}) =>
      _pairingFuture ??= _pair(cancel).whenComplete(() => _pairingFuture = null);

  Future<PairingStatus> _pair(CancellationToken? cancel) async {
    if (_state.connection != ConnectionStatus.connected) {
      await connect(cancel: cancel);
    }
    final client = _client;
    if (_state.connection != ConnectionStatus.connected || client == null) {
      _setPairing(PairingStatus.failed, _state.lastError ?? const NotConnectedFailure());
      return PairingStatus.failed;
    }
    if (_state.pairing == PairingStatus.paired) return PairingStatus.paired;
    _log.info('lg', 'Starting pairing (PROMPT)');
    final (outcome, kind) = await _register(
      client,
      allowPrompt: true,
      key: null,
      manifest: ManifestKind.signed,
      cancel: cancel,
    );
    switch (outcome) {
      case Registered(:final clientKey):
        final fp = _trust?.observedSha256;
        if (fp == null) {
          _setPairing(PairingStatus.failed, const TrustFailure('No TLS fingerprint observed'));
          return PairingStatus.failed;
        }
        _record = LgPairingRecord(deviceUuid: _uuid!, clientKey: clientKey, certSha256: fp, manifest: kind);
        await _adapter.credentials.save(_record!);
        await _adapter.credentials.saveHostAlias(_host, _record!.deviceUuid);
        _log.info('lg', 'Paired (${kind.name} manifest). Credentials stored in secure storage.');
        _setPairing(PairingStatus.paired);
        await _afterPaired();
        return PairingStatus.paired;
      case UserRejected(:final reason):
        _log.warning('lg', 'Pairing rejected: $reason');
        _setPairing(PairingStatus.rejected, AuthorizationFailure(reason));
        return PairingStatus.rejected;
      case ApprovalTimedOut():
        _log.warning('lg', 'Pairing prompt timed out');
        _setPairing(
          PairingStatus.timedOut,
          TimeoutFailure('Pairing not approved in time', timeout: _adapter.pairingTimeout),
        );
        return PairingStatus.timedOut;
      case RegistrationFailed(:final error):
        _log.warning('lg', 'Pairing failed: $error');
        if (error is CancelledFailure) {
          // Closing the socket withdraws the prompt still shown on the TV.
          await disconnect();
        }
        _setPairing(PairingStatus.failed, error);
        return PairingStatus.failed;
      case PromptNotAllowed() || RetryUnsigned():
        _setPairing(PairingStatus.failed, const ProtocolFailure('Unexpected registration state'));
        return PairingStatus.failed;
    }
  }

  /// The TV UUID for this connection: from hello, from the SSDP-derived id,
  /// or (manual host on a fresh object) from the host alias saved at pairing.
  Future<String?> _resolveUuid() async {
    if (_uuid != null) return _uuid;
    if (!device.id.localId.startsWith(LgWebOsAdapter.manualPrefix)) return device.id.localId;
    return _adapter.credentials.uuidForHost(_host);
  }

  // ------------------------------------------------------------ app icons --

  final Map<String, Future<Uint8List?>> _icons = {};

  /// Loads an app icon from the paired TV itself. Only accepts
  /// `https://<this TV>:<ssap port>/resources/...` (what webOS reports) and
  /// verifies TLS against the pairing pin. Bounded: 512 KiB, 6 s, image/*.
  @override
  Future<Uint8List?> loadItemIcon(NamedItem item) {
    final raw = item.iconUrl;
    final pin = _record?.certSha256;
    if (raw == null || pin == null) return Future.value();
    final uri = Uri.tryParse(raw);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host != _connectHost ||
        uri.port != _adapter.port ||
        !uri.path.startsWith('/resources/')) {
      return Future.value();
    }
    return _icons[raw] ??= _fetchIcon(uri, pin);
  }

  Future<Uint8List?> _fetchIcon(Uri uri, String pin) async {
    const maxBytes = 512 * 1024;
    final client = LgTlsTrust(
      host: _connectHost,
      port: _adapter.port,
      pinnedSha256: pin,
    ).createClient(connectTimeout: const Duration(seconds: 4));
    try {
      return await () async {
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        final resp = await req.close();
        final type = resp.headers.contentType?.primaryType;
        if (resp.statusCode != 200 || (type != null && type != 'image')) return null;
        final out = BytesBuilder(copy: false);
        await for (final chunk in resp) {
          out.add(chunk);
          if (out.length > maxBytes) return null;
        }
        return out.takeBytes();
      }().timeout(const Duration(seconds: 6));
    } on Object {
      _icons.remove(uri.toString()); // allow a later retry
      return null;
    } finally {
      client.close(force: true);
    }
  }

  @override
  Future<void> forgetPairing() async {
    final uuid = await _resolveUuid();
    await disconnect();
    if (uuid != null) await _adapter.credentials.delete(uuid);
    await _adapter.credentials.deleteHostAlias(_host);
    _record = null;
    _setCaps(CapabilitySet());
    _setPairing(PairingStatus.unpaired);
    _log.info('lg', 'Pairing credentials removed');
  }

  void _onClientClosed(SsapClient client, DeviceError? reason) {
    if (!identical(client, _client)) return; // stale or intentional
    _client = null;
    _teardownSession();
    _log.warning('lg', 'Connection lost: ${reason ?? 'closed'}');
    _state = _state.withoutLiveValues();
    _setCaps(_caps.markUnavailable('Disconnected'));
    _setConnection(ConnectionStatus.disconnected, reason);
  }

  void _teardownSession() {
    _session++;
    for (final s in _subs) {
      s.cancel();
    }
    _subs.clear();
    final p = _pointer;
    _pointer = null;
    _pointerOpening = null;
    p?.close();
  }

  @override
  Future<void> disconnect() async {
    final c = _client;
    _client = null; // mark intentional before closing
    _teardownSession();
    await c?.close();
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

  // ---------------------------------------------------------- after pair --

  Future<void> _afterPaired() async {
    final gen = _session;
    _setCaps(_protocolDefaults());
    await _refreshInfo();
    if (_isStale(gen)) return;
    _subscribeState();
  }

  Future<SsapMessage?> _query(String uri, DeviceCapability? cap) async {
    final c = _client;
    if (c == null) return null;
    final gen = _session;
    try {
      final r = await c.request(uri);
      if (_isStale(gen)) return null;
      if (r.isError) {
        _log.info('lg', '$uri → ${r.errorText}');
        if (cap != null && isCapabilityRejection(r)) {
          _refine(cap, SupportStatus.unsupported, CapabilityEvidence.observedRejection, r.errorText);
        }
        return null;
      }
      if (cap != null) _refine(cap, SupportStatus.supported, CapabilityEvidence.observedResponse);
      return r;
    } on DeviceException catch (e) {
      _log.info('lg', '$uri → ${e.error.code}');
      return null;
    }
  }

  Future<void> _refreshInfo() async {
    final gen = _session;
    final results = await Future.wait([
      _query(Endpoints.getSystemInfo, DeviceCapability.deviceInfo),
      _query(Endpoints.getSoftwareInfo, null),
      _query(Endpoints.getVolume, null),
      _query(Endpoints.getExternalInputList, DeviceCapability.inputList),
      _query(Endpoints.getForegroundAppInfo, null),
      _query(Endpoints.listLaunchPoints, DeviceCapability.appList),
      _query(Endpoints.getConnectionInfo, null),
      _query(Endpoints.getPowerState, null),
      _query(Endpoints.getServiceList, null),
    ]);
    if (_isStale(gen)) return; // disconnected meanwhile: keep live values cleared
    final [sys, sw, vol, inputs, fg, apps, conn, power, services] = results;
    final extra = <String, String?>{};
    String? model;
    String? version;
    if (sys != null) {
      model = _str(sys.payload['modelName']);
      extra['features'] = sys.payload['features'] is Map
          ? (sys.payload['features'] as Map).keys.take(12).join(',')
          : null;
    }
    if (sw != null) {
      model ??= _str(sw.payload['model_name']);
      extra['productName'] = _str(sw.payload['product_name']);
      final major = _str(sw.payload['major_ver']), minor = _str(sw.payload['minor_ver']);
      if (major != null) version = minor == null ? major : '$major.$minor';
    } else {
      extra['softwareInfo'] = 'unavailable (permission or endpoint)';
    }
    if (services != null && services.payload['services'] is List) {
      extra['serviceCount'] = '${(services.payload['services'] as List).length}';
    }
    extra['manifest'] = _record?.manifest.name;
    var s = _state.copyWith(
      info: DeviceInfo(
        // Generic descriptor names (manual IP, or no UPnP description) are
        // replaced by "LG <model>" without the region suffix (".DMVQLWE").
        name: device.name.startsWith('LG webOS TV') && (model ?? device.model) != null
            ? 'LG ${(model ?? device.model)!.split('.').first}'
            : device.name,
        model: model ?? device.model,
        softwareVersion: version,
        extra: {
          ..._state.info.extra,
          for (final e in extra.entries)
            if (e.value != null) e.key: e.value!,
        },
      ),
    );
    if (vol != null) s = _applyVolume(s, vol.payload);
    if (inputs != null) s = s.copyWith(inputs: _parseInputs(inputs.payload));
    if (apps != null) s = s.copyWith(apps: _parseApps(apps.payload));
    if (fg != null) s = _applyForeground(s, fg.payload);
    if (power != null) s = _applyPower(s, power.payload);
    _set(s);
    if (conn != null) await _storeMacs(conn.payload);
  }

  Future<void> _storeMacs(Map<String, Object?> p) async {
    final macs = <String>[];
    for (final k in ['wiredInfo', 'wifiInfo']) {
      final info = p[k];
      if (info is Map && info['macAddress'] is String) {
        final m = normalizeMac(info['macAddress'] as String);
        if (m != null) macs.add(m);
      }
    }
    final r = _record;
    if (r == null || macs.isEmpty) return;
    if (r.macAddresses.join() != macs.join()) {
      _record = r.copyWith(macAddresses: macs);
      await _adapter.credentials.save(_record!);
    }
    final ok = CapabilityState(
      SupportStatus.supported,
      evidence: CapabilityEvidence.protocolDefault,
      reason: 'Requires "Turn on via Wi-Fi/LAN" on the TV; delivery unconfirmed',
    );
    _setCaps(_caps.merge({DeviceCapability.wakeOnLan: ok, DeviceCapability.powerOn: ok}));
    _log.info('lg', 'MAC address(es) for Wake-on-LAN stored (${macs.length})');
  }

  void _subscribeState() {
    final c = _client;
    if (c == null) return;
    var gotAny = false;
    void listen(String uri, DeviceState Function(DeviceState, Map<String, Object?>) apply) {
      _subs.add(
        c.subscribe(uri).listen((m) {
          if (m.isError) {
            _log.info('lg', 'subscription $uri → ${m.errorText}');
            return;
          }
          if (!gotAny) {
            gotAny = true;
            _refine(DeviceCapability.stateSubscription, SupportStatus.supported, CapabilityEvidence.observedResponse);
          }
          _set(apply(_state, m.payload));
        }, onError: (Object _) {}),
      );
    }

    listen(Endpoints.getVolume, _applyVolume);
    listen(Endpoints.getForegroundAppInfo, _applyForeground);
    listen(Endpoints.getPowerState, _applyPower);
  }

  // ------------------------------------------------------------- parsing --

  /// Maps webOS `getPowerState` strings onto [PowerState] (unknown → null).
  static PowerState? mapPowerState(String? raw) => switch (raw) {
    // "Screen Off" / "Screen Saver": the TV is on (audio keeps playing) with
    // the panel dark, as in aiowebostv's _is_tv_on. The raw string is kept
    // in DeviceState.powerState for anyone who needs the distinction.
    'Active' || 'Screen Off' || 'Screen Saver' => PowerState.on,
    'Active Standby' => PowerState.standby,
    'Suspend' || 'Power Off' => PowerState.off,
    'Power On Pending' ||
    'Request Power Off' ||
    'Request Suspend' ||
    'Request Active Standby' => PowerState.transitioning,
    _ => null,
  };

  DeviceState _applyPower(DeviceState s, Map<String, Object?> p) {
    final raw = _str(p['state']);
    return s.copyWith(powerState: raw, power: mapPowerState(raw));
  }

  static String? _str(Object? v) {
    if (v == null) return null;
    final s = '$v';
    if (s.isEmpty) return null;
    return s.length > 128 ? s.substring(0, 128) : s;
  }

  DeviceInfo _mergeInfo(Map<String, String?> extra) => DeviceInfo(
    name: _state.info.name ?? device.name,
    model: _state.info.model ?? device.model,
    softwareVersion: _state.info.softwareVersion,
    extra: {
      ..._state.info.extra,
      for (final e in extra.entries)
        if (e.value != null) e.key: e.value!,
    },
  );

  static int? _vol(Object? v) => v is int && v >= 0 && v <= 100 ? v : null;

  /// Handles both `{volume, muted}` and `{volumeStatus: {volume, muteStatus}}`.
  static DeviceState _applyVolume(DeviceState s, Map<String, Object?> p) {
    final vs = p['volumeStatus'];
    if (vs is Map) {
      return s.copyWith(volume: _vol(vs['volume']), muted: vs['muteStatus'] is bool ? vs['muteStatus'] as bool : null);
    }
    final muted = p['muted'] ?? p['mute'];
    return s.copyWith(volume: _vol(p['volume']), muted: muted is bool ? muted : null);
  }

  static List<NamedItem> _parseInputs(Map<String, Object?> p) => [
    if (p['devices'] is List)
      for (final d in (p['devices'] as List).take(32))
        if (d is Map && d['id'] is String) NamedItem(d['id'] as String, _str(d['label']) ?? d['id'] as String),
  ];

  static List<NamedItem> _parseApps(Map<String, Object?> p) => [
    if (p['launchPoints'] is List)
      for (final a in (p['launchPoints'] as List).take(300))
        if (a is Map && a['id'] is String)
          NamedItem(
            a['id'] as String,
            _str(a['title']) ?? a['id'] as String,
            iconUrl: _str(a['largeIcon']) ?? _str(a['icon']),
          ),
  ];

  DeviceState _applyForeground(DeviceState s, Map<String, Object?> p) {
    final appId = _str(p['appId']);
    if (appId == null) return s;
    // HDMI inputs run as apps (e.g. com.webos.app.hdmi1).
    final hdmi = RegExp(r'^com\.webos\.app\.hdmi(\d)$').firstMatch(appId);
    return s.copyWith(currentAppId: appId, currentInputId: hdmi == null ? null : 'HDMI_${hdmi.group(1)}');
  }

  // ------------------------------------------------------------ commands --

  static final _safeId = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');

  @override
  Future<CommandResult> execute(DeviceCommand command) async {
    // Power-on is the one command meant for a TV that is off: it uses
    // Wake-on-LAN with MACs from the stored pairing record, no session needed.
    if (command is PowerOn && !_disposed && _state.connection != ConnectionStatus.connected) {
      _record ??= await _loadRecordOffline();
      if (_record == null) {
        return const CommandUnsupported(
          DeviceCapability.powerOn,
          CapabilityState(SupportStatus.unknown, reason: 'No stored pairing/MAC for this TV'),
        );
      }
      _log.info('cmd', '→ ${command.name} (offline, Wake-on-LAN)');
      return _powerOn();
    }
    if (_disposed || _client == null || _state.connection != ConnectionStatus.connected) {
      return const CommandFailed(NotConnectedFailure());
    }
    if (_state.pairing != PairingStatus.paired) {
      return CommandUnsupported(
        command.requiredCapability,
        const CapabilityState(SupportStatus.unknown, reason: 'Pair with the TV first'),
      );
    }
    final gate = checkCapability(_caps, command);
    if (gate != null) return gate;
    _log.info('cmd', '→ ${command.name}');
    try {
      final result = await _dispatch(command);
      _log.info('cmd', '← ${command.name}: $result');
      return result;
    } on DeviceException catch (e) {
      _log.warning('cmd', '← ${command.name}: ${e.error}');
      return CommandFailed(e.error);
    }
  }

  Future<CommandResult> _dispatch(DeviceCommand command) async {
    switch (command) {
      case VolumeStep(:final direction):
        return _ssap(command, direction == StepDirection.up ? Endpoints.volumeUp : Endpoints.volumeDown);
      case SetVolume(:final level):
        return _ssap(command, Endpoints.setVolume, {'volume': level});
      case SetMute(:final muted):
        return _ssap(command, Endpoints.setMute, {'mute': muted});
      case ChannelStep(:final direction):
        return _ssap(command, direction == StepDirection.up ? Endpoints.channelUp : Endpoints.channelDown);
      case MediaControl(action: MediaAction.playPause):
        // No toggle endpoint on webOS; UI uses explicit play/pause instead.
        return const CommandFailed(InvalidInputFailure('webOS has no play/pause toggle; use play or pause'));
      case MediaControl(:final action):
        return _ssap(command, switch (action) {
          MediaAction.play => Endpoints.mediaPlay,
          MediaAction.pause => Endpoints.mediaPause,
          MediaAction.stop => Endpoints.mediaStop,
          MediaAction.rewind => Endpoints.mediaRewind,
          MediaAction.fastForward => Endpoints.mediaFastForward,
          MediaAction.playPause => throw StateError('handled above'),
        });
      case LaunchApp(:final appId):
        if (!_safeId.hasMatch(appId)) return const CommandFailed(InvalidInputFailure('Invalid app id'));
        return _ssap(command, Endpoints.launch, {'id': appId});
      case SwitchInput(:final inputId):
        if (!_safeId.hasMatch(inputId)) return const CommandFailed(InvalidInputFailure('Invalid input id'));
        return _ssap(command, Endpoints.switchInput, {'inputId': inputId});
      case SendText(:final text):
        if (text.isEmpty || text.length > 256) {
          return const CommandFailed(InvalidInputFailure('Text must be 1–256 characters'));
        }
        // `replace` MUST be a boolean: webOS release 11.2 silently drops
        // insertText (no reply at all) when it is the integer 0 that older
        // clients send (physically verified, Phase 01-B T3/T4).
        return _acknowledgedOnly(
          await _ssap(command, Endpoints.insertText, {'text': text, 'replace': false}),
          'TV accepted the text; it only appears if a system text field is focused',
        );
      case DeleteText(:final count):
        return _acknowledgedOnly(await _ssap(command, Endpoints.deleteCharacters, {'count': count}), null);
      case TogglePower() || ToggleMute():
        // webOS has explicit power/mute endpoints; toggles are not offered.
        return CommandUnsupported(command.requiredCapability, _caps[command.requiredCapability]);
      case SendEnter():
        return _acknowledgedOnly(await _ssap(command, Endpoints.sendEnterKey), null);
      case PowerOff():
        return _powerOff();
      case PowerOn():
        return _powerOn();
      case Navigate(:final key):
        return _pointerSend(command, buttonFrame(navigationButtonNames[key]!));
      case PointerMove(:final dx, :final dy):
        return _pointerSend(command, moveFrame(dx, dy));
      case PointerClick():
        return _pointerSend(command, clickFrame);
      case PointerScroll(:final dx, :final dy):
        return _pointerSend(command, scrollFrame(dx, dy));
      case RefreshState():
        await _refreshInfo();
        return const CommandSucceeded(detail: 'state refreshed');
    }
  }

  /// IME calls are acknowledged whether or not a text field is focused
  /// (Phase 01-B T5), so success is never reported beyond `acknowledged`.
  CommandResult _acknowledgedOnly(CommandResult r, String? detail) =>
      r is CommandSucceeded ? CommandSucceeded(delivery: DeliveryLevel.acknowledged, detail: detail ?? r.detail) : r;

  Future<CommandResult> _ssap(DeviceCommand command, String uri, [Map<String, Object?>? payload]) async {
    final c = _client;
    if (c == null) return const CommandFailed(NotConnectedFailure());
    final r = await c.request(uri, payload: payload);
    final cap = command.requiredCapability;
    if (r.isError) {
      if (isCapabilityRejection(r)) {
        _refine(cap, SupportStatus.unsupported, CapabilityEvidence.observedRejection, r.errorText);
        return CommandUnsupported(cap, _caps[cap]);
      }
      return CommandFailed(deviceErrorFrom(r));
    }
    _refine(cap, SupportStatus.supported, CapabilityEvidence.observedResponse);
    return const CommandSucceeded();
  }

  Future<CommandResult> _powerOff() async {
    final c = _client;
    if (c == null) return const CommandFailed(NotConnectedFailure());
    try {
      final r = await c.request(Endpoints.turnOff, timeout: _adapter.powerOffAckTimeout);
      if (r.isError) {
        if (isCapabilityRejection(r)) {
          _refine(
            DeviceCapability.powerOff,
            SupportStatus.unsupported,
            CapabilityEvidence.observedRejection,
            r.errorText,
          );
          return CommandUnsupported(DeviceCapability.powerOff, _caps[DeviceCapability.powerOff]);
        }
        return CommandFailed(deviceErrorFrom(r));
      }
      _refine(DeviceCapability.powerOff, SupportStatus.supported, CapabilityEvidence.observedResponse);
      return const CommandSucceeded();
    } on DeviceException catch (e) {
      // TVs often drop the socket before acknowledging. Never re-send.
      if (e.error is TimeoutFailure || e.error is ConnectionFailure) {
        return const CommandSucceeded(
          delivery: DeliveryLevel.sent,
          detail: 'Sent; TV did not acknowledge (normal when it powers off)',
        );
      }
      rethrow;
    }
  }

  Future<CommandResult> _powerOn() async {
    final macs = _record?.macAddresses ?? const [];
    if (macs.isEmpty) {
      return CommandUnsupported(DeviceCapability.powerOn, _caps[DeviceCapability.powerOn]);
    }
    // Same local-only policy as every other send (R-7): the magic packet's
    // directed-broadcast target is derived from the validated address only.
    final dest = await _adapter.destinationCheck(_host);
    if (!dest.allowed) return CommandFailed(dest.error ?? const InvalidInputFailure('Destination not allowed'));
    try {
      for (final m in macs) {
        await _adapter.wakeOnLan(m, dest.address!.address);
      }
    } on Object catch (e) {
      return CommandFailed(ConnectionFailure('Wake-on-LAN send failed: ${e.runtimeType}'));
    }
    // A magic packet proves nothing, and on webOS release 11.2 neither does a
    // reply: after power-off the TV keeps answering SSAP (same deviceUUID)
    // and reports getPowerState "Active" while the screen is dark (Phase 02
    // physical cycle C3). So the best honest result is `acknowledged` =
    // "the same TV is reachable again"; never `confirmed`.
    final expected = _record?.deviceUuid.toLowerCase();
    final deadline = DateTime.now().add(_adapter.wakeConfirmTimeout);
    while (!_disposed && DateTime.now().isBefore(deadline)) {
      final uuid = await _adapter.identifyHost(_host);
      if (uuid != null && uuid == expected) {
        return const CommandSucceeded(
          delivery: DeliveryLevel.acknowledged,
          detail: 'TV is reachable after Wake-on-LAN; screen state cannot be verified on this platform',
        );
      }
      if (uuid != null) {
        return const CommandFailed(TrustFailure('A different device answered at this address after Wake-on-LAN'));
      }
      await Future<void>.delayed(_adapter.wakeProbeInterval);
    }
    return CommandSucceeded(
      delivery: DeliveryLevel.sent,
      detail: 'Wake-on-LAN sent; TV did not answer within ${_adapter.wakeConfirmTimeout.inSeconds} s',
    );
  }

  Future<LgPairingRecord?> _loadRecordOffline() async {
    final uuid = await _resolveUuid();
    return uuid == null ? null : _adapter.credentials.load(uuid);
  }

  Future<PointerChannel> _ensurePointer() {
    final existing = _pointer;
    if (existing != null && !existing.isClosed) return Future.value(existing);
    return _pointerOpening ??= () async {
      final gen = _session;
      try {
        final c = _client;
        if (c == null) throw const DeviceException(NotConnectedFailure());
        final r = await c.request(Endpoints.getPointerInputSocket);
        if (_isStale(gen)) throw const DeviceException(NotConnectedFailure());
        if (r.isError) {
          throw DeviceException(isCapabilityRejection(r) ? DeviceRejected(r.errorText) : deviceErrorFrom(r));
        }
        final uri = validatePointerSocketPath(r.payload['socketPath'], host: _connectHost, port: _adapter.port);
        if (uri == null) {
          throw const DeviceException(
            ProtocolFailure('TV returned an unacceptable pointer socket URL (must be wss on the same host/port)'),
          );
        }
        final trust = LgTlsTrust(host: _connectHost, port: _adapter.port, pinnedSha256: _record?.certSha256);
        final p = await PointerChannel.open(uri, trust, _adapter.socketFactory, _adapter.connectTimeout);
        if (_isStale(gen)) {
          await p.close(); // session ended while opening: don't leak or reuse it
          throw const DeviceException(NotConnectedFailure());
        }
        _pointer = p;
        _log.info('lg', 'Pointer input socket opened');
        return p;
      } finally {
        if (!_isStale(gen)) _pointerOpening = null;
      }
    }();
  }

  Future<CommandResult> _pointerSend(DeviceCommand command, String frame) async {
    final cap = command.requiredCapability;
    try {
      final p = await _ensurePointer();
      p.send(frame);
    } on DeviceException catch (e) {
      if (e.error is DeviceRejected) {
        _refine(
          DeviceCapability.navigation,
          SupportStatus.unsupported,
          CapabilityEvidence.observedRejection,
          e.error.message,
        );
        _refine(
          DeviceCapability.pointer,
          SupportStatus.unsupported,
          CapabilityEvidence.observedRejection,
          e.error.message,
        );
        return CommandUnsupported(cap, _caps[cap]);
      }
      rethrow;
    }
    // The pointer socket has no acknowledgement frames.
    return const CommandSucceeded(
      delivery: DeliveryLevel.sent,
      detail: 'Sent on pointer socket (protocol has no acknowledgement)',
    );
  }
}
