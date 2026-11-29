import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pusula_app/src/theme/gunduz_theme.dart';
import 'package:pusula_app/src/widgets/common.dart';
import 'package:pusula_app/src/widgets/donut_3d_chart.dart';
import 'package:pusula_core/pusula_core.dart';

Widget _wrap(Widget child, {bool dark = true, bool disableAnimations = false}) {
  return MaterialApp(
    theme: GunduzTheme.light(),
    darkTheme: GunduzTheme.dark(),
    themeMode: dark ? ThemeMode.dark : ThemeMode.light,
    home: MediaQuery(
      data: MediaQueryData(
        size: const Size(400, 800),
        disableAnimations: disableAnimations,
      ),
      child: Scaffold(body: Center(child: SizedBox(width: 360, child: child))),
    ),
  );
}

void main() {
  group('Donut3DChart & Donut3DPainter', () {
    testWidgets('0 dilim, NaN ve Infinity ağırlıklarında güvenli Nakit yedek dilimine döner', (tester) async {
      DonutSliceData? tapped;
      await tester.pumpWidget(
        _wrap(
          Donut3DChart(
            slices: const [
              DonutSliceData(
                id: 'nan',
                label: 'NAN',
                categoryLabel: 'Kripto',
                weightPct: double.nan,
                color: Colors.red,
                subtitle: '',
              ),
              DonutSliceData(
                id: 'inf',
                label: 'INF',
                categoryLabel: 'BIST',
                weightPct: double.infinity,
                color: Colors.blue,
                subtitle: '',
              ),
              DonutSliceData(
                id: 'zero',
                label: 'ZERO',
                categoryLabel: 'BIST',
                weightPct: 0.0,
                color: Colors.green,
                subtitle: '',
              ),
            ],
            flat2D: false,
            budgetAmount: 100000,
            onSliceTap: (s) => tapped = s,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const Key('donut_legend_cash')), findsOneWidget);
      await tester.tap(find.byKey(const Key('donut_legend_cash')));
      expect(tapped?.id, 'cash');
    });

    testWidgets('Tek dilim (%100) 2D ve 3D modda dikiş/hata olmadan çizilir ve tıklamayı yakalar', (tester) async {
      DonutSliceData? tapped;
      const single = [
        DonutSliceData(
          id: 'bist_THYAO',
          label: 'THYAO',
          categoryLabel: 'BIST',
          weightPct: 100.0,
          color: Color(0xFFAB9FF2),
          subtitle: 'Tek pozisyon',
        ),
      ];

      for (final flat2D in [false, true]) {
        tapped = null;
        await tester.pumpWidget(
          _wrap(
            Donut3DChart(
              slices: single,
              flat2D: flat2D,
              budgetAmount: 100000,
              onSliceTap: (s) => tapped = s,
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        expect(find.byKey(ValueKey('donut_painter_${flat2D ? "2d" : "3d"}')), findsOneWidget);

        // Halkanın sağ orta noktasına dokun (r ≈ 78px sağda)
        final box = tester.getRect(find.byKey(const Key('donut_3d_gesture')));
        final tapPoint = Offset(box.center.dx + 78, box.center.dy - (flat2D ? 0 : 10));
        await tester.tapAt(tapPoint);
        await tester.pump();
        expect(tapped?.id, 'bist_THYAO');
      }
    });

    testWidgets('Çok dilimli ve çok küçük (%0,2) dilimli portföyde 2D/3D hit-test ve sürükleme çalışır',
        (tester) async {
      DonutSliceData? tapped;
      const slices = [
        DonutSliceData(
          id: 's1',
          label: 'BTC',
          categoryLabel: 'Kripto',
          weightPct: 50.0,
          color: Color(0xFFF7931A),
          subtitle: 'BTC',
        ),
        DonutSliceData(
          id: 's2',
          label: 'THYAO',
          categoryLabel: 'BIST',
          weightPct: 49.0,
          color: Color(0xFFAB9FF2),
          subtitle: 'THYAO',
        ),
        DonutSliceData(
          id: 's3',
          label: 'TINY',
          categoryLabel: 'Kripto',
          weightPct: 0.2,
          color: Color(0xFF26D07C),
          subtitle: 'TINY',
        ),
        DonutSliceData(
          id: 'cash',
          label: 'Nakit',
          categoryLabel: 'Koruma',
          weightPct: 0.8,
          color: Color(0xFF8C8A82),
          subtitle: 'Nakit',
        ),
      ];

      await tester.pumpWidget(
        _wrap(
          Donut3DChart(
            slices: slices,
            flat2D: true,
            budgetAmount: 200000,
            onSliceTap: (s) => tapped = s,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Başlangıç rotasyonu -pi/2 (12 o'clock). İlk dilim (%50) sağ yarıda, ikinci dilim (%49) sol yarıda.
      final rect = tester.getRect(find.byKey(const Key('donut_3d_gesture')));
      await tester.tapAt(Offset(rect.center.dx + 75, rect.center.dy));
      await tester.pump();
      expect(tapped?.id, 's1');

      await tester.tapAt(Offset(rect.center.dx - 75, rect.center.dy));
      await tester.pump();
      expect(tapped?.id, 's2');

      // Döndürme jesti + döndürme sonrası hit-test doğruluğu
      await tester.drag(find.byKey(const Key('donut_3d_gesture')), const Offset(50, -15));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.tapAt(Offset(rect.center.dx + 75, rect.center.dy));
      await tester.pump();
      expect(tapped, isNotNull);
    });

    testWidgets('MediaQuery disableAnimations=true olduğunda flat2D=false bile 2D sade moda geçer',
        (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Donut3DChart(
            slices: [
              DonutSliceData(
                id: 's1',
                label: 'BTC',
                categoryLabel: 'Kripto',
                weightPct: 40,
                color: Color(0xFFF7931A),
                subtitle: 'BTC',
              ),
              DonutSliceData(
                id: 'cash',
                label: 'Nakit',
                categoryLabel: 'Koruma',
                weightPct: 60,
                color: Color(0xFF8C8A82),
                subtitle: 'Nakit',
              ),
            ],
            flat2D: false,
            budgetAmount: 100000,
          ),
          disableAnimations: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('donut_painter_2d')), findsOneWidget);
      expect(find.byKey(const ValueKey('donut_painter_3d')), findsNothing);
      expect(find.text('Portföy Dağılımı · 2D Sade Mod'), findsOneWidget);
    });

    test('Donut3DPainter.shouldRepaint yeni liste örneği ama aynı veride false, değişimde true döner', () {
      const a = [
        DonutSliceData(
          id: 's1',
          label: 'BTC',
          categoryLabel: 'Kripto',
          weightPct: 40,
          color: Color(0xFFF7931A),
          subtitle: 'BTC',
        ),
      ];
      const bSameValues = [
        DonutSliceData(
          id: 's1',
          label: 'BTC',
          categoryLabel: 'Kripto',
          weightPct: 40,
          color: Color(0xFFF7931A),
          subtitle: 'BTC',
        ),
      ];
      const cDifferentWeight = [
        DonutSliceData(
          id: 's1',
          label: 'BTC',
          categoryLabel: 'Kripto',
          weightPct: 50,
          color: Color(0xFFF7931A),
          subtitle: 'BTC',
        ),
      ];

      final p1 = Donut3DPainter(
        slices: a,
        rotationRad: -math.pi / 2,
        flat2D: false,
        selectedId: null,
        investedPct: 40,
        isDark: true,
      );
      final p2 = Donut3DPainter(
        slices: bSameValues,
        rotationRad: -math.pi / 2,
        flat2D: false,
        selectedId: null,
        investedPct: 40,
        isDark: true,
      );
      final p3 = Donut3DPainter(
        slices: cDifferentWeight,
        rotationRad: -math.pi / 2,
        flat2D: false,
        selectedId: null,
        investedPct: 50,
        isDark: true,
      );

      expect(p2.shouldRepaint(p1), isFalse);
      expect(p3.shouldRepaint(p1), isTrue);
    });
  });

  group('PriceLadder, ConfidenceRing, MeterBar & Sparkline', () {
    testWidgets('PriceLadder sınır, aralık dışı güncel fiyat ve NaN/eşit değerlerde çökmez', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              PriceLadder(
                market: Market.bist,
                stop: 100,
                entry: 110,
                target1: 120,
                target2: 130,
                current: 115,
              ),
              SizedBox(height: 8),
              PriceLadder(
                market: Market.crypto,
                stop: 50,
                entry: 55,
                target1: 60,
                target2: 65,
                current: 45, // stop altı
              ),
              SizedBox(height: 8),
              PriceLadder(
                market: Market.crypto,
                stop: 50,
                entry: 50,
                target1: 50,
                target2: 50, // span == 0
                current: 50,
              ),
              SizedBox(height: 8),
              PriceLadder(
                market: Market.bist,
                stop: double.nan,
                entry: 100,
                target1: 110,
                target2: double.infinity,
                current: double.nan,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel(RegExp(r'güncel ₺115,00')), findsOneWidget);
      expect(find.text('—'), findsWidgets);
    });

    testWidgets('ConfidenceRing ve MeterBar sınır ve non-finite değerleri güvenle işler', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConfidenceRing(score: 0),
              ConfidenceRing(score: 84),
              ConfidenceRing(score: 140),
              ConfidenceRing(score: -10),
              MeterBar(fraction: double.nan, color: Colors.purple),
              MeterBar(fraction: double.infinity, color: Colors.green),
              MeterBar(fraction: -0.5, color: Colors.red),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('0'), findsWidgets);
      expect(find.text('84'), findsOneWidget);
      expect(find.text('100'), findsOneWidget);
    });

    testWidgets('Sparkline boş, sabit, NaN içeren ve >300 noktalı serileri hatasız çizer', (tester) async {
      final large = [for (var i = 0; i < 320; i++) 100.0 + math.sin(i * 0.1) * 8.0];
      await tester.pumpWidget(
        _wrap(
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Sparkline(values: []),
              const Sparkline(values: [100.0, 100.0, 100.0]),
              const Sparkline(values: [102.0, double.nan, 98.5, double.infinity, 104.2]),
              Sparkline(values: large),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.bySemanticsLabel(RegExp(r'100 bazlı performans eğrisi')), findsNWidgets(4));
    });

    testWidgets('Fmt ve SignedMetricChip NaN/Infinity değerlerde çökmek yerine "—" gösterir', (tester) async {
      expect(Fmt.number(double.nan), '—');
      expect(Fmt.pct(double.infinity, signed: true), '—');
      expect(Fmt.r(double.negativeInfinity), '—');
      expect(Fmt.priceWithCurrency(double.nan, Market.bist), '—');

      await tester.pumpWidget(
        _wrap(
          const SignedMetricChip(value: double.nan, suffix: 'R'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('— (Veri yok)'), findsOneWidget);
    });
  });
}
