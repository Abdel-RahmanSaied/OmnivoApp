/// Hand-written, bounded protobuf wire-format codec (no codegen).
///
/// Supports wire types 0 (varint), 1 (64-bit), 2 (length-delimited) and
/// 5 (32-bit). Groups (3/4) are rejected. Every read is bounds-checked;
/// varints longer than 10 bytes (or overflowing 64 bits) are rejected.
library;

import 'dart:convert';
import 'dart:typed_data';

/// Largest single protobuf message accepted from a TV (length prefix value).
/// The biggest legitimate inbound messages are IME/app-info updates of a
/// few hundred bytes; voice payloads (20 KiB) are only ever *sent* by
/// clients. 64 KiB leaves generous headroom while bounding memory.
const int maxMessageBytes = 64 * 1024;

/// Maximum number of fields decoded from one message.
const int maxFieldsPerMessage = 256;

/// Maximum length of any string field we keep (longer strings are cut).
const int maxStringLength = 512;

final class ProtoFormatException implements Exception {
  const ProtoFormatException(this.message);
  final String message;
  @override
  String toString() => 'ProtoFormatException: $message';
}

/// Encodes an unsigned varint. Negative values are encoded as 64-bit two's
/// complement (10 bytes), as protobuf does for negative int32/int64.
List<int> encodeVarint(int value) {
  final out = <int>[];
  var v = value;
  if (v >= 0) {
    while (v >= 0x80) {
      out.add((v & 0x7f) | 0x80);
      v >>= 7;
    }
    out.add(v);
    return out;
  }
  for (var i = 0; i < 9; i++) {
    out.add((v & 0x7f) | 0x80);
    v = v >>> 7;
  }
  out.add(v & 0x01);
  return out;
}

/// Result of decoding a varint: value and bytes consumed.
typedef VarintRead = ({int value, int length});

/// Decodes a varint from [bytes] at [offset]. Returns null when more bytes
/// are needed (truncated). Throws [ProtoFormatException] for overlong or
/// overflowing encodings.
VarintRead? decodeVarint(List<int> bytes, int offset, [int? end]) {
  final limit = end ?? bytes.length;
  var result = 0;
  for (var i = 0; i < 10; i++) {
    if (offset + i >= limit) return null;
    final b = bytes[offset + i];
    if (i == 9 && b > 0x01) throw const ProtoFormatException('varint overflows 64 bits');
    result |= (b & 0x7f) << (7 * i);
    if (b & 0x80 == 0) return (value: result, length: i + 1);
  }
  throw const ProtoFormatException('varint longer than 10 bytes');
}

/// Builds a protobuf message. Fields are written in call order.
final class ProtoWriter {
  final BytesBuilder _b = BytesBuilder(copy: false);

  void _tag(int field, int wireType) => _b.add(encodeVarint((field << 3) | wireType));

  void varint(int field, int value) {
    _tag(field, 0);
    _b.add(encodeVarint(value));
  }

  void boolean(int field, bool value) => varint(field, value ? 1 : 0);

  void bytes(int field, List<int> value) {
    _tag(field, 2);
    _b.add(encodeVarint(value.length));
    _b.add(value);
  }

  void string(int field, String value) => bytes(field, utf8.encode(value));

  /// Embedded message (always written, even when empty: presence matters).
  void message(int field, ProtoWriter inner) => bytes(field, inner.toBytes());

  Uint8List toBytes() => _b.toBytes();
}

/// One decoded field value: `int` for varint/fixed, `Uint8List` for
/// length-delimited.
typedef ProtoFields = Map<int, List<Object>>;

/// A decoded message. Presence is tracked by field number, so an embedded
/// message with zero-length payload (e.g. `ConfigurationAck`,
/// `remote_start{started:false}`) is still "present".
final class ProtoMessage {
  ProtoMessage._(this._fields);

  /// Decodes [bytes]. Throws [ProtoFormatException] on any malformation.
  factory ProtoMessage.decode(List<int> bytes) {
    if (bytes.length > maxMessageBytes) throw const ProtoFormatException('message too large');
    final fields = <int, List<Object>>{};
    var i = 0;
    var count = 0;
    while (i < bytes.length) {
      if (++count > maxFieldsPerMessage) throw const ProtoFormatException('too many fields');
      final tag = decodeVarint(bytes, i);
      if (tag == null) throw const ProtoFormatException('truncated tag');
      i += tag.length;
      final field = tag.value >>> 3;
      final wire = tag.value & 0x7;
      if (field <= 0 || field > 0x1fffffff) throw const ProtoFormatException('invalid field number');
      final Object value;
      switch (wire) {
        case 0:
          final v = decodeVarint(bytes, i);
          if (v == null) throw const ProtoFormatException('truncated varint');
          i += v.length;
          value = v.value;
        case 1:
          if (i + 8 > bytes.length) throw const ProtoFormatException('truncated fixed64');
          value = ByteData.sublistView(Uint8List.fromList(bytes.sublist(i, i + 8))).getInt64(0, Endian.little);
          i += 8;
        case 5:
          if (i + 4 > bytes.length) throw const ProtoFormatException('truncated fixed32');
          value = ByteData.sublistView(Uint8List.fromList(bytes.sublist(i, i + 4))).getUint32(0, Endian.little);
          i += 4;
        case 2:
          final len = decodeVarint(bytes, i);
          if (len == null) throw const ProtoFormatException('truncated length');
          i += len.length;
          if (len.value < 0 || len.value > bytes.length - i) {
            throw const ProtoFormatException('length exceeds message');
          }
          value = Uint8List.fromList(bytes.sublist(i, i + len.value));
          i += len.value;
        default:
          throw ProtoFormatException('unsupported wire type $wire');
      }
      (fields[field] ??= []).add(value);
    }
    return ProtoMessage._(fields);
  }

  final ProtoFields _fields;

  Iterable<int> get fieldNumbers => _fields.keys;

  bool has(int field) => _fields.containsKey(field);

  /// Last varint value of [field] (proto "last one wins"), or [orElse].
  int int64(int field, [int orElse = 0]) {
    final v = _fields[field];
    if (v == null) return orElse;
    final last = v.last;
    if (last is! int) throw ProtoFormatException('field $field: expected varint');
    return last;
  }

  /// Varint interpreted as int32 (negative values are sign-extended 64-bit).
  int int32(int field, [int orElse = 0]) => int64(field, orElse).toSigned(32);

  /// Varint interpreted as uint32.
  int uint32(int field, [int orElse = 0]) => int64(field, orElse).toUnsigned(32);

  bool boolean(int field) => int64(field) != 0;

  Uint8List? bytes(int field) {
    final v = _fields[field];
    if (v == null) return null;
    final last = v.last;
    if (last is! Uint8List) throw ProtoFormatException('field $field: expected bytes');
    return last;
  }

  /// UTF-8 string, cut to [maxStringLength]; malformed UTF-8 is replaced.
  String? string(int field) {
    final b = bytes(field);
    if (b == null) return null;
    final s = utf8.decode(b, allowMalformed: true);
    return s.length > maxStringLength ? s.substring(0, maxStringLength) : s;
  }

  ProtoMessage? message(int field) {
    final b = bytes(field);
    return b == null ? null : ProtoMessage.decode(b);
  }

  List<ProtoMessage> repeatedMessages(int field) => [
    for (final v in _fields[field] ?? const <Object>[])
      if (v is Uint8List) ProtoMessage.decode(v) else throw ProtoFormatException('field $field: expected bytes'),
  ];
}

/// Splits a byte stream into varint-length-prefixed messages.
///
/// A corrupt or oversize length prefix makes the stream unrecoverable
/// (no resynchronisation is possible), so [add] throws and the caller must
/// close the connection.
final class MessageFramer {
  MessageFramer({this.maxMessageLength = maxMessageBytes});

  final int maxMessageLength;
  final BytesBuilder _buf = BytesBuilder(copy: true);
  Uint8List _pending = Uint8List(0);

  /// Bytes buffered but not yet forming a full message.
  int get bufferedLength => _pending.length;

  /// Feeds [chunk]; returns every complete message body now available.
  List<Uint8List> add(List<int> chunk) {
    _buf
      ..add(_pending)
      ..add(chunk);
    final data = _buf.takeBytes();
    final out = <Uint8List>[];
    var i = 0;
    while (i < data.length) {
      final len = decodeVarint(data, i);
      if (len == null) break; // need more bytes for the prefix
      if (len.value < 0 || len.value > maxMessageLength) {
        throw ProtoFormatException('frame length ${len.value} exceeds limit $maxMessageLength');
      }
      final start = i + len.length;
      if (data.length - start < len.value) break;
      out.add(Uint8List.sublistView(data, start, start + len.value));
      i = start + len.value;
    }
    _pending = Uint8List.fromList(Uint8List.sublistView(data, i));
    return out;
  }

  /// Length-prefixes [body] for sending.
  static Uint8List frame(List<int> body) {
    final b = BytesBuilder(copy: false)
      ..add(encodeVarint(body.length))
      ..add(body);
    return b.takeBytes();
  }
}
