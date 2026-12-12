/// mDNS / DNS-SD browsing behind an interface (Phase 02).
///
/// Platform note: on iOS raw multicast sockets need Apple's multicast
/// entitlement (not granted); a native Bonjour implementation
/// (NSNetServiceBrowser + NSBonjourServices) can implement [MdnsBrowser]
/// later without changing adapters. See DISCOVERY-ENGINE.md.
library;

import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';
import 'package:omnivo_core/omnivo_core.dart';

/// One resolved DNS-SD service instance. All fields come from untrusted
/// network data and are bounded/validated before use.
final class MdnsService {
  const MdnsService({
    required this.instanceName,
    required this.serviceType,
    required this.address,
    required this.port,
    this.txt = const {},
  });

  /// e.g. `Living Room TV` (from `Living Room TV._androidtvremote2._tcp.local`).
  final String instanceName;

  /// e.g. `_androidtvremote2._tcp`.
  final String serviceType;
  final InternetAddress address;
  final int port;
  final Map<String, String> txt;
}

abstract interface class MdnsBrowser {
  /// Browses [serviceType] (e.g. `_androidtvremote2._tcp`) until [timeout]
  /// or [cancel]. Errors are reported via [onError]; the stream then ends.
  Stream<MdnsService> browse(
    String serviceType, {
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  });
}

const int maxMdnsServicesPerBrowse = 32;
const int maxMdnsNameLength = 255;

/// Parses DNS-SD TXT strings (`key=value`) with size limits.
Map<String, String> parseTxt(String raw) {
  final out = <String, String>{};
  for (final part in raw.split('\n')) {
    if (part.isEmpty || part.length > 255 || out.length >= 32) continue;
    final i = part.indexOf('=');
    final k = (i < 0 ? part : part.substring(0, i)).trim().toLowerCase();
    if (k.isEmpty || k.length > 64) continue;
    out[k] = i < 0 ? '' : part.substring(i + 1);
  }
  return out;
}

/// [MdnsBrowser] backed by package:multicast_dns (pure Dart). Works on
/// Android (with a multicast lock), macOS, Linux and Windows.
final class MulticastDnsBrowser implements MdnsBrowser {
  MulticastDnsBrowser({MDnsClient Function()? clientFactory}) : _factory = clientFactory ?? MDnsClient.new;
  final MDnsClient Function() _factory;

  @override
  Stream<MdnsService> browse(
    String serviceType, {
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) async* {
    if (!RegExp(r'^_[a-z0-9-]{1,63}\._(tcp|udp)$').hasMatch(serviceType)) {
      onError?.call(InvalidInputFailure('Invalid service type'));
      return;
    }
    final client = _factory();
    final deadline = DateTime.now().add(timeout);
    Duration left() {
      final d = deadline.difference(DateTime.now());
      return d.isNegative ? Duration.zero : d;
    }

    var emitted = 0;
    try {
      await client.start().timeout(left());
      final ptrName = '$serviceType.local';
      await for (final ptr
          in client
              .lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer(ptrName), timeout: left())
              .timeout(left(), onTimeout: (s) => s.close())) {
        if ((cancel?.isCancelled ?? false) || emitted >= maxMdnsServicesPerBrowse) break;
        final instance = ptr.domainName;
        if (instance.length > maxMdnsNameLength) continue;
        await for (final srv in client.lookup<SrvResourceRecord>(
          ResourceRecordQuery.service(instance),
          timeout: _min(left(), const Duration(seconds: 2)),
        )) {
          var txt = const <String, String>{};
          await for (final t in client.lookup<TxtResourceRecord>(
            ResourceRecordQuery.text(instance),
            timeout: _min(left(), const Duration(seconds: 1)),
          )) {
            txt = parseTxt(t.text);
            break;
          }
          await for (final ip in client.lookup<IPAddressResourceRecord>(
            ResourceRecordQuery.addressIPv4(srv.target),
            timeout: _min(left(), const Duration(seconds: 2)),
          )) {
            final suffix = '.$ptrName';
            final name = instance.endsWith(suffix) ? instance.substring(0, instance.length - suffix.length) : instance;
            emitted++;
            yield MdnsService(
              instanceName: name,
              serviceType: serviceType,
              address: ip.address,
              port: srv.port,
              txt: txt,
            );
            break;
          }
          break;
        }
      }
    } on Object catch (e) {
      onError?.call(ConnectionFailure('mDNS browse failed: ${e.runtimeType}'));
    } finally {
      client.stop();
    }
  }
}

Duration _min(Duration a, Duration b) => a < b ? a : b;
