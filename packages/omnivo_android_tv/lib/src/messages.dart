/// Android TV Remote Protocol v2 messages (pairing "polo" + remote).
///
/// Field numbers from `polo.proto` and `remotemessage.proto` as published in
/// androidtvremote2 v0.3.3 (Apache-2.0; commit 387de891), themselves copied
/// from Google's google-tv-pairing-protocol (Apache-2.0) and
/// louis49/androidtv-remote (MIT). See NOTICE.
library;

import 'dart:typed_data';

import 'protobuf.dart';

// ======================================================================
// Pairing (polo.wire.protobuf.OuterMessage) — port 6467
// ======================================================================

abstract final class Polo {
  /// androidtvremote2 sends protocol_version = 2.
  static const protocolVersion = 2;

  static const statusOk = 200;
  static const statusError = 400;
  static const statusBadConfiguration = 401;
  static const statusBadSecret = 402;

  // OuterMessage fields.
  static const fProtocolVersion = 1;
  static const fStatus = 2;
  static const fPairingRequest = 10;
  static const fPairingRequestAck = 11;
  static const fOptions = 20;
  static const fConfiguration = 30;
  static const fConfigurationAck = 31;
  static const fSecret = 40;
  static const fSecretAck = 41;

  // Options.Encoding.EncodingType / Options.RoleType.
  static const encodingHexadecimal = 3;
  static const roleInput = 1;

  /// Pairing service name used by androidtvremote2 and the Google TV app.
  static const serviceName = 'atvremote';
}

ProtoWriter _outer() => ProtoWriter()
  ..varint(Polo.fProtocolVersion, Polo.protocolVersion)
  ..varint(Polo.fStatus, Polo.statusOk);

ProtoWriter _hexEncoding(int length) => ProtoWriter()
  ..varint(1, Polo.encodingHexadecimal)
  ..varint(2, length);

Uint8List encodePairingRequest({required String clientName, String serviceName = Polo.serviceName}) =>
    (_outer()..message(
          Polo.fPairingRequest,
          ProtoWriter()
            ..string(1, serviceName)
            ..string(2, clientName),
        ))
        .toBytes();

/// Options: input encoding HEXADECIMAL / [symbolLength], preferred role INPUT.
Uint8List encodePairingOptions({int symbolLength = 6}) =>
    (_outer()..message(
          Polo.fOptions,
          ProtoWriter()
            ..message(1, _hexEncoding(symbolLength))
            ..varint(3, Polo.roleInput),
        ))
        .toBytes();

Uint8List encodePairingConfiguration({int symbolLength = 6}) =>
    (_outer()..message(
          Polo.fConfiguration,
          ProtoWriter()
            ..message(1, _hexEncoding(symbolLength))
            ..varint(2, Polo.roleInput),
        ))
        .toBytes();

Uint8List encodePairingSecret(List<int> secret) =>
    (_outer()..message(Polo.fSecret, ProtoWriter()..bytes(1, secret))).toBytes();

/// What the pairing server sent. Exactly one phase field is expected.
enum PoloKind {
  pairingRequest,
  pairingRequestAck,
  options,
  configuration,
  configurationAck,
  secret,
  secretAck,
  unknown,
}

final class PoloMessage {
  const PoloMessage({required this.status, required this.kind, this.serverName, this.secret, this.raw});

  final int status;
  final PoloKind kind;
  final String? serverName;
  final Uint8List? secret;
  final ProtoMessage? raw;

  bool get ok => status == Polo.statusOk;

  static PoloMessage decode(List<int> bytes) {
    final m = ProtoMessage.decode(bytes);
    if (!m.has(Polo.fStatus)) throw const ProtoFormatException('OuterMessage without status');
    final status = m.uint32(Polo.fStatus);
    final kind = m.has(Polo.fPairingRequest)
        ? PoloKind.pairingRequest
        : m.has(Polo.fPairingRequestAck)
        ? PoloKind.pairingRequestAck
        : m.has(Polo.fOptions)
        ? PoloKind.options
        : m.has(Polo.fConfiguration)
        ? PoloKind.configuration
        : m.has(Polo.fConfigurationAck)
        ? PoloKind.configurationAck
        : m.has(Polo.fSecret)
        ? PoloKind.secret
        : m.has(Polo.fSecretAck)
        ? PoloKind.secretAck
        : PoloKind.unknown;
    String? serverName;
    Uint8List? secret;
    if (kind == PoloKind.pairingRequestAck) serverName = m.message(Polo.fPairingRequestAck)!.string(1);
    if (kind == PoloKind.secret) secret = m.message(Polo.fSecret)!.bytes(1);
    if (kind == PoloKind.secretAck) secret = m.message(Polo.fSecretAck)!.bytes(1);
    return PoloMessage(status: status, kind: kind, serverName: serverName, secret: secret, raw: m);
  }
}

// ======================================================================
// Remote (remote.RemoteMessage) — port 6466
// ======================================================================

/// Feature bits negotiated in `RemoteConfigure.code1` (androidtvremote2
/// `remote.py` `Feature`).
abstract final class AtvFeature {
  static const ping = 1 << 0;
  static const key = 1 << 1;
  static const ime = 1 << 2;
  static const voice = 1 << 3;
  static const unknown1 = 1 << 4;
  static const power = 1 << 5;
  static const volume = 1 << 6;
  static const appLink = 1 << 9;

  /// What Omnivo asks for (voice is never requested).
  static const requested = ping | key | ime | power | volume | appLink;
}

/// RemoteMessage field numbers.
abstract final class Rm {
  static const configure = 1;
  static const setActive = 2;
  static const error = 3;
  static const pingRequest = 8;
  static const pingResponse = 9;
  static const keyInject = 10;
  static const imeKeyInject = 20;
  static const imeBatchEdit = 21;
  static const imeShowRequest = 22;
  static const voiceBegin = 30;
  static const voicePayload = 31;
  static const voiceEnd = 32;
  static const start = 40;
  static const setVolumeLevel = 50;
  static const adjustVolumeLevel = 51;
  static const appLinkLaunchRequest = 90;
}

/// RemoteDirection.
abstract final class KeyDirection {
  static const startLong = 1;
  static const endLong = 2;
  static const short = 3;
}

// ---------------------------------------------------------------- client → TV

Uint8List _rm(int field, ProtoWriter body) => (ProtoWriter()..message(field, body)).toBytes();

/// Reply to the TV's RemoteConfigure (values as sent by androidtvremote2).
Uint8List encodeRemoteConfigure({
  required int features,
  String packageName = 'atvremote',
  String appVersion = '1.0.0',
}) => _rm(
  Rm.configure,
  ProtoWriter()
    ..varint(1, features)
    ..message(
      2,
      ProtoWriter()
        ..varint(3, 1)
        ..string(4, '1')
        ..string(5, packageName)
        ..string(6, appVersion),
    ),
);

Uint8List encodeRemoteSetActive(int active) => _rm(Rm.setActive, ProtoWriter()..varint(1, active));

Uint8List encodePingResponse(int val1) => _rm(Rm.pingResponse, ProtoWriter()..varint(1, val1));

Uint8List encodeKeyInject(int keyCode, {int direction = KeyDirection.short}) => _rm(
  Rm.keyInject,
  ProtoWriter()
    ..varint(1, keyCode)
    ..varint(2, direction),
);

Uint8List encodeAppLinkLaunch(String appLink) => _rm(Rm.appLinkLaunchRequest, ProtoWriter()..string(1, appLink));

/// Inserts [text] at the cursor via RemoteImeBatchEdit (androidtvremote2
/// `send_text`: one edit_info, insert=1, start=end=len(text)).
Uint8List encodeImeInsert(String text, {required int imeCounter, required int fieldCounter}) {
  final len = text.runes.length;
  return _rm(
    Rm.imeBatchEdit,
    ProtoWriter()
      ..varint(1, imeCounter)
      ..varint(2, fieldCounter)
      ..message(
        3,
        ProtoWriter()
          ..varint(1, 1)
          ..message(
            2,
            ProtoWriter()
              ..varint(1, len)
              ..varint(2, len)
              ..string(3, text),
          ),
      ),
  );
}

// ---------------------------------------------------------------- TV → client

sealed class RemoteInbound {
  const RemoteInbound();

  /// Decodes one RemoteMessage. Throws [ProtoFormatException] on malformed
  /// input. Unknown/unsupported messages decode to [RemoteOther].
  static RemoteInbound decode(List<int> bytes) {
    final m = ProtoMessage.decode(bytes);
    if (m.has(Rm.pingRequest)) {
      final p = m.message(Rm.pingRequest)!;
      return RemotePing(p.int32(1), p.int32(2));
    }
    if (m.has(Rm.configure)) {
      final c = m.message(Rm.configure)!;
      final d = c.message(2);
      return RemoteConfigureIn(
        features: c.int32(1),
        model: _nz(d?.string(1)),
        vendor: _nz(d?.string(2)),
        packageName: _nz(d?.string(5)),
        appVersion: _nz(d?.string(6)),
      );
    }
    if (m.has(Rm.setActive)) return RemoteSetActiveIn(m.message(Rm.setActive)!.int32(1));
    if (m.has(Rm.start)) return RemoteStartIn(m.message(Rm.start)!.boolean(1));
    if (m.has(Rm.setVolumeLevel)) {
      final v = m.message(Rm.setVolumeLevel)!;
      return RemoteVolumeIn(level: v.uint32(7), max: v.uint32(6), muted: v.boolean(8), playerModel: _nz(v.string(3)));
    }
    if (m.has(Rm.imeKeyInject)) {
      final k = m.message(Rm.imeKeyInject)!;
      final app = k.message(1);
      final field = k.message(2);
      return RemoteImeKeyInjectIn(
        appPackage: _nz(app?.string(12)),
        imeCounter: app?.int32(1) ?? 0,
        fieldCounter: field?.int32(1) ?? 0,
      );
    }
    if (m.has(Rm.imeShowRequest)) {
      final s = m.message(Rm.imeShowRequest)!;
      final f = s.message(2);
      return RemoteImeShowIn(fieldCounter: f?.int32(1));
    }
    if (m.has(Rm.imeBatchEdit)) {
      final b = m.message(Rm.imeBatchEdit)!;
      return RemoteImeBatchEditIn(imeCounter: b.int32(1), fieldCounter: b.int32(2));
    }
    if (m.has(Rm.error)) return const RemoteErrorIn();
    return RemoteOther(m.fieldNumbers.toList());
  }
}

String? _nz(String? s) => s == null || s.isEmpty ? null : s;

final class RemotePing extends RemoteInbound {
  const RemotePing(this.val1, this.val2);
  final int val1;
  final int val2;
}

final class RemoteConfigureIn extends RemoteInbound {
  const RemoteConfigureIn({required this.features, this.model, this.vendor, this.packageName, this.appVersion});
  final int features;
  final String? model;
  final String? vendor;
  final String? packageName;
  final String? appVersion;
}

final class RemoteSetActiveIn extends RemoteInbound {
  const RemoteSetActiveIn(this.active);
  final int active;
}

final class RemoteStartIn extends RemoteInbound {
  const RemoteStartIn(this.started);
  final bool started;
}

final class RemoteVolumeIn extends RemoteInbound {
  const RemoteVolumeIn({required this.level, required this.max, required this.muted, this.playerModel});
  final int level;
  final int max;
  final bool muted;
  final String? playerModel;
}

final class RemoteImeKeyInjectIn extends RemoteInbound {
  const RemoteImeKeyInjectIn({this.appPackage, required this.imeCounter, required this.fieldCounter});
  final String? appPackage;
  final int imeCounter;
  final int fieldCounter;
}

final class RemoteImeShowIn extends RemoteInbound {
  const RemoteImeShowIn({this.fieldCounter});
  final int? fieldCounter;
}

final class RemoteImeBatchEditIn extends RemoteInbound {
  const RemoteImeBatchEditIn({required this.imeCounter, required this.fieldCounter});
  final int imeCounter;
  final int fieldCounter;
}

/// The TV reported an error for a message we sent (content not interpreted).
final class RemoteErrorIn extends RemoteInbound {
  const RemoteErrorIn();
}

/// Valid protobuf, but not a message Omnivo handles (voice, future fields).
final class RemoteOther extends RemoteInbound {
  const RemoteOther(this.fields);
  final List<int> fields;
}
