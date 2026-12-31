import 'dart:math' as math;
import 'dart:ui' show Offset, Rect;

enum TranslationBubbleBoundarySource { testConstructed, imageProbe, unknown }

enum TranslationBubbleCoordinateSpace { normalizedPage, destination, unknown }

enum TranslationBubbleBoundaryState { trusted, untrusted, invalid }

enum TranslationCoverCandidateKind { large, small, compact }

enum TranslationCoverReadingOrder { horizontalLtr, verticalRtl }

class TranslationBubbleBoundaryInput {
  TranslationBubbleBoundaryInput({
    required List<Offset> polygon,
    required this.coordinateSpace,
    required this.source,
    required this.confidence,
    required this.state,
    required this.allowAutomaticCoverage,
    List<List<Offset>> unavailableRegions = const <List<Offset>>[],
    this.mappingValid = true,
  }) : polygon = List<Offset>.unmodifiable(polygon),
       unavailableRegions = List<List<Offset>>.unmodifiable(
         unavailableRegions.map(List<Offset>.unmodifiable),
       );

  final List<Offset> polygon;
  final TranslationBubbleCoordinateSpace coordinateSpace;
  final TranslationBubbleBoundarySource source;
  final double confidence;
  final TranslationBubbleBoundaryState state;
  final bool allowAutomaticCoverage;
  final List<List<Offset>> unavailableRegions;
  final bool mappingValid;
}

class TranslationCoverCandidate {
  TranslationCoverCandidate({
    required this.kind,
    required List<Offset> polygon,
    required List<Rect> safeRects,
  }) : polygon = List<Offset>.unmodifiable(polygon),
       safeRects = List<Rect>.unmodifiable(safeRects);

  final TranslationCoverCandidateKind kind;
  final List<Offset> polygon;

  /// Disjoint, axis-aligned text regions proven to be inside [polygon].
  final List<Rect> safeRects;

  bool get generated => polygon.length >= 3 && safeRects.isNotEmpty;
}

class TranslationCoverGeometryPlan {
  TranslationCoverGeometryPlan({
    required this.inputValid,
    required this.eligibleForAutomaticCoverage,
    required this.failureReason,
    required this.source,
    required this.confidence,
    required this.large,
    required this.small,
    required this.compact,
  });

  final bool inputValid;
  final bool eligibleForAutomaticCoverage;
  final String? failureReason;
  final TranslationBubbleBoundarySource? source;
  final double? confidence;
  final TranslationCoverCandidate? large;
  final TranslationCoverCandidate? small;
  final TranslationCoverCandidate? compact;

  TranslationCoverCandidate? candidate(TranslationCoverCandidateKind kind) {
    return switch (kind) {
      TranslationCoverCandidateKind.large => large,
      TranslationCoverCandidateKind.small => small,
      TranslationCoverCandidateKind.compact => compact,
    };
  }
}

TranslationCoverGeometryPlan planTranslationCoverGeometry({
  required TranslationBubbleBoundaryInput boundary,
  required Rect destRect,
  required Rect? cropRect,
  TranslationCoverReadingOrder readingOrder =
      TranslationCoverReadingOrder.horizontalLtr,
  double safetyPadding = 2,
  double minimumConfidence = 0.75,
}) {
  TranslationCoverGeometryPlan failed(String reason, {bool valid = false}) {
    return TranslationCoverGeometryPlan(
      inputValid: valid,
      eligibleForAutomaticCoverage: false,
      failureReason: reason,
      source: boundary.source,
      confidence: boundary.confidence,
      large: null,
      small: null,
      compact: null,
    );
  }

  if (!boundary.mappingValid) return failed('coordinateMappingFailed');
  if (boundary.state == TranslationBubbleBoundaryState.invalid) {
    return failed('boundaryMarkedInvalid');
  }
  if (boundary.state != TranslationBubbleBoundaryState.trusted ||
      !boundary.confidence.isFinite ||
      boundary.confidence < minimumConfidence ||
      boundary.confidence > 1) {
    return failed('boundaryNotTrusted');
  }
  if (!destRect.left.isFinite ||
      !destRect.top.isFinite ||
      !destRect.right.isFinite ||
      !destRect.bottom.isFinite ||
      destRect.width <= 0 ||
      destRect.height <= 0 ||
      (cropRect != null &&
          (!cropRect.left.isFinite ||
              !cropRect.top.isFinite ||
              !cropRect.right.isFinite ||
              !cropRect.bottom.isFinite ||
              cropRect.width <= 0 ||
              cropRect.height <= 0))) {
    return failed('coordinateMappingFailed');
  }
  if (boundary.coordinateSpace == TranslationBubbleCoordinateSpace.unknown) {
    return failed('unsupportedCoordinateSpace');
  }
  if (!safetyPadding.isFinite ||
      safetyPadding < 0 ||
      !minimumConfidence.isFinite ||
      minimumConfidence < 0 ||
      minimumConfidence > 1) {
    return failed('invalidSafetyPadding');
  }

  final polygon = _mapPolygon(
    boundary.polygon,
    boundary.coordinateSpace,
    destRect,
    cropRect,
  );
  if (polygon == null || !_isValidSimplePolygon(polygon)) {
    return failed('invalidOrSelfIntersectingPolygon');
  }
  if (polygon.any(
    (point) =>
        point.dx < destRect.left - 1e-7 ||
        point.dx > destRect.right + 1e-7 ||
        point.dy < destRect.top - 1e-7 ||
        point.dy > destRect.bottom + 1e-7,
  )) {
    return failed('coordinateMappingFailed');
  }
  final unavailable = <List<Offset>>[];
  for (final region in boundary.unavailableRegions) {
    final mapped = _mapPolygon(
      region,
      boundary.coordinateSpace,
      destRect,
      cropRect,
    );
    if (mapped == null || !_isValidSimplePolygon(mapped)) {
      return failed('invalidUnavailableRegion');
    }
    if (mapped.any(
      (point) =>
          point.dx < destRect.left - 1e-7 ||
          point.dx > destRect.right + 1e-7 ||
          point.dy < destRect.top - 1e-7 ||
          point.dy > destRect.bottom + 1e-7,
    )) {
      return failed('coordinateMappingFailed');
    }
    unavailable.add(mapped);
  }

  final safeRects = _findSafeRectangles(
    polygon,
    unavailable,
    safetyPadding,
    readingOrder,
  );
  if (safeRects.isEmpty) return failed('noProvablySafeRectangle', valid: true);

  final large = TranslationCoverCandidate(
    kind: TranslationCoverCandidateKind.large,
    polygon: polygon,
    safeRects: safeRects,
  );
  final centerSource = safeRects.reduce(
    (a, b) => a.width * a.height >= b.width * b.height ? a : b,
  );
  final smallInset = Rect.fromLTRB(
    centerSource.left + centerSource.width * 0.15,
    centerSource.top + centerSource.height * 0.15,
    centerSource.right - centerSource.width * 0.15,
    centerSource.bottom - centerSource.height * 0.15,
  );
  final small =
      smallInset.width > 0 &&
          smallInset.height > 0 &&
          _isSafeRect(smallInset, polygon, unavailable, safetyPadding)
      ? TranslationCoverCandidate(
          kind: TranslationCoverCandidateKind.small,
          polygon: _rectPolygon(smallInset),
          safeRects: <Rect>[smallInset],
        )
      : null;

  final compactRect = Rect.fromCenter(
    center: centerSource.center,
    width: centerSource.width * 0.62,
    height: centerSource.height * 0.62,
  );
  final compact =
      compactRect.width > 0 &&
          compactRect.height > 0 &&
          _isSafeRect(compactRect, polygon, unavailable, safetyPadding)
      ? TranslationCoverCandidate(
          kind: TranslationCoverCandidateKind.compact,
          polygon: _rectPolygon(compactRect),
          safeRects: <Rect>[compactRect],
        )
      : null;

  final automatic =
      boundary.source == TranslationBubbleBoundarySource.imageProbe &&
      boundary.allowAutomaticCoverage;
  return TranslationCoverGeometryPlan(
    inputValid: true,
    eligibleForAutomaticCoverage: automatic,
    failureReason: automatic ? null : 'automaticCoverageNotAllowed',
    source: boundary.source,
    confidence: boundary.confidence,
    large: large,
    small: small,
    compact: compact,
  );
}

List<Offset>? _mapPolygon(
  List<Offset> points,
  TranslationBubbleCoordinateSpace space,
  Rect destRect,
  Rect? cropRect,
) {
  if (points.length < 3 || points.length > 256) return null;
  if (space == TranslationBubbleCoordinateSpace.destination) {
    return points;
  }
  final crop = cropRect ?? const Rect.fromLTWH(0, 0, 1, 1);
  final mapped = <Offset>[];
  for (final point in points) {
    if (!point.dx.isFinite ||
        !point.dy.isFinite ||
        point.dx < crop.left - 1e-8 ||
        point.dx > crop.right + 1e-8 ||
        point.dy < crop.top - 1e-8 ||
        point.dy > crop.bottom + 1e-8) {
      return null;
    }
    mapped.add(
      Offset(
        destRect.left + ((point.dx - crop.left) / crop.width) * destRect.width,
        destRect.top + ((point.dy - crop.top) / crop.height) * destRect.height,
      ),
    );
  }
  return mapped;
}

bool _isValidSimplePolygon(List<Offset> points) {
  if (points.length < 3 || points.length > 256) return false;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    final dx = a.dx - b.dx;
    final dy = a.dy - b.dy;
    if (!a.dx.isFinite || !a.dy.isFinite || dx * dx + dy * dy < 1e-16) {
      return false;
    }
  }
  if (_polygonArea(points).abs() < 1e-8) return false;
  for (var i = 0; i < points.length; i++) {
    final iNext = (i + 1) % points.length;
    for (var j = i + 1; j < points.length; j++) {
      final jNext = (j + 1) % points.length;
      if (i == j || iNext == j || jNext == i) continue;
      if (_segmentsIntersect(
        points[i],
        points[iNext],
        points[j],
        points[jNext],
      )) {
        return false;
      }
    }
  }
  return true;
}

double _polygonArea(List<Offset> points) {
  var twiceArea = 0.0;
  for (var i = 0; i < points.length; i++) {
    final a = points[i];
    final b = points[(i + 1) % points.length];
    twiceArea += a.dx * b.dy - b.dx * a.dy;
  }
  return twiceArea / 2;
}

List<Rect> _findSafeRectangles(
  List<Offset> polygon,
  List<List<Offset>> unavailable,
  double padding,
  TranslationCoverReadingOrder readingOrder,
) {
  final xs = _candidateCoordinates(polygon, true);
  final ys = _candidateCoordinates(polygon, false);
  final candidates = <Rect>[];
  for (var left = 0; left < xs.length - 1; left++) {
    for (var right = left + 1; right < xs.length; right++) {
      for (var top = 0; top < ys.length - 1; top++) {
        for (var bottom = top + 1; bottom < ys.length; bottom++) {
          final rect = Rect.fromLTRB(xs[left], ys[top], xs[right], ys[bottom]);
          if (_isSafeRect(rect, polygon, unavailable, padding)) {
            candidates.add(rect);
          }
        }
      }
    }
  }
  candidates.sort((a, b) {
    final areaOrder = (b.width * b.height).compareTo(a.width * a.height);
    if (areaOrder != 0) return areaOrder;
    final topOrder = a.top.compareTo(b.top);
    return topOrder != 0 ? topOrder : a.left.compareTo(b.left);
  });

  final disjoint = <Rect>[];
  for (final candidate in candidates) {
    if (disjoint.every((rect) => !_overlapsWithArea(candidate, rect))) {
      disjoint.add(candidate);
      if (disjoint.length == 16) break;
    }
  }
  disjoint.sort((a, b) {
    if (readingOrder == TranslationCoverReadingOrder.verticalRtl) {
      final rightOrder = b.right.compareTo(a.right);
      if (rightOrder != 0) return rightOrder;
      final topOrder = a.top.compareTo(b.top);
      if (topOrder != 0) return topOrder;
      return b.left.compareTo(a.left);
    }
    final topOrder = a.top.compareTo(b.top);
    return topOrder != 0 ? topOrder : a.left.compareTo(b.left);
  });
  return disjoint;
}

List<double> _candidateCoordinates(List<Offset> polygon, bool xAxis) {
  final values = <double>[
    for (final point in polygon) xAxis ? point.dx : point.dy,
  ];
  final min = values.reduce(math.min);
  final max = values.reduce(math.max);
  for (var i = 1; i < 12; i++) {
    values.add(min + (max - min) * i / 12);
  }
  values.sort();
  final unique = <double>[];
  for (final value in values) {
    if (unique.isEmpty || (value - unique.last).abs() > 1e-7) {
      unique.add(value);
    }
  }
  if (unique.length <= 32) return unique;
  return <double>[
    for (var i = 0; i < 32; i++) unique[(i * (unique.length - 1) / 31).round()],
  ];
}

bool _isSafeRect(
  Rect rect,
  List<Offset> polygon,
  List<List<Offset>> unavailable,
  double padding,
) {
  if (!rect.left.isFinite ||
      !rect.top.isFinite ||
      !rect.right.isFinite ||
      !rect.bottom.isFinite ||
      rect.width <= 1e-6 ||
      rect.height <= 1e-6) {
    return false;
  }
  final corners = _rectPolygon(rect);
  if (corners.any((point) => !_pointInPolygon(point, polygon))) return false;
  final rectEdges = _edges(corners);
  final polygonEdges = _edges(polygon);
  for (final edge in polygonEdges) {
    for (final rectEdge in rectEdges) {
      if (_segmentsIntersect(edge.$1, edge.$2, rectEdge.$1, rectEdge.$2)) {
        final touchesCorner = corners.any(
          (corner) =>
              _pointOnSegment(corner, edge.$1, edge.$2) &&
              _pointOnSegment(corner, rectEdge.$1, rectEdge.$2),
        );
        if (!touchesCorner) return false;
      }
      if (_segmentDistance(edge.$1, edge.$2, rectEdge.$1, rectEdge.$2) + 1e-7 <
          padding) {
        return false;
      }
    }
  }
  for (final region in unavailable) {
    if (_rectIntersectsPolygon(rect, region)) return false;
  }
  return true;
}

bool _rectIntersectsPolygon(Rect rect, List<Offset> polygon) {
  if (_rectPolygon(rect).any((point) => _pointInPolygon(point, polygon)) ||
      polygon.any((point) => rect.contains(point))) {
    return true;
  }
  final rectEdges = _edges(_rectPolygon(rect));
  return _edges(polygon).any(
    (edge) => rectEdges.any(
      (rectEdge) =>
          _segmentsIntersect(edge.$1, edge.$2, rectEdge.$1, rectEdge.$2),
    ),
  );
}

bool _pointInPolygon(Offset point, List<Offset> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[i];
    final b = polygon[j];
    if (_pointOnSegment(point, a, b)) return true;
    final intersects =
        ((a.dy > point.dy) != (b.dy > point.dy)) &&
        point.dx < (b.dx - a.dx) * (point.dy - a.dy) / (b.dy - a.dy) + a.dx;
    if (intersects) inside = !inside;
  }
  return inside;
}

List<(Offset, Offset)> _edges(List<Offset> points) => <(Offset, Offset)>[
  for (var i = 0; i < points.length; i++)
    (points[i], points[(i + 1) % points.length]),
];

bool _segmentsIntersect(Offset a, Offset b, Offset c, Offset d) {
  final o1 = _orientation(a, b, c);
  final o2 = _orientation(a, b, d);
  final o3 = _orientation(c, d, a);
  final o4 = _orientation(c, d, b);
  if (o1.abs() < 1e-9 && _pointOnSegment(c, a, b)) return true;
  if (o2.abs() < 1e-9 && _pointOnSegment(d, a, b)) return true;
  if (o3.abs() < 1e-9 && _pointOnSegment(a, c, d)) return true;
  if (o4.abs() < 1e-9 && _pointOnSegment(b, c, d)) return true;
  return (o1 > 0) != (o2 > 0) && (o3 > 0) != (o4 > 0);
}

double _orientation(Offset a, Offset b, Offset c) =>
    (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);

bool _pointOnSegment(Offset point, Offset a, Offset b) =>
    _orientation(a, b, point).abs() < 1e-8 &&
    point.dx >= math.min(a.dx, b.dx) - 1e-8 &&
    point.dx <= math.max(a.dx, b.dx) + 1e-8 &&
    point.dy >= math.min(a.dy, b.dy) - 1e-8 &&
    point.dy <= math.max(a.dy, b.dy) + 1e-8;

double _segmentDistance(Offset a, Offset b, Offset c, Offset d) {
  if (_segmentsIntersect(a, b, c, d)) return 0;
  return <double>[
    _pointSegmentDistance(a, c, d),
    _pointSegmentDistance(b, c, d),
    _pointSegmentDistance(c, a, b),
    _pointSegmentDistance(d, a, b),
  ].reduce(math.min);
}

double _pointSegmentDistance(Offset point, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared <= 1e-16) return point.distance;
  final t = (((point.dx - a.dx) * dx + (point.dy - a.dy) * dy) / lengthSquared)
      .clamp(0.0, 1.0);
  return (point - Offset(a.dx + t * dx, a.dy + t * dy)).distance;
}

bool _overlapsWithArea(Rect a, Rect b) =>
    a.left < b.right - 1e-7 &&
    a.right > b.left + 1e-7 &&
    a.top < b.bottom - 1e-7 &&
    a.bottom > b.top + 1e-7;

List<Offset> _rectPolygon(Rect rect) => <Offset>[
  Offset(rect.left, rect.top),
  Offset(rect.right, rect.top),
  Offset(rect.right, rect.bottom),
  Offset(rect.left, rect.bottom),
];
