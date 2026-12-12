import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:omnivo_core/omnivo_core.dart';
import 'package:omnivo_discovery/omnivo_discovery.dart';

import 'services/platform_services.dart';

/// One executed command and its typed result, for the results panel.
final class CommandRecord {
  const CommandRecord(this.time, this.commandName, this.result, {required this.simulated});
  final DateTime time;
  final String commandName;
  final CommandResult result;

  /// True when produced by the fake adapter — UI must label it.
  final bool simulated;
}

/// Outcome of a manual "enter the TV's address" connection attempt.
enum ManualConnectResult {
  /// A supported protocol answered and the device was selected.
  connected,

  /// Not a valid IP address or host name.
  invalid,

  /// Valid, but outside the local network (Omnivo is local-only).
  notLocal,

  /// A newer manual connect or device selection started while this one was
  /// probing; its result was discarded (no message, nothing selected).
  superseded,

  /// Nothing Omnivo supports answered at that address.
  notFound,
}

/// App-level state for the diagnostic UI. Plain ChangeNotifier (see ADR-005).
class DiagnosticsController extends ChangeNotifier {
  /// [adapters] are real integrations (composed in main.dart). [simulated]
  /// is shown only when the user enables it and is always labelled.
  DiagnosticsController({
    required List<DeviceAdapter> adapters,
    required this.manualAdapterId,
    required this.log,
    this.simulated,
    MulticastLock? multicastLock,
    CredentialStore? preferences,
  }) : _prefs = preferences,
       _adapters = List.unmodifiable(adapters),
       registry = AdapterRegistry(adapters),
       _multicast = multicastLock ?? MulticastLock() {
    log.addListener(_onLog);
  }

  final DiagnosticLog log;
  final MulticastLock _multicast;

  /// Remembers the last TV's host so the remote reconnects on launch.
  /// Only the host is stored (no secrets); kept in secure storage.
  final CredentialStore? _prefs;
  static const lastHostKey = 'omnivo.app.last-host';
  final List<DeviceAdapter> _adapters;
  final DeviceAdapter? simulated;

  /// Every real integration, in priority order (Phase 02, ADR-024).
  final AdapterRegistry registry;

  /// Human-readable platform name for an adapter id (UI labels).
  String platformName(String adapterId) =>
      registry.byId(adapterId)?.displayName ?? (adapterId == simulated?.adapterId ? simulated!.displayName : adapterId);

  /// Adapter used for the manual "enter IP" fallback.
  final String manualAdapterId;

  DiscoveryAggregator? _aggregator;
  StreamSubscription<DiscoverySnapshot>? _scanSub;
  DiscoverySnapshot? discovery;
  bool get scanning => _scanSub != null;

  bool _showSimulated = false;
  bool get showSimulated => _showSimulated;
  set showSimulated(bool v) {
    _showSimulated = v;
    if (v && _simulatedDevices.isEmpty) unawaited(_loadSimulated());
    notifyListeners();
  }

  DeviceConnection? connection;
  StreamSubscription<DeviceEvent>? _eventSub;
  CancellationToken? _pairingCancel;
  bool get pairingInProgress => _pairingCancel != null;

  final List<CommandRecord> results = [];
  bool _disposed = false;

  void _onLog(LogEntry _) => _notify();

  void clearLogs() {
    log.clear();
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  List<DiscoveredDevice> _simulatedDevices = const [];

  List<DiscoveredDevice> get visibleDevices => [
    ...?discovery?.devices.where((d) => !d.descriptor.isSimulated),
    if (_showSimulated) ..._simulatedDevices,
  ];

  Future<void> _loadSimulated() async {
    final sim = simulated;
    if (sim == null) return;
    _simulatedDevices = [
      for (final p in sim.discoveryProviders) ...await p.discover(timeout: const Duration(seconds: 1)).toList(),
    ];
    _notify();
  }

  // ------------------------------------------------------------ discovery --

  Future<void> startScan({Duration timeout = const Duration(seconds: 5)}) async {
    // Scan generation: overlapping starts (picker open + app resume) leave
    // exactly one scan running, and a stale scan never touches the state of
    // the current one.
    final gen = ++_scanGen;
    await _stopScan();
    if (gen != _scanGen) return;
    final providers = registry.discoveryProviders;
    final lockOk = await _multicast.acquire();
    if (gen != _scanGen) {
      if (lockOk) await _multicast.release();
      return;
    }
    if (!lockOk) log.warning('discovery', 'Multicast lock unavailable; SSDP replies may be filtered');
    log.info('discovery', 'Scan started (${providers.length} provider(s), ${timeout.inSeconds}s)');
    final agg = DiscoveryAggregator(providers);
    _aggregator = agg;
    discovery = const DiscoverySnapshot([], running: true);
    _notify();
    final done = _scanDone = Completer<void>();
    _scanSub = agg
        .run(timeout: timeout)
        .listen(
          (snap) {
            discovery = snap;
            _notify();
          },
          onDone: () async {
            // A superseded scan was already torn down by _stopScan.
            if (gen != _scanGen) return;
            _scanSub = null;
            await _multicast.release();
            log.info(
              'discovery',
              'Scan finished: ${discovery?.devices.length ?? 0} device(s), ${discovery?.errors.length ?? 0} error(s)',
            );
            for (final e in discovery?.errors ?? const <DeviceError>[]) {
              log.warning('discovery', '$e');
            }
            _notify();
            if (!done.isCompleted) done.complete();
          },
        );
    return done.future;
  }

  Completer<void>? _scanDone;
  int _scanGen = 0;

  Future<void> cancelScan() async {
    _scanGen++;
    await _stopScan();
  }

  Future<void> _stopScan() async {
    _aggregator?.cancel();
    await _scanSub?.cancel();
    // A cancelled subscription never fires onDone: complete the scan's
    // future here so callers awaiting startScan() are released.
    final done = _scanDone;
    _scanDone = null;
    if (done != null && !done.isCompleted) done.complete();
    if (_scanSub != null) {
      _scanSub = null;
      await _multicast.release();
      _notify();
    }
  }

  /// Manual connection with protocol auto-detection: every adapter is asked,
  /// concurrently, whether the address speaks its protocol (unauthenticated
  /// identification only). The first match in priority order is selected.
  /// Public addresses are refused before any traffic is sent.
  Future<ManualConnectResult> connectManual(String input) async {
    // Any new manual attempt (even an invalid one) stops an earlier probe.
    _manualCancel?.cancel();
    final host = normalizeManualHost(input);
    if (host == null) return ManualConnectResult.invalid;
    final literal = InternetAddress.tryParse(host);
    if (literal != null && !isLocalAddress(literal)) return ManualConnectResult.notLocal;
    log.info('manual', 'Identifying the device at the entered address');
    // A newer manual connect cancels this probe; a newer selection (picker
    // tap, restore) makes its result stale. Either way nothing is applied.
    final cancel = _manualCancel = CancellationToken();
    final selGen = _selectGen;
    final found = await registry.probeHost(host, cancel: cancel);
    if (cancel.isCancelled || selGen != _selectGen) {
      log.info('manual', 'Manual connect superseded');
      return ManualConnectResult.superseded;
    }
    if (found.isEmpty) {
      log.warning('manual', 'No supported protocol answered');
      return ManualConnectResult.notFound;
    }
    if (found.length > 1) {
      log.info('manual', 'Several protocols answered: ${found.map((d) => d.adapterId).join(', ')}; using the first');
    }
    await select(found.first);
    return ManualConnectResult.connected;
  }

  /// Remembered device as `adapterId|host|localId`. The stable [DeviceId]
  /// is kept so pairing records and favourites (keyed by id) survive a
  /// relaunch. Older builds stored `adapterId|host` or a bare host (manual
  /// adapter). Only routing data and protocol ids, no secrets.
  Future<({String adapterId, String host, String? localId})?> _lastDevice() async {
    final raw = await _prefs?.read(lastHostKey);
    if (raw == null || raw.isEmpty) return null;
    final parts = raw.split('|');
    if (parts.length == 1) return (adapterId: manualAdapterId, host: raw, localId: null);
    final localId = parts.length > 2 && _localIdPattern.hasMatch(parts[2]) ? parts[2] : null;
    return (adapterId: parts[0], host: parts[1], localId: localId);
  }

  static final _localIdPattern = RegExp(r'^[A-Za-z0-9._:-]{1,128}$');

  /// Host of the last real TV the user picked, if any.
  Future<String?> lastHost() async => (await _lastDevice())?.host;

  /// One connection attempt to the remembered TV (no retry loop, no probing:
  /// the TV may be off and still be woken through its stored pairing).
  Future<bool> restoreLastDevice() async {
    final last = await _lastDevice();
    if (last == null || connection != null) return false;
    final manual = registry.byId(last.adapterId)?.descriptorForManualHost(last.host);
    if (manual == null) return false;
    final localId = last.localId;
    await select(
      localId == null
          ? manual
          : DeviceDescriptor(
              id: DeviceId(last.adapterId, localId),
              adapterId: manual.adapterId,
              type: manual.type,
              name: manual.name,
              transport: manual.transport,
              manufacturer: manual.manufacturer,
              model: manual.model,
            ),
    );
    return true;
  }

  Future<void> forgetLastDevice() async {
    await _prefs?.delete(lastHostKey);
  }

  // ------------------------------------------------------------ favorites --

  /// Pinned app ids for the current TV, in pin order. Stored per device id
  /// (app ids only — no secrets).
  List<String> get favorites => List.unmodifiable(_favorites);
  List<String> _favorites = const [];
  int _favGen = 0;

  static String favoritesKey(DeviceId id) =>
      'omnivo.app.favorites.${id.toString().replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_')}';

  bool isFavorite(String appId) => _favorites.contains(appId);

  Future<void> _loadFavorites(DeviceId id) async {
    final gen = ++_favGen;
    _favorites = const [];
    List<String> loaded = const [];
    try {
      final raw = await _prefs?.read(favoritesKey(id));
      if (raw != null) loaded = (jsonDecode(raw) as List).whereType<String>().take(24).toList();
    } on Object {
      loaded = const []; // Corrupt entry: start empty rather than crash.
    }
    if (gen != _favGen) return; // Another TV was selected meanwhile.
    _favorites = loaded;
    _notify();
  }

  Future<void> toggleFavorite(String appId) async {
    final id = connection?.device.id;
    if (id == null) return;
    _favorites = isFavorite(appId) ? [..._favorites.where((f) => f != appId)] : [..._favorites, appId];
    _notify();
    await _prefs?.write(favoritesKey(id), jsonEncode(_favorites));
  }

  // ----------------------------------------------------------- connection --

  int _selectGen = 0;
  CancellationToken? _manualCancel;

  DeviceAdapter _adapterFor(String adapterId) => [..._adapters, ?simulated].firstWhere((a) => a.adapterId == adapterId);

  Future<void> select(DeviceDescriptor d) async {
    // Overlapping selects (picker tap + restore, two manual connects): only
    // the latest proceeds, so no connection is created and then orphaned.
    final gen = ++_selectGen;
    _manualCancel?.cancel(); // an explicit choice supersedes a running manual probe
    await _closeConnection();
    if (gen != _selectGen) return;
    final c = _adapterFor(d.adapterId).createConnection(d);
    connection = c;
    unawaited(_loadFavorites(d.id));
    final host = d.transport.host;
    if (!d.isSimulated && host != null && registry.byId(d.adapterId) != null) {
      await _prefs?.write(lastHostKey, '${d.adapterId}|$host|${d.id.localId}');
      // A newer select may have started (and disposed `c`) during the write.
      if (gen != _selectGen) return;
    }
    _eventSub = c.events.listen((_) => _notify());
    _notify();
    await c.connect();
    _notify();
  }

  Future<void> reconnect() async {
    final c = connection;
    if (c == null) return;
    await c.connect();
    _notify();
  }

  Future<void> disconnect() async {
    await connection?.disconnect();
    _notify();
  }

  /// Starts pairing. [pin] is asked when the device shows a code (Android
  /// TV, PIN-capable TVs); the UI supplies it. Codes are never logged.
  Future<PairingStatus?> pair({PinProvider? pin}) async {
    final p = connection?.pairing;
    if (p == null || _pairingCancel != null) return null;
    final token = CancellationToken();
    _pairingCancel = token;
    _notify();
    try {
      return await p.pair(cancel: token, pin: pin);
    } finally {
      _pairingCancel = null;
      _notify();
    }
  }

  void cancelPairing() => _pairingCancel?.cancel();

  Future<void> forget() async {
    await connection?.pairing?.forgetPairing();
    _notify();
  }

  Future<CommandResult> execute(DeviceCommand command) async {
    final c = connection;
    final CommandResult r = c == null ? const CommandFailed(NotConnectedFailure()) : await c.execute(command);
    results.insert(0, CommandRecord(DateTime.now(), command.name, r, simulated: c?.device.isSimulated ?? false));
    if (results.length > 50) results.removeLast();
    _notify();
    return r;
  }

  Future<void> _closeConnection() async {
    _pairingCancel?.cancel();
    await _eventSub?.cancel();
    _eventSub = null;
    final c = connection;
    connection = null;
    await c?.dispose();
  }

  /// Called on app resume: re-scan so results reflect the current network.
  /// Never auto-reconnects (no hidden retry loops).
  void onResumed() {
    if (discovery != null && !scanning) unawaited(startScan());
  }

  @override
  void dispose() {
    _disposed = true;
    _manualCancel?.cancel();
    log.removeListener(_onLog);
    unawaited(cancelScan());
    unawaited(_closeConnection());
    super.dispose();
  }
}
