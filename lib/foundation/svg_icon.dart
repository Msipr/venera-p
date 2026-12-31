import 'package:flutter/material.dart';

/// Minimal, safe SVG subset for custom icons (no third-party
/// dependency). Supported: viewBox/width/height, path (M L H V C S
/// Q T A Z, absolute+relative), circle, ellipse, rect, line,
/// polyline, polygon, g with fill/stroke/opacity/transform
/// (translate/scale/rotate). Anything executable or external -
/// script, foreignObject, image, use, href/xlink, url(), event
/// handlers, entities, javascript: - is rejected wholesale, and
/// unknown elements are ignored. Rendering is a CustomPainter;
/// no code ever executes.
class SvgIconData {
  const SvgIconData({required this.viewBox, required this.shapes});
  final Rect viewBox;
  final List<SvgShape> shapes;
}

class SvgShape {
  const SvgShape({
    required this.path,
    this.fill,
    this.stroke,
    this.strokeWidth = 1,
    this.opacity = 1,
    this.fillNone = false,
  });
  final Path path;
  final Color? fill;
  final Color? stroke;
  final double strokeWidth;
  final double opacity;
  final bool fillNone;
}

const _unsafePatterns = [
  '<script',
  '<foreignobject',
  '<image',
  '<use',
  '<animate',
  '<set',
  'href',
  'xlink',
  'url(',
  'javascript:',
  '<!entity',
  '<!doctype',
  '@import',
];

/// Returns null when the document is unsafe or unparseable.
SvgIconData? parseSafeSvg(String source) {
  if (source.length > 512 * 1024) return null;
  final lower = source.toLowerCase();
  for (final p in _unsafePatterns) {
    if (lower.contains(p)) return null;
  }
  if (RegExp(r'\son\w+\s*=').hasMatch(lower)) return null;
  if (!lower.contains('<svg')) return null;
  try {
    final svgTag = RegExp(r'<svg\b([^>]*)>', dotAll: true).firstMatch(source);
    if (svgTag == null) return null;
    final attrs = _attrs(svgTag.group(1)!);
    Rect viewBox;
    final vb = attrs['viewBox']
        ?.split(RegExp(r'[\s,]+'))
        .where((e) => e.isNotEmpty)
        .map(double.tryParse)
        .toList();
    if (vb != null && vb.length == 4 && vb.every((e) => e != null)) {
      viewBox = Rect.fromLTWH(vb[0]!, vb[1]!, vb[2]!, vb[3]!);
    } else {
      final w = double.tryParse(attrs['width'] ?? '') ?? 24;
      final h = double.tryParse(attrs['height'] ?? '') ?? 24;
      viewBox = Rect.fromLTWH(0, 0, w, h);
    }
    if (viewBox.width <= 0 || viewBox.height <= 0) return null;

    final shapes = <SvgShape>[];
    // Inherited presentation attributes from <g> are approximated by
    // scanning groups linearly; per-shape attrs win.
    var groupFill = attrs['fill'];
    var groupStroke = attrs['stroke'];
    final elementRe = RegExp(
      r'<(g|path|circle|ellipse|rect|line|polyline|polygon)\b([^>]*?)(/?)>',
      dotAll: true,
    );
    for (final m in elementRe.allMatches(source)) {
      final tag = m.group(1)!;
      final a = _attrs(m.group(2)!);
      if (tag == 'g') {
        groupFill = a['fill'] ?? groupFill;
        groupStroke = a['stroke'] ?? groupStroke;
        continue;
      }
      final path = _shapePath(tag, a);
      if (path == null) continue;
      final transform = _parseTransform(a['transform']);
      final transformed = transform == null
          ? path
          : path.transform(transform.storage);
      final fillRaw = a['fill'] ?? groupFill;
      final strokeRaw = a['stroke'] ?? groupStroke;
      shapes.add(
        SvgShape(
          path: transformed,
          // SVG default fill is black; currentColor -> theme color
          // handled by painter via null + useCurrentColor flag below.
          fill: fillRaw == 'none'
              ? null
              : _parseColor(fillRaw) ??
                    (fillRaw == null || fillRaw == 'currentColor'
                        ? null
                        : Colors.black),
          stroke: strokeRaw == 'none' ? null : _parseColor(strokeRaw),
          strokeWidth: double.tryParse(a['stroke-width'] ?? '') ?? 1,
          opacity: (double.tryParse(a['opacity'] ?? '') ?? 1).clamp(0.0, 1.0),
          fillNone: fillRaw == 'none',
        ),
      );
      if (shapes.length > 512) return null;
    }
    if (shapes.isEmpty) return null;
    return SvgIconData(viewBox: viewBox, shapes: shapes);
  } catch (_) {
    return null;
  }
}

Map<String, String> _attrs(String raw) {
  final out = <String, String>{};
  for (final m in RegExp(
    r'''([\w-]+)\s*=\s*"([^"]*)"|([\w-]+)\s*=\s*'([^']*)' ''',
  ).allMatches(raw)) {
    out[m.group(1) ?? m.group(3)!] = m.group(2) ?? m.group(4)!;
  }
  // style="fill:#fff;stroke:none" support
  final style = out['style'];
  if (style != null) {
    for (final part in style.split(';')) {
      final kv = part.split(':');
      if (kv.length == 2) out.putIfAbsent(kv[0].trim(), () => kv[1].trim());
    }
  }
  return out;
}

Color? _parseColor(String? raw) {
  if (raw == null) return null;
  final v = raw.trim().toLowerCase();
  if (v == 'none' || v == 'transparent' || v == 'currentcolor') return null;
  if (v.startsWith('#')) {
    final hex = v.substring(1);
    if (hex.length == 3) {
      final r = int.tryParse(hex[0] * 2, radix: 16);
      final g = int.tryParse(hex[1] * 2, radix: 16);
      final b = int.tryParse(hex[2] * 2, radix: 16);
      if (r == null || g == null || b == null) return null;
      return Color.fromARGB(255, r, g, b);
    }
    if (hex.length == 6 || hex.length == 8) {
      final n = int.tryParse(hex, radix: 16);
      if (n == null) return null;
      return hex.length == 6 ? Color(0xFF000000 | n) : Color(n);
    }
    return null;
  }
  final rgb = RegExp(r'rgba?\(([^)]+)\)').firstMatch(v);
  if (rgb != null) {
    final parts = rgb.group(1)!.split(',').map((e) => e.trim()).toList();
    if (parts.length >= 3) {
      final r = int.tryParse(parts[0]);
      final g = int.tryParse(parts[1]);
      final b = int.tryParse(parts[2]);
      final a = parts.length > 3
          ? ((double.tryParse(parts[3]) ?? 1) * 255).round()
          : 255;
      if (r != null && g != null && b != null) {
        return Color.fromARGB(a.clamp(0, 255), r, g, b);
      }
    }
  }
  return const {
    'black': Colors.black,
    'white': Colors.white,
    'red': Colors.red,
    'green': Colors.green,
    'blue': Colors.blue,
    'yellow': Colors.yellow,
    'orange': Colors.orange,
    'purple': Colors.purple,
    'pink': Colors.pink,
    'gray': Colors.grey,
    'grey': Colors.grey,
    'cyan': Colors.cyan,
    'magenta': Colors.pinkAccent,
    'brown': Colors.brown,
  }[v];
}

Matrix4? _parseTransform(String? raw) {
  if (raw == null) return null;
  final m = Matrix4.identity();
  var any = false;
  for (final t in RegExp(r'(\w+)\(([^)]*)\)').allMatches(raw)) {
    final nums = t
        .group(2)!
        .split(RegExp(r'[\s,]+'))
        .where((e) => e.isNotEmpty)
        .map((e) => double.tryParse(e) ?? 0)
        .toList();
    switch (t.group(1)) {
      case 'translate':
        m.translateByDouble(
          nums.firstOrNull ?? 0,
          nums.length > 1 ? nums[1] : 0,
          0,
          1,
        );
        any = true;
      case 'scale':
        m.scaleByDouble(
          nums.firstOrNull ?? 1,
          nums.length > 1 ? nums[1] : (nums.firstOrNull ?? 1),
          1,
          1,
        );
        any = true;
      case 'rotate':
        m.rotateZ((nums.firstOrNull ?? 0) * 3.141592653589793 / 180);
        any = true;
      case 'matrix':
        if (nums.length == 6) {
          m.multiply(
            Matrix4(
              nums[0],
              nums[1],
              0,
              0,
              nums[2],
              nums[3],
              0,
              0,
              0,
              0,
              1,
              0,
              nums[4],
              nums[5],
              0,
              1,
            ),
          );
          any = true;
        }
    }
  }
  return any ? m : null;
}

double _n(Map<String, String> a, String k, [double d = 0]) =>
    double.tryParse(a[k] ?? '') ?? d;

Path? _shapePath(String tag, Map<String, String> a) {
  switch (tag) {
    case 'circle':
      return Path()..addOval(
        Rect.fromCircle(
          center: Offset(_n(a, 'cx'), _n(a, 'cy')),
          radius: _n(a, 'r'),
        ),
      );
    case 'ellipse':
      return Path()..addOval(
        Rect.fromCenter(
          center: Offset(_n(a, 'cx'), _n(a, 'cy')),
          width: _n(a, 'rx') * 2,
          height: _n(a, 'ry') * 2,
        ),
      );
    case 'rect':
      final r = Rect.fromLTWH(
        _n(a, 'x'),
        _n(a, 'y'),
        _n(a, 'width'),
        _n(a, 'height'),
      );
      final rx = _n(a, 'rx');
      return Path()..addRRect(RRect.fromRectAndRadius(r, Radius.circular(rx)));
    case 'line':
      return Path()
        ..moveTo(_n(a, 'x1'), _n(a, 'y1'))
        ..lineTo(_n(a, 'x2'), _n(a, 'y2'));
    case 'polyline':
    case 'polygon':
      final nums = (a['points'] ?? '')
          .split(RegExp(r'[\s,]+'))
          .where((e) => e.isNotEmpty)
          .map(double.tryParse)
          .toList();
      if (nums.length < 4 || nums.any((e) => e == null)) return null;
      final p = Path()..moveTo(nums[0]!, nums[1]!);
      for (var i = 2; i + 1 < nums.length; i += 2) {
        p.lineTo(nums[i]!, nums[i + 1]!);
      }
      if (tag == 'polygon') p.close();
      return p;
    case 'path':
      return _parsePathData(a['d'] ?? '');
  }
  return null;
}

Path? _parsePathData(String d) {
  final tokens = RegExp(
    r'[MLHVCSQTAZmlhvcsqtaz]|-?\d*\.?\d+(?:e[-+]?\d+)?',
  ).allMatches(d).map((m) => m.group(0)!).toList();
  if (tokens.isEmpty) return null;
  final path = Path();
  var i = 0;
  var cmd = '';
  var cur = Offset.zero;
  var start = Offset.zero;
  Offset? lastControl;
  double next() => i < tokens.length ? double.parse(tokens[i++]) : 0;
  bool hasNum() =>
      i < tokens.length && !RegExp(r'^[A-Za-z]$').hasMatch(tokens[i]);
  while (i < tokens.length) {
    if (RegExp(r'^[A-Za-z]$').hasMatch(tokens[i])) {
      cmd = tokens[i++];
    } else if (cmd == 'M') {
      cmd = 'L';
    } else if (cmd == 'm') {
      cmd = 'l';
    }
    final rel = cmd == cmd.toLowerCase();
    Offset pt() {
      final x = next();
      final y = next();
      return rel ? cur + Offset(x, y) : Offset(x, y);
    }

    switch (cmd.toUpperCase()) {
      case 'M':
        cur = pt();
        start = cur;
        path.moveTo(cur.dx, cur.dy);
        lastControl = null;
      case 'L':
        cur = pt();
        path.lineTo(cur.dx, cur.dy);
        lastControl = null;
      case 'H':
        final x = next();
        cur = Offset(rel ? cur.dx + x : x, cur.dy);
        path.lineTo(cur.dx, cur.dy);
        lastControl = null;
      case 'V':
        final y = next();
        cur = Offset(cur.dx, rel ? cur.dy + y : y);
        path.lineTo(cur.dx, cur.dy);
        lastControl = null;
      case 'C':
        final c1 = pt();
        final c2 = pt();
        cur = pt();
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, cur.dx, cur.dy);
        lastControl = c2;
      case 'S':
        final c1 = lastControl == null ? cur : cur * 2 - lastControl;
        final c2 = pt();
        cur = pt();
        path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, cur.dx, cur.dy);
        lastControl = c2;
      case 'Q':
        final c = pt();
        cur = pt();
        path.quadraticBezierTo(c.dx, c.dy, cur.dx, cur.dy);
        lastControl = c;
      case 'T':
        final c = lastControl == null ? cur : cur * 2 - lastControl;
        cur = pt();
        path.quadraticBezierTo(c.dx, c.dy, cur.dx, cur.dy);
        lastControl = c;
      case 'A':
        final rx = next();
        final ry = next();
        final rot = next();
        final large = next() != 0;
        final sweep = next() != 0;
        cur = pt();
        path.arcToPoint(
          cur,
          radius: Radius.elliptical(rx.abs(), ry.abs()),
          rotation: rot,
          largeArc: large,
          clockwise: sweep,
        );
        lastControl = null;
      case 'Z':
        path.close();
        cur = start;
        lastControl = null;
        cmd = '';
      default:
        return null;
    }
    if (!hasNum() && cmd.isNotEmpty && cmd.toUpperCase() != 'Z') {
      // Next token is a command; loop handles it.
    }
  }
  return path;
}

class SvgIconPainter extends CustomPainter {
  const SvgIconPainter({required this.data, this.color});
  final SvgIconData data;

  /// Theme color for currentColor/default fills and strokes.
  final Color? color;

  @override
  void paint(Canvas canvas, Size size) {
    final vb = data.viewBox;
    final scale = (size.width / vb.width) < (size.height / vb.height)
        ? size.width / vb.width
        : size.height / vb.height;
    canvas.translate(
      (size.width - vb.width * scale) / 2 - vb.left * scale,
      (size.height - vb.height * scale) / 2 - vb.top * scale,
    );
    canvas.scale(scale);
    for (final s in data.shapes) {
      final fill = s.fillNone ? null : (s.fill ?? color);
      if (fill != null) {
        canvas.drawPath(
          s.path,
          Paint()
            ..color = fill.withValues(alpha: fill.a * s.opacity)
            ..style = PaintingStyle.fill,
        );
      }
      if (s.stroke != null) {
        canvas.drawPath(
          s.path,
          Paint()
            ..color = s.stroke!.withValues(alpha: s.stroke!.a * s.opacity)
            ..style = PaintingStyle.stroke
            ..strokeWidth = s.strokeWidth,
        );
      }
    }
  }

  @override
  bool shouldRepaint(SvgIconPainter old) =>
      old.data != data || old.color != color;
}
