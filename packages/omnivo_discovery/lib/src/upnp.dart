/// Bounded fetch + minimal parse of a UPnP device description.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:omnivo_core/omnivo_core.dart';

import 'local_destination.dart';

/// Fields Omnivo uses from a UPnP device description. Deliberately does not
/// keep MAC addresses or serial numbers.
final class UpnpDescription {
  const UpnpDescription({
    this.friendlyName,
    this.manufacturer,
    this.modelName,
    this.modelNumber,
    this.udn,
    this.serviceTypes = const [],
  });

  final String? friendlyName;
  final String? manufacturer;
  final String? modelName;
  final String? modelNumber;
  final String? udn;
  final List<String> serviceTypes;
}

const int maxDescriptionBytes = 64 * 1024;

String? _tag(String xml, String name) {
  final m = RegExp('<$name>([^<]{0,256})</$name>').firstMatch(xml);
  final v = m?.group(1)?.trim();
  return (v == null || v.isEmpty) ? null : _unescape(v);
}

String _unescape(String s) => s
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&');

/// Extracts the first `<device>` block's well-known fields. Tolerant regex
/// extraction (no DTD/entity expansion → no XXE/billion-laughs surface).
UpnpDescription? parseUpnpDescription(String xml) {
  if (xml.length > maxDescriptionBytes || !xml.contains('<device>')) return null;
  final device = xml.substring(xml.indexOf('<device>'));
  return UpnpDescription(
    friendlyName: _tag(device, 'friendlyName'),
    manufacturer: _tag(device, 'manufacturer'),
    modelName: _tag(device, 'modelName'),
    modelNumber: _tag(device, 'modelNumber'),
    udn: _tag(device, 'UDN'),
    serviceTypes: [
      for (final m in RegExp('<serviceType>([^<]{1,256})</serviceType>').allMatches(device)) m.group(1)!.trim(),
    ],
  );
}

/// GETs [location] with a hard timeout and byte limit; no redirects.
/// The location comes from an unauthenticated SSDP reply, so only plain
/// `http` to a local IP literal is fetched (never a hostname, never a public
/// address): a spoofed reply cannot make the app contact the internet.
Future<UpnpDescription?> fetchUpnpDescription(
  Uri location, {
  Duration timeout = const Duration(seconds: 3),
  void Function(DeviceError error)? onError,
}) async {
  final literal = InternetAddress.tryParse(location.host);
  if (location.scheme != 'http' || literal == null || !isLocalAddress(literal)) {
    onError?.call(const InvalidInputFailure('UPnP description location is not a local address'));
    return null;
  }
  // Whole-request deadline: a slow-drip responder cannot stall discovery.
  return _fetch(location, timeout, onError).timeout(
    timeout,
    onTimeout: () {
      onError?.call(TimeoutFailure('UPnP description fetch timed out', timeout: timeout));
      return null;
    },
  );
}

Future<UpnpDescription?> _fetch(Uri location, Duration timeout, void Function(DeviceError error)? onError) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'Omnivo/0.1'
    ..findProxy = ((_) => 'DIRECT'); // LAN only: never via a proxy
  try {
    final req = await client.getUrl(location).timeout(timeout);
    req.followRedirects = false;
    final res = await req.close().timeout(timeout);
    if (res.statusCode != 200) {
      onError?.call(ProtocolFailure('UPnP description HTTP ${res.statusCode}'));
      await res.drain<void>().catchError((_) {});
      return null;
    }
    final bytes = <int>[];
    await for (final chunk in res.timeout(timeout)) {
      bytes.addAll(chunk);
      if (bytes.length > maxDescriptionBytes) {
        onError?.call(const ProtocolFailure('UPnP description too large'));
        return null;
      }
    }
    return parseUpnpDescription(utf8.decode(bytes, allowMalformed: true));
  } on TimeoutException {
    onError?.call(TimeoutFailure('UPnP description fetch timed out', timeout: timeout));
    return null;
  } on IOException catch (e) {
    onError?.call(ConnectionFailure('UPnP description fetch failed: ${e.runtimeType}'));
    return null;
  } finally {
    client.close(force: true);
  }
}
