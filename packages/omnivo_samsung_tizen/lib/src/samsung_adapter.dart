/// Samsung Tizen (2016+) remote-control WebSocket implementation of the
/// Omnivo core.
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';

import 'channel_client.dart';
import 'credentials.dart';
import 'device_info.dart';
import 'protocol.dart';
import 'tls_trust.dart';
import 'transport.dart';
import 'wake_on_lan.dart';

/// Outcome of [SamsungTizenAdapter.identify]. Exhaustively switchable.
sealed class SamsungIdentifyResult {
  const SamsungIdentifyResult();
}

/// A supported 2016+ Tizen TV.
final class SamsungTvIdentified extends SamsungIdentifyResult {
  const SamsungTvIdentified(this.info, this.address);
  final SamsungDeviceInfo info;
  final String address;
}

/// A Samsung TV of a generation Omnivo explicitly does not support
/// (2014–2015 H/J encrypted pairing).
final class SamsungUnsupportedGeneration extends SamsungIdentifyResult {
  const SamsungUnsupportedGeneration(this.info, this.reason);
  final SamsungDeviceInfo info;
  final String reason;
}

/// Not a Samsung Tizen TV, unreachable, refused destination or cancelled.
final class SamsungNotRecognised extends SamsungIdentifyResult {
  const SamsungNotRecognised(this.error);
  final DeviceError error;
}

const String _hjUnsupported =
    'This Samsung TV uses the 2014–2015 (H/J series) encrypted pairing protocol, which Omnivo does not support';

final class SamsungTizenAdapter implements DeviceAdapter {
  SamsungTizenAdapter({
    required CredentialStore credentials,
    DiagnosticLog? log,
    this.clientName = 'Omnivo',
    this.restPort = samsungPlainPort,
    this.plainPort = samsungPlainPort,
    this.tlsPort = samsungTlsPort,
    SamsungSocketFactory? socketFactory,
    DeviceInfoFetcher? deviceInfoFetcher,
    HostLookup? hostLookup,
    SsdpClient? ssdp,
    SamsungWakeSender? wakeOnLan,
    this.connectTimeout = const Duration(seconds: 5),
    this.restTimeout = const Duration(seconds: 3),
    this.requestTimeout = const Duration(seconds: 5),
    this.storedPairingTimeout = const Duration(seconds: 5),
    this.pairingTimeout = const Duration(seconds: 30),
    this.wakeConfirmTimeout = const Duration(seconds: 25),
    this.wakeProbeInterval = const Duration(seconds: 2),
    this.maxFrameLength = samsungMaxFrameLength,
    this.maxMalformedFrames = 20,
    this.floodMaxFrames = 200,
    this.floodWindow = const Duration(seconds: 1),
  }) : credentials = SamsungCredentialRepository(credentials),
       log = log ?? DiagnosticLog(),
       socketFactory = socketFactory ?? IoSamsungSocket.connect,
       deviceInfoFetcher = deviceInfoFetcher ?? fetchDeviceInfoBody,
       hostLookup = hostLookup ?? InternetAddress.lookup,
       ssdp = ssdp ?? SsdpClient(),
       wakeOnLan = wakeOnLan ?? sendSamsungWakeOnLan;

  static const id = 'samsung-tizen';
  static const ssdpSearchTarget = 'urn:samsung.com:device:RemoteControlReceiver:1';
  static const manualPrefix = 'host-';

  final SamsungCredentialRepository credentials;
  final DiagnosticLog log;

  /// Shown in the TV's device list (sent base64-encoded as `name`).
  final String clientName;
  final int restPort;
  final int plainPort;
  final int tlsPort;
  final SamsungSocketFactory socketFactory;
  final DeviceInfoFetcher deviceInfoFetcher;
  final HostLookup hostLookup;
  final SsdpClient ssdp;
  final SamsungWakeSender wakeOnLan;
  final Duration connectTimeout;
  final Duration restTimeout;
  final Duration requestTimeout;

  /// How long a reconnect with stored credentials may wait for
  /// `ms.channel.connect` before giving up (a TV still showing a prompt).
  final Duration storedPairingTimeout;

  /// How long the user has to press "Allow" (HA uses 31 s).
  final Duration pairingTimeout;
  final Duration wakeConfirmTimeout;
  final Duration wakeProbeInterval;
  final int maxFrameLength;
  final int maxMalformedFrames;
  final int floodMaxFrames;
  final Duration floodWindow;

  @override
  String get adapterId => id;

  @override
  String get displayName => 'Samsung Tizen TV';

  @override
  List<DeviceDiscoveryProvider> get discoveryProviders => [SamsungSsdpDiscoveryProvider(this)];

  /// Unauthenticated identification: validates [host] as a local
  /// destination, then GETs the REST device info. Sends no token, opens no
  /// WebSocket (which could raise a prompt). Never throws.
  Future<SamsungIdentifyResult> identify(String host, {Duration? timeout, CancellationToken? cancel}) async {
    // One deadline shared by name resolution and the REST request.
    final total = timeout ?? restTimeout;
    final sw = Stopwatch()..start();
    final dest = await resolveLocalDestination(host, lookup: hostLookup, timeout: total);
    if (!dest.allowed) return SamsungNotRecognised(dest.error ?? const InvalidInputFailure('Destination refused'));
    if (cancel?.isCancelled ?? false) return const SamsungNotRecognised(CancelledFailure());
    final remaining = total - sw.elapsed;
    if (remaining <= Duration.zero) {
      return SamsungNotRecognised(TimeoutFailure('Identification timed out', timeout: total));
    }
    final address = dest.address!.address;
    final info = await loadSamsungDeviceInfo(
      address,
      port: restPort,
      timeout: remaining,
      fetcher: deviceInfoFetcher,
      cancel: cancel,
    );
    if (cancel?.isCancelled ?? false) return const SamsungNotRecognised(CancelledFailure());
    if (info == null) {
      return const SamsungNotRecognised(ConnectionFailure('No Samsung device information at this host'));
    }
    if (info.generation == SamsungGeneration.encryptedHJ) return SamsungUnsupportedGeneration(info, _hjUnsupported);
    return SamsungTvIdentified(info, address);
  }

  int portFor(SamsungGeneration g) => g == SamsungGeneration.tizenToken ? tlsPort : plainPort;

  DeviceDescriptor descriptorFor(SamsungDeviceInfo info, String host) => DeviceDescriptor(
    id: DeviceId(id, info.deviceId),
    adapterId: id,
    type: DeviceType.tv,
    name: info.name ?? 'Samsung TV',
    manufacturer: 'Samsung',
    model: info.modelName,
    transport: ConnectionTransport(kind: TransportKind.lan, host: host, port: portFor(info.generation)),
  );

  @override
  DeviceDescriptor? descriptorForManualHost(String input) {
    final host = normalizeManualHost(input);
    if (host == null) return null;
    final literal = InternetAddress.tryParse(host);
    if (literal != null && !isLocalAddress(literal)) return null; // public IPs refused up front
    return DeviceDescriptor(
      id: DeviceId(id, '$manualPrefix$host'),
      adapterId: id,
      type: DeviceType.tv,
      name: 'Samsung TV ($host)',
      manufacturer: 'Samsung',
      transport: ConnectionTransport(kind: TransportKind.lan, host: host, port: restPort),
    );
  }

  @override
  Future<DeviceDescriptor?> probeHost(
    String input, {
    Duration timeout = const Duration(seconds: 4),
    CancellationToken? cancel,
  }) async {
    try {
      final host = normalizeManualHost(input);
      if (host == null) return null;
      final r = await identify(host, timeout: timeout, cancel: cancel);
      if (cancel?.isCancelled ?? false) return null;
      return switch (r) {
        SamsungTvIdentified(:final info) => descriptorFor(info, host),
        SamsungUnsupportedGeneration() || SamsungNotRecognised() => null,
      };
    } on Object {
      return null;
    }
  }

  @override
  SamsungTizenConnection createConnection(DeviceDescriptor device) {
    if (device.adapterId != id) throw ArgumentError('Not a Samsung Tizen device: ${device.id}');
    if (device.transport.host == null) throw ArgumentError('Samsung device without host');
    return SamsungTizenConnection._(this, device);
  }
}

/// SSDP discovery for `urn:samsung.com:device:RemoteControlReceiver:1`.
/// The SSDP UDN is a sub-device id, so every responder is confirmed through
/// the REST device info, whose `duid` is the device id (same id as
/// probeHost). Unsupported generations are reported via `onError`.
final class SamsungSsdpDiscoveryProvider implements DeviceDiscoveryProvider {
  SamsungSsdpDiscoveryProvider(this._adapter);
  final SamsungTizenAdapter _adapter;

  @override
  String get id => 'ssdp';

  @override
  Stream<DiscoveredDevice> discover({
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    final seenHosts = <String>{};
    final seenIds = <String>{};
    final responses = _adapter.ssdp.search(
      SamsungTizenAdapter.ssdpSearchTarget,
      timeout: timeout,
      cancel: cancel,
      onError: onError,
    );
    await for (final r in responses) {
      if (cancel?.isCancelled ?? false) return;
      final host = r.from.address;
      if (!isLocalAddress(r.from) || !seenHosts.add(host)) continue;
      final result = await _adapter.identify(host, timeout: const Duration(seconds: 2), cancel: cancel);
      if (cancel?.isCancelled ?? false) return;
      switch (result) {
        case SamsungTvIdentified(:final info):
          if (!seenIds.add(info.deviceId)) continue;
          _adapter.log.info('discovery', 'SSDP: Samsung Tizen TV at $host (${info.modelName ?? 'model unknown'})');
          yield DiscoveredDevice(descriptor: _adapter.descriptorFor(info, host), source: id, seenAt: DateTime.now());
        case SamsungUnsupportedGeneration(:final reason):
          onError?.call(ProtocolFailure(reason));
        case SamsungNotRecognised():
          break;
      }
    }
  }
}

enum _HandshakeKind { accepted, denied, channelTimeout, failed }

final class _Handshake {
  const _Handshake(this.kind, {this.message, this.error});
  final _HandshakeKind kind;
  final SamsungMessage? message;
  final DeviceError? error;
}

final class SamsungTizenConnection implements DeviceConnection, PairingProvider {
  SamsungTizenConnection._(this._adapter, this.device);

  final SamsungTizenAdapter _adapter;
  @override
  final DeviceDescriptor device;

  final _events = StreamController<DeviceEvent>.broadcast(sync: true);
  DeviceState _state = const DeviceState();
  CapabilitySet _caps = CapabilitySet();
  SamsungChannelClient? _client;
  SamsungChannelClient? _pairingClient;
  StreamSubscription<SamsungMessage>? _clientSub;
  SamsungDeviceInfo? _info;
  SamsungPairingRecord? _record;
  String? _address;
  bool _imeOpen = false;
  bool _disposed = false;
  Future<void>? _connecting;
  Future<PairingStatus>? _pairingFuture;

  /// Session generation: bumped on every teardown so async work from an
  /// older session cannot touch state or keep sockets.
  int _session = 0;
  bool _isStale(int gen) => gen != _session || _disposed;

  DiagnosticLog get _log => _adapter.log;
  String get _host => device.transport.host!;
  bool get _isManual => device.id.localId.startsWith(SamsungTizenAdapter.manualPrefix);

  /// REST device info observed at the last connect.
  SamsungDeviceInfo? get deviceInfo => _info;

  /// True while the TV reports its on-screen keyboard as open.
  bool get imeOpen => _imeOpen;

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
  Set<PairingMethod> get methods => const {PairingMethod.userApproval};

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

  static const _media = [
    MediaAction.play,
    MediaAction.pause,
    MediaAction.stop,
    MediaAction.rewind,
    MediaAction.fastForward,
  ];

  CapabilityState get _textState => _imeOpen
      ? const CapabilityState(
          SupportStatus.supported,
          evidence: CapabilityEvidence.observedResponse,
          reason: 'TV keyboard is open (ms.remote.imeStart)',
          constraints: [MaxLengthConstraint(maxTextLength)],
        )
      : const CapabilityState(
          SupportStatus.temporarilyUnavailable,
          evidence: CapabilityEvidence.protocolDefault,
          reason: 'Only works while a text field/keyboard is open on the TV',
          constraints: [MaxLengthConstraint(maxTextLength)],
        );

  CapabilityState get _wakeState => _record?.mac == null
      ? const CapabilityState(SupportStatus.unknown, reason: 'TV did not report a valid MAC address')
      : const CapabilityState(
          SupportStatus.supported,
          evidence: CapabilityEvidence.protocolDefault,
          reason: 'Wake-on-LAN; requires network standby on the TV; delivery unconfirmed unless the TV answers',
        );

  /// Capabilities of a paired 2016+ Tizen TV from protocol sources.
  CapabilitySet _protocolDefaults() {
    const d = CapabilityEvidence.protocolDefault;
    CapabilityState sup([String? r, List<CapabilityConstraint> c = const []]) =>
        CapabilityState(SupportStatus.supported, evidence: d, reason: r, constraints: c);
    CapabilityState uns(String r) => CapabilityState(SupportStatus.unsupported, evidence: d, reason: r);
    return CapabilitySet({
      DeviceCapability.volumeStep: sup('KEY_VOLUP/KEY_VOLDOWN; no acknowledgement'),
      DeviceCapability.channelStep: sup('KEY_CHUP/KEY_CHDOWN; no acknowledgement'),
      DeviceCapability.navigation: sup('Remote keys; no acknowledgement', [
        OptionsConstraint(navigationKeyCodes.keys.map((k) => k.name)),
      ]),
      DeviceCapability.mediaPlayback: sup('Media keys; no acknowledgement; no play/pause toggle key', [
        OptionsConstraint(_media.map((a) => a.name)),
      ]),
      DeviceCapability.muteToggle: sup('KEY_MUTE toggles; mute state is not reported'),
      DeviceCapability.powerToggle: sup(
        _info?.frameTv ?? false
            ? 'KEY_POWER; on Frame TVs a short press may only toggle Art Mode'
            : 'KEY_POWER toggles on/standby; no acknowledgement',
      ),
      DeviceCapability.appLaunch: sup('ed.apps.launch; no acknowledgement'),
      // Established only when the TV answers ed.installedApp.get (_applyApps).
      DeviceCapability.appList: const CapabilityState(
        SupportStatus.unknown,
        reason: 'ed.installedApp.get; waiting for the TV to list its apps',
      ),
      DeviceCapability.inputSwitch: sup('Source keys only (KEY_TV, KEY_HDMI); no explicit input selection', [
        OptionsConstraint(sourceKeyCodes.keys),
      ]),
      DeviceCapability.deviceInfo: const CapabilityState(
        SupportStatus.supported,
        evidence: CapabilityEvidence.observedResponse,
        reason: 'REST /api/v2/',
      ),
      DeviceCapability.textInput: _textState,
      DeviceCapability.powerOn: _wakeState,
      DeviceCapability.wakeOnLan: _wakeState,
      DeviceCapability.powerOff: uns('No explicit power-off on 2016+ Tizen; only the KEY_POWER toggle'),
      DeviceCapability.volumeSet: uns('Not available over the remote-control API'),
      DeviceCapability.mute: uns('Only a mute toggle exists; explicit mute on/off is not available'),
      DeviceCapability.inputList: uns('The remote-control API does not list inputs'),
      DeviceCapability.pointer: uns('Not implemented: pointer protocol not fully sourced'),
      DeviceCapability.textDelete: uns('No sourced delete command'),
      DeviceCapability.stateSubscription: uns('No state subscription in the remote-control API'),
    });
  }

  DeviceInfo _deviceInfoFrom(SamsungDeviceInfo i) => DeviceInfo(
    name: i.name ?? device.name,
    model: i.modelName ?? device.model,
    extra: {..._state.info.extra, ...i.diagnostics},
  );

  DeviceState _applyInfo(DeviceState s, SamsungDeviceInfo i) =>
      s.copyWith(info: _deviceInfoFrom(i), powerState: i.powerStateRaw, power: i.power);

  // ------------------------------------------------------------ lifecycle --

  @override
  Future<void> connect({CancellationToken? cancel}) {
    if (_disposed) throw StateError('Connection disposed');
    if (_state.connection == ConnectionStatus.connected) return Future.value();
    return _connecting ??= _connect(cancel).whenComplete(() => _connecting = null);
  }

  Future<void> _fail(int gen, DeviceError e) async {
    if (_isStale(gen)) return;
    _log.warning('samsung', 'Connect aborted: $e');
    final c = _client;
    _client = null;
    await _clientSub?.cancel();
    _clientSub = null;
    await c?.close();
    _setConnection(ConnectionStatus.failed, e);
  }

  Future<void> _connect(CancellationToken? cancel) async {
    final gen = _session;
    _setConnection(ConnectionStatus.connecting);

    final dest = await resolveLocalDestination(_host, lookup: _adapter.hostLookup, timeout: _adapter.restTimeout);
    if (_isStale(gen)) return;
    if (!dest.allowed) return _fail(gen, dest.error ?? const InvalidInputFailure('Destination refused'));
    if (cancel?.isCancelled ?? false) return _fail(gen, const CancelledFailure());
    final address = dest.address!.address;
    _address = address;

    final info = await loadSamsungDeviceInfo(
      address,
      port: _adapter.restPort,
      timeout: _adapter.restTimeout,
      fetcher: _adapter.deviceInfoFetcher,
      cancel: cancel,
    );
    if (_isStale(gen)) return;
    if (cancel?.isCancelled ?? false) return _fail(gen, const CancelledFailure());
    if (info == null) {
      return _fail(gen, const ConnectionFailure('The TV did not answer the device-info request (is it on?)'));
    }
    if (!_isManual && info.deviceId != device.id.localId) {
      return _fail(gen, const TrustFailure('A different TV now answers at this address'));
    }
    if (info.generation == SamsungGeneration.encryptedHJ) return _fail(gen, const ProtocolFailure(_hjUnsupported));
    _info = info;
    _set(_applyInfo(_state, info));
    _log.info('samsung', 'Device info: ${info.modelName ?? 'model unknown'}, generation ${info.generation.name}');

    var record = await _adapter.credentials.load(info.deviceId);
    if (_isStale(gen)) return;
    if (record != null && record.secure && info.generation != SamsungGeneration.tizenToken) {
      return _fail(
        gen,
        const TrustFailure(
          'This TV was paired over TLS but now reports no token support. Refusing a plaintext downgrade; '
          'forget the device and pair again if this is expected.',
        ),
      );
    }
    if (record != null && !record.secure && info.generation == SamsungGeneration.tizenToken) {
      record = null; // stale plain record; TLS pairing required now
    }
    if (record != null && info.wifiMac != null && record.mac != info.wifiMac) {
      record = record.copyWith(mac: info.wifiMac);
      await _adapter.credentials.save(record);
      if (_isStale(gen)) return;
    }
    _record = record;

    if (record == null) {
      _setCaps(CapabilitySet());
      _setConnection(ConnectionStatus.connected);
      if (_state.pairing != PairingStatus.unpaired) _setPairing(PairingStatus.unpaired);
      _log.info('samsung', 'Connected (not paired). Capabilities unknown until pairing.');
      return;
    }

    final SamsungChannelClient client;
    try {
      (client, _) = await _openChannel(address, record: record);
    } on SamsungDeviceException catch (e) {
      return _fail(gen, e.error);
    }
    if (_isStale(gen)) {
      await client.close();
      return;
    }
    _client = client;
    final hs = await _handshake(client, _adapter.storedPairingTimeout, cancel);
    if (_isStale(gen)) return;
    switch (hs.kind) {
      case _HandshakeKind.accepted:
        final newToken = hs.message!.token;
        if (record.secure && newToken != null && newToken != record.token) {
          record = record.copyWith(token: newToken);
          _record = record;
          await _adapter.credentials.save(record);
          _log.info('samsung', 'TV issued a new token; stored in secure storage');
        }
        await _adapter.credentials.saveHostAlias(_host, record.deviceId);
        if (_isStale(gen)) return;
        _attach(client);
        _setConnection(ConnectionStatus.connected);
        _setPairing(PairingStatus.paired);
        _log.info('samsung', 'Connected with stored pairing (${record.secure ? 'wss' : 'ws'})');
        await _afterPaired();
      case _HandshakeKind.denied:
        await _adapter.credentials.delete(record.deviceId);
        await _adapter.credentials.deleteHostAlias(_host);
        _record = null;
        await _fail(gen, const AuthorizationFailure('The TV no longer accepts this pairing. Pair again.'));
        _setPairing(PairingStatus.unpaired);
      case _HandshakeKind.channelTimeout:
        await _fail(gen, const ConnectionFailure('The TV channel timed out (TV may be in standby)'));
      case _HandshakeKind.failed:
        final e = hs.error!;
        await _fail(
          gen,
          e is TimeoutFailure
              ? const AuthorizationFailure(
                  'The TV did not accept the stored pairing in time (it may be asking for approval). Pair again.',
                )
              : e,
        );
    }
  }

  /// Opens the channel. With a secure [record], the token is attached only
  /// together with the certificate pin, so it can only reach the pinned TV.
  Future<(SamsungChannelClient, SamsungTlsTrust?)> _openChannel(String address, {SamsungPairingRecord? record}) async {
    final secure = _info!.generation == SamsungGeneration.tizenToken;
    final port = _adapter.portFor(_info!.generation);
    final trust = secure ? SamsungTlsTrust(host: address, port: port, pinnedDer: record?.certDer) : null;
    if (secure && record != null && record.certDer == null) {
      throw const SamsungDeviceException(TrustFailure('Stored pairing has no certificate pin'));
    }
    final token = secure ? record?.token : null;
    final uri = remoteChannelUri(
      host: address,
      port: port,
      secure: secure,
      clientName: _adapter.clientName,
      token: token,
    );
    _log.info(
      'samsung',
      'Opening ${secure ? 'wss' : 'ws'}://${device.transport.uriHost}:$port (token ${token == null ? 'none' : 'attached'})',
    );
    final socket = await _adapter.socketFactory(uri, trust, _adapter.connectTimeout);
    final client = SamsungChannelClient(
      socket,
      log: _log,
      maxFrameLength: _adapter.maxFrameLength,
      maxMalformedFrames: _adapter.maxMalformedFrames,
      floodMaxFrames: _adapter.floodMaxFrames,
      floodWindow: _adapter.floodWindow,
    );
    return (client, trust);
  }

  /// Waits for the first handshake outcome event and classifies it.
  Future<_Handshake> _handshake(SamsungChannelClient client, Duration timeout, CancellationToken? cancel) async {
    try {
      final m = await client.waitFor((m) => handshakeOutcomeEvents.contains(m.event), timeout, cancel: cancel);
      switch (m.event) {
        case SamsungEvents.channelConnect:
          return _Handshake(_HandshakeKind.accepted, message: m);
        case SamsungEvents.channelUnauthorized:
          return const _Handshake(_HandshakeKind.denied);
        case SamsungEvents.channelTimeOut:
          return const _Handshake(_HandshakeKind.channelTimeout);
        case SamsungEvents.error when m.errorMessage == 'unrecognized method value : ms.remote.control':
          return const _Handshake(_HandshakeKind.failed, error: ProtocolFailure(_hjUnsupported));
        default:
          return _Handshake(_HandshakeKind.failed, error: ProtocolFailure('Unexpected handshake event ${m.event}'));
      }
    } on SamsungDeviceException catch (e) {
      return _Handshake(_HandshakeKind.failed, error: e.error);
    }
  }

  void _attach(SamsungChannelClient client) {
    _clientSub = client.messages.listen(_onMessage);
    client.done.then((reason) => _onClientClosed(client, reason));
  }

  void _onMessage(SamsungMessage m) {
    switch (m.event) {
      case SamsungEvents.imeStart:
        _setIme(true);
      case SamsungEvents.imeEnd:
        _setIme(false);
      case SamsungEvents.installedApps:
        _applyApps(m);
      case SamsungEvents.error:
        _log.warning('samsung', 'TV reported ms.error: ${m.errorMessage ?? 'no message'}');
      case SamsungEvents.channelUnauthorized:
        _log.warning('samsung', 'TV revoked authorization during the session');
        unawaited(_revoked());
      default:
        _log.debug('samsung', 'Event ${m.event}');
    }
  }

  /// The TV withdrew this app's authorization mid-session: keys would go
  /// nowhere, so end the session, drop the stale token and require pairing
  /// again (same handling as a denied stored pairing at connect).
  Future<void> _revoked() async {
    final gen = _session;
    final record = _record;
    _record = null;
    if (record != null) {
      await _adapter.credentials.delete(record.deviceId);
      await _adapter.credentials.deleteHostAlias(_host);
    }
    await _fail(gen, const AuthorizationFailure('The TV no longer accepts this pairing. Pair again.'));
    if (_isStale(gen)) return;
    _state = _state.withoutLiveValues();
    _setCaps(CapabilitySet()); // unpaired: nothing is established any more
    _setPairing(PairingStatus.unpaired);
  }

  void _setIme(bool open) {
    if (_imeOpen == open) return;
    _imeOpen = open;
    if (_state.pairing == PairingStatus.paired && _state.connection == ConnectionStatus.connected) {
      _setCaps(_caps.withState(DeviceCapability.textInput, _textState));
    }
  }

  void _applyApps(SamsungMessage m) {
    final apps = parseInstalledApps(m);
    _set(_state.copyWith(apps: [for (final a in apps) NamedItem(a.appId, a.name)]));
    _setCaps(
      _caps.withState(
        DeviceCapability.appList,
        const CapabilityState(
          SupportStatus.supported,
          evidence: CapabilityEvidence.observedResponse,
          reason: 'ed.installedApp.get',
        ),
      ),
    );
  }

  Future<void> _afterPaired() async {
    _setCaps(_protocolDefaults());
    await _requestApps();
  }

  Future<void> _requestApps() async {
    final c = _client;
    if (c == null) return;
    final gen = _session;
    final wait = c.waitFor((m) => m.event == SamsungEvents.installedApps, _adapter.requestTimeout);
    try {
      c.send(encodeInstalledAppsRequest());
    } on Object catch (e) {
      wait.ignore(); // never leave an un-awaited error behind
      if (!_isStale(gen)) _log.info('samsung', 'Installed-app list request not sent (${e.runtimeType})');
      return;
    }
    try {
      await wait; // applied by _onMessage
    } on SamsungDeviceException catch (e) {
      if (!_isStale(gen)) _log.info('samsung', 'Installed-app list: ${e.error.code}');
    }
  }

  @override
  Future<PairingStatus> pair({CancellationToken? cancel, PinProvider? pin}) =>
      _pairingFuture ??= _pair(cancel).whenComplete(() => _pairingFuture = null);

  Future<PairingStatus> _pair(CancellationToken? cancel) async {
    if (_disposed) return PairingStatus.failed;
    if (_state.connection != ConnectionStatus.connected) await connect(cancel: cancel);
    if (_state.connection != ConnectionStatus.connected || _info == null || _address == null) {
      _setPairing(PairingStatus.failed, _state.lastError ?? const NotConnectedFailure());
      return PairingStatus.failed;
    }
    if (_state.pairing == PairingStatus.paired) return PairingStatus.paired;
    final gen = _session;
    final info = _info!;
    final secure = info.generation == SamsungGeneration.tizenToken;
    _log.info('samsung', 'Starting pairing (Allow prompt on the TV)');
    final SamsungChannelClient client;
    final SamsungTlsTrust? trust;
    try {
      (client, trust) = await _openChannel(_address!);
    } on SamsungDeviceException catch (e) {
      _setPairing(PairingStatus.failed, e.error);
      return PairingStatus.failed;
    }
    if (_isStale(gen)) {
      await client.close();
      return PairingStatus.failed;
    }
    // Owned by the session: disconnect()/dispose() close it (withdrawing
    // the prompt) and end this attempt promptly.
    _pairingClient = client;
    _setPairing(PairingStatus.awaitingUserApproval);
    final hs = await _handshake(client, _adapter.pairingTimeout, cancel);
    if (identical(_pairingClient, client)) _pairingClient = null;
    if (_isStale(gen)) {
      await client.close();
      return PairingStatus.failed;
    }
    switch (hs.kind) {
      case _HandshakeKind.accepted:
        final der = trust?.observedDer;
        if (secure && der == null) {
          await client.close();
          _setPairing(PairingStatus.failed, const TrustFailure('No TLS certificate observed'));
          return PairingStatus.failed;
        }
        final token = secure ? hs.message!.token : null;
        final record = SamsungPairingRecord(
          deviceId: info.deviceId,
          secure: secure,
          token: token,
          certDer: secure ? der : null,
          mac: info.wifiMac,
        );
        await _adapter.credentials.save(record);
        await _adapter.credentials.saveHostAlias(_host, record.deviceId);
        if (_isStale(gen)) {
          await client.close();
          return PairingStatus.failed;
        }
        _record = record;
        _client = client;
        _attach(client);
        _log.info(
          'samsung',
          'Paired (${secure ? 'wss, ${token == null ? 'no token issued' : 'token stored'}' : 'ws'}). Stored in secure storage.',
        );
        _setPairing(PairingStatus.paired);
        await _afterPaired();
        return PairingStatus.paired;
      case _HandshakeKind.denied:
        await client.close();
        _log.warning('samsung', 'Pairing denied on the TV');
        _setPairing(PairingStatus.rejected, const AuthorizationFailure('Pairing was denied on the TV'));
        return PairingStatus.rejected;
      case _HandshakeKind.channelTimeout:
        await client.close();
        _setPairing(PairingStatus.failed, const ConnectionFailure('The TV channel timed out (TV may be in standby)'));
        return PairingStatus.failed;
      case _HandshakeKind.failed:
        await client.close(); // closing withdraws a prompt still on screen
        final e = hs.error!;
        if (e is TimeoutFailure) {
          _log.warning('samsung', 'Pairing prompt not answered in time');
          _setPairing(
            PairingStatus.timedOut,
            TimeoutFailure('Pairing not approved in time', timeout: _adapter.pairingTimeout),
          );
          return PairingStatus.timedOut;
        }
        _log.warning('samsung', 'Pairing failed: $e');
        _setPairing(PairingStatus.failed, e);
        return PairingStatus.failed;
    }
  }

  Future<String?> _resolveDeviceId() async {
    if (_info != null) return _info!.deviceId;
    if (!_isManual) return device.id.localId;
    return _adapter.credentials.deviceIdForHost(_host);
  }

  @override
  Future<void> forgetPairing() async {
    final id = await _resolveDeviceId();
    await disconnect();
    if (id != null) await _adapter.credentials.delete(id);
    await _adapter.credentials.deleteHostAlias(_host);
    _record = null;
    _setCaps(CapabilitySet());
    _setPairing(PairingStatus.unpaired);
    _log.info('samsung', 'Pairing credentials removed');
  }

  void _onClientClosed(SamsungChannelClient client, DeviceError? reason) {
    if (!identical(client, _client)) return; // stale or intentional
    _client = null;
    _teardownSession();
    _log.warning('samsung', 'Connection lost: ${reason ?? 'closed'}');
    _state = _state.withoutLiveValues();
    _setCaps(_caps.markUnavailable('Disconnected'));
    _setConnection(ConnectionStatus.disconnected, reason);
  }

  void _teardownSession() {
    _session++;
    _imeOpen = false;
    final p = _pairingClient;
    _pairingClient = null;
    if (p != null) {
      p.close();
      if (_state.pairing == PairingStatus.awaitingUserApproval) {
        _setPairing(PairingStatus.failed, const NotConnectedFailure('Pairing interrupted by disconnect'));
      }
    }
    final s = _clientSub;
    _clientSub = null;
    s?.cancel();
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

  // ------------------------------------------------------------ commands --

  @override
  Future<CommandResult> execute(DeviceCommand command) async {
    try {
      return await _execute(command);
    } on SamsungDeviceException catch (e) {
      _log.warning('cmd', '← ${command.name}: ${e.error}');
      return CommandFailed(e.error);
    } on Object catch (e) {
      _log.error('cmd', '← ${command.name}: unexpected ${e.runtimeType}');
      return CommandFailed(ProtocolFailure('Unexpected error (${e.runtimeType})'));
    }
  }

  Future<CommandResult> _execute(DeviceCommand command) async {
    if (_disposed) return const CommandFailed(NotConnectedFailure('Connection disposed'));
    // Power-on is meant for a TV that is off: Wake-on-LAN, no session needed.
    if (command is PowerOn && _client == null) {
      _record ??= await _loadRecordOffline();
      if (_record?.mac == null) {
        return const CommandUnsupported(
          DeviceCapability.powerOn,
          CapabilityState(SupportStatus.unknown, reason: 'No stored pairing with a MAC address for this TV'),
        );
      }
      _log.info('cmd', '→ ${command.name} (offline, Wake-on-LAN)');
      return _powerOn();
    }
    if (_state.connection != ConnectionStatus.connected) return const CommandFailed(NotConnectedFailure());
    if (_state.pairing != PairingStatus.paired || _client == null) {
      return CommandUnsupported(
        command.requiredCapability,
        const CapabilityState(SupportStatus.unknown, reason: 'Pair with the TV first'),
      );
    }
    final gate = checkCapability(_caps, command);
    if (gate != null) return gate;
    _log.info('cmd', '→ ${command.name}');
    final r = await _dispatch(command);
    _log.info('cmd', '← ${command.name}: $r');
    return r;
  }

  static const _noAck = 'Sent; the remote-control API has no acknowledgement';

  CommandResult _sendKey(String key) {
    final c = _client;
    if (c == null) return const CommandFailed(NotConnectedFailure());
    c.send(encodeKeyClick(key));
    return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: _noAck);
  }

  Future<CommandResult> _dispatch(DeviceCommand command) async {
    switch (command) {
      case VolumeStep(:final direction):
        return _sendKey(direction == StepDirection.up ? SamsungKeys.volUp : SamsungKeys.volDown);
      case ChannelStep(:final direction):
        return _sendKey(direction == StepDirection.up ? SamsungKeys.chUp : SamsungKeys.chDown);
      case ToggleMute():
        return _sendKey(SamsungKeys.mute);
      case TogglePower():
        return _sendKey(SamsungKeys.power);
      case Navigate(:final key):
        return _sendKey(navigationKeyCodes[key]!);
      case MediaControl(:final action):
        final key = mediaKeyCodes[action];
        if (key == null) {
          return const CommandFailed(
            InvalidInputFailure('Samsung has no sourced play/pause toggle key; use play or pause'),
          );
        }
        return _sendKey(key);
      case SwitchInput(:final inputId):
        final key = sourceKeyCodes[inputId];
        if (key == null) {
          return const CommandFailed(InvalidInputFailure('Only the "TV" and "HDMI" source keys are available'));
        }
        return _sendKey(key);
      case LaunchApp(:final appId):
        if (!appIdPattern.hasMatch(appId)) return const CommandFailed(InvalidInputFailure('Invalid app id'));
        _client!.send(encodeAppLaunch(appId));
        return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: _noAck);
      case SendText(:final text):
        if (text.isEmpty || text.length > maxTextLength) {
          return const CommandFailed(InvalidInputFailure('Text must be 1–$maxTextLength characters'));
        }
        _client!.send(encodeInputString(text));
        return const CommandSucceeded(
          delivery: DeliveryLevel.sent,
          detail: 'Sent to the open TV keyboard; no acknowledgement',
        );
      case SendEnter():
        _client!.send(encodeInputEnd());
        return const CommandSucceeded(delivery: DeliveryLevel.sent, detail: 'SendInputEnd (finishes keyboard input)');
      case PowerOn():
        return _powerOn();
      case RefreshState():
        return _refresh();
      case PowerOff() || SetVolume() || SetMute() || DeleteText() || PointerMove() || PointerClick() || PointerScroll():
        // Gated as unsupported above; never sent.
        return CommandUnsupported(command.requiredCapability, _caps[command.requiredCapability]);
    }
  }

  Future<CommandResult> _refresh() async {
    final gen = _session;
    final address = _address;
    if (address == null) return const CommandFailed(NotConnectedFailure());
    final info = await loadSamsungDeviceInfo(
      address,
      port: _adapter.restPort,
      timeout: _adapter.restTimeout,
      fetcher: _adapter.deviceInfoFetcher,
    );
    if (_isStale(gen)) return const CommandFailed(NotConnectedFailure());
    if (info == null) return const CommandFailed(TimeoutFailure('The TV did not answer the device-info request'));
    if (info.deviceId != _info?.deviceId) {
      return const CommandFailed(TrustFailure('A different TV now answers at this address'));
    }
    _info = info;
    _set(_applyInfo(_state, info));
    await _requestApps();
    return const CommandSucceeded(delivery: DeliveryLevel.acknowledged, detail: 'Device info refreshed');
  }

  Future<SamsungPairingRecord?> _loadRecordOffline() async {
    final id = await _resolveDeviceId();
    return id == null ? null : _adapter.credentials.load(id);
  }

  Future<CommandResult> _powerOn() async {
    final record = _record;
    final mac = record?.mac;
    if (record == null || mac == null) {
      return CommandUnsupported(DeviceCapability.powerOn, _caps[DeviceCapability.powerOn]);
    }
    final dest = await resolveLocalDestination(_host, lookup: _adapter.hostLookup, timeout: _adapter.restTimeout);
    if (!dest.allowed) return CommandFailed(dest.error ?? const InvalidInputFailure('Destination refused'));
    final address = dest.address!.address;
    try {
      await _adapter.wakeOnLan(mac, address);
    } on Object catch (e) {
      return CommandFailed(ConnectionFailure('Wake-on-LAN send failed (${e.runtimeType})'));
    }
    // A magic packet proves nothing: confirm only when the same TV (duid)
    // answers and reports PowerState on.
    final deadline = DateTime.now().add(_adapter.wakeConfirmTimeout);
    while (!_disposed && DateTime.now().isBefore(deadline)) {
      final info = await loadSamsungDeviceInfo(
        address,
        port: _adapter.restPort,
        timeout: _adapter.restTimeout,
        fetcher: _adapter.deviceInfoFetcher,
      );
      if (info != null && info.deviceId != record.deviceId) {
        return const CommandFailed(TrustFailure('A different device answered at this address after Wake-on-LAN'));
      }
      if (info != null && info.power == PowerState.on) {
        if (!_disposed) _set(_state.copyWith(power: PowerState.on, powerState: info.powerStateRaw));
        return const CommandSucceeded(
          delivery: DeliveryLevel.confirmed,
          detail: 'TV reports PowerState on after Wake-on-LAN',
        );
      }
      if (info != null && info.powerStateRaw == null) {
        // Older models omit PowerState. Answering the REST API proves the
        // network stack is up, not that the screen is on (LG webOS showed
        // exactly this gap physically), so this is an acknowledgement only.
        return const CommandSucceeded(
          delivery: DeliveryLevel.acknowledged,
          detail: 'TV is reachable after Wake-on-LAN; it does not report power state',
        );
      }
      await Future<void>.delayed(_adapter.wakeProbeInterval);
    }
    return CommandSucceeded(
      delivery: DeliveryLevel.sent,
      detail: 'Wake-on-LAN sent; TV not confirmed on within ${_adapter.wakeConfirmTimeout.inSeconds} s',
    );
  }
}
