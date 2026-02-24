import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';

enum SceneBrightness {
  veryDark,
  dim,
  balanced,
  bright,
  veryBright,
}

enum SceneMotion {
  still,
  moving,
  active,
}

enum SceneColor {
  red,
  orange,
  yellow,
  green,
  cyan,
  blue,
  purple,
  pink,
  white,
  black,
  gray,
  brown,
  unknown,
}

enum SceneShape {
  circle,
  square,
  rectangle,
  triangle,
  line,
  irregular,
  unknown,
}

class LiveVisualCue {
  const LiveVisualCue({
    required this.color,
    required this.shape,
    required this.colorConfidence,
    required this.shapeConfidence,
    required this.fromSelectedRegion,
  });

  final SceneColor color;
  final SceneShape shape;
  final double colorConfidence;
  final double shapeConfidence;
  final bool fromSelectedRegion;
}

class LiveSceneObservation {
  const LiveSceneObservation({
    required this.brightness,
    required this.motion,
    required this.averageLuma,
    required this.motionScore,
    required this.humanCount,
    required this.timestampMs,
  });

  final SceneBrightness brightness;
  final SceneMotion motion;
  final double averageLuma;
  final double motionScore;
  final int humanCount;
  final int timestampMs;
}

class LumaFrameSnapshot {
  const LumaFrameSnapshot({
    required this.bytes,
    required this.width,
    required this.height,
    required this.bytesPerRow,
    required this.timestampMs,
  });

  final Uint8List bytes;
  final int width;
  final int height;
  final int bytesPerRow;
  final int timestampMs;
}

class VisionSelectionRegion {
  const VisionSelectionRegion({
    required this.centerXNorm,
    required this.centerYNorm,
    required this.radiusNorm,
  });

  final double centerXNorm;
  final double centerYNorm;
  final double radiusNorm;

  Map<String, Object> toJson() {
    return {
      'center_x_norm': centerXNorm,
      'center_y_norm': centerYNorm,
      'radius_norm': radiusNorm,
    };
  }

  static VisionSelectionRegion? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final centerXNorm = json['center_x_norm'];
    final centerYNorm = json['center_y_norm'];
    final radiusNorm = json['radius_norm'];
    if (centerXNorm is! num || centerYNorm is! num || radiusNorm is! num) {
      return null;
    }
    return VisionSelectionRegion(
      centerXNorm: centerXNorm.toDouble(),
      centerYNorm: centerYNorm.toDouble(),
      radiusNorm: radiusNorm.toDouble(),
    );
  }
}

class LearnedVisionItem {
  const LearnedVisionItem({
    required this.label,
    required this.taughtAtMs,
    required this.region,
    required this.meanLuma,
    required this.stdLuma,
    required this.signature,
  });

  final String label;
  final int taughtAtMs;
  final VisionSelectionRegion region;
  final double meanLuma;
  final double stdLuma;
  final List<int> signature;

  Map<String, Object> toJson() {
    return {
      'label': label,
      'taught_at_ms': taughtAtMs,
      'region': region.toJson(),
      'mean_luma': meanLuma,
      'std_luma': stdLuma,
      'signature': signature,
    };
  }

  static LearnedVisionItem? fromJson(Object? json) {
    if (json is! Map<String, dynamic>) {
      return null;
    }
    final label = json['label'];
    final taughtAtMs = json['taught_at_ms'];
    final meanLuma = json['mean_luma'];
    final stdLuma = json['std_luma'];
    final signature = json['signature'];
    final region = VisionSelectionRegion.fromJson(json['region']);

    if (label is! String ||
        label.trim().isEmpty ||
        taughtAtMs is! int ||
        meanLuma is! num ||
        stdLuma is! num ||
        region == null ||
        signature is! List) {
      return null;
    }

    final parsedSignature = <int>[];
    for (final entry in signature) {
      if (entry is int) {
        parsedSignature.add(entry.clamp(0, 255));
      }
    }
    if (parsedSignature.isEmpty) {
      return null;
    }

    return LearnedVisionItem(
      label: label.trim(),
      taughtAtMs: taughtAtMs,
      region: region,
      meanLuma: meanLuma.toDouble(),
      stdLuma: stdLuma.toDouble(),
      signature: parsedSignature,
    );
  }
}

class LearnedVisionMatch {
  const LearnedVisionMatch({
    required this.item,
    required this.confidence,
  });

  final LearnedVisionItem item;
  final double confidence;
}

class LiveSceneAnalyzer {
  List<int>? _lastSignature;

  void reset() {
    _lastSignature = null;
  }

  LumaFrameSnapshot? captureLumaFrame(CameraImage image) {
    if (image.planes.isEmpty) {
      return null;
    }
    final yPlane = image.planes.first;
    if (yPlane.bytes.isEmpty ||
        image.width <= 0 ||
        image.height <= 0 ||
        yPlane.bytesPerRow <= 0) {
      return null;
    }

    return LumaFrameSnapshot(
      bytes: Uint8List.fromList(yPlane.bytes),
      width: image.width,
      height: image.height,
      bytesPerRow: yPlane.bytesPerRow,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  LiveSceneObservation analyze(CameraImage image) {
    final frame = captureLumaFrame(image);
    if (frame == null) {
      return LiveSceneObservation(
        brightness: SceneBrightness.dim,
        motion: SceneMotion.still,
        averageLuma: 0,
        motionScore: 0,
        humanCount: 0,
        timestampMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    return analyzeFrame(frame);
  }

  LiveSceneObservation analyzeFrame(LumaFrameSnapshot frame) {
    final sample = _analyzeYPlane(
      bytes: frame.bytes,
      width: frame.width,
      height: frame.height,
      bytesPerRow: frame.bytesPerRow,
      previousSignature: _lastSignature,
    );
    _lastSignature = sample.signature;

    return LiveSceneObservation(
      brightness: _mapBrightness(sample.averageLuma),
      motion: _mapMotion(sample.motionScore),
      averageLuma: sample.averageLuma,
      motionScore: sample.motionScore,
      humanCount: 0,
      timestampMs: frame.timestampMs,
    );
  }

  LiveVisualCue? analyzeVisualCue({
    required CameraImage image,
    VisionSelectionRegion? selectedRegion,
  }) {
    if (image.width <= 0 || image.height <= 0 || image.planes.isEmpty) {
      return null;
    }

    final region = _resolveCueRegion(
      width: image.width,
      height: image.height,
      selectedRegion: selectedRegion,
    );
    if (region == null) {
      return null;
    }

    final colorResult = _detectDominantColor(
      image: image,
      region: region,
    );
    final shapeResult = _detectLikelyShape(
      image: image,
      region: region,
    );

    if (colorResult == null && shapeResult == null) {
      return null;
    }

    final color = colorResult?.color ?? SceneColor.unknown;
    final shape = shapeResult?.shape ?? SceneShape.unknown;
    final colorConfidence = colorResult?.confidence ?? 0.0;
    final shapeConfidence = shapeResult?.confidence ?? 0.0;

    if (color == SceneColor.unknown && shape == SceneShape.unknown) {
      return null;
    }

    return LiveVisualCue(
      color: color,
      shape: shape,
      colorConfidence: colorConfidence.clamp(0.0, 1.0),
      shapeConfidence: shapeConfidence.clamp(0.0, 1.0),
      fromSelectedRegion: region.fromSelectedRegion,
    );
  }

  LearnedVisionItem? teachFromLumaFrame({
    required LumaFrameSnapshot frame,
    required VisionSelectionRegion region,
    required String label,
    required int taughtAtMs,
  }) {
    final normalizedLabel = label.trim();
    if (normalizedLabel.isEmpty) {
      return null;
    }

    final feature = _extractRegionFeature(frame, region);
    if (feature == null) {
      return null;
    }

    return LearnedVisionItem(
      label: normalizedLabel,
      taughtAtMs: taughtAtMs,
      region: region,
      meanLuma: feature.meanLuma,
      stdLuma: feature.stdLuma,
      signature: feature.signature,
    );
  }

  LearnedVisionMatch? recognizeFromLumaFrame({
    required LumaFrameSnapshot frame,
    required List<LearnedVisionItem> taughtItems,
  }) {
    if (taughtItems.isEmpty) {
      return null;
    }

    LearnedVisionMatch? best;
    for (final item in taughtItems) {
      final current = _extractRegionFeature(frame, item.region);
      if (current == null) {
        continue;
      }

      final confidence = _matchConfidence(item, current);
      if (best == null || confidence > best.confidence) {
        best = LearnedVisionMatch(item: item, confidence: confidence);
      }
    }

    if (best == null || best.confidence < 0.55) {
      return null;
    }
    return best;
  }

  _YPlaneSample _analyzeYPlane({
    required Uint8List bytes,
    required int width,
    required int height,
    required int bytesPerRow,
    required List<int>? previousSignature,
  }) {
    final rowStep = math.max(1, height ~/ 24);
    final colStep = math.max(1, width ~/ 24);

    var sum = 0.0;
    var count = 0;
    for (var row = 0; row < height; row += rowStep) {
      final rowBase = row * bytesPerRow;
      for (var col = 0; col < width; col += colStep) {
        final index = rowBase + col;
        if (index < 0 || index >= bytes.length) {
          continue;
        }
        sum += bytes[index];
        count += 1;
      }
    }
    final averageLuma = count > 0 ? sum / count : 0.0;

    final signature = <int>[];
    const sigRows = 4;
    const sigCols = 4;
    for (var row = 0; row < sigRows; row++) {
      final y = ((height - 1) * row / (sigRows - 1)).round();
      final rowBase = y * bytesPerRow;
      for (var col = 0; col < sigCols; col++) {
        final x = ((width - 1) * col / (sigCols - 1)).round();
        final index = rowBase + x;
        signature.add(index >= 0 && index < bytes.length ? bytes[index] : 0);
      }
    }

    var motionScore = 0.0;
    if (previousSignature != null &&
        previousSignature.length == signature.length) {
      var diffSum = 0.0;
      for (var i = 0; i < signature.length; i++) {
        diffSum += (signature[i] - previousSignature[i]).abs();
      }
      motionScore = diffSum / signature.length;
    }

    return _YPlaneSample(
      averageLuma: averageLuma,
      motionScore: motionScore,
      signature: signature,
    );
  }

  _RegionLumaFeature? _extractRegionFeature(
    LumaFrameSnapshot frame,
    VisionSelectionRegion region,
  ) {
    if (frame.bytes.isEmpty ||
        frame.width <= 0 ||
        frame.height <= 0 ||
        frame.bytesPerRow <= 0) {
      return null;
    }

    final radiusNorm = region.radiusNorm.clamp(0.02, 0.48);
    final centerXNorm = region.centerXNorm.clamp(0.0, 1.0);
    final centerYNorm = region.centerYNorm.clamp(0.0, 1.0);

    final minDim = math.min(frame.width, frame.height).toDouble();
    final radiusPx = (radiusNorm * minDim).clamp(6.0, minDim / 2.0);
    final centerX = (centerXNorm * (frame.width - 1)).round();
    final centerY = (centerYNorm * (frame.height - 1)).round();

    final left = (centerX - radiusPx).floor().clamp(0, frame.width - 1);
    final right = (centerX + radiusPx).ceil().clamp(0, frame.width - 1);
    final top = (centerY - radiusPx).floor().clamp(0, frame.height - 1);
    final bottom = (centerY + radiusPx).ceil().clamp(0, frame.height - 1);
    final step = math.max(1, radiusPx ~/ 6);

    var sum = 0.0;
    var sumSquares = 0.0;
    var count = 0;
    final radiusSq = radiusPx * radiusPx;

    for (var y = top; y <= bottom; y += step.toInt()) {
      final yDist = (y - centerY).toDouble();
      final rowBase = y * frame.bytesPerRow;
      for (var x = left; x <= right; x += step.toInt()) {
        final xDist = (x - centerX).toDouble();
        if ((xDist * xDist) + (yDist * yDist) > radiusSq) {
          continue;
        }
        final index = rowBase + x;
        if (index < 0 || index >= frame.bytes.length) {
          continue;
        }
        final value = frame.bytes[index].toDouble();
        sum += value;
        sumSquares += value * value;
        count += 1;
      }
    }
    if (count <= 0) {
      return null;
    }

    final mean = sum / count;
    final variance = math.max(0.0, (sumSquares / count) - (mean * mean));
    final std = math.sqrt(variance);

    final signature = <int>[];
    const offsets = <double>[-0.6, 0.0, 0.6];
    for (final yScale in offsets) {
      final y =
          (centerY + (radiusPx * yScale)).round().clamp(0, frame.height - 1);
      final rowBase = y * frame.bytesPerRow;
      for (final xScale in offsets) {
        final x =
            (centerX + (radiusPx * xScale)).round().clamp(0, frame.width - 1);
        final index = rowBase + x;
        signature.add(
            index >= 0 && index < frame.bytes.length ? frame.bytes[index] : 0);
      }
    }

    return _RegionLumaFeature(
      meanLuma: mean,
      stdLuma: std,
      signature: signature,
    );
  }

  double _matchConfidence(LearnedVisionItem item, _RegionLumaFeature current) {
    if (item.signature.isEmpty || current.signature.isEmpty) {
      return 0.0;
    }

    final meanDelta = (item.meanLuma - current.meanLuma).abs() / 80.0;
    final stdDelta = (item.stdLuma - current.stdLuma).abs() / 50.0;

    final sigCount = math.min(item.signature.length, current.signature.length);
    var sigDelta = 0.0;
    for (var i = 0; i < sigCount; i++) {
      sigDelta += (item.signature[i] - current.signature[i]).abs() / 255.0;
    }
    sigDelta = sigCount > 0 ? sigDelta / sigCount : 1.0;

    final weighted = (0.45 * meanDelta) + (0.25 * stdDelta) + (0.30 * sigDelta);
    return (1.0 - weighted).clamp(0.0, 1.0);
  }

  _CueRegion? _resolveCueRegion({
    required int width,
    required int height,
    required VisionSelectionRegion? selectedRegion,
  }) {
    const fallback = VisionSelectionRegion(
      centerXNorm: 0.5,
      centerYNorm: 0.5,
      radiusNorm: 0.22,
    );
    final region = selectedRegion ?? fallback;

    final minDim = math.min(width, height).toDouble();
    if (minDim <= 0) {
      return null;
    }

    final radiusPx = (region.radiusNorm.clamp(0.04, 0.45) * minDim)
        .clamp(10.0, minDim / 2.0);
    final centerX =
        (region.centerXNorm.clamp(0.0, 1.0) * (width - 1)).round().toDouble();
    final centerY =
        (region.centerYNorm.clamp(0.0, 1.0) * (height - 1)).round().toDouble();

    final left = (centerX - radiusPx).floor().clamp(0, width - 1);
    final right = (centerX + radiusPx).ceil().clamp(0, width - 1);
    final top = (centerY - radiusPx).floor().clamp(0, height - 1);
    final bottom = (centerY + radiusPx).ceil().clamp(0, height - 1);
    if (right <= left || bottom <= top) {
      return null;
    }

    return _CueRegion(
      centerX: centerX,
      centerY: centerY,
      radiusPx: radiusPx,
      left: left,
      right: right,
      top: top,
      bottom: bottom,
      fromSelectedRegion: selectedRegion != null,
    );
  }

  _ColorResult? _detectDominantColor({
    required CameraImage image,
    required _CueRegion region,
  }) {
    if (image.planes.length < 3) {
      return null;
    }

    final step = math.max(2, (region.radiusPx / 14).round());
    final radiusSq = region.radiusPx * region.radiusPx;
    var samples = 0;
    var sumR = 0.0;
    var sumG = 0.0;
    var sumB = 0.0;

    for (var y = region.top; y <= region.bottom; y += step) {
      final yDist = y - region.centerY;
      for (var x = region.left; x <= region.right; x += step) {
        final xDist = x - region.centerX;
        if ((xDist * xDist) + (yDist * yDist) > radiusSq) {
          continue;
        }
        final rgb = _sampleRgbAt(image: image, x: x, y: y);
        if (rgb == null) {
          continue;
        }
        sumR += rgb.r;
        sumG += rgb.g;
        sumB += rgb.b;
        samples += 1;
      }
    }

    if (samples < 12) {
      return null;
    }

    final r = sumR / samples;
    final g = sumG / samples;
    final b = sumB / samples;

    final maxChannel = math.max(r, math.max(g, b));
    final minChannel = math.min(r, math.min(g, b));
    final delta = maxChannel - minChannel;
    final value = maxChannel / 255.0;
    final saturation = maxChannel <= 0.001 ? 0.0 : delta / maxChannel;

    double hueDeg = 0.0;
    if (delta > 0.001) {
      if ((maxChannel - r).abs() < 0.001) {
        hueDeg = 60 * (((g - b) / delta) % 6);
      } else if ((maxChannel - g).abs() < 0.001) {
        hueDeg = 60 * (((b - r) / delta) + 2);
      } else {
        hueDeg = 60 * (((r - g) / delta) + 4);
      }
      if (hueDeg < 0) {
        hueDeg += 360;
      }
    }

    final color = _mapColorFromHsv(
      hue: hueDeg,
      saturation: saturation,
      value: value,
    );

    double confidence;
    switch (color) {
      case SceneColor.black:
        confidence = (0.8 - value).clamp(0.35, 1.0);
        break;
      case SceneColor.white:
        confidence = ((value - 0.78) + (0.25 - saturation)).clamp(0.35, 1.0);
        break;
      case SceneColor.gray:
        confidence = (0.85 - saturation).clamp(0.35, 1.0);
        break;
      case SceneColor.brown:
        confidence = ((0.95 - value).clamp(0.0, 0.9) * 0.55 + saturation * 0.45)
            .clamp(0.35, 0.95);
        break;
      case SceneColor.unknown:
        confidence = 0.0;
        break;
      default:
        confidence = (0.4 + saturation * 0.6).clamp(0.35, 0.98);
        break;
    }

    return _ColorResult(
      color: color,
      confidence: confidence.clamp(0.0, 1.0),
    );
  }

  _ShapeResult? _detectLikelyShape({
    required CameraImage image,
    required _CueRegion region,
  }) {
    if (image.planes.isEmpty) {
      return null;
    }
    final yPlane = image.planes.first;
    const gridSize = 44;
    final values = List<double>.filled(gridSize * gridSize, 0.0);
    var sampleCount = 0;
    var sum = 0.0;

    final widthSpan = math.max(1, region.right - region.left);
    final heightSpan = math.max(1, region.bottom - region.top);

    for (var gy = 0; gy < gridSize; gy++) {
      final y = region.top + ((gy + 0.5) * heightSpan / gridSize).floor();
      for (var gx = 0; gx < gridSize; gx++) {
        final x = region.left + ((gx + 0.5) * widthSpan / gridSize).floor();
        final sample = _samplePlaneValue(plane: yPlane, x: x, y: y);
        if (sample == null) {
          continue;
        }
        final index = gy * gridSize + gx;
        values[index] = sample.toDouble();
        sum += sample;
        sampleCount += 1;
      }
    }

    if (sampleCount < gridSize * gridSize * 0.8) {
      return null;
    }

    final mean = sum / sampleCount;
    var varianceSum = 0.0;
    for (final value in values) {
      final diff = value - mean;
      varianceSum += diff * diff;
    }
    final std = math.sqrt(varianceSum / sampleCount);
    if (std < 8.0) {
      return const _ShapeResult(shape: SceneShape.unknown, confidence: 0.0);
    }

    final threshold = math.max(6.0, std * 0.22);
    final brightMask = List<bool>.generate(
      values.length,
      (index) => values[index] >= (mean + threshold),
      growable: false,
    );
    final darkMask = List<bool>.generate(
      values.length,
      (index) => values[index] <= (mean - threshold),
      growable: false,
    );

    final candidate = _pickShapeCandidate(
      brightMask: brightMask,
      darkMask: darkMask,
      gridSize: gridSize,
    );
    if (candidate == null) {
      return const _ShapeResult(shape: SceneShape.unknown, confidence: 0.0);
    }

    final shape = _classifyShape(candidate);
    double confidence;
    switch (shape) {
      case SceneShape.circle:
        confidence = ((candidate.circularity - 0.62) / 0.35)
            .clamp(0.45, 0.95)
            .toDouble();
        break;
      case SceneShape.square:
        final aspectFit = (1.0 - (candidate.aspectRatio - 1.0).abs())
            .clamp(0.0, 1.0)
            .toDouble();
        confidence = (0.45 + aspectFit * 0.45).clamp(0.45, 0.92).toDouble();
        break;
      case SceneShape.rectangle:
        confidence = (0.45 + (candidate.fillRatio - 0.4).clamp(0.0, 0.5))
            .clamp(0.45, 0.88)
            .toDouble();
        break;
      case SceneShape.triangle:
        confidence = (0.45 + (0.7 - candidate.fillRatio).clamp(0.0, 0.3))
            .clamp(0.45, 0.85)
            .toDouble();
        break;
      case SceneShape.line:
        confidence = 0.7;
        break;
      case SceneShape.irregular:
        confidence = 0.38;
        break;
      case SceneShape.unknown:
        confidence = 0.0;
        break;
    }

    return _ShapeResult(
      shape: shape,
      confidence: confidence.clamp(0.0, 1.0),
    );
  }

  _ShapeMaskCandidate? _pickShapeCandidate({
    required List<bool> brightMask,
    required List<bool> darkMask,
    required int gridSize,
  }) {
    final bright = _largestMaskComponent(brightMask, gridSize);
    final dark = _largestMaskComponent(darkMask, gridSize);

    bool isValid(_ShapeMaskCandidate? candidate) {
      if (candidate == null) {
        return false;
      }
      return candidate.areaRatio >= 0.06 && candidate.areaRatio <= 0.88;
    }

    final brightValid = isValid(bright);
    final darkValid = isValid(dark);
    if (!brightValid && !darkValid) {
      return null;
    }
    if (brightValid && !darkValid) {
      return bright;
    }
    if (darkValid && !brightValid) {
      return dark;
    }

    final brightScore = (bright!.circularity * 0.5) + (bright.fillRatio * 0.5);
    final darkScore = (dark!.circularity * 0.5) + (dark.fillRatio * 0.5);
    return brightScore >= darkScore ? bright : dark;
  }

  _ShapeMaskCandidate? _largestMaskComponent(List<bool> mask, int gridSize) {
    if (mask.isEmpty || gridSize <= 0) {
      return null;
    }
    final visited = List<bool>.filled(mask.length, false);
    List<int> bestCells = const <int>[];
    var bestArea = 0;

    for (var idx = 0; idx < mask.length; idx++) {
      if (!mask[idx] || visited[idx]) {
        continue;
      }

      final cells = <int>[];
      final queue = <int>[idx];
      visited[idx] = true;
      var head = 0;
      while (head < queue.length) {
        final current = queue[head++];
        cells.add(current);
        final x = current % gridSize;
        final y = current ~/ gridSize;

        final neighbors = <int>[
          if (x > 0) current - 1,
          if (x < gridSize - 1) current + 1,
          if (y > 0) current - gridSize,
          if (y < gridSize - 1) current + gridSize,
        ];
        for (final next in neighbors) {
          if (next < 0 || next >= mask.length || visited[next] || !mask[next]) {
            continue;
          }
          visited[next] = true;
          queue.add(next);
        }
      }

      if (cells.length > bestArea) {
        bestArea = cells.length;
        bestCells = List<int>.from(cells, growable: false);
      }
    }

    if (bestCells.isEmpty) {
      return null;
    }

    var minX = gridSize;
    var maxX = -1;
    var minY = gridSize;
    var maxY = -1;
    final componentMask = List<bool>.filled(mask.length, false);
    for (final cell in bestCells) {
      componentMask[cell] = true;
      final x = cell % gridSize;
      final y = cell ~/ gridSize;
      minX = math.min(minX, x);
      maxX = math.max(maxX, x);
      minY = math.min(minY, y);
      maxY = math.max(maxY, y);
    }
    if (minX > maxX || minY > maxY) {
      return null;
    }

    final boxWidth = (maxX - minX + 1).toDouble();
    final boxHeight = (maxY - minY + 1).toDouble();
    final bboxArea = boxWidth * boxHeight;
    if (bboxArea <= 0) {
      return null;
    }

    var perimeter = 0.0;
    for (final cell in bestCells) {
      final x = cell % gridSize;
      final y = cell ~/ gridSize;
      final neighbors = <int>[
        if (x > 0) cell - 1 else -1,
        if (x < gridSize - 1) cell + 1 else -1,
        if (y > 0) cell - gridSize else -1,
        if (y < gridSize - 1) cell + gridSize else -1,
      ];
      for (final neighbor in neighbors) {
        if (neighbor < 0 || neighbor >= componentMask.length) {
          perimeter += 1;
          continue;
        }
        if (!componentMask[neighbor]) {
          perimeter += 1;
        }
      }
    }

    final area = bestCells.length.toDouble();
    final areaRatio = area / mask.length;
    final fillRatio = area / bboxArea;
    final aspectRatio = boxWidth / boxHeight;
    final circularity =
        perimeter <= 0 ? 0.0 : (4.0 * math.pi * area) / (perimeter * perimeter);

    return _ShapeMaskCandidate(
      areaRatio: areaRatio,
      fillRatio: fillRatio,
      aspectRatio: aspectRatio,
      circularity: circularity,
    );
  }

  _RgbSample? _sampleRgbAt({
    required CameraImage image,
    required int x,
    required int y,
  }) {
    if (image.planes.length < 3) {
      return null;
    }
    final yPlane = image.planes[0];
    final uPlane = image.planes[1];
    final vPlane = image.planes[2];

    final yValue = _samplePlaneValue(plane: yPlane, x: x, y: y);
    final uValue = _samplePlaneValue(
      plane: uPlane,
      x: x ~/ 2,
      y: y ~/ 2,
    );
    final vValue = _samplePlaneValue(
      plane: vPlane,
      x: x ~/ 2,
      y: y ~/ 2,
    );
    if (yValue == null || uValue == null || vValue == null) {
      return null;
    }

    final c = yValue - 16;
    final d = uValue - 128;
    final e = vValue - 128;
    final r = ((298 * c + 409 * e + 128) >> 8).clamp(0, 255).toInt();
    final g = ((298 * c - 100 * d - 208 * e + 128) >> 8).clamp(0, 255).toInt();
    final b = ((298 * c + 516 * d + 128) >> 8).clamp(0, 255).toInt();
    return _RgbSample(
      r: r,
      g: g,
      b: b,
    );
  }

  int? _samplePlaneValue({
    required Plane plane,
    required int x,
    required int y,
  }) {
    if (x < 0 || y < 0 || plane.bytes.isEmpty || plane.bytesPerRow <= 0) {
      return null;
    }
    final bytesPerPixel = plane.bytesPerPixel ?? 1;
    final index = y * plane.bytesPerRow + x * bytesPerPixel;
    if (index < 0 || index >= plane.bytes.length) {
      return null;
    }
    return plane.bytes[index];
  }

  SceneColor _mapColorFromHsv({
    required double hue,
    required double saturation,
    required double value,
  }) {
    if (value <= 0.16) {
      return SceneColor.black;
    }
    if (saturation <= 0.12 && value >= 0.86) {
      return SceneColor.white;
    }
    if (saturation <= 0.18) {
      return SceneColor.gray;
    }

    if (value < 0.58 && hue >= 18 && hue < 52) {
      return SceneColor.brown;
    }
    if (hue < 15 || hue >= 345) {
      return SceneColor.red;
    }
    if (hue < 40) {
      return SceneColor.orange;
    }
    if (hue < 67) {
      return SceneColor.yellow;
    }
    if (hue < 170) {
      return SceneColor.green;
    }
    if (hue < 200) {
      return SceneColor.cyan;
    }
    if (hue < 255) {
      return SceneColor.blue;
    }
    if (hue < 290) {
      return SceneColor.purple;
    }
    if (hue < 345) {
      return SceneColor.pink;
    }
    return SceneColor.unknown;
  }

  SceneShape _classifyShape(_ShapeMaskCandidate candidate) {
    if (candidate.aspectRatio > 3.2 || candidate.aspectRatio < 0.31) {
      return SceneShape.line;
    }

    if (candidate.circularity > 0.76 &&
        candidate.aspectRatio >= 0.78 &&
        candidate.aspectRatio <= 1.22 &&
        candidate.fillRatio >= 0.52 &&
        candidate.fillRatio <= 0.92) {
      return SceneShape.circle;
    }

    if (candidate.aspectRatio >= 0.84 &&
        candidate.aspectRatio <= 1.18 &&
        candidate.fillRatio >= 0.66 &&
        candidate.fillRatio <= 0.96) {
      return SceneShape.square;
    }

    if (candidate.fillRatio >= 0.56 &&
        candidate.fillRatio <= 0.95 &&
        candidate.aspectRatio >= 0.45 &&
        candidate.aspectRatio <= 2.4) {
      return SceneShape.rectangle;
    }

    if (candidate.fillRatio <= 0.62 &&
        candidate.circularity >= 0.30 &&
        candidate.circularity <= 0.68) {
      return SceneShape.triangle;
    }

    return SceneShape.irregular;
  }

  SceneBrightness _mapBrightness(double averageLuma) {
    if (averageLuma < 45.0) {
      return SceneBrightness.veryDark;
    }
    if (averageLuma < 90.0) {
      return SceneBrightness.dim;
    }
    if (averageLuma < 155.0) {
      return SceneBrightness.balanced;
    }
    if (averageLuma < 210.0) {
      return SceneBrightness.bright;
    }
    return SceneBrightness.veryBright;
  }

  SceneMotion _mapMotion(double motionScore) {
    if (motionScore < 8.0) {
      return SceneMotion.still;
    }
    if (motionScore < 22.0) {
      return SceneMotion.moving;
    }
    return SceneMotion.active;
  }
}

class LiveSceneNarrator {
  static String describe({
    required LiveSceneObservation observation,
    required String languageCode,
    LearnedVisionMatch? recognizedItem,
    LiveVisualCue? visualCue,
    int humanCount = 0,
  }) {
    final lang = _normalizeLanguage(languageCode);
    final brightness = _brightnessLabel(observation.brightness, lang);
    final motion = _motionLabel(observation.motion, lang);
    final peopleSuffix = _peopleSuffix(
      humanCount > 0 ? humanCount : observation.humanCount,
      lang,
    );
    final visualCueSuffix = _visualCueSuffix(visualCue, lang);
    final recognizedSuffix = _recognizedSuffix(recognizedItem, lang);

    if (lang == 'hi') {
      return 'लाइव कैमरा के अनुसार, अभी $brightness दृश्य है और $motion है।$peopleSuffix$visualCueSuffix$recognizedSuffix';
    }
    if (lang == 'te') {
      return 'లైవ్ కెమెరా ప్రకారం, ఇప్పుడు $brightness దృశ్యం ఉంది, $motion ఉంది.$peopleSuffix$visualCueSuffix$recognizedSuffix';
    }
    return 'From the live camera, I can see a $brightness scene with $motion.$peopleSuffix$visualCueSuffix$recognizedSuffix';
  }

  static String warmupMessage(String languageCode) {
    final lang = _normalizeLanguage(languageCode);
    if (lang == 'hi') {
      return 'कैमरा चालू है, मैं दृश्य का विश्लेषण शुरू कर रहा हूँ।';
    }
    if (lang == 'te') {
      return 'కెమెరా ఆన్‌లో ఉంది. దృశ్యాన్ని విశ్లేషించడం ప్రారంభిస్తున్నాను.';
    }
    return 'Camera is on. I am starting scene analysis.';
  }

  static String cameraOffMessage(String languageCode) {
    final lang = _normalizeLanguage(languageCode);
    if (lang == 'hi') {
      return 'कैमरा बंद है। दृश्य बताने के लिए पहले लाइव विज़न चालू करें।';
    }
    if (lang == 'te') {
      return 'కెమెరా ఆఫ్‌లో ఉంది. దృశ్య వివరణ కోసం ముందుగా లైవ్ విజన్ ఆన్ చేయండి.';
    }
    return 'Camera is off. Turn on Live Vision first so I can describe the scene.';
  }

  static String buildTypicalHomeItemsReply(String languageCode) {
    final lang = _normalizeLanguage(languageCode);
    if (lang == 'hi') {
      return 'दुनिया के ज्यादातर घरों में आमतौर पर ये चीजें मिलती हैं: बैठने की चीजें (सोफा, कुर्सी), सोने की चीजें (बेड, तकिया, कंबल), रसोई की चीजें (स्टोव, बर्तन, फ्रिज, सिंक), स्टोरेज (अलमारी, शेल्फ), सफाई सामान (झाड़ू, पोछा), यूटिलिटी (लाइट, पंखा, चार्जर), और बेसिक सुरक्षा सामान (ताला, फर्स्ट-एड)।\n\nरंगों का बेसिक ज्ञान: लाल, नीला, हरा, पीला, काला, सफेद, भूरा, नारंगी, बैंगनी, गुलाबी, ग्रे।\nआकारों का बेसिक ज्ञान: वृत्त, वर्ग, आयत, त्रिभुज, अंडाकार, पंचभुज।\nआम बाहरी/संरचना से जुड़ी चीजें: पेड़ (तना, शाखाएं, पत्ते), दरवाज़ा (फ्रेम, हैंडल), खिड़की (फ्रेम, कांच, ग्रिल/स्लाइड)।';
    }
    if (lang == 'te') {
      return 'ప్రపంచంలోని ఎక్కువ ఇళ్లలో సాధారణంగా ఇవి ఉంటాయి: కూర్చునే వస్తువులు (సోఫా, కుర్చీ), నిద్ర కోసం (పడక, దిండు, దుప్పటి), వంటగది వస్తువులు (స్టౌ, పాత్రలు, ఫ్రిజ్, సింక్), నిల్వ (అల్మరా, షెల్ఫ్‌లు), శుభ్రత వస్తువులు (జాడు, మొప్), యుటిలిటీ (లైట్లు, ఫ్యాన్, ఛార్జర్లు), మరియు ప్రాథమిక భద్రతా వస్తువులు (తాళాలు, ఫస్ట్-ఎయిడ్).\n\nరంగుల ప్రాథమిక జ్ఞానం: ఎరుపు, నీలం, పచ్చ, పసుపు, నలుపు, తెలుపు, గోధుమ, నారింజ, ఊదా, గులాబీ, బూడిద.\nఆకారాల ప్రాథమిక జ్ఞానం: వృత్తం, చతురస్రం, దీర్ఘచతురస్రం, త్రిభుజం, అండాకారం, పంచభుజం.\nసాధారణ బయటి/నిర్మాణ వస్తువులు: చెట్టు (కాండం, కొమ్మలు, ఆకులు), తలుపు (ఫ్రేమ్, హ్యాండిల్), కిటికీ (ఫ్రేమ్, గాజు, గ్రిల్/స్లైడ్).';
    }
    return 'In most homes worldwide, you typically find seating (sofa/chairs), sleeping items (bed/pillow/blanket), kitchen items (stove, utensils, fridge, sink), storage (wardrobe/shelves), cleaning tools (broom/mop), utilities (lights, fan, chargers), and basic safety items (locks, first-aid).\n\nColor basics: red, blue, green, yellow, black, white, brown, orange, purple, pink, gray.\nShape basics: circle, square, rectangle, triangle, oval, pentagon.\nCommon outdoor/structure items: tree (trunk, branches, leaves), door (frame, handle), window (frame, glass, grill/slide).';
  }

  static String buildCircleTeachingGuide(String languageCode) {
    final lang = _normalizeLanguage(languageCode);
    if (lang == 'hi') {
      return 'लाइव विज़न पैनल में वस्तु के चारों ओर एक घेरा बनाइए, फिर "Teach circled item" दबाकर नाम बताइए। उसके बाद मैं उसी वस्तु को पहचानने की कोशिश करूंगा।';
    }
    if (lang == 'te') {
      return 'లైవ్ విజన్ ప్యానెల్‌లో వస్తువు చుట్టూ వృత్తం గీయండి. తర్వాత "Teach circled item" నొక్కి పేరు ఇవ్వండి. ఆ తర్వాత ఆ వస్తువును గుర్తించే ప్రయత్నం చేస్తాను.';
    }
    return 'In Live Vision, draw a circle around the object, tap "Teach circled item", and give it a name. After that, I will try to recognize it.';
  }

  static String buildRecognitionReply({
    required String languageCode,
    required LearnedVisionMatch? match,
  }) {
    final lang = _normalizeLanguage(languageCode);
    if (match == null) {
      if (lang == 'hi') {
        return 'अभी कोई पक्का मैच नहीं मिला। चाहें तो वस्तु को घेरकर मुझे सिखा दीजिए।';
      }
      if (lang == 'te') {
        return 'ఇప్పుడే ఖచ్చితమైన మ్యాచ్ దొరకలేదు. కావాలంటే వస్తువును వృత్తం చేసి నాకు నేర్పండి.';
      }
      return 'I do not have a confident match yet. You can circle the object and teach it to me.';
    }

    final confidencePct = (match.confidence * 100).round();
    if (lang == 'hi') {
      return 'मुझे यह "${match.item.label}" जैसा लग रहा है (लगभग $confidencePct% भरोसा)।';
    }
    if (lang == 'te') {
      return 'ఇది "${match.item.label}" కావచ్చని అనిపిస్తోంది (సుమారు $confidencePct% నమ్మకం).';
    }
    return 'This looks like "${match.item.label}" (about $confidencePct% confidence).';
  }

  static String buildColorShapeReply({
    required String languageCode,
    required LiveVisualCue? visualCue,
    required bool isCameraRunning,
  }) {
    final lang = _normalizeLanguage(languageCode);
    if (!isCameraRunning) {
      return cameraOffMessage(languageCode);
    }
    if (visualCue == null) {
      if (lang == 'hi') {
        return 'अभी रंग या आकार का पक्का अनुमान नहीं मिल रहा। वस्तु को थोड़ा स्थिर रखें या उसके चारों ओर घेरा बनाइए।';
      }
      if (lang == 'te') {
        return 'ఇప్పుడు రంగు లేదా ఆకారం కోసం స్పష్టమైన అంచనా రాలేదు. వస్తువును కొద్దిసేపు స్థిరంగా ఉంచండి లేదా దాని చుట్టూ వృత్తం గీయండి.';
      }
      return 'I do not have a confident color or shape estimate yet. Keep the object steady or circle it.';
    }

    final colorText = _colorLabel(visualCue.color, lang);
    final shapeText = _shapeLabel(visualCue.shape, lang);
    final focusText = visualCue.fromSelectedRegion
        ? (lang == 'hi'
            ? 'चुने हुए हिस्से में'
            : (lang == 'te' ? 'ఎంచుకున్న ప్రాంతంలో' : 'In the selected region'))
        : (lang == 'hi'
            ? 'बीच के हिस्से में'
            : (lang == 'te' ? 'మధ్య ప్రాంతంలో' : 'In the center area'));

    if (lang == 'hi') {
      return '$focusText मुझे मुख्य रंग "$colorText" और संभावित आकार "$shapeText" दिख रहा है।';
    }
    if (lang == 'te') {
      return '$focusText ప్రధాన రంగు "$colorText", సంభావ్య ఆకారం "$shapeText"గా కనిపిస్తోంది.';
    }
    return '$focusText I can see a dominant "$colorText" color and a likely "$shapeText" shape.';
  }

  static bool looksLikeVisionQuery(String prompt) {
    final normalized = prompt.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }

    const englishPhrases = <String>[
      'what do you see',
      'what can you see',
      'describe what you see',
      'what are you seeing',
      'look around',
      'camera view',
      'what do you notice',
      'describe the scene',
      'what is this',
      'which object is this',
      'identify this',
    ];
    for (final phrase in englishPhrases) {
      if (normalized.contains(phrase)) {
        return true;
      }
    }

    final englishCameraQuery = normalized.contains('camera') &&
        (normalized.contains('see') ||
            normalized.contains('look') ||
            normalized.contains('describe') ||
            normalized.contains('identify'));
    if (englishCameraQuery) {
      return true;
    }

    const hindiPhrases = <String>[
      'क्या देख',
      'क्या दिखाई',
      'कैमरा',
      'क्या नजर',
      'देख पा',
      'दृश्य बताओ',
      'ये क्या है',
      'यह क्या है',
      'पहचानो',
    ];
    for (final phrase in hindiPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    const teluguPhrases = <String>[
      'ఏం కనిప',
      'ఏం చూస్తున్న',
      'కెమెరా',
      'చూసి చెప్ప',
      'దృశ్యం చెప్ప',
      'ఇది ఏమిటి',
      'గుర్తించు',
    ];
    for (final phrase in teluguPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    return false;
  }

  static bool looksLikeColorOrShapeQuery(String prompt) {
    final normalized = prompt.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }

    const englishPhrases = <String>[
      'what color',
      'which color',
      'colour',
      'what shape',
      'which shape',
      'is this circle',
      'is this square',
      'shape of this',
      'color of this',
    ];
    for (final phrase in englishPhrases) {
      if (normalized.contains(phrase)) {
        return true;
      }
    }

    const hindiPhrases = <String>[
      'क्या रंग',
      'कौन सा रंग',
      'आकार क्या',
      'कौन सा आकार',
      'रंग बताओ',
      'आकार बताओ',
    ];
    for (final phrase in hindiPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    const teluguPhrases = <String>[
      'ఏ రంగు',
      'రంగు ఏమిటి',
      'ఏ ఆకారం',
      'ఆకారం ఏమిటి',
      'రంగు చెప్పు',
      'ఆకారం చెప్పు',
    ];
    for (final phrase in teluguPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    return false;
  }

  static bool looksLikeObjectIdentityQuery(String prompt) {
    final normalized = prompt.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }

    const englishPhrases = <String>[
      'what is this',
      'which object is this',
      'identify this',
      'what item is this',
      'can you identify',
      'recognize this',
    ];
    for (final phrase in englishPhrases) {
      if (normalized.contains(phrase)) {
        return true;
      }
    }

    const hindiPhrases = <String>[
      'ये क्या है',
      'यह क्या है',
      'क्या पहचान',
      'इसे पहचानो',
    ];
    for (final phrase in hindiPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    const teluguPhrases = <String>[
      'ఇది ఏమిటి',
      'ఇది ఏ వస్తువు',
      'గుర్తించు',
      'ఇది ఏం',
    ];
    for (final phrase in teluguPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    return false;
  }

  static bool looksLikeEnvironmentKnowledgeQuery(String prompt) {
    final normalized = prompt.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }

    const englishPhrases = <String>[
      'typical house',
      'common household items',
      'what is in a house',
      'home items',
      'surrounding items',
      'items around me',
      'global homes',
      'color basics',
      'colour basics',
      'basic colors',
      'basic colours',
      'shape basics',
      'basic shapes',
      'door and window',
      'doors and windows',
      'tree parts',
      'about colors',
      'about colours',
      'about shapes',
    ];
    for (final phrase in englishPhrases) {
      if (normalized.contains(phrase)) {
        return true;
      }
    }

    const englishKeywords = <String>[
      'color',
      'colour',
      'shape',
      'tree',
      'door',
      'window',
      'windows',
      'doors',
      'trees',
    ];
    final englishKnowledgeIntent = normalized.contains('what is') ||
        normalized.contains('tell me') ||
        normalized.contains('explain') ||
        normalized.contains('knowledge') ||
        normalized.contains('basics');
    if (englishKnowledgeIntent) {
      for (final keyword in englishKeywords) {
        if (normalized.contains(keyword)) {
          return true;
        }
      }
    }

    const hindiPhrases = <String>[
      'घर में क्या',
      'घर की चीजें',
      'आसपास की चीजें',
      'सामान्य घरेलू',
      'रंगों के बारे में',
      'रंग बताओ',
      'आकारों के बारे में',
      'आकार बताओ',
      'पेड़ के बारे में',
      'दरवाज़ा',
      'खिड़की',
    ];
    for (final phrase in hindiPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    const teluguPhrases = <String>[
      'ఇంట్లో ఏం',
      'ఇంటి వస్తువులు',
      'చుట్టూ ఉన్న వస్తువులు',
      'సాధారణ గృహ',
      'రంగుల గురించి',
      'ఆకారాల గురించి',
      'చెట్టు గురించి',
      'తలుపు గురించి',
      'కిటికీ గురించి',
    ];
    for (final phrase in teluguPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    return false;
  }

  static bool looksLikeTeachByCircleQuery(String prompt) {
    final normalized = prompt.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }

    const englishPhrases = <String>[
      'circle this',
      'teach this object',
      'remember this object',
      'mark and teach',
      'how to teach object',
    ];
    for (final phrase in englishPhrases) {
      if (normalized.contains(phrase)) {
        return true;
      }
    }

    const hindiPhrases = <String>[
      'घेरा बनाकर',
      'वस्तु सिखाओ',
      'इसको याद रखो',
    ];
    for (final phrase in hindiPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    const teluguPhrases = <String>[
      'వృత్తం గీసి',
      'వస్తువు నేర్పు',
      'ఇది గుర్తుంచుకో',
    ];
    for (final phrase in teluguPhrases) {
      if (prompt.contains(phrase)) {
        return true;
      }
    }

    return false;
  }

  static String _visualCueSuffix(LiveVisualCue? visualCue, String lang) {
    if (visualCue == null) {
      return '';
    }
    final color = _colorLabel(visualCue.color, lang);
    final shape = _shapeLabel(visualCue.shape, lang);
    final focus = visualCue.fromSelectedRegion
        ? (lang == 'hi'
            ? 'चुने हुए क्षेत्र में'
            : (lang == 'te'
                ? 'ఎంచుకున్న ప్రాంతంలో'
                : 'In the selected region,'))
        : (lang == 'hi'
            ? 'बीच के क्षेत्र में'
            : (lang == 'te' ? 'మధ్య ప్రాంతంలో' : 'In the center area,'));
    if (lang == 'hi') {
      return ' $focus प्रमुख रंग "$color" और आकार "$shape" जैसा दिख रहा है।';
    }
    if (lang == 'te') {
      return ' $focus ప్రధాన రంగు "$color", ఆకారం "$shape"గా కనిపిస్తోంది.';
    }
    return ' $focus the dominant color looks "$color" and the shape looks "$shape".';
  }

  static String _colorLabel(SceneColor color, String lang) {
    if (lang == 'hi') {
      switch (color) {
        case SceneColor.red:
          return 'लाल';
        case SceneColor.orange:
          return 'नारंगी';
        case SceneColor.yellow:
          return 'पीला';
        case SceneColor.green:
          return 'हरा';
        case SceneColor.cyan:
          return 'हल्का नीला';
        case SceneColor.blue:
          return 'नीला';
        case SceneColor.purple:
          return 'बैंगनी';
        case SceneColor.pink:
          return 'गुलाबी';
        case SceneColor.white:
          return 'सफेद';
        case SceneColor.black:
          return 'काला';
        case SceneColor.gray:
          return 'ग्रे';
        case SceneColor.brown:
          return 'भूरा';
        case SceneColor.unknown:
          return 'अस्पष्ट';
      }
    }
    if (lang == 'te') {
      switch (color) {
        case SceneColor.red:
          return 'ఎరుపు';
        case SceneColor.orange:
          return 'నారింజ';
        case SceneColor.yellow:
          return 'పసుపు';
        case SceneColor.green:
          return 'పచ్చ';
        case SceneColor.cyan:
          return 'లేత నీలం';
        case SceneColor.blue:
          return 'నీలం';
        case SceneColor.purple:
          return 'ఊదా';
        case SceneColor.pink:
          return 'గులాబీ';
        case SceneColor.white:
          return 'తెలుపు';
        case SceneColor.black:
          return 'నలుపు';
        case SceneColor.gray:
          return 'బూడిద';
        case SceneColor.brown:
          return 'గోధుమ';
        case SceneColor.unknown:
          return 'స్పష్టంగా లేదు';
      }
    }

    switch (color) {
      case SceneColor.red:
        return 'red';
      case SceneColor.orange:
        return 'orange';
      case SceneColor.yellow:
        return 'yellow';
      case SceneColor.green:
        return 'green';
      case SceneColor.cyan:
        return 'cyan';
      case SceneColor.blue:
        return 'blue';
      case SceneColor.purple:
        return 'purple';
      case SceneColor.pink:
        return 'pink';
      case SceneColor.white:
        return 'white';
      case SceneColor.black:
        return 'black';
      case SceneColor.gray:
        return 'gray';
      case SceneColor.brown:
        return 'brown';
      case SceneColor.unknown:
        return 'unclear';
    }
  }

  static String _shapeLabel(SceneShape shape, String lang) {
    if (lang == 'hi') {
      switch (shape) {
        case SceneShape.circle:
          return 'वृत्त';
        case SceneShape.square:
          return 'वर्ग';
        case SceneShape.rectangle:
          return 'आयत';
        case SceneShape.triangle:
          return 'त्रिभुज';
        case SceneShape.line:
          return 'रेखा जैसा';
        case SceneShape.irregular:
          return 'अनियमित';
        case SceneShape.unknown:
          return 'अस्पष्ट';
      }
    }
    if (lang == 'te') {
      switch (shape) {
        case SceneShape.circle:
          return 'వృత్తం';
        case SceneShape.square:
          return 'చతురస్రం';
        case SceneShape.rectangle:
          return 'దీర్ఘచతురస్రం';
        case SceneShape.triangle:
          return 'త్రిభుజం';
        case SceneShape.line:
          return 'గీతలా';
        case SceneShape.irregular:
          return 'అసమాన';
        case SceneShape.unknown:
          return 'స్పష్టంగా లేదు';
      }
    }

    switch (shape) {
      case SceneShape.circle:
        return 'circle';
      case SceneShape.square:
        return 'square';
      case SceneShape.rectangle:
        return 'rectangle';
      case SceneShape.triangle:
        return 'triangle';
      case SceneShape.line:
        return 'line-like';
      case SceneShape.irregular:
        return 'irregular';
      case SceneShape.unknown:
        return 'unclear';
    }
  }

  static String _recognizedSuffix(LearnedVisionMatch? match, String lang) {
    if (match == null) {
      return '';
    }
    final confidencePct = (match.confidence * 100).round();
    if (lang == 'hi') {
      return ' मुझे "${match.item.label}" जैसा एक ऑब्जेक्ट भी दिख रहा है ($confidencePct% भरोसा)।';
    }
    if (lang == 'te') {
      return ' నాకు "${match.item.label}" లాంటి వస్తువు కూడా కనిపిస్తోంది ($confidencePct% నమ్మకం).';
    }
    return ' I also recognize an object like "${match.item.label}" ($confidencePct% confidence).';
  }

  static String _peopleSuffix(int humanCount, String lang) {
    if (humanCount <= 0) {
      return '';
    }

    if (lang == 'hi') {
      if (humanCount == 1) {
        return ' मुझे एक व्यक्ति भी दिख रहा है।';
      }
      return ' मुझे करीब $humanCount लोग भी दिख रहे हैं।';
    }
    if (lang == 'te') {
      if (humanCount == 1) {
        return ' నాకు ఒక వ్యక్తి కూడా కనిపిస్తున్నారు.';
      }
      return ' నాకు సుమారు $humanCount మంది కూడా కనిపిస్తున్నారు.';
    }

    if (humanCount == 1) {
      return ' I can also see one person.';
    }
    return ' I can also see about $humanCount people.';
  }

  static String _normalizeLanguage(String code) {
    final normalized = code.trim().toLowerCase();
    if (normalized == 'hi' || normalized == 'te' || normalized == 'en') {
      return normalized;
    }
    return 'en';
  }

  static String _brightnessLabel(SceneBrightness brightness, String lang) {
    if (lang == 'hi') {
      switch (brightness) {
        case SceneBrightness.veryDark:
          return 'बहुत अंधेरा';
        case SceneBrightness.dim:
          return 'हल्की रोशनी वाला';
        case SceneBrightness.balanced:
          return 'संतुलित रोशनी वाला';
        case SceneBrightness.bright:
          return 'काफी रोशनी वाला';
        case SceneBrightness.veryBright:
          return 'बहुत तेज रोशनी वाला';
      }
    }
    if (lang == 'te') {
      switch (brightness) {
        case SceneBrightness.veryDark:
          return 'చాలా చీకటి';
        case SceneBrightness.dim:
          return 'తక్కువ వెలుతురు ఉన్న';
        case SceneBrightness.balanced:
          return 'సమతుల్య వెలుతురు ఉన్న';
        case SceneBrightness.bright:
          return 'మంచి వెలుతురు ఉన్న';
        case SceneBrightness.veryBright:
          return 'చాలా ఎక్కువ వెలుతురు ఉన్న';
      }
    }

    switch (brightness) {
      case SceneBrightness.veryDark:
        return 'very dark';
      case SceneBrightness.dim:
        return 'dim';
      case SceneBrightness.balanced:
        return 'well-lit';
      case SceneBrightness.bright:
        return 'bright';
      case SceneBrightness.veryBright:
        return 'very bright';
    }
  }

  static String _motionLabel(SceneMotion motion, String lang) {
    if (lang == 'hi') {
      switch (motion) {
        case SceneMotion.still:
          return 'बहुत कम हलचल';
        case SceneMotion.moving:
          return 'थोड़ी हलचल';
        case SceneMotion.active:
          return 'काफी हलचल';
      }
    }
    if (lang == 'te') {
      switch (motion) {
        case SceneMotion.still:
          return 'చాలా తక్కువ కదలిక';
        case SceneMotion.moving:
          return 'కొంత కదలిక';
        case SceneMotion.active:
          return 'ఎక్కువ కదలిక';
      }
    }

    switch (motion) {
      case SceneMotion.still:
        return 'very little movement';
      case SceneMotion.moving:
        return 'some movement';
      case SceneMotion.active:
        return 'a lot of movement';
    }
  }
}

class _CueRegion {
  const _CueRegion({
    required this.centerX,
    required this.centerY,
    required this.radiusPx,
    required this.left,
    required this.right,
    required this.top,
    required this.bottom,
    required this.fromSelectedRegion,
  });

  final double centerX;
  final double centerY;
  final double radiusPx;
  final int left;
  final int right;
  final int top;
  final int bottom;
  final bool fromSelectedRegion;
}

class _ColorResult {
  const _ColorResult({
    required this.color,
    required this.confidence,
  });

  final SceneColor color;
  final double confidence;
}

class _ShapeResult {
  const _ShapeResult({
    required this.shape,
    required this.confidence,
  });

  final SceneShape shape;
  final double confidence;
}

class _ShapeMaskCandidate {
  const _ShapeMaskCandidate({
    required this.areaRatio,
    required this.fillRatio,
    required this.aspectRatio,
    required this.circularity,
  });

  final double areaRatio;
  final double fillRatio;
  final double aspectRatio;
  final double circularity;
}

class _RgbSample {
  const _RgbSample({
    required this.r,
    required this.g,
    required this.b,
  });

  final int r;
  final int g;
  final int b;
}

class _YPlaneSample {
  const _YPlaneSample({
    required this.averageLuma,
    required this.motionScore,
    required this.signature,
  });

  final double averageLuma;
  final double motionScore;
  final List<int> signature;
}

class _RegionLumaFeature {
  const _RegionLumaFeature({
    required this.meanLuma,
    required this.stdLuma,
    required this.signature,
  });

  final double meanLuma;
  final double stdLuma;
  final List<int> signature;
}
