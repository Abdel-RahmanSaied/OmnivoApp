// Generates the Omnivo launcher icons (iOS and Android) from code.
//
//   flutter test tool/app_icon/generate_app_icon_test.dart
//
// The mark is original artwork drawn with Flutter's canvas (no third-party
// assets or fonts): an "O" ring that doubles as a remote's d-pad, a centre
// OK button, and two signal arcs leaving through the gap in the ring.
// Every size is rendered at its own resolution (no down-scaling). iOS icons
// are written as opaque RGB PNGs (App Store rejects an alpha channel).
//
// Lives in tool/, so the regular `flutter test` run does not execute it.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

// Brand colours: the app's own palette (lib/src/ui/theme.dart).
const _accent = ui.Color(0xFF2EC8FF);
const _accentDeep = ui.Color(0xFF2F6BFF);
const _text = ui.Color(0xFFE9EEF6);
const _bgTop = ui.Color(0xFF1B2536);
const _bgBottom = ui.Color(0xFF05070C);

// Geometry in design units, relative to the ring centre.
const _ringRadius = 270.0;
const _ringStroke = 132.0;
const _gapAngle = -math.pi / 4; // upper right (y grows downwards)
const _gapHalf = 26 * math.pi / 180;
const _arcs = [(radius: 405.0, half: 17.0, color: _accent), (radius: 500.0, half: 13.0, color: _accentDeep)];
const _arcStroke = 58.0;
const _dotRadius = 78.0;

/// Offset from the ring centre to the centre of the mark's bounding box,
/// and the largest distance from that centre to any painted point.
const _markCentre = ui.Offset(58.5, -58.5);
const _markReach = 450.0;

void _paintMark(ui.Canvas canvas, ui.Offset ring, double u, {bool glow = true}) {
  if (glow) {
    canvas.drawCircle(
      ring,
      520 * u,
      ui.Paint()
        ..shader = ui.Gradient.radial(ring, 520 * u, [_accent.withValues(alpha: 0.22), _accent.withValues(alpha: 0)]),
    );
  }
  // The "O" / d-pad ring, cyan to deep blue around the sweep.
  final start = _gapAngle + _gapHalf;
  final sweep = 2 * math.pi - 2 * _gapHalf;
  final cap = (_ringStroke / 2) / _ringRadius; // angle a round cap reaches past each end
  final span = sweep + 2 * cap;
  canvas.drawArc(
    ui.Rect.fromCircle(center: ring, radius: _ringRadius * u),
    start,
    sweep,
    false,
    ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = _ringStroke * u
      ..strokeCap = ui.StrokeCap.round
      // Skia sweeps only cover [0, 2π): sweep from 0 and rotate the shader
      // so the colour seam sits inside the gap. It starts one cap-angle
      // early so the round caps are solid colour, not wrapped.
      ..shader = ui.Gradient.sweep(
        ring,
        [_accent, _accent, _accentDeep, _accentDeep],
        [0, cap / span, (sweep + cap) / span, 1],
        ui.TileMode.clamp,
        0,
        span,
        _rotationAbout(ring, start - cap),
      ),
  );
  // Signal arcs leaving through the gap.
  for (final a in _arcs) {
    final half = a.half * math.pi / 180;
    canvas.drawArc(
      ui.Rect.fromCircle(center: ring, radius: a.radius * u),
      _gapAngle - half,
      2 * half,
      false,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = _arcStroke * u
        ..strokeCap = ui.StrokeCap.round
        ..color = a.color,
    );
  }
  // OK button.
  if (glow) {
    canvas.drawCircle(
      ring,
      _dotRadius * 1.6 * u,
      ui.Paint()
        ..shader = ui.Gradient.radial(ring, _dotRadius * 1.6 * u, [
          _accent.withValues(alpha: 0.5),
          _accent.withValues(alpha: 0),
        ]),
    );
  }
  canvas.drawCircle(ring, _dotRadius * u, ui.Paint()..color = _text);
}

Float64List _rotationAbout(ui.Offset c, double angle) {
  final cos = math.cos(angle), sin = math.sin(angle);
  // Column-major 4x4: translate(c) · rotateZ(angle) · translate(-c).
  return Float64List.fromList([
    cos, sin, 0, 0, //
    -sin, cos, 0, 0,
    0, 0, 1, 0,
    c.dx - cos * c.dx + sin * c.dy, c.dy - sin * c.dx - cos * c.dy, 0, 1,
  ]);
}

void _paintBackground(ui.Canvas canvas, double size) {
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size, size),
    ui.Paint()..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(size, size), [_bgTop, _bgBottom]),
  );
}

/// Full-bleed square icon (iOS masks it; Android legacy rounds it below).
Future<Uint8List> _fullIcon(int px, {double cornerFraction = 0}) {
  final s = px.toDouble();
  final u = s / 1024;
  return _render(px, (canvas) {
    if (cornerFraction > 0) {
      canvas.clipRRect(
        ui.RRect.fromRectAndRadius(ui.Rect.fromLTWH(0, 0, s, s), ui.Radius.circular(s * cornerFraction)),
      );
    }
    _paintBackground(canvas, s);
    final centre = ui.Offset(s / 2, s / 2);
    _paintMark(canvas, centre - _markCentre * u, u);
  });
}

/// Android adaptive-icon foreground: 108 dp canvas, mark inside the 66 dp
/// safe circle, transparent elsewhere.
/// [glow] false is the Android 13 themed-icon (monochrome) layer: only the
/// alpha mask is used there, so soft glows would render as a blob.
Future<Uint8List> _adaptiveForeground(int px, {bool glow = true}) {
  final s = px.toDouble();
  final u = (s * 33 / 108) / _markReach;
  return _render(px, (canvas) {
    final centre = ui.Offset(s / 2, s / 2);
    _paintMark(canvas, centre - _markCentre * u, u, glow: glow);
  });
}

Future<Uint8List> _render(int px, void Function(ui.Canvas) paint) async {
  final recorder = ui.PictureRecorder();
  paint(ui.Canvas(recorder));
  final image = await recorder.endRecording().toImage(px, px);
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  image.dispose();
  return data!.buffer.asUint8List();
}

// ------------------------------------------------------------ PNG writer --

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc32(List<int> bytes) {
  var c = 0xFFFFFFFF;
  for (final b in bytes) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

List<int> _chunk(String type, List<int> data) {
  final body = [...type.codeUnits, ...data];
  final len = ByteData(4)..setUint32(0, data.length);
  final crc = ByteData(4)..setUint32(0, _crc32(body));
  return [...len.buffer.asUint8List(), ...body, ...crc.buffer.asUint8List()];
}

/// Encodes straight RGBA pixels as PNG; [alpha] false drops the channel.
Uint8List _png(Uint8List rgba, int px, {required bool alpha}) {
  final channels = alpha ? 4 : 3;
  final raw = BytesBuilder();
  for (var y = 0; y < px; y++) {
    raw.addByte(0); // filter: none
    for (var x = 0; x < px; x++) {
      final i = (y * px + x) * 4;
      raw.add(rgba.sublist(i, i + channels));
    }
  }
  final ihdr = ByteData(13)
    ..setUint32(0, px)
    ..setUint32(4, px)
    ..setUint8(8, 8) // bit depth
    ..setUint8(9, alpha ? 6 : 2) // colour type: RGBA or RGB
    ..setUint8(10, 0)
    ..setUint8(11, 0)
    ..setUint8(12, 0);
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, //
    ..._chunk('IHDR', ihdr.buffer.asUint8List()),
    ..._chunk('IDAT', ZLibCodec(level: 9).encode(raw.takeBytes())),
    ..._chunk('IEND', const []),
  ]);
}

void _write(String path, Uint8List bytes) {
  File(path)
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('generate launcher icons', () async {
    // iOS: every file listed in the asset catalogue, opaque.
    const iosDir = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
    final names = RegExp(r'"filename"\s*:\s*"(Icon-App-([\d.]+)x[\d.]+@(\d)x\.png)"')
        .allMatches(File('$iosDir/Contents.json').readAsStringSync())
        .map((m) => (name: m.group(1)!, px: (double.parse(m.group(2)!) * int.parse(m.group(3)!)).round()))
        .toSet();
    expect(names, isNotEmpty);
    for (final n in names) {
      _write('$iosDir/${n.name}', _png(await _fullIcon(n.px), n.px, alpha: false));
    }

    // Android: legacy (API < 26) rounded square + adaptive foreground.
    const densities = {'mdpi': 1.0, 'hdpi': 1.5, 'xhdpi': 2.0, 'xxhdpi': 3.0, 'xxxhdpi': 4.0};
    for (final MapEntry(key: d, value: f) in densities.entries) {
      final legacy = (48 * f).round();
      final fg = (108 * f).round();
      _write(
        'android/app/src/main/res/mipmap-$d/ic_launcher.png',
        _png(await _fullIcon(legacy, cornerFraction: 0.18), legacy, alpha: true),
      );
      _write(
        'android/app/src/main/res/mipmap-$d/ic_launcher_foreground.png',
        _png(await _adaptiveForeground(fg), fg, alpha: true),
      );
      _write(
        'android/app/src/main/res/mipmap-$d/ic_launcher_monochrome.png',
        _png(await _adaptiveForeground(fg, glow: false), fg, alpha: true),
      );
    }
  });
}
