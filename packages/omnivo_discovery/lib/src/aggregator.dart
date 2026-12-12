/// Runs several discovery providers and deduplicates their results.
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

/// Validates a user-entered host for manual connection. Accepts IPv4, IPv6
/// literals (optionally bracketed) and simple hostnames. Returns the
/// normalized host or `null`. Does not resolve or contact anything.
String? normalizeManualHost(String input) {
  var h = input.trim();
  if (h.isEmpty || h.length > 253) return null;
  if (h.startsWith('[') && h.endsWith(']')) h = h.substring(1, h.length - 1);
  final ip = InternetAddress.tryParse(h);
  if (ip != null) {
    if (ip.isMulticast) return null;
    if (ip.type == InternetAddressType.IPv4 && (h == '0.0.0.0' || h == '255.255.255.255')) return null;
    return ip.address;
  }
  final hostname = RegExp(
    r'^(?=.{1,253}$)([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*\.?$',
  );
  return hostname.hasMatch(h) ? h.toLowerCase() : null;
}

/// Aggregated view of a discovery session.
final class DiscoverySnapshot {
  const DiscoverySnapshot(this.devices, {required this.running, this.errors = const []});
  final List<DiscoveredDevice> devices;
  final bool running;
  final List<DeviceError> errors;

  /// Cross-protocol deduplication: one entry per physical device. Devices
  /// seen by several adapters at the same address (e.g. an Android-TV-based
  /// Sony also answering DIAL) are grouped so the UI can show one TV with a
  /// protocol choice. Groups keep the providers' first-seen order.
  List<PhysicalDevice> get physicalDevices {
    final byKey = <String, List<DiscoveredDevice>>{};
    for (final d in devices) {
      final host = d.descriptor.transport.host;
      final key = host == null ? 'id:${d.descriptor.id}' : 'host:${host.toLowerCase()}';
      (byKey[key] ??= []).add(d);
    }
    return [for (final e in byKey.entries) PhysicalDevice(e.value)];
  }
}

/// One physical device reachable through one or more adapters.
final class PhysicalDevice {
  PhysicalDevice(List<DiscoveredDevice> endpoints) : endpoints = List.unmodifiable(endpoints) {
    if (endpoints.isEmpty) throw ArgumentError('empty group');
  }

  /// Every protocol endpoint for this device; at most one per adapter.
  final List<DiscoveredDevice> endpoints;

  DiscoveredDevice get primary => endpoints.first;
  String? get host => primary.descriptor.transport.host;
  Set<String> get adapterIds => {for (final e in endpoints) e.descriptor.adapterId};
}

/// Runs providers concurrently, dedups by [DeviceId] (the latest sighting
/// wins, so a TV whose DHCP address changed updates in place), and exposes
/// cancellable sessions. Starting a new session cancels the previous one —
/// this is how the app reacts to network changes (rescan on resume / on
/// connectivity change) without stale cross-network results.
final class DiscoveryAggregator {
  DiscoveryAggregator(this.providers);

  final List<DeviceDiscoveryProvider> providers;
  CancellationToken? _current;

  bool get isRunning => _current != null && !_current!.isCancelled;

  void cancel() => _current?.cancel();

  Stream<DiscoverySnapshot> run({Duration timeout = const Duration(seconds: 5)}) {
    _current?.cancel();
    final token = CancellationToken();
    _current = token;
    final byId = <DeviceId, DiscoveredDevice>{};
    final errors = <DeviceError>[];
    late StreamController<DiscoverySnapshot> out;
    final subs = <StreamSubscription<DiscoveredDevice>>[];
    var remaining = providers.length;

    void emit({required bool running}) {
      if (out.isClosed) return;
      final list = byId.values.toList()..sort((a, b) => a.descriptor.name.compareTo(b.descriptor.name));
      out.add(DiscoverySnapshot(List.unmodifiable(list), running: running, errors: List.unmodifiable(errors)));
    }

    Future<void> done() async {
      if (out.isClosed) return;
      emit(running: false);
      await out.close();
      if (identical(_current, token)) _current = null;
    }

    void start() {
      if (providers.isEmpty) {
        done();
        return;
      }
      for (final p in providers) {
        subs.add(
          p
              .discover(
                timeout: timeout,
                cancel: token,
                onError: (e) {
                  errors.add(e);
                  emit(running: true);
                },
              )
              .listen(
                (d) {
                  byId[d.descriptor.id] = d;
                  emit(running: true);
                },
                onError: (Object e) {
                  errors.add(ProtocolFailure('${p.id}: $e'));
                },
                onDone: () {
                  remaining--;
                  if (remaining == 0) done();
                },
              ),
        );
      }
      token.whenCancelled.then((_) async {
        for (final s in subs) {
          await s.cancel();
        }
        await done();
      });
    }

    out = StreamController<DiscoverySnapshot>(onListen: start, onCancel: () => token.cancel());
    return out.stream;
  }
}
