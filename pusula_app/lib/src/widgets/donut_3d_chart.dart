import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:pusula_core/pusula_core.dart';

import '../theme/gunduz_theme.dart';

/// 3D / 2D halka grafikteki tek bir bütçe dilimi.
class DonutSliceData {
  const DonutSliceData({
    required this.id,
    required this.label,
    required this.categoryLabel,
    required this.weightPct,
    required this.color,
    required this.subtitle,
    this.recommendation,
  });

  final String id;
  final String label;
  final String categoryLabel;
  final double weightPct;
  final Color color;
  final String subtitle;
  final WeeklyRecommendation? recommendation;
}

/// Dokunulup döndürülebilen sahte-3D (veya pil tasarrufunda düz 2D) bütçe ağırlığı halkası (K4, Faz 5.2).
class Donut3DChart extends StatefulWidget {
  const Donut3DChart({
    super.key,
    required this.slices,
    required this.flat2D,
    required this.budgetAmount,
    this.onSliceTap,
  });

  final List<DonutSliceData> slices;
  final bool flat2D;
  final double budgetAmount;
  final ValueChanged<DonutSliceData>? onSliceTap;

  @override
  State<Donut3DChart> createState() => _Donut3DChartState();
}

class _Donut3DChartState extends State<Donut3DChart> {
  final ValueNotifier<double> _rotationRad = ValueNotifier<double>(-math.pi / 2);
  String? _selectedId;

  @override
  void dispose() {
    _rotationRad.dispose();
    super.dispose();
  }

  List<DonutSliceData> get _normalizedSlices {
    final valid = widget.slices
        .where((s) => s.weightPct.isFinite && s.weightPct > 0.05)
        .toList();
    if (valid.isEmpty) {
      return const [
        DonutSliceData(
          id: 'cash',
          label: 'Nakit',
          categoryLabel: 'Koruma',
          weightPct: 100.0,
          color: Color(0xFF9CA3AF),
          subtitle: 'Net fırsat yok · %100 nakit',
        ),
      ];
    }
    return valid;
  }

  void _handlePanUpdate(DragUpdateDetails details, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final center = Offset(size.width / 2, size.height / 2);
    final pos = details.localPosition;
    final dx = pos.dx - center.dx;
    final dy = pos.dy - center.dy;
    // Yatay sürükleme veya teğetsel hareket halkayı döndürür; sürekli otomatik dönmez.
    final delta = (details.delta.dx * (dy >= 0 ? -1 : 1) + details.delta.dy * (dx >= 0 ? 1 : -1)) * 0.011;
    if (!delta.isFinite) return;
    _rotationRad.value = (_rotationRad.value + delta) % (2 * math.pi);
  }

  void _handleTapUp(TapUpDetails details, Size size, {required bool flat2D}) {
    final hit = _hitTestSlice(details.localPosition, size, flat2D: flat2D);
    if (hit != null) {
      setState(() => _selectedId = hit.id);
      widget.onSliceTap?.call(hit);
    }
  }

  DonutSliceData? _hitTestSlice(Offset pos, Size size, {required bool flat2D}) {
    if (size.width <= 0 || size.height <= 0) return null;
    final slices = _normalizedSlices;
    final total = slices.fold<double>(0, (a, b) => a + b.weightPct);
    if (!total.isFinite || total <= 0) return null;

    final g = _DonutGeometry.fromSize(size, flat2D: flat2D);
    const twoPi = 2 * math.pi;

    DonutSliceData? probe(Offset center) {
      final nx = pos.dx - center.dx;
      final ny = (pos.dy - center.dy) / g.tilt;
      final dist = math.sqrt(nx * nx + ny * ny);
      if (dist < g.innerRx * 0.85 || dist > g.outerRx * 1.15) return null;

      final theta = math.atan2(ny, nx);
      final rel = ((theta - _rotationRad.value) % twoPi + twoPi) % twoPi;

      var acc = 0.0;
      for (final s in slices) {
        final sweep = (s.weightPct / total) * twoPi;
        if (rel >= acc && rel <= acc + sweep) {
          return s;
        }
        acc += sweep;
      }
      return slices.last;
    }

    final topHit = probe(g.center);
    if (topHit != null) return topHit;

    if (!flat2D && _selectedId != null) {
      final liftedHit = probe(Offset(g.center.dx, g.center.dy - 6.0));
      if (liftedHit != null && liftedHit.id == _selectedId) return liftedHit;
    }

    if (!flat2D && g.extrusion > 0) {
      for (final dyWall in [g.extrusion * 0.5, g.extrusion]) {
        final wallHit = probe(Offset(g.center.dx, g.center.dy + dyWall));
        if (wallHit != null) return wallHit;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final p = PusulaPalette.of(context);
    final isDark = p.isDark;
    final disableAnim = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final effectiveFlat2D = widget.flat2D || disableAnim;
    final slices = _normalizedSlices;
    final totalWeight = slices.fold<double>(0, (a, b) => a + b.weightPct);
    final cashSlice = slices.where((s) => s.id == 'cash').firstOrNull;
    final cashWeight = cashSlice?.weightPct ?? 0.0;
    final investedPct = totalWeight > 0
        ? (((totalWeight - cashWeight) / totalWeight) * 100.0).clamp(0.0, 100.0)
        : 0.0;
    final selectedSlice = _selectedId == null
        ? null
        : slices.where((s) => s.id == _selectedId).firstOrNull;
    final semanticsSummary = [
      'Portföy dağılımı grafiği: Yatırım payı %${investedPct.toStringAsFixed(0)}',
      for (final s in slices) '${s.label} %${s.weightPct.toStringAsFixed(1)}',
    ].join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                effectiveFlat2D
                    ? 'Portföy Dağılımı · 2D Sade Mod'
                    : 'Portföy Dağılımı · Spot',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: p.textDim,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: p.accentSoft,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                effectiveFlat2D ? '2D' : '3D Spot',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: p.accent,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Semantics(
          image: true,
          label: semanticsSummary,
          excludeSemantics: true,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
              const height = 205.0;
              final size = Size(width, height);
              return GestureDetector(
                key: const Key('donut_3d_gesture'),
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => _handlePanUpdate(d, size),
                onTapUp: (d) => _handleTapUp(d, size, flat2D: effectiveFlat2D),
                child: SizedBox(
                  width: width,
                  height: height,
                  child: RepaintBoundary(
                    child: ValueListenableBuilder<double>(
                      valueListenable: _rotationRad,
                      builder: (context, rotationRad, _) => CustomPaint(
                        key: ValueKey('donut_painter_${effectiveFlat2D ? "2d" : "3d"}'),
                        painter: Donut3DPainter(
                          slices: slices,
                          rotationRad: rotationRad,
                          flat2D: effectiveFlat2D,
                          selectedId: _selectedId,
                          selectedLabel: selectedSlice?.label,
                          selectedWeightPct: selectedSlice?.weightPct,
                          investedPct: investedPct,
                          isDark: isDark,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 2),
        Wrap(
          spacing: 8,
          runSpacing: 0,
          children: [
            for (final slice in slices)
              Semantics(
                button: true,
                selected: _selectedId == slice.id,
                label:
                    '${slice.label}, ${slice.categoryLabel}, yüzde ${slice.weightPct.toStringAsFixed(1).replaceAll('.', ',')} dilim detayı',
                excludeSemantics: true,
                child: InkWell(
                  key: Key('donut_legend_${slice.id}'),
                  borderRadius: BorderRadius.circular(999),
                  onTap: () {
                    setState(() => _selectedId = slice.id);
                    widget.onSliceTap?.call(slice);
                  },
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    child: Center(
                      widthFactor: 1.0,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: _selectedId == slice.id
                              ? slice.color.withValues(alpha: 0.18)
                              : p.subtle,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: _selectedId == slice.id ? slice.color : p.border,
                            width: _selectedId == slice.id ? 1.5 : 1.0,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                color: slice.color,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                '${slice.label} · %${slice.weightPct.toStringAsFixed(1).replaceAll('.', ',')}',
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: p.text,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _DonutGeometry {
  const _DonutGeometry({
    required this.tilt,
    required this.extrusion,
    required this.center,
    required this.outerRx,
    required this.outerRy,
    required this.innerRx,
    required this.innerRy,
  });

  final double tilt;
  final double extrusion;
  final Offset center;
  final double outerRx;
  final double outerRy;
  final double innerRx;
  final double innerRy;

  factory _DonutGeometry.fromSize(Size size, {required bool flat2D}) {
    final tilt = flat2D ? 1.0 : 0.62;
    final extrusion = flat2D ? 0.0 : 22.0;
    final center = Offset(size.width / 2, size.height / 2 - (flat2D ? 0 : 10));
    final maxByWidth = size.width * 0.39;
    final maxByHeight = flat2D
        ? (size.height - 16) * 0.5
        : ((size.height - 32) * 0.5) / tilt;
    final outerRx = math.max(24.0, math.min(math.min(maxByWidth, maxByHeight), 136.0));
    final outerRy = outerRx * tilt;
    final innerRx = outerRx * 0.54;
    final innerRy = innerRx * tilt;
    return _DonutGeometry(
      tilt: tilt,
      extrusion: extrusion,
      center: center,
      outerRx: outerRx,
      outerRy: outerRy,
      innerRx: innerRx,
      innerRy: innerRy,
    );
  }
}

/// Eliptik üst yüz + derinlik sıralamalı (Painter's Algorithm) yan duvar dilimleri çizen CustomPainter.
class Donut3DPainter extends CustomPainter {
  Donut3DPainter({
    required this.slices,
    required this.rotationRad,
    required this.flat2D,
    required this.selectedId,
    this.selectedLabel,
    this.selectedWeightPct,
    required this.investedPct,
    required this.isDark,
  });

  final List<DonutSliceData> slices;
  final double rotationRad;
  final bool flat2D;
  final String? selectedId;
  final String? selectedLabel;
  final double? selectedWeightPct;
  final double investedPct;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final validSlices = [
      for (final s in slices)
        if (s.weightPct.isFinite && s.weightPct > 0) s,
    ];
    final total = validSlices.fold<double>(0, (a, b) => a + b.weightPct);
    if (!total.isFinite || total <= 0) return;

    final g = _DonutGeometry.fromSize(size, flat2D: flat2D);
    final safeRot = rotationRad.isFinite ? rotationRad : -math.pi / 2;

    // Dilim açı aralıklarını ve HSL rengini dilim başına bir kez hazırla
    final sliceAngles = <({
      DonutSliceData slice,
      HSLColor hsl,
      Color innerWallColor,
      double start,
      double sweep,
    })>[];
    var cursor = safeRot;
    for (final s in validSlices) {
      final sweep = (s.weightPct / total) * 2 * math.pi;
      final hsl = HSLColor.fromColor(s.color);
      sliceAngles.add((
        slice: s,
        hsl: hsl,
        innerWallColor: _scaleBrightnessHsl(hsl, 0.56),
        start: cursor,
        sweep: sweep,
      ));
      cursor += sweep;
    }

    // 1. 3D modda yan duvarları arkadan öne doğru (sin(midAngle) artan sırada) çiz
    if (!flat2D && g.extrusion > 0) {
      final wallQuads = <({
        double depth,
        double x0,
        double y0,
        double x1,
        double y1,
        Color color,
      })>[];
      const step = 0.09; // radyan (~5 derece)

      for (final item in sliceAngles) {
        final liftY = item.slice.id == selectedId ? -6.0 : 0.0;
        final centerY = g.center.dy + liftY;
        var a0 = item.start;
        final end = item.start + item.sweep;
        var cosA0 = math.cos(a0);
        var sinA0 = math.sin(a0);
        while (a0 < end - 1e-5) {
          final a1 = math.min(a0 + step, end);
          final cosA1 = math.cos(a1);
          final sinA1 = math.sin(a1);
          final mid = (a0 + a1) * 0.5;
          final sinMid = math.sin(mid);
          final cosMid = math.cos(mid);

          // Dış yan duvar: ön yarıda (sin > -0.15) görünür
          if (sinMid > -0.15) {
            final shade = (0.64 + 0.18 * cosMid).clamp(0.48, 0.86);
            wallQuads.add((
              depth: sinMid * g.outerRy + 1.0,
              x0: g.center.dx + g.outerRx * cosA0,
              y0: centerY + g.outerRy * sinA0,
              x1: g.center.dx + g.outerRx * cosA1,
              y1: centerY + g.outerRy * sinA1,
              color: _scaleBrightnessHsl(item.hsl, shade),
            ));
          }

          // İç delik yan duvarı: arka yarıda (sin < 0.15) görünür
          if (sinMid < 0.15) {
            wallQuads.add((
              depth: sinMid * g.innerRy - 1.0,
              x0: g.center.dx + g.innerRx * cosA0,
              y0: centerY + g.innerRy * sinA0,
              x1: g.center.dx + g.innerRx * cosA1,
              y1: centerY + g.innerRy * sinA1,
              color: item.innerWallColor,
            ));
          }

          a0 = a1;
          cosA0 = cosA1;
          sinA0 = sinA1;
        }
      }

      wallQuads.sort((a, b) => a.depth.compareTo(b.depth));
      final wallPaint = Paint()..style = PaintingStyle.fill;
      final quadPath = Path();
      for (final w in wallQuads) {
        quadPath
          ..reset()
          ..moveTo(w.x0, w.y0)
          ..lineTo(w.x1, w.y1)
          ..lineTo(w.x1, w.y1 + g.extrusion)
          ..lineTo(w.x0, w.y0 + g.extrusion)
          ..close();
        wallPaint.color = w.color;
        canvas.drawPath(quadPath, wallPaint);
      }
    }

    // 2. Üst eliptik yüzleri çiz
    final topPaint = Paint()..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = isDark ? GunduzColors.darkCard : GunduzColors.card;
    final topPath = Path();

    for (final item in sliceAngles) {
      final isSelected = item.slice.id == selectedId;
      final liftY = (!flat2D && isSelected) ? -6.0 : 0.0;
      final c = Offset(g.center.dx, g.center.dy + liftY);
      final outerRect = Rect.fromCenter(center: c, width: g.outerRx * 2, height: g.outerRy * 2);
      final innerRect = Rect.fromCenter(center: c, width: g.innerRx * 2, height: g.innerRy * 2);

      final isFullCircle = sliceAngles.length == 1 || item.sweep >= 2 * math.pi - 1e-4;
      topPath.reset();
      if (isFullCircle) {
        // Tek dilimde (360°) arcTo dikiş çizgisi bırakmaz; evenOdd tam halka çizilir.
        topPath
          ..fillType = PathFillType.evenOdd
          ..addOval(outerRect)
          ..addOval(innerRect);
      } else {
        topPath
          ..fillType = PathFillType.nonZero
          ..arcTo(outerRect, item.start, item.sweep, true)
          ..arcTo(innerRect, item.start + item.sweep, -item.sweep, false)
          ..close();
      }

      topPaint.color = isSelected ? _scaleBrightnessHsl(item.hsl, 1.08) : item.slice.color;

      canvas.drawPath(topPath, topPaint);
      if (isFullCircle) {
        canvas.drawOval(outerRect, strokePaint);
        canvas.drawOval(innerRect, strokePaint);
      } else {
        canvas.drawPath(topPath, strokePaint);
      }

      // Yeterince geniş dilimlerde doğrudan yüzde etiketi göster (yalnız renge dayanmaz)
      if (!isFullCircle && item.sweep >= 0.38 && g.outerRx >= 64) {
        final midAngle = item.start + item.sweep * 0.5;
        final midRx = (g.outerRx + g.innerRx) * 0.5;
        final midRy = (g.outerRy + g.innerRy) * 0.5;
        final labelPos = Offset(
          c.dx + midRx * math.cos(midAngle),
          c.dy + midRy * math.sin(midAngle),
        );
        final pctText = '%${((item.slice.weightPct / total) * 100.0).round()}';
        final inkColor = item.slice.color.computeLuminance() > 0.179
            ? const Color(0xFF0E0E12)
            : Colors.white;
        final labelTp = TextPainter(
          text: TextSpan(
            text: pctText,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              color: inkColor,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          textAlign: TextAlign.center,
          textDirection: TextDirection.ltr,
        )..layout();
        final ringThickness = g.outerRy - g.innerRy;
        if (labelTp.height <= ringThickness + 2) {
          labelTp.paint(
            canvas,
            Offset(labelPos.dx - labelTp.width / 2, labelPos.dy - labelTp.height / 2),
          );
        }
      }
    }

    // 3. Merkez özet yazısı
    final hasSelected = selectedLabel != null &&
        selectedWeightPct != null &&
        selectedWeightPct!.isFinite;
    final topCaption = hasSelected ? selectedLabel!.toUpperCase() : 'YATIRIM PAYI';
    final centerValue = hasSelected
        ? '%${selectedWeightPct!.toStringAsFixed(1).replaceAll('.', ',')}'
        : '%${(investedPct.isFinite ? investedPct : 0.0).toStringAsFixed(0)}';

    final titleTp = TextPainter(
      text: TextSpan(
        text: '$topCaption\n',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
          color: isDark ? GunduzColors.darkTextSecondary : GunduzColors.textSecondary,
        ),
        children: [
          TextSpan(
            text: centerValue,
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: isDark ? GunduzColors.darkTextPrimary : GunduzColors.textPrimary,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      ),
      maxLines: 2,
      ellipsis: '…',
      textAlign: TextAlign.center,
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(40.0, g.innerRx * 1.75));

    titleTp.paint(
      canvas,
      Offset(g.center.dx - titleTp.width / 2, g.center.dy - titleTp.height / 2),
    );
  }

  static Color _scaleBrightnessHsl(HSLColor hsl, double factor) {
    final l = (hsl.lightness * factor).clamp(0.14, 0.88);
    return hsl.withLightness(l).toColor();
  }

  static bool _slicesEqual(List<DonutSliceData> a, List<DonutSliceData> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final sa = a[i];
      final sb = b[i];
      if (sa.id != sb.id ||
          sa.label != sb.label ||
          sa.weightPct != sb.weightPct ||
          sa.color != sb.color) {
        return false;
      }
    }
    return true;
  }

  @override
  bool shouldRepaint(covariant Donut3DPainter oldDelegate) {
    return oldDelegate.rotationRad != rotationRad ||
        oldDelegate.flat2D != flat2D ||
        oldDelegate.selectedId != selectedId ||
        oldDelegate.selectedLabel != selectedLabel ||
        oldDelegate.selectedWeightPct != selectedWeightPct ||
        oldDelegate.investedPct != investedPct ||
        oldDelegate.isDark != isDark ||
        !_slicesEqual(oldDelegate.slices, slices);
  }
}

