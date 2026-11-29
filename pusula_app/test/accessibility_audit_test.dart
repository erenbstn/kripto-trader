import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pusula_app/main.dart';
import 'package:pusula_app/src/theme/gunduz_theme.dart';
import 'package:pusula_app/src/widgets/common.dart';
import 'package:pusula_app/src/widgets/recommendation_card.dart';
import 'package:pusula_core/pusula_core.dart';

double _channelLinear(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _relativeLuminance(Color c) {
  final r = _channelLinear(c.r);
  final g = _channelLinear(c.g);
  final b = _channelLinear(c.b);
  return 0.2126 * r + 0.7152 * g + 0.0722 * b;
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final lighter = math.max(l1, l2);
  final darker = math.min(l1, l2);
  return (lighter + 0.05) / (darker + 0.05);
}

Color _alphaComposite(Color fg, Color bg, double alpha) {
  return Color.from(
    alpha: 1.0,
    red: fg.r * alpha + bg.r * (1.0 - alpha),
    green: fg.g * alpha + bg.g * (1.0 - alpha),
    blue: fg.b * alpha + bg.b * (1.0 - alpha),
  );
}

void main() {
  void setPhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(720, 1600);
    tester.view.devicePixelRatio = 2.0; // 360x800 mantıksal piksel
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  group('WCAG 2.1 AA Erişilebilirlik Denetimi', () {
    test('Gündüz (Açık) ve Phantom OLED (Koyu) temalarda tüm anlamsal renk çiftleri >= 4.5:1 karşıtlık sağlar', () {
      for (final p in const [PusulaPalette.light, PusulaPalette.dark]) {
        final surfaces = [p.background, p.card, p.subtle, p.accentSoft];
        final foregrounds = [p.text, p.textDim, p.accent, p.coral, p.profit, p.loss, p.neutral];

        for (final bg in surfaces) {
          for (final fg in foregrounds) {
            expect(
              _contrastRatio(fg, bg),
              greaterThanOrEqualTo(4.5),
              reason: 'isDark=${p.isDark}: $fg on $bg karşıtlığı 4.5:1 altında',
            );
          }
        }

        // %13 opaklıklı rozet / çip zeminlerinde metin karşıtlığı (Tag, SignedMetricChip)
        for (final chipColor in [p.accent, p.coral, p.profit, p.loss, p.neutral]) {
          for (final base in [p.background, p.card, p.subtle]) {
            final tinted = _alphaComposite(chipColor, base, 0.13);
            expect(
              _contrastRatio(chipColor, tinted),
              greaterThanOrEqualTo(4.5),
              reason: 'isDark=${p.isDark}: tinted chip $chipColor on $base karşıtlığı < 4.5:1',
            );
          }
        }

        // Vurgu düğmeleri üzerindeki metin/ikon karşıtlığı
        final onAccent = p.isDark ? const Color(0xFF08080A) : Colors.white;
        expect(_contrastRatio(onAccent, p.accent), greaterThanOrEqualTo(4.5));

        // Favori yıldız ikonu hem kart hem arka plan üzerinde >= 3.0:1 (ikon) ve >= 4.5:1 olmalı
        expect(_contrastRatio(p.star, p.card), greaterThanOrEqualTo(4.5));
        expect(_contrastRatio(p.star, p.background), greaterThanOrEqualTo(4.5));
      }
    });

    testWidgets('Etkileşimli düğme, çip, favori ve sekme hedefleri >= 48x48dp ve Semantics etiketli',
        (tester) async {
      setPhoneViewport(tester);
      final semanticsHandle = tester.ensureSemantics();
      try {
        await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
        await tester.pumpAndSettle();

        final pageScrollable = find
            .descendant(
              of: find.byType(PageBody),
              matching: find.byWidgetPredicate(
                (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
              ),
            )
            .first;

        // Üst mobil sekmeler, bütçe seçici, nakit kapsülü, yenileme ve halka legend hedefleri >= 48dp
        for (final key in const [
          Key('btn_hero_budget_selector'),
          Key('phantom_cash_capsule'),
          Key('btn_refresh_live_data'),
          Key('btn_mode_auto'),
          Key('btn_mode_custom'),
          Key('donut_legend_bist_THYAO'),
        ]) {
          final finder = find.byKey(key);
          if (finder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(finder, 250, scrollable: pageScrollable);
            await tester.pumpAndSettle();
          } else {
            await tester.ensureVisible(finder);
          }
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$key width < 48dp');
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$key height < 48dp');
        }

        // Piyasa süzgeç çipleri >= 48x48dp ve Semantics selected durumu
        for (final key in const [
          Key('btn_open_universe_browser'),
          Key('filter_market_all'),
          Key('filter_market_favorites'),
          Key('filter_market_bist'),
          Key('filter_market_crypto'),
        ]) {
          final finder = find.byKey(key);
          await tester.scrollUntilVisible(finder, 250, scrollable: pageScrollable);
          await tester.pumpAndSettle();
          final size = tester.getSize(finder);
          expect(size.width, greaterThanOrEqualTo(48.0), reason: '$key width < 48dp');
          expect(size.height, greaterThanOrEqualTo(48.0), reason: '$key height < 48dp');
        }

        // FilterPillChip Semantics selected durumu (görünür durumdayken kontrol et)
        final allChipNode = tester.getSemantics(find.byKey(const Key('filter_market_all')));
        expect(allChipNode.flagsCollection.isButton, isTrue);
        expect(allChipNode.flagsCollection.isSelected.name, 'isTrue');

        final favChipNode = tester.getSemantics(find.byKey(const Key('filter_market_favorites')));
        expect(favChipNode.flagsCollection.isButton, isTrue);
        expect(favChipNode.flagsCollection.isSelected.name, 'isFalse');
        expect(favChipNode.label, 'Favoriler');

        // Favori düğmesi Semantics etiketi + >= 48dp boyut
        final favFinder = find.byKey(const Key('btn_fav_BTCUSDT'));
        await tester.scrollUntilVisible(favFinder, 250, scrollable: pageScrollable);
        await tester.pumpAndSettle();
        final favSize = tester.getSize(favFinder);
        expect(favSize.width, greaterThanOrEqualTo(48.0));
        expect(favSize.height, greaterThanOrEqualTo(48.0));
        final favSemantics = tester.getSemantics(favFinder);
        expect(favSemantics.tooltip, contains('favori'));
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('2.0x büyük metin ölçeğinde (TextScaler.linear(2.0)) tüm 4 sekme ve katalog taşmadan çalışır',
        (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: GunduzTheme.light(),
            darkTheme: GunduzTheme.dark(),
            themeMode: ThemeMode.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
              child: child!,
            ),
            home: const PusulaHomeShell(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final tab in ['Öneri', 'Sinyal', 'Ayar', 'Özet']) {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$tab sekmesinde 2.0x ölçekte taşma');
      }

      // Öneri sekmesinde Geçmiş alt sekmesini de 2.0x ile doğrula
      await tester.tap(find.text('Öneri').first);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.byKey(const Key('tab_oneri_current'))).height, greaterThanOrEqualTo(48.0));
      await tester.tap(find.byKey(const Key('tab_oneri_history')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('RecommendationDetailCard 2.0x metin ölçeğinde açılır/kapanır ve Semantics expanded taşır',
        (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        const ins = Instrument.bist('THYAO', name: 'Türk Hava Yolları');
      final now = DateTime.utc(2026, 4, 15, 10, 0);
      final sig = SignalRecord(
        id: 'rec_1',
        instrument: ins,
        interval: BarInterval.d1,
        strategy: SetupType.breakout20,
        allSetups: const [SetupType.breakout20],
        strategyVersion: kStrategyVersion,
        regime: MarketRegime.bull,
        entryZoneLow: 310.0,
        entryZoneHigh: 316.0,
        entryPrice: 313.75,
        initialStop: 298.0,
        currentStop: 298.0,
        target1: 329.5,
        target2: 345.25,
        rewardRisk: 2.0,
        confidence: const ConfidenceBreakdown(
          setupConfluence: 21,
          volumeConfirmation: 13,
          regimeAlignment: 14,
          higherTimeframeAlignment: 13,
          monteCarloScore: 12,
          rewardRiskScore: 13,
          qualityAdjustment: -2,
          reasons: ['20 günlük kırılım hacimle onaylandı'],
        ),
        rationale: '20 günlük kırılım hacim teyidi ile onaylandı.',
        invalidationRule: '298 TL altında günlük kapanış.',
        dataSource: 'yahoo',
        dataAgeMs: 900000,
        dataStale: false,
        status: SignalStatus.open,
        createdAt: now,
        expiresAt: now.add(const Duration(days: 5)),
        isWeeklyProposal: true,
      );
      final rec = WeeklyRecommendation(
        signal: sig,
        weightPct: 22.0,
        riskContributionPct: 1.1,
        stopDistancePct: 5.02,
        allocatedAmount: 22000.0,
        estimatedLots: 70,
        keyRisks: const ['Havacılık yakıt maliyeti oynaklığı'],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: GunduzTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(2.0)),
            child: child!,
          ),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                width: 336,
                child: RecommendationDetailCard(
                  recommendation: rec,
                  budgetAmount: 100000,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final expandBtn = find.text('Güven & riskler');
      await tester.ensureVisible(expandBtn);
      await tester.pumpAndSettle();
      expect(tester.getSize(find.ancestor(of: expandBtn, matching: find.byType(InkWell))).height,
          greaterThanOrEqualTo(48.0));

      await tester.tap(expandBtn);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Kurulum çakışması'), findsOneWidget);

        final expandedNode = tester.getSemantics(find.bySemanticsLabel(RegExp(r'Güven skoru ve riskler, açık')));
        expect(expandedNode.flagsCollection.isButton, isTrue);
        expect(expandedNode.flagsCollection.isExpanded.name, 'isTrue');
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('Hareket azaltma (disableAnimations=true) tema geçişini ve 2D grafiği zorunlu kılar',
        (tester) async {
      setPhoneViewport(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.themeAnimationDuration, Duration.zero);

      final pageScrollable = find
          .descendant(
            of: find.byType(PageBody),
            matching: find.byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            ),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('donut_painter_2d')),
        200,
        scrollable: pageScrollable,
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('donut_painter_2d')), findsOneWidget);
      expect(find.byKey(const ValueKey('donut_painter_3d')), findsNothing);
    });

    testWidgets('Toast kapsülü gizliyken Semantics ağacından çıkarılır, görünürken liveRegion olur',
        (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      try {
        setPhoneViewport(tester);

        await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
        await tester.pumpAndSettle();

        // Başlangıçta toast kapsülü görünür ("Portföy güncel") ve liveRegion taşır
        final toastFinder = find.byKey(const Key('phantom_toast_capsule'));
        expect(toastFinder, findsOneWidget);
        final toastSemantics = tester.getSemantics(toastFinder);
        expect(toastSemantics.flagsCollection.isLiveRegion, isTrue);
        expect(toastSemantics.flagsCollection.isButton, isTrue);

        // Dokunup kapatınca Semantics ağacından çıkar
        await tester.tap(toastFinder);
        await tester.pumpAndSettle();
        final afterDismiss = tester.getSemantics(toastFinder);
        expect(afterDismiss.label, isEmpty);
      } finally {
        semanticsHandle.dispose();
      }
    });

    testWidgets('Flutter WCAG AccessibilityGuideline (labeledTapTarget, androidTapTarget, textContrast) geçer',
        (tester) async {
      setPhoneViewport(tester);
      final semanticsHandle = tester.ensureSemantics();
      try {
        // Hem Koyu (Phantom) hem Açık (Gündüz) temada doğrula
        for (final mode in const [ThemeMode.dark, ThemeMode.light]) {
          await tester.pumpWidget(
            ProviderScope(
              child: MaterialApp(
                theme: GunduzTheme.light(),
                darkTheme: GunduzTheme.dark(),
                themeMode: mode,
                home: const PusulaHomeShell(),
              ),
            ),
          );
          await tester.pumpAndSettle();

          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        }
      } finally {
        semanticsHandle.dispose();
      }
    });
  });
}
