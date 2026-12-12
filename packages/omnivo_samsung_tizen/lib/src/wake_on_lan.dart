/// Wake-on-LAN magic packets for Samsung power-on (MAC from REST
/// `device.wifiMac`). Independent of other adapters by design.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'device_info.dart';

/// Sends a wake packet for [mac] towards [host]. Injectable for tests.
typedef SamsungWakeSender = Future<void> Function(String mac, String host);

/// 6 × 0xFF followed by the MAC repeated 16 times (102 bytes).
Uint8List buildSamsungMagicPacket(String mac) {
  final n = normalizeSamsungMac(mac);
  if (n == null) throw ArgumentError.value(mac, 'mac', 'invalid MAC address');
  final bytes = [for (final p in n.split(':')) int.parse(p, radix: 16)];
  final out = Uint8List(102)..fillRange(0, 6, 0xff);
  for (var i = 0; i < 16; i++) {
    out.setRange(6 + i * 6, 12 + i * 6, bytes);
  }
  return out;
}

/// Limited broadcast, plus (IPv4) the /24 directed broadcast and the TV's
/// last unicast address. The /24 assumption is documented as a residual risk.
List<InternetAddress> samsungWakeTargets(String host) {
  final out = [InternetAddress('255.255.255.255')];
  final ip = InternetAddress.tryParse(host);
  if (ip != null && ip.type == InternetAddressType.IPv4) {
    final o = ip.rawAddress;
    out
      ..add(InternetAddress('${o[0]}.${o[1]}.${o[2]}.255'))
      ..add(ip);
  }
  return out;
}

/// Sends a bounded number of packets (3 rounds) to UDP port 9. No reply
/// exists; this is not a retry loop.
Future<void> sendSamsungWakeOnLan(String mac, String host) async {
  final packet = buildSamsungMagicPacket(mac);
  final targets = samsungWakeTargets(host);
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  try {
    socket.broadcastEnabled = true;
    var sent = 0;
    for (var round = 0; round < 3; round++) {
      for (final t in targets) {
        try {
          sent += socket.send(packet, t, 9) > 0 ? 1 : 0;
        } on SocketException {
          // one target refused (e.g. broadcast not permitted); try the others
        }
      }
      if (round < 2) await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (sent == 0) throw const SocketException('Wake-on-LAN: no packet could be sent');
  } finally {
    socket.close();
  }
}
