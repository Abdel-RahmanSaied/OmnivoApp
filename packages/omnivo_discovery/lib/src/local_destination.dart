/// Local-network destination policy shared by every LAN adapter (Phase 02,
/// closes Phase 01-A R-7 for all adapters).
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

import 'aggregator.dart';

/// True for addresses that can only be on the user's own network:
/// loopback, RFC 1918, IPv4 link-local, IPv6 ULA (fc00::/7) and IPv6
/// link-local (fe80::/10). CGNAT (100.64/10) and every public range are
/// rejected: Omnivo's integrations are local-only.
bool isLocalAddress(InternetAddress a) {
  if (a.isLoopback || a.isLinkLocal) return true;
  final b = a.rawAddress;
  if (a.type == InternetAddressType.IPv4) {
    return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
  }
  if (a.type == InternetAddressType.IPv6) {
    if ((b[0] & 0xfe) == 0xfc) return true; // ULA
    // IPv4-mapped (::ffff:a.b.c.d): judge the embedded IPv4 address.
    final mapped = b.sublist(0, 10).every((x) => x == 0) && b[10] == 0xff && b[11] == 0xff;
    if (mapped) return isLocalAddress(InternetAddress.fromRawAddress(b.sublist(12)));
  }
  return false;
}

typedef HostLookup = Future<List<InternetAddress>> Function(String host);

/// Outcome of [resolveLocalDestination].
final class LocalDestination {
  const LocalDestination._(this.host, this.address, this.error);

  /// Normalized host as entered (literal or hostname).
  final String? host;

  /// Address to connect to; non-null only when allowed.
  final InternetAddress? address;
  final DeviceError? error;

  bool get allowed => address != null;
}

/// Validates [input] as a local-only destination. IP literals are checked
/// directly; hostnames are resolved and **every** resolved address must be
/// local (a name that also resolves publicly is refused — DNS rebinding).
/// Never throws.
Future<LocalDestination> resolveLocalDestination(
  String input, {
  HostLookup? lookup,
  Duration timeout = const Duration(seconds: 3),
}) async {
  final host = normalizeManualHost(input);
  if (host == null) return const LocalDestination._(null, null, InvalidInputFailure('Not a valid host or address'));
  final literal = InternetAddress.tryParse(host);
  if (literal != null) {
    return isLocalAddress(literal)
        ? LocalDestination._(host, literal, null)
        : LocalDestination._(host, null, const InvalidInputFailure('Only addresses on your local network are allowed'));
  }
  List<InternetAddress> addrs;
  try {
    addrs = await (lookup ?? InternetAddress.lookup)(host).timeout(timeout);
  } on Object {
    return LocalDestination._(host, null, const ConnectionFailure('Could not resolve host'));
  }
  if (addrs.isEmpty) return LocalDestination._(host, null, const ConnectionFailure('Could not resolve host'));
  if (!addrs.every(isLocalAddress)) {
    return LocalDestination._(host, null, const InvalidInputFailure('Host resolves outside your local network'));
  }
  final v4 = addrs.where((a) => a.type == InternetAddressType.IPv4);
  return LocalDestination._(host, v4.isNotEmpty ? v4.first : addrs.first, null);
}
