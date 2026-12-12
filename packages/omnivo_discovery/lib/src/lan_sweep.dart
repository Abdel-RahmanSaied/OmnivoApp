/// Unicast LAN sweep: finds hosts with an open TCP port on the phone's own
/// private /24 network.
///
/// Why: iOS blocks multicast (SSDP) without Apple's multicast entitlement,
/// but plain unicast TCP to the local network only needs the Local Network
/// permission. This is the fallback discovery path on such platforms.
///
/// Bounds (see SECURITY-NOTES): private IPv4 ranges only, the phone's own /24
/// only, one TCP port, connect-then-close (no payload), limited concurrency,
/// short per-host timeout, overall deadline, cancellable.
library;

import 'dart:async';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

/// Returns the local IPv4 addresses to sweep around (private ranges only).
typedef LocalAddressSource = Future<List<InternetAddress>> Function();

/// Returns true when [host]:[port] accepts a TCP connection within [timeout].
typedef PortProbe = Future<bool> Function(InternetAddress host, int port, Duration timeout);

Future<List<InternetAddress>> defaultLocalAddresses() async {
  final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  return [
    for (final i in interfaces)
      for (final a in i.addresses)
        if (isPrivateIPv4(a)) a,
  ];
}

Future<bool> defaultPortProbe(InternetAddress host, int port, Duration timeout) async {
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return true;
  } on Object {
    return false;
  }
}

/// RFC 1918 ranges (10/8, 172.16/12, 192.168/16). Link-local, CGNAT and
/// public addresses are never swept.
bool isPrivateIPv4(InternetAddress a) {
  if (a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] <= 31) || (b[0] == 192 && b[1] == 168);
}

/// Candidate hosts: the /24 around each private local address, excluding the
/// network, broadcast and the phone's own address. Assumes /24 (ASSUMPTIONS
/// A-07); larger subnets are only partially covered.
List<InternetAddress> sweepCandidates(List<InternetAddress> local) {
  final seen = <String>{};
  final out = <InternetAddress>[];
  final self = {for (final a in local) a.address};
  for (final a in local.where(isPrivateIPv4)) {
    final b = a.rawAddress;
    for (var h = 1; h <= 254; h++) {
      final ip = '${b[0]}.${b[1]}.${b[2]}.$h';
      if (self.contains(ip) || !seen.add(ip)) continue;
      out.add(InternetAddress(ip, type: InternetAddressType.IPv4));
    }
  }
  return out;
}

/// Probes [port] on every candidate and emits hosts that accept.
Stream<InternetAddress> sweepOpenPort(
  int port, {
  required Duration deadline,
  Duration perHostTimeout = const Duration(milliseconds: 600),
  int concurrency = 24,
  LocalAddressSource localAddresses = defaultLocalAddresses,
  PortProbe probe = defaultPortProbe,
  CancellationToken? cancel,
}) {
  final out = StreamController<InternetAddress>();
  final stopAt = DateTime.now().add(deadline);
  var stopped = false;

  Future<void> run() async {
    final List<InternetAddress> queue;
    try {
      queue = sweepCandidates(await localAddresses());
    } on Object {
      return;
    }
    var next = 0;
    Future<void> worker() async {
      while (!stopped && next < queue.length) {
        if ((cancel?.isCancelled ?? false) || DateTime.now().isAfter(stopAt)) return;
        final host = queue[next++];
        if (await probe(host, port, perHostTimeout) && !stopped && !out.isClosed) out.add(host);
      }
    }

    await Future.wait([for (var i = 0; i < concurrency; i++) worker()]);
  }

  out.onListen = () {
    cancel?.whenCancelled.then((_) => stopped = true);
    run().whenComplete(() {
      if (!out.isClosed) out.close();
    });
  };
  out.onCancel = () => stopped = true;
  return out.stream;
}
