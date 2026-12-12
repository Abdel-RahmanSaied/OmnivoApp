/// Wake-on-LAN magic packets (used for LG "Turn on via Wi-Fi/LAN").
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Normalizes `aa:bb:cc:dd:ee:ff` / `AA-BB-...` / `aabbccddeeff`.
/// Returns lower-case colon form or null.
String? normalizeMac(String input) {
  final hex = input.trim().replaceAll(RegExp('[:-]'), '').toLowerCase();
  if (!RegExp(r'^[0-9a-f]{12}$').hasMatch(hex)) return null;
  if (hex == '000000000000' || hex == 'ffffffffffff') return null;
  return [for (var i = 0; i < 12; i += 2) hex.substring(i, i + 2)].join(':');
}

/// 6 × 0xFF followed by the MAC repeated 16 times (102 bytes).
Uint8List buildMagicPacket(String mac) {
  final n = normalizeMac(mac);
  if (n == null) throw ArgumentError.value(mac, 'mac', 'invalid MAC address');
  final bytes = [for (final p in n.split(':')) int.parse(p, radix: 16)];
  final out = Uint8List(102);
  out.fillRange(0, 6, 0xff);
  for (var i = 0; i < 16; i++) {
    out.setRange(6 + i * 6, 12 + i * 6, bytes);
  }
  return out;
}

/// Destinations for a magic packet aimed at [host]. Physically observed
/// (LG OLED55B46LA over Wi-Fi, 2026-12-09): the limited broadcast
/// 255.255.255.255 alone did NOT wake the TV from macOS; adding the
/// subnet-directed broadcast and a unicast to the TV's last IP did.
/// The directed broadcast assumes a /24 subnet (provisional — see
/// ASSUMPTIONS.md); IPv6 has no broadcast, so only the limited broadcast is
/// used for non-IPv4 hosts.
List<InternetAddress> wakeOnLanTargets(String? host) {
  final out = [InternetAddress('255.255.255.255')];
  final ip = host == null ? null : InternetAddress.tryParse(host);
  if (ip != null && ip.type == InternetAddressType.IPv4) {
    final o = ip.rawAddress;
    out.add(InternetAddress('${o[0]}.${o[1]}.${o[2]}.255'));
    out.add(ip);
  }
  return out;
}

/// Sends a bounded number of magic packets to each target (no reply exists;
/// this is not a retry loop). Throws [SocketException] if sending is not
/// permitted (e.g. iOS without the multicast entitlement).
Future<void> sendWakeOnLan(
  String mac, {
  String? host,
  int port = 9,
  int rounds = 3,
  Duration interval = const Duration(milliseconds: 100),
}) async {
  final packet = buildMagicPacket(mac);
  final targets = wakeOnLanTargets(host);
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    socket.broadcastEnabled = true;
    var sent = 0;
    for (var i = 0; i < rounds.clamp(1, 5); i++) {
      for (final t in targets) {
        try {
          sent += socket.send(packet, t, port) > 0 ? 1 : 0;
        } on SocketException {
          // one target refused (e.g. broadcast not permitted); try the others
        }
      }
      if (i < rounds - 1) await Future<void>.delayed(interval);
    }
    if (sent == 0) throw const SocketException('Wake-on-LAN: no packet could be sent');
  } finally {
    socket.close();
  }
}
