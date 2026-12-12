/// Adapter registration and selection (Phase 02, ADR-024).
library;

import 'dart:async';

import 'cancellation.dart';
import 'identity.dart';
import 'interfaces.dart';

/// The set of device integrations available to the app, in priority order.
/// Pure orchestration: it never talks to devices itself.
final class AdapterRegistry {
  AdapterRegistry(List<DeviceAdapter> adapters) : adapters = List.unmodifiable(adapters) {
    final ids = adapters.map((a) => a.adapterId).toSet();
    if (ids.length != adapters.length) throw ArgumentError('Duplicate adapterId in registry');
  }

  final List<DeviceAdapter> adapters;

  DeviceAdapter? byId(String adapterId) {
    for (final a in adapters) {
      if (a.adapterId == adapterId) return a;
    }
    return null;
  }

  /// Every adapter's discovery providers, tagged with the adapter id.
  List<DeviceDiscoveryProvider> get discoveryProviders => [for (final a in adapters) ...a.discoveryProviders];

  /// Asks every adapter, concurrently, whether [host] speaks its protocol
  /// (manual-IP connection with protocol auto-detection). Results keep the
  /// registry's priority order. A failing adapter never affects the others.
  ///
  /// Each probe gets its own child [CancellationToken], cancelled when its
  /// deadline passes or when [cancel] fires, so abandoned probes are told to
  /// stop instead of running on in the background. Cancelling [cancel]
  /// returns an empty list immediately, without waiting for slow probes.
  Future<List<DeviceDescriptor>> probeHost(
    String host, {
    Duration timeout = const Duration(seconds: 4),
    CancellationToken? cancel,
  }) async {
    if (cancel?.isCancelled ?? false) return const [];
    final deadline = timeout + const Duration(milliseconds: 500);
    final children = <CancellationToken>[];
    final probes = <Future<DeviceDescriptor?>>[];
    for (final a in adapters) {
      final child = CancellationToken();
      children.add(child);
      final timer = Timer(deadline, child.cancel);
      probes.add(
        Future<DeviceDescriptor?>.sync(() => a.probeHost(host, timeout: timeout, cancel: child))
            .timeout(deadline, onTimeout: () => null)
            .then<DeviceDescriptor?>((d) => child.isCancelled ? null : d, onError: (Object _) => null)
            .whenComplete(timer.cancel),
      );
    }
    final parentCancelled = cancel?.whenCancelled.then<List<DeviceDescriptor?>?>((_) {
      for (final c in children) {
        c.cancel();
      }
      return null;
    });
    final all = Future.wait(probes);
    final results = parentCancelled == null ? await all : await Future.any([all, parentCancelled]);
    if (results == null || (cancel?.isCancelled ?? false)) return const [];
    return [for (final d in results) ?d];
  }
}
