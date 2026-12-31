import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/custom_icons.dart';
import 'package:venera/foundation/svg_icon.dart';

export 'package:venera/foundation/custom_icons.dart';

/// Corrupt prefs never break rendering: fall back to defaults.
CustomIconsConfig loadCustomIconsConfig() {
  try {
    return CustomIconsConfig.parse(appdata.settings[customIconsPrefsKey]);
  } catch (_) {
    return const CustomIconsConfig();
  }
}

void saveCustomIconsConfig(CustomIconsConfig config) {
  appdata.settings[customIconsPrefsKey] = config.toMap();
  appdata.saveData(false);
}

/// True when [spec] can actually render on this device (image/SVG
/// file present; SVG passes the safe-subset parse).
bool customIconSpecRenderable(CustomIconSpec? spec) {
  if (spec == null) return false;
  return switch (spec.kind) {
    CustomIconKind.material || CustomIconKind.emoji => true,
    CustomIconKind.image => File(spec.value).existsSync(),
    CustomIconKind.svg => _loadSvg(spec.value) != null,
  };
}

const _portableIconMaxBytes = 512 * 1024;
const _portableIconExts = {'png', 'jpg', 'jpeg', 'webp', 'gif', 'svg'};

String _iconExt(String name) =>
    name.contains('.') ? name.split('.').last.toLowerCase() : '';

/// Embed small image/SVG icon files as base64 into a scheme package
/// (values are already basenames from the model export), so the
/// package carries the icons without leaking local paths. Files
/// over the cap travel as basename-only and fall back on import.
Map<String, dynamic> portableIconSchemePackage(
  Map<String, dynamic> pkg,
  CustomIconsConfig source,
) {
  final scheme = pkg['scheme'];
  if (scheme is! Map) return pkg;
  final icons = scheme['icons'];
  if (icons is! Map) return pkg;
  // Map basename -> original spec from the source config/schemes.
  final byBase = <String, CustomIconSpec>{};
  void collect(Map<String, CustomIconSpec> m) {
    for (final spec in m.values) {
      if (spec.kind == CustomIconKind.image ||
          spec.kind == CustomIconKind.svg) {
        byBase[spec.value.split(RegExp(r'[/\\]')).last] = spec;
      }
    }
  }

  collect(source.icons);
  for (final s in source.schemes) {
    collect(s.icons);
  }
  String? embed(String? path) {
    if (path == null) return null;
    try {
      final f = File(path);
      if (!f.existsSync() || f.lengthSync() > _portableIconMaxBytes) {
        return null;
      }
      return base64Encode(f.readAsBytesSync());
    } catch (_) {
      return null;
    }
  }

  for (final entry in icons.values) {
    if (entry is! Map) continue;
    final spec = byBase[entry['value']];
    if (spec == null) continue;
    final data = embed(spec.value);
    if (data != null) entry['dataBase64'] = data;
    final active = embed(spec.activeValue);
    if (active != null) entry['activeDataBase64'] = active;
  }
  return pkg;
}

/// Materialize embedded icon files from a scheme package into the
/// app custom_icons directory, rewriting values to the new local
/// paths. Entries without (valid) embedded data keep their
/// basename and will fall back at render. SVG is re-validated.
Future<Map<String, dynamic>> materializeIconSchemePackage(
  Map<String, dynamic> pkg,
) async {
  final scheme = pkg['scheme'];
  if (scheme is! Map) return pkg;
  final icons = scheme['icons'];
  if (icons is! Map || App.dataPath.isEmpty) return pkg;
  final dir = Directory('${App.dataPath}/custom_icons');
  for (final entry in icons.values) {
    if (entry is! Map) continue;
    for (final (valueKey, dataKey) in [
      ('value', 'dataBase64'),
      ('activeValue', 'activeDataBase64'),
    ]) {
      final data = entry.remove(dataKey);
      final name = entry[valueKey];
      if (data is! String || name is! String) continue;
      final ext = _iconExt(name);
      if (!_portableIconExts.contains(ext)) continue;
      try {
        final bytes = base64Decode(data);
        if (bytes.length > _portableIconMaxBytes) continue;
        if (ext == 'svg' &&
            parseSafeSvg(utf8.decode(bytes, allowMalformed: true)) == null) {
          continue;
        }
        await dir.create(recursive: true);
        final dest =
            '${dir.path}/icon_${DateTime.now().microsecondsSinceEpoch}_'
            '${entry.hashCode.abs()}.$ext';
        await File(dest).writeAsBytes(bytes, flush: true);
        entry[valueKey] = dest;
      } catch (_) {
        // Keep basename; render falls back.
      }
    }
  }
  return pkg;
}

/// Copy an imported icon image into the app data directory so the
/// scheme survives cache/temp cleanup. Returns the stored path, or
/// the original path when copying is impossible.
/// Validate an SVG file against the safe subset; false = reject.
Future<bool> isSafeSvgFile(String path) async {
  try {
    final f = File(path);
    if (!await f.exists() || await f.length() > 512 * 1024) return false;
    return parseSafeSvg(await f.readAsString()) != null;
  } catch (_) {
    return false;
  }
}

/// Magic-byte validation for imported icon images (incl. GIF):
/// a renamed/corrupt file must not become a broken loading icon.
Future<bool> isValidIconImageFile(String path) async {
  try {
    final f = File(path);
    final len = await f.length();
    if (len <= 0 || len > 10 * 1024 * 1024) return false;
    final raf = await f.open();
    final head = await raf.read(16);
    await raf.close();
    bool starts(List<int> sig) =>
        head.length >= sig.length &&
        List.generate(sig.length, (i) => head[i] == sig[i]).every((e) => e);
    final ext = _iconExt(path);
    return switch (ext) {
      'png' => starts([0x89, 0x50, 0x4E, 0x47]),
      'jpg' || 'jpeg' => starts([0xFF, 0xD8, 0xFF]),
      'gif' => starts('GIF8'.codeUnits),
      'webp' =>
        head.length >= 12 &&
            String.fromCharCodes(head.sublist(0, 4)) == 'RIFF' &&
            String.fromCharCodes(head.sublist(8, 12)) == 'WEBP',
      _ => false,
    };
  } catch (_) {
    return false;
  }
}

Future<String> importCustomIconImage(String sourcePath) async {
  try {
    final src = File(sourcePath);
    if (!await src.exists() || App.dataPath.isEmpty) return sourcePath;
    final dir = Directory('${App.dataPath}/custom_icons');
    await dir.create(recursive: true);
    final ext = sourcePath.contains('.')
        ? sourcePath.split('.').last.toLowerCase()
        : 'png';
    final dest =
        '${dir.path}/icon_${DateTime.now().microsecondsSinceEpoch}.$ext';
    await src.copy(dest);
    return dest;
  } catch (_) {
    return sourcePath;
  }
}

/// Renders the custom icon for [slot] when one is assigned, else
/// [fallback]. Separate button states: [active] (selected, uses
/// activeValue/active style), hover (tracked internally), and
/// disabled ([enabled]=false dims). Missing/unsafe files degrade
/// to [fallback].
class CustomSlotIcon extends StatefulWidget {
  const CustomSlotIcon({
    super.key,
    required this.slot,
    required this.fallback,
    this.size = 24,
    this.color,
    this.config,
    this.active = false,
    this.enabled = true,
    this.fallbackSlot,
  });

  final String? slot;
  final IconData fallback;
  final double size;
  final Color? color;
  final bool active;
  final bool enabled;

  /// Legacy/shared slot used when [slot] has no assignment
  /// (e.g. gesture_up behind docked/floating variants).
  final String? fallbackSlot;

  /// Injectable for tests/previews; defaults to persisted config.
  final CustomIconsConfig? config;

  @override
  State<CustomSlotIcon> createState() => _CustomSlotIconState();
}

class _CustomSlotIconState extends State<CustomSlotIcon> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final cfg = widget.config ?? loadCustomIconsConfig();
    final spec =
        ((widget.slot != null && widget.slot!.startsWith('desktop:'))
            ? cfg.specForDesktop(widget.slot!.substring(8))
            : cfg.specFor(widget.slot)) ??
        cfg.specFor(widget.fallbackSlot);
    final fg = widget.color ?? IconTheme.of(context).color;
    Widget child = spec == null
        ? Icon(widget.fallback, size: widget.size, color: widget.color)
        : CustomIconGlyph(
            spec: spec,
            style: cfg.style,
            size: widget.size,
            color: fg,
            fallback: widget.fallback,
            active: widget.active,
            hovered: _hovered,
          );
    if (!widget.enabled) {
      child = Opacity(opacity: cfg.style.disabledOpacity, child: child);
    }
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: child,
    );
  }
}

final _svgCache = <String, SvgIconData?>{};

SvgIconData? _loadSvg(String path) {
  if (_svgCache.containsKey(path)) return _svgCache[path];
  SvgIconData? data;
  try {
    final f = File(path);
    if (f.existsSync() && f.lengthSync() <= 512 * 1024) {
      data = parseSafeSvg(f.readAsStringSync());
    }
  } catch (_) {
    data = null;
  }
  if (_svgCache.length > 64) _svgCache.clear();
  _svgCache[path] = data;
  return data;
}

class CustomIconGlyph extends StatelessWidget {
  const CustomIconGlyph({
    super.key,
    required this.spec,
    required this.style,
    required this.size,
    this.color,
    this.fallback,
    this.active = false,
    this.hovered = false,
  });

  final CustomIconSpec spec;
  final CustomIconStyle style;
  final double size;
  final Color? color;
  final IconData? fallback;
  final bool active;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final glyphSize = size * style.sizeScaleFor(active: active);
    final specColor = active && spec.activeColor != null
        ? spec.activeColor
        : spec.color;
    final fg = specColor != null ? Color(specColor) : color;
    final value = spec.valueFor(active: active);
    Widget glyph = switch (spec.kind) {
      CustomIconKind.material => Icon(
        materialIconCatalog[value] ?? fallback ?? Icons.help_outline,
        size: glyphSize,
        color: fg,
      ),
      CustomIconKind.emoji => SizedBox(
        width: glyphSize,
        height: glyphSize,
        child: FittedBox(
          fit: BoxFit.contain,
          child: Text(
            value,
            style: TextStyle(fontSize: glyphSize, height: 1.0),
          ),
        ),
      ),
      CustomIconKind.image when !File(value).existsSync() => Icon(
        fallback ?? Icons.broken_image_outlined,
        size: glyphSize,
        color: fg,
      ),
      CustomIconKind.image => Image.file(
        File(value),
        width: glyphSize,
        height: glyphSize,
        fit: BoxFit.contain,
        color: style.tintImage ? fg : null,
        colorBlendMode: style.tintImage ? BlendMode.srcIn : null,
        errorBuilder: (_, __, ___) => Icon(
          fallback ?? Icons.broken_image_outlined,
          size: glyphSize,
          color: fg,
        ),
      ),
      CustomIconKind.svg => Builder(
        builder: (context) {
          final data = _loadSvg(value);
          if (data == null) {
            return Icon(
              fallback ?? Icons.broken_image_outlined,
              size: glyphSize,
              color: fg,
            );
          }
          return CustomPaint(
            size: Size(glyphSize, glyphSize),
            painter: SvgIconPainter(data: data, color: fg),
          );
        },
      ),
    };
    // Transparent PNG/WebP/GIF: preserve alpha, never fill behind
    // the image (button-level backgrounds remain the caller's style).
    if (spec.kind == CustomIconKind.image) {
      return style.padding == 0
          ? glyph
          : Padding(padding: EdgeInsets.all(style.padding), child: glyph);
    }
    final bgOpacity = style.backgroundOpacityFor(
      active: active,
      hovered: hovered,
    );
    if (style.shape == CustomIconShape.none && style.padding == 0) {
      return glyph;
    }
    final bg = (fg ?? Theme.of(context).colorScheme.onSurface).withValues(
      alpha: style.shape == CustomIconShape.none ? 0 : bgOpacity,
    );
    return Container(
      padding: EdgeInsets.all(style.padding),
      decoration: BoxDecoration(
        color: bg,
        shape: style.shape == CustomIconShape.circle
            ? BoxShape.circle
            : BoxShape.rectangle,
        borderRadius: switch (style.shape) {
          CustomIconShape.rounded => BorderRadius.circular(glyphSize * 0.3),
          CustomIconShape.square => BorderRadius.circular(2),
          _ => null,
        },
      ),
      child: glyph,
    );
  }
}
