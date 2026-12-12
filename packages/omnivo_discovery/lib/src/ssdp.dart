/// Minimal SSDP (UPnP 1.0 discovery) client — M-SEARCH only.
///
/// Scope is deliberately narrow: one search request (optionally repeated a
/// bounded number of times for UDP loss), passive listening for unicast
/// replies on the same socket, strict parsing with size limits. No NOTIFY
/// listening, no port scanning.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

/// A parsed SSDP search response.
final class SsdpResponse {
  const SsdpResponse({
    required this.location,
    required this.st,
    required this.usn,
    required this.from,
    this.server,
    this.maxAgeSeconds,
  });

  final Uri location;
  final String st;
  final String usn;
  final InternetAddress from;
  final String? server;
  final int? maxAgeSeconds;

  /// The `uuid:...` part of the USN, if present (without the `uuid:` prefix).
  String? get uuid {
    final m = RegExp(r'uuid:([0-9A-Za-z-]{1,64})').firstMatch(usn);
    return m?.group(1)?.toLowerCase();
  }
}

/// Max datagram size accepted. Real SSDP responses are a few hundred bytes.
const int maxSsdpDatagramBytes = 2048;

/// Max distinct (sender, USN) responses accepted per search (flood guard).
const int maxResponsesPerSearch = 64;

/// Parses an SSDP M-SEARCH response datagram. Returns `null` for anything
/// that is not a well-formed `200 OK` response with the required headers, or
/// whose LOCATION is not an http URL on the sender's own address.
SsdpResponse? parseSsdpResponse(List<int> datagram, InternetAddress from) {
  if (datagram.isEmpty || datagram.length > maxSsdpDatagramBytes) return null;
  final String text;
  try {
    text = ascii.decode(datagram, allowInvalid: false);
  } on FormatException {
    return null;
  }
  final lines = text.split(RegExp(r'\r?\n'));
  if (lines.isEmpty || !RegExp(r'^HTTP/1\.[01] 200\b').hasMatch(lines.first.trim())) {
    return null;
  }
  final headers = <String, String>{};
  for (final line in lines.skip(1)) {
    final i = line.indexOf(':');
    if (i <= 0) continue;
    final name = line.substring(0, i).trim().toLowerCase();
    if (headers.length > 32) return null; // header flood
    headers[name] = line.substring(i + 1).trim();
  }
  final loc = headers['location'];
  final st = headers['st'];
  final usn = headers['usn'];
  if (loc == null || st == null || usn == null) return null;
  final uri = Uri.tryParse(loc);
  if (uri == null || uri.scheme != 'http' || uri.host.isEmpty) return null;
  // Anti-redirection: the description must live on the responder itself.
  final locHost = InternetAddress.tryParse(uri.host);
  if (locHost == null || locHost != from) return null;
  int? maxAge;
  final cc = headers['cache-control'];
  if (cc != null) {
    final m = RegExp(r'max-age\s*=\s*(\d{1,6})').firstMatch(cc);
    if (m != null) maxAge = int.parse(m.group(1)!);
  }
  return SsdpResponse(location: uri, st: st, usn: usn, from: from, server: headers['server'], maxAgeSeconds: maxAge);
}

/// Builds the M-SEARCH request for [searchTarget].
String buildMSearch(String searchTarget, {int mx = 2}) {
  if (searchTarget.contains('\r') || searchTarget.contains('\n')) {
    throw ArgumentError.value(searchTarget, 'searchTarget', 'no CR/LF allowed');
  }
  return 'M-SEARCH * HTTP/1.1\r\n'
      'HOST: 239.255.255.250:1900\r\n'
      'MAN: "ssdp:discover"\r\n'
      'MX: $mx\r\n'
      'ST: $searchTarget\r\n'
      'USER-AGENT: Omnivo/0.1 UPnP/1.0\r\n'
      '\r\n';
}

/// Abstracts socket creation so tests can target a loopback responder.
typedef DatagramBinder = Future<RawDatagramSocket> Function();

final class SsdpClient {
  SsdpClient({
    InternetAddress? target,
    this.port = 1900,
    DatagramBinder? bind,
    this.sends = 2,
    this.resendInterval = const Duration(milliseconds: 400),
  }) : target = target ?? InternetAddress('239.255.255.250'),
       _bind = bind ?? (() => RawDatagramSocket.bind(InternetAddress.anyIPv4, 0));

  /// Multicast group (or, in tests, a unicast responder).
  final InternetAddress target;
  final int port;

  /// Number of M-SEARCH sends (bounded; UDP may drop packets).
  final int sends;
  final Duration resendInterval;
  final DatagramBinder _bind;

  /// Searches for [searchTarget]. Emits each valid response once per
  /// (sender, USN). Ends after [timeout] or when [cancel] fires. Socket
  /// errors are reported via [onError] and end the stream gracefully.
  Stream<SsdpResponse> search(
    String searchTarget, {
    required Duration timeout,
    CancellationToken? cancel,
    void Function(DeviceError error)? onError,
  }) {
    late StreamController<SsdpResponse> out;
    RawDatagramSocket? socket;
    Timer? deadline;
    final timers = <Timer>[];
    final seen = <String>{};

    Future<void> finish() async {
      deadline?.cancel();
      for (final t in timers) {
        t.cancel();
      }
      socket?.close();
      socket = null;
      if (!out.isClosed) await out.close();
    }

    Future<void> start() async {
      if (cancel?.isCancelled ?? false) return finish();
      try {
        socket = await _bind();
      } on SocketException catch (e) {
        onError?.call(ConnectionFailure('SSDP socket bind failed: ${e.osError?.message ?? e.message}'));
        return finish();
      }
      final s = socket!;
      s.multicastHops = 2;
      s.readEventsEnabled = true;
      final payload = ascii.encode(buildMSearch(searchTarget));
      void send() {
        try {
          final n = socket?.send(payload, target, port) ?? 0;
          if (n == 0 && socket != null) {
            onError?.call(const ConnectionFailure('SSDP send returned 0 bytes (network unavailable or not permitted)'));
          }
        } on SocketException catch (e) {
          onError?.call(ConnectionFailure('SSDP send failed: ${e.osError?.message ?? e.message}'));
        }
      }

      s.listen(
        (event) {
          if (event != RawSocketEvent.read) return;
          final d = s.receive();
          if (d == null) return;
          final r = parseSsdpResponse(d.data, d.address);
          if (r == null) return;
          final key = '${d.address.address}|${r.usn}';
          if (seen.length >= maxResponsesPerSearch && !seen.contains(key)) return; // flood cap
          if (seen.add(key) && !out.isClosed) out.add(r);
        },
        onError: (Object e) {
          onError?.call(ConnectionFailure('SSDP socket error: $e'));
          finish();
        },
        onDone: finish,
      );
      send();
      for (var i = 1; i < sends; i++) {
        timers.add(Timer(resendInterval * i, send));
      }
      deadline = Timer(timeout, finish);
      cancel?.whenCancelled.then((_) => finish());
    }

    out = StreamController<SsdpResponse>(onListen: start, onCancel: finish);
    return out.stream;
  }
}
