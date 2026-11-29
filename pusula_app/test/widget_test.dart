import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pusula_app/main.dart';
import 'package:pusula_app/src/notifications/notification_engine.dart';
import 'package:pusula_app/src/state/pusula_controller.dart';
import 'package:pusula_app/src/storage/sqlite_storage.dart';
import 'package:pusula_app/src/theme/gunduz_theme.dart';
import 'package:pusula_app/src/widgets/common.dart';
import 'package:pusula_core/pusula_core.dart';

class _NoDataPusulaController extends PusulaController {
  _NoDataPusulaController()
      : super(
          storage: StorageBundle.inMemory(),
          notificationGateway: MemoryNotificationGateway(),
          demoSeed: false,
          enableLiveNetwork: false,
        ) {
    final now = DateTime.utc(2026, 4, 15, 12, 0);
    const ins = Instrument.crypto('BTCUSDT', name: 'Bitcoin');
    state = state.copyWith(
      lastScan: ScanOutcome(
        startedAt: now,
        finishedAt: now,
        candidates: const [
          ScanCandidate(
            instrument: ins,
            interval: BarInterval.h1,
            weekly: false,
            approved: false,
            stage: FunnelStage.fetch,
            reason: 'Ağ bağlantısı yok',
          ),
        ],
        newSignals: const [],
        transitions: const [],
        regimes: const {},
        fetchFailures: {ins: 'Ağ bağlantısı yok'},
        seriesByKey: const {},
        activeSignalCount: 0,
      ),
      statusMessage: 'Hiçbir varlık için veri alınamadı (1 hata).',
    );
  }
}

void main() {
  void setPhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  void setWebViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
  }

  group('Faz 5 & Phantom UI — 3D Halka, Arama, Bildirim Kapsülü ve 4 Sekme Testleri', () {
    testWidgets('Varsayılan Phantom OLED koyu teması, Nakit kapsülü, toast animasyonu ve 3D halka görünür',
        (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      // Phantom OLED koyu zemin rengi (#08080A) ve varsayılan koyu mod kontrolü
      final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(materialApp.themeMode, ThemeMode.dark);
      expect(materialApp.darkTheme?.scaffoldBackgroundColor, GunduzColors.darkBackground);

      // Yatırım tavsiyesi değildir uyarısı görünür
      expect(find.textContaining('Yatırım tavsiyesi değildir'), findsWidgets);

      // Phantom bileşenleri: Nakit Koruma kapsülü, yüzen toast kapsülü ve alt arama çubuğu
      expect(find.byKey(const Key('phantom_cash_capsule')), findsOneWidget);
      expect(find.byKey(const Key('phantom_toast_capsule')), findsOneWidget);
      expect(find.byKey(const Key('input_global_search')), findsOneWidget);
      expect(find.byKey(const Key('btn_refresh_live_data')), findsOneWidget);

      // 3D bütçe ağırlık halkası (varsayılan 3D mod) çizilir
      expect(find.byKey(const ValueKey('donut_painter_3d')), findsOneWidget);

      // Halkayı sürükleyince hata vermeden döner
      await tester.drag(find.byKey(const Key('donut_3d_gesture')), const Offset(45, 10));
      await tester.pumpAndSettle();

      // Dilim etiketine dokununca varlık detay alt penceresi açılır
      final thyaoLegend = find.byKey(const Key('donut_legend_bist_THYAO'));
      await Scrollable.ensureVisible(tester.element(thyaoLegend), alignment: 0.45);
      await tester.pumpAndSettle();
      await tester.tap(thyaoLegend);
      await tester.pumpAndSettle();
      expect(find.textContaining('Dilim Detayı'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Alt arama çubuğuna yazıldığında listeler filtrelenir
      await tester.enterText(find.byKey(const Key('input_global_search')), 'SOL');
      await tester.pumpAndSettle();
      expect(find.textContaining('SOL'), findsWidgets);
    });

    testWidgets('Öneri sekmesinde önce "Geçen hafta raporu: henüz veri yok", sonra yeni öneriler görünür',
        (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      // Öneri sekmesine geç
      await tester.tap(find.text('Öneri'));
      await tester.pumpAndSettle();

      expect(find.text('1. Geçen Hafta Önerilerinin Sonucu'), findsOneWidget);
      expect(find.text('Geçen hafta raporu: henüz veri yok'), findsOneWidget);
      expect(find.text('2. Bu Haftanın Yeni Önerileri'), findsOneWidget);
      expect(find.textContaining('THYAO'), findsWidgets);

      // Geçmiş Arşivi sekmesine geç
      await tester.tap(find.byKey(const Key('tab_oneri_history')));
      await tester.pumpAndSettle();
      expect(find.textContaining('İleriye Dönük Performans Eğrisi'), findsOneWidget);
    });

    testWidgets('Sinyal sekmesinde Kripto ve BIST kısa vade raporları ayrı gösterilir', (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Sinyal'));
      await tester.pumpAndSettle();

      expect(find.text('Kripto Kısa Vade Özeti'), findsOneWidget);
      expect(find.text('Borsa İstanbul Kısa Vade Özeti'), findsOneWidget);
      expect(find.textContaining('Monte Carlo'), findsWidgets);
    });

    testWidgets('Ayar sekmesinde Animasyonları Azalt açıldığında 3D halka düz 2D moduna geçer',
        (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      // Ayar sekmesine geç
      await tester.tap(find.text('Ayar'));
      await tester.pumpAndSettle();

      final reduceAnimSwitch = find.byKey(const Key('switch_reduce_animations'));
      await tester.tap(reduceAnimSwitch);
      await tester.pumpAndSettle();

      // Özet sekmesine geri dön ve 2D sade modun aktif olduğunu doğrula
      await tester.tap(find.text('Özet'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('donut_painter_2d')), findsOneWidget);
      expect(find.textContaining('2D Sade Mod'), findsOneWidget);
    });

    testWidgets('Faz 7 — Ayar sekmesinde Gizlilik ve Play Beyanı penceresi açılır', (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ayar'));
      await tester.pumpAndSettle();

      final pageScrollable = find.descendant(
        of: find.byType(PageBody),
        matching: find.byType(Scrollable),
      ).first;
      final privacyBtn = find.byKey(const Key('btn_privacy_and_legal'));
      await tester.scrollUntilVisible(privacyBtn, 250, scrollable: pageScrollable);
      await tester.drag(pageScrollable, const Offset(0, -120));
      await tester.pumpAndSettle();
      await tester.tap(privacyBtn);
      await tester.pumpAndSettle();

      expect(find.text('Gizlilik, Lisans ve Play Beyanı'), findsOneWidget);
      final dialogFinder = find.byType(AlertDialog);
      expect(
        find.descendant(of: dialogFinder, matching: find.textContaining('GitHub Releases')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialogFinder, matching: find.textContaining('strategy_versions')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: dialogFinder, matching: find.textContaining('SPK mevzuatına tabi olabilir')),
        findsOneWidget,
      );
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();

      // Yedeği Dışa Aktar ve Tüm Verileri Sil akışları çalışır
      final exportBtn = find.byKey(const Key('btn_export_backup'));
      await tester.scrollUntilVisible(exportBtn, 200, scrollable: pageScrollable);
      await tester.tap(exportBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('text_exported_backup_json')), findsOneWidget);
      await tester.tap(find.text('Kapat'));
      await tester.pumpAndSettle();

      final deleteBtn = find.byKey(const Key('btn_delete_all_data'));
      await tester.scrollUntilVisible(deleteBtn, 200, scrollable: pageScrollable);
      await tester.tap(deleteBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_confirm_delete_all_data')), findsOneWidget);
      await tester.tap(find.byKey(const Key('btn_cancel_delete_all_data')));
      await tester.pumpAndSettle();
    });

    testWidgets('Web geniş görünümünde NavigationRail görünür ve tüm sekmeler hatasız açılır', (tester) async {
      setWebViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      expect(find.byType(NavigationRail), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing);

      await tester.tap(find.text('Öneri'));
      await tester.pumpAndSettle();
      expect(find.text('1. Geçen Hafta Önerilerinin Sonucu'), findsOneWidget);

      await tester.tap(find.text('Sinyal'));
      await tester.pumpAndSettle();
      expect(find.text('Kripto Kısa Vade Özeti'), findsOneWidget);

      await tester.tap(find.text('Ayar'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_privacy_and_legal')), findsOneWidget);
    });

    testWidgets('Gerçek kip (demoSeed=false) başlangıçta sahte sinyal göstermez, tarama bekler', (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            demoSeedProvider.overrideWithValue(false),
            liveNetworkEnabledProvider.overrideWithValue(false),
          ],
          child: const PusulaApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Örnek veri'), findsNothing);
      expect(find.text('Şimdilik nakitte'), findsOneWidget);
      expect(find.text('Tarama bekleniyor'), findsOneWidget);
    });

    testWidgets('BIST fiyatları ₺, Kripto fiyatları \$ ile gösterilir; favoriler ve BIST kataloğu çalışır',
        (tester) async {
      expect(Fmt.priceWithCurrency(313.75, Market.bist), '₺313,75');
      expect(Fmt.priceWithCurrency(73506.01, Market.crypto), '\$73.506');
      expect(Fmt.priceWithCurrency(82.90, Market.crypto), '\$82,900');

      setPhoneViewport(tester);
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
      final favFilter = find.byKey(const Key('filter_market_favorites'));
      final scrollableState = tester.state<ScrollableState>(pageScrollable);
      while (favFilter.evaluate().isEmpty &&
          scrollableState.position.pixels < scrollableState.position.maxScrollExtent) {
        scrollableState.position.jumpTo(
          (scrollableState.position.pixels + 250).clamp(
            0.0,
            scrollableState.position.maxScrollExtent,
          ),
        );
        await tester.pump();
      }
      await Scrollable.ensureVisible(tester.element(favFilter), alignment: 0.3);
      await tester.pumpAndSettle();

      await tester.tap(favFilter);
      await tester.pumpAndSettle();

      expect(find.text('₺313,75'), findsWidgets);
      expect(find.text('\$73.506'), findsWidgets);
      expect(find.text('₺155,40'), findsNothing);

      final browserBtn = find.byKey(const Key('btn_open_universe_browser'));
      await Scrollable.ensureVisible(tester.element(browserBtn), alignment: 0.25);
      await tester.pumpAndSettle();
      await tester.tap(browserBtn);
      await tester.pumpAndSettle();

      expect(find.text('Piyasa Kataloğu & Favoriler'), findsOneWidget);
      expect(find.textContaining('Tüm BIST hisselerini tara'), findsOneWidget);

      final sheetSearch = find.byKey(const Key('field_universe_search'));
      await tester.enterText(sheetSearch, 'FROTO');
      await tester.pumpAndSettle();
      expect(find.text('Ford Otosan'), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_sheet_fav_FROTO')));
      await tester.pumpAndSettle();

      await tester.enterText(sheetSearch, '');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('sheet_tab_crypto')));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Kripto taraması ve fiyat ekranı yalnızca belirlediğin 10 kripto için aktiftir'),
        findsOneWidget,
      );
    });

    testWidgets('Sadece Spot, özel bütçe (TL/adet), iki seçim modu ve çoklu vade filtresi çalışır', (tester) async {
      setWebViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      // Gereksiz uzun uyarı / yönlendirme metni ve kaldıraçlı (Futures) ifadeleri bulunmaz
      expect(find.textContaining('Döndürmek için sürükleyin'), findsNothing);
      expect(find.textContaining('Futures'), findsNothing);

      // Kahraman bütçe alanından özel bütçe (₺200.000) girip uygulayınca TL/adet güncellenir
      await tester.ensureVisible(find.byKey(const Key('btn_hero_budget_selector')));
      await tester.tap(find.byKey(const Key('btn_hero_budget_selector')));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('input_custom_budget_try')), '200000');
      await tester.tap(find.byKey(const Key('btn_apply_custom_budget')));
      await tester.pumpAndSettle();

      expect(find.textContaining('200.000'), findsWidgets);
      expect(find.textContaining('adet AL'), findsWidgets);

      // Varsayılan Otomatik Seçsin modunda favori olmayan TUPRS önerilerde/halkada vardır; Kendim Seçeyim'e geçince çıkar
      await tester.tap(find.byKey(const Key('phantom_toast_capsule')), warnIfMissed: false);
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(find.byKey(const Key('btn_mode_custom'))), alignment: 0.45);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('btn_mode_custom')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('donut_legend_bist_TUPRS')), findsNothing);

      // Öneri sekmesinde vade filtreleri, Günlük Al-Sat · Kalan Limit ve SADECE SPOT etiketleri görünür
      await tester.tap(find.text('Öneri').last);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('filter_horizon_all')), findsOneWidget);
      expect(find.byKey(const Key('filter_horizon_daily')), findsOneWidget);
      expect(find.byKey(const Key('filter_horizon_weekly')), findsOneWidget);
      expect(find.byKey(const Key('filter_horizon_multiweek')), findsOneWidget);
      expect(find.byKey(const Key('filter_horizon_monthly')), findsOneWidget);
      expect(find.textContaining('Günlük Al-Sat · Kalan Limit'), findsOneWidget);
      expect(find.textContaining('SADECE SPOT'), findsWidgets);

      // Ayar sekmesinde özel bütçe alanı ve çift seçim modu çalışır
      await tester.tap(find.text('Ayar').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('input_ayar_budget_try')), findsOneWidget);
      expect(find.byKey(const Key('ayar_btn_mode_auto')), findsOneWidget);
      expect(find.byKey(const Key('ayar_btn_mode_custom')), findsOneWidget);
    });

    testWidgets('Yaşam döngüsü (paused -> resumed) çökmeden çalışır ve bildirimleri korur', (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('phantom_cash_capsule')), findsOneWidget);
    });

    testWidgets('0 sonuçlu arama tüm sekmelerde temizleme düğmesi gösterir ve arama kutusunu senkron sıfırlar',
        (tester) async {
      setWebViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('input_global_search')), 'OLMAYAN99');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('btn_clear_global_search')), findsOneWidget);
      expect(find.byKey(const Key('btn_ozet_clear_signal_search')), findsOneWidget);
      expect(find.byKey(const Key('btn_ozet_clear_market_search')), findsOneWidget);

      await tester.tap(find.text('Öneri').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_oneri_clear_search')), findsOneWidget);

      await tester.tap(find.text('Sinyal').last);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_sinyal_clear_search')), findsOneWidget);

      await tester.tap(find.byKey(const Key('btn_sinyal_clear_search')));
      await tester.pumpAndSettle();

      final searchField = tester.widget<TextField>(find.byKey(const Key('input_global_search')));
      expect(searchField.controller?.text, isEmpty);
      expect(find.byKey(const Key('btn_clear_global_search')), findsNothing);
    });

    testWidgets('Öneri ve Sinyal filtreleri hızlı sıfırlama sunar; Sinyal boş filtre durumu çalışır',
        (tester) async {
      setWebViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Öneri').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('filter_horizon_monthly')));
      await tester.tap(find.byKey(const Key('filter_horizon_monthly')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_oneri_reset_filters')), findsOneWidget);
      await tester.tap(find.byKey(const Key('btn_oneri_reset_filters')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_oneri_reset_filters')), findsNothing);

      await tester.tap(find.text('Sinyal').last);
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('sinyal_horizon_monthly')));
      await tester.tap(find.byKey(const Key('sinyal_horizon_monthly')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_sinyal_reset_filters')), findsOneWidget);

      await tester.tap(find.text('Kapanan'));
      await tester.pumpAndSettle();
      if (find.byKey(const Key('btn_sinyal_empty_reset_filters')).evaluate().isNotEmpty) {
        await tester.tap(find.byKey(const Key('btn_sinyal_empty_reset_filters')));
      } else {
        await tester.tap(find.byKey(const Key('btn_sinyal_reset_filters')));
      }
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_sinyal_reset_filters')), findsNothing);
    });

    testWidgets('Bütçe, repo doğrulaması ve Ayarları Sıfırla onay penceresi geçersiz/yıkıcı işlemleri korur',
        (tester) async {
      setWebViewport(tester);
      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      // Özet bütçe panelinde ₺1.000 altı doğrulama
      await tester.ensureVisible(find.byKey(const Key('btn_hero_budget_selector')));
      await tester.tap(find.byKey(const Key('btn_hero_budget_selector')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('input_custom_budget_try')), '500');
      await tester.tap(find.byKey(const Key('btn_apply_custom_budget')));
      await tester.pumpAndSettle();
      expect(find.text('En az ₺1.000 geçerli bir tutar girin'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      // Öneri bütçe penceresinde geçersiz girdi doğrulaması
      await tester.tap(find.text('Öneri').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('btn_edit_budget_shortcut')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('input_oneri_budget_try')), 'abc');
      await tester.tap(find.byKey(const Key('btn_oneri_budget_apply')));
      await tester.pumpAndSettle();
      expect(find.text('En az ₺1.000 geçerli bir tutar girin'), findsOneWidget);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      // Ayar sekmesinde repo doğrulaması ve Sıfırla onay penceresi
      await tester.tap(find.text('Ayar').last);
      await tester.pumpAndSettle();

      final repoBtn = find.byKey(const Key('btn_configure_update_repo'));
      final scrollables = find.descendant(of: find.byType(PageBody), matching: find.byType(Scrollable));
      await tester.ensureVisible(repoBtn);
      await tester.tap(repoBtn);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('field_update_repo')), 'gecersiz');
      await tester.tap(find.byKey(const Key('btn_save_update_repo')));
      await tester.pumpAndSettle();
      expect(find.text('Depo adı "kullanici/depo" biçiminde olmalıdır.'), findsOneWidget);
      await tester.tap(find.text('Vazgeç'));
      await tester.pumpAndSettle();

      final resetBtn = find.byKey(const Key('btn_reset_defaults'));
      await tester.scrollUntilVisible(resetBtn, 200, scrollable: scrollables.first);
      await tester.tap(resetBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_confirm_reset_defaults')), findsOneWidget);
      await tester.tap(find.byKey(const Key('btn_confirm_reset_defaults')));
      await tester.pumpAndSettle();
      expect(find.text('Ayarlar varsayılana sıfırlandı'), findsOneWidget);
    });

    testWidgets('Veri alınamadığında dürüst hata ve tekrar dene eylemi gösterilir', (tester) async {
      setPhoneViewport(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pusulaControllerProvider.overrideWith((ref) => _NoDataPusulaController()),
          ],
          child: const PusulaApp(),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Veri alınamadı'), findsOneWidget);
      expect(find.byKey(const Key('btn_mobile_retry_scan')), findsOneWidget);
      expect(find.byKey(const Key('btn_scan_retry')), findsOneWidget);
    });

    testWidgets('360px dar mobil ekranda hem Koyu (Phantom) hem Açık (Gündüz) temada taşma olmadan tüm sekmeler çalışır',
        (tester) async {
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2.0; // 360x800 mantıksal piksel
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();

      // Koyu tema: 4 sekme ve Geçmiş alt sekmesi taşmasız açılır
      for (final tab in ['Öneri', 'Sinyal', 'Ayar', 'Özet']) {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      // Açık (Gündüz) temaya geç ve tüm sekmeleri tekrar doğrula
      await tester.tap(find.text('Ayar').first);
      await tester.pumpAndSettle();
      final darkSwitch = find.byKey(const Key('switch_dark_mode'));
      final ayarScrollable = find.descendant(
        of: find.byType(PageBody),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(darkSwitch, 200, scrollable: ayarScrollable);
      await Scrollable.ensureVisible(tester.element(darkSwitch), alignment: 0.3);
      await tester.pumpAndSettle();
      await tester.tap(darkSwitch);
      await tester.pumpAndSettle();

      final appLight = tester.widget<MaterialApp>(find.byType(MaterialApp));
      expect(appLight.themeMode, ThemeMode.light);

      await tester.tap(find.text('Öneri').first);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('tab_oneri_history')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Sinyal').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('PriceLadder uzun kripto ondalıklarında 360px genişlikte taşmaz ve FilterPillChip/SignedMetricChip tutarlıdır',
        (tester) async {
      var tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: GunduzTheme.light(),
          darkTheme: GunduzTheme.dark(),
          themeMode: ThemeMode.light,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 300, // 360px ekran içi kart genişliği
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const PriceLadder(
                      market: Market.crypto,
                      stop: 0.000112,
                      entry: 0.000125,
                      target1: 0.000138,
                      target2: 0.000151,
                      current: 0.000131,
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        FilterPillChip(
                          label: 'Haftalık',
                          selected: true,
                          onTap: () => tapped = true,
                        ),
                        const SizedBox(width: 8),
                        const Tag('SPOT', color: GunduzColors.textSecondary, outlined: true),
                        const SizedBox(width: 8),
                        const Flexible(
                          child: SignedMetricChip(value: 12.34, suffix: 'R', decimals: 2),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Haftalık'));
      expect(tapped, isTrue);

      final metricText = tester.widget<Text>(find.text('+12,34R (Kazanç)'));
      expect(metricText.style?.fontFeatures, GunduzTheme.tabularFigures);
    });

    testWidgets('1280x800 geniş ekranda ve 360x800 2.0x ölçekte Ayar bütçe doğrulaması ve başlıklar taşmaz',
        (tester) async {
      // 1280x800 geniş masaüstü yerleşimi
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(const ProviderScope(child: PusulaApp()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      for (final tab in ['Öneri', 'Sinyal', 'Ayar']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '1280x800 $tab sekmesinde taşma');
      }

      // Ayar sekmesinde geçersiz bütçe doğrulama mesajı tutarlılığı
      await tester.enterText(find.byKey(const Key('input_ayar_budget_try')), '500');
      await tester.tap(find.byKey(const Key('btn_ayar_apply_budget')));
      await tester.pumpAndSettle();
      expect(find.text('En az ₺1.000 geçerli bir tutar girin'), findsOneWidget);

      // 360x800 dar mobil + 2.0x metin ölçeğinde SectionTitle trailing ve CardHeader taşmaz
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2.0;
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: GunduzTheme.light(),
            darkTheme: GunduzTheme.dark(),
            themeMode: ThemeMode.dark,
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

      // Bütçe/Risk alt sayfası 2.0x ölçekte taşmadan açılır
      await tester.tap(find.byKey(const Key('btn_hero_budget_selector')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
    });

    testWidgets('Bildirim izni kapalıyken Ayar sekmesinde uyarı ve izin düğmesi gösterilir', (tester) async {
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final gateway = MemoryNotificationGateway(notificationsEnabled: false, permissionGrantResult: true);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            notificationGatewayProvider.overrideWithValue(gateway),
          ],
          child: const PusulaApp(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ayar').first);
      await tester.pumpAndSettle();

      final permBtn = find.byKey(const Key('btn_request_notification_permission'));
      final ayarScrollable = find.descendant(
        of: find.byType(PageBody),
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(permBtn, 200, scrollable: ayarScrollable);
      await Scrollable.ensureVisible(tester.element(permBtn), alignment: 0.45);
      await tester.pumpAndSettle();
      expect(permBtn, findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(permBtn);
      await tester.pumpAndSettle();
      expect(gateway.requestPermissionCalls, 1);
      expect(find.byKey(const Key('btn_request_notification_permission')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
