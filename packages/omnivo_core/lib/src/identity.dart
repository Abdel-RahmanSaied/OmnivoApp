/// Device identity and descriptive metadata.
///
/// Pure Dart: no Flutter, platform, or manufacturer-specific imports.
library;

/// Broad device category. Used for grouping and iconography only — never to
/// infer capabilities (capabilities are always reported by the adapter).
enum DeviceType { tv, airConditioner, receiver, speaker, light, plug, projector, fan, curtain, irHub, other }

/// Stable, namespaced device identifier, e.g. `lg-webos:11111111-...`.
///
/// The namespace is the adapter id so identifiers from different ecosystems
/// can never collide.
final class DeviceId {
  DeviceId(this.namespace, this.localId) {
    if (namespace.isEmpty || namespace.contains(':')) {
      throw ArgumentError.value(namespace, 'namespace', 'must be non-empty, no ":"');
    }
    if (localId.isEmpty) {
      throw ArgumentError.value(localId, 'localId', 'must be non-empty');
    }
  }

  /// Parses the `namespace:localId` form produced by [toString].
  factory DeviceId.parse(String value) {
    final i = value.indexOf(':');
    if (i <= 0 || i == value.length - 1) {
      throw FormatException('Invalid DeviceId', value);
    }
    return DeviceId(value.substring(0, i), value.substring(i + 1));
  }

  final String namespace;
  final String localId;

  @override
  bool operator ==(Object other) => other is DeviceId && other.namespace == namespace && other.localId == localId;

  @override
  int get hashCode => Object.hash(namespace, localId);

  @override
  String toString() => '$namespace:$localId';
}

/// How the app reaches the device.
enum TransportKind { lan, bluetooth, infrared, cloud, simulated }

/// Network/transport endpoint. [host] may be an IPv4 address, an IPv6 literal
/// (without brackets) or a hostname.
final class ConnectionTransport {
  const ConnectionTransport({required this.kind, this.host, this.port});

  const ConnectionTransport.simulated() : kind = TransportKind.simulated, host = null, port = null;

  final TransportKind kind;
  final String? host;
  final int? port;

  /// Host formatted for use inside a URI authority (IPv6 literals bracketed).
  String? get uriHost {
    final h = host;
    if (h == null) return null;
    return h.contains(':') && !h.startsWith('[') ? '[$h]' : h;
  }

  @override
  bool operator ==(Object other) =>
      other is ConnectionTransport && other.kind == kind && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(kind, host, port);

  @override
  String toString() => 'ConnectionTransport($kind, $host, $port)';
}

/// What is known about a device before (or without) connecting to it.
final class DeviceDescriptor {
  const DeviceDescriptor({
    required this.id,
    required this.adapterId,
    required this.type,
    required this.name,
    required this.transport,
    this.manufacturer,
    this.model,
    this.isSimulated = false,
  });

  final DeviceId id;

  /// Which [DeviceAdapter] handles this device.
  final String adapterId;
  final DeviceType type;
  final String name;
  final String? manufacturer;
  final String? model;
  final ConnectionTransport transport;

  /// True for fake/test devices. UI must label these visibly as simulated.
  final bool isSimulated;

  DeviceDescriptor copyWith({String? name, String? manufacturer, String? model, ConnectionTransport? transport}) =>
      DeviceDescriptor(
        id: id,
        adapterId: adapterId,
        type: type,
        name: name ?? this.name,
        manufacturer: manufacturer ?? this.manufacturer,
        model: model ?? this.model,
        transport: transport ?? this.transport,
        isSimulated: isSimulated,
      );

  @override
  String toString() => 'DeviceDescriptor($id, $name, $transport)';
}
