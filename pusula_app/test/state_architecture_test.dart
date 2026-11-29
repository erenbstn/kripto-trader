import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pusula_app/src/background/background_scheduler.dart';
import 'package:pusula_app/src/notifications/notification_engine.dart';
import 'package:pusula_app/src/state/pusula_controller.dart';
import 'package:pusula_app/src/storage/app_settings.dart';
import 'package:pusula_app/src/storage/sqlite_storage.dart';
import 'package:pusula_app/src/update/app_updater.dart';
import 'package:pusula_app/src/widgets/common.dart';
import 'package:pusula_core/pusula_core.dart';

class _DelayedSettingsStore implements SettingsStore {
  _DelayedSettingsStore(this.loadCompleter);

  final Completer<AppSettings> loadCompleter;
  AppSettings? saved;

  @override
  Future<AppSettings> load() => loadCompleter.future;

  @override
  Future<void> save(AppSettings settings) async {
    saved = settings;
  }
}

class _FakeHttpFetcher implements HttpFetcher {
  _FakeHttpFetcher(this.handler);
  final Future<String> Function(Uri uri) handler;

  @override
  Future<String> getText(
    Uri uri, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 12),
  }) =>
      handler(uri);
}

class _StubProvider implements MarketDataProvider {
  _StubProvider(this.handler);

  final Future<CandleSeries> Function(Instrument instrument, BarInterval interval, int limit, DateTime now) handler;

  @override
  String get id => 'stub';

  @override
  String get label => 'Stub';

  @override
  Duration delayFor(Market market) => Duration.zero;

  @override
  bool supports(Instrument instrument, BarInterval interval) => true;

  @override
  Future<CandleSeries> fetchCandles(
    Instrument instrument,
    BarInterval interval, {
    required int limit,
    required DateTime now,
  }) =>
      handler(instrument, interval, limit, now);
}

Candle _bar(int idx, double close) => Candle(
      openTimeMs: DateTime.utc(2026, 4, 1).add(Duration(hours: idx)).millisecondsSinceEpoch,
      open: close,
      high: close * 1.01,
      low: close * 0.99,
      close: close,
      volume: 1000,
      quoteVolume: close * 1000,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PusulaAppState & quoteFromCandleSeries mimarisi', () {
    test('copyWith varsayılan olarak statusMessage ve scanProgress alanlarını korur, clear bayraklarıyla temizler', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final initial = container.read(pusulaControllerProvider);
      final withProgress = initial.copyWith(
        statusMessage: 'Tarama sürüyor',
        scanProgress: 0.45,
      );
      expect(withProgress.statusMessage, 'Tarama sürüyor');
      expect(withProgress.scanProgress, 0.45);

      final preserved = withProgress.copyWith(toastVisible: false);
      expect(preserved.statusMessage, 'Tarama sürüyor');
      expect(preserved.scanProgress, 0.45);

      final cleared = preserved.copyWith(clearStatusMessage: true, clearScanProgress: true);
      expect(cleared.statusMessage, isNull);
      expect(cleared.scanProgress, isNull);
    });

    test('quoteFromCandleSeries kripto 24s ve BIST gün içi / önceki gün değişimlerini doğru hesaplar', () {
      final now = DateTime.utc(2026, 4, 15, 12, 0);
      const btc = Instrument.crypto('BTCUSDT', name: 'Bitcoin');
      const thyao = Instrument.bist('THYAO', name: 'Türk Hava Yolları');

      expect(quoteFromCandleSeries(btc, null, now: now), isNull);

      final cryptoBars = [for (var i = 0; i < 26; i++) _bar(i, i == 1 ? 100.0 : 105.0)];
      final cryptoSeries = CandleSeries(
        instrument: btc,
        interval: BarInterval.h1,
        closed: cryptoBars,
        forming: null,
        lastPrice: 110.0,
        source: 'binance',
        fetchedAt: now.subtract(const Duration(minutes: 2)),
        dataDelay: Duration.zero,
      );
      final cq = quoteFromCandleSeries(btc, cryptoSeries, now: now)!;
      expect(cq.sourceLabel, 'Binance Spot');
      expect(cq.changePct, closeTo(10.0, 0.001));
      expect(cq.ageMinutes, 2);

      // BIST: forming mumu yoksa c[length - 2].close referans alınır
      final bistSeriesEod = CandleSeries(
        instrument: thyao,
        interval: BarInterval.d1,
        closed: [_bar(0, 200.0), _bar(1, 210.0)],
        forming: null,
        lastPrice: 210.0,
        source: 'isyatirim',
        fetchedAt: now,
        dataDelay: Duration.zero,
      );
      final bqEod = quoteFromCandleSeries(thyao, bistSeriesEod, now: now)!;
      expect(bqEod.sourceLabel, 'İş Yatırım (gün sonu)');
      expect(bqEod.changePct, closeTo(5.0, 0.001));

      // BIST: forming mumu varsa son kapanmış mum (c.last.close) referans alınır
      final bistSeriesIntraday = CandleSeries(
        instrument: thyao,
        interval: BarInterval.d1,
        closed: [_bar(0, 200.0), _bar(1, 210.0)],
        forming: _bar(2, 220.5),
        lastPrice: 220.5,
        source: 'yahoo',
        fetchedAt: now,
        dataDelay: const Duration(minutes: 15),
      );
      final bqIntra = quoteFromCandleSeries(thyao, bistSeriesIntraday, now: now)!;
      expect(bqIntra.sourceLabel, 'Yahoo Finance');
      expect(bqIntra.changePct, closeTo(5.0, 0.001));
      expect(bqIntra.ageMinutes, 15);
    });
  });

  group('PusulaController yaşam döngüsü ve hata sınırları', () {
    test('fetchSingleQuote paylaşılan veri servisini kullanır ve hatalarda çökmez', () async {
      final fixedNow = DateTime.utc(2026, 4, 15, 12, 0);
      var shouldFail = false;

      final container = ProviderContainer(
        overrides: [
          storageBundleProvider.overrideWithValue(StorageBundle.inMemory()),
          notificationGatewayProvider.overrideWithValue(MemoryNotificationGateway()),
          demoSeedProvider.overrideWithValue(false),
          liveNetworkEnabledProvider.overrideWithValue(false),
          dataServiceFactoryProvider.overrideWithValue(
            () => MarketDataService(
              clock: () => fixedNow,
              providers: [
                _StubProvider((ins, iv, limit, now) async {
                  if (shouldFail) {
                    throw ProviderException('stub', 'ağ hatası');
                  }
                  return CandleSeries(
                    instrument: ins,
                    interval: iv,
                    closed: [_bar(0, 300.0), _bar(1, 315.0)],
                    forming: _bar(2, 330.75),
                    lastPrice: 330.75,
                    source: 'yahoo',
                    fetchedAt: fixedNow,
                    dataDelay: const Duration(minutes: 15),
                  );
                }),
              ],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(pusulaControllerProvider.notifier);
      await ctrl.ready;

      final quote = await ctrl.fetchSingleQuote(const Instrument.bist('THYAO', name: 'Türk Hava Yolları'));
      expect(quote, isNotNull);
      expect(quote!.lastPrice, 330.75);
      expect(quote.changePct, closeTo(5.0, 0.001));
      expect(container.read(pusulaControllerProvider).bistQuotes.map((q) => q.instrument.symbol), contains('THYAO'));

      shouldFail = true;
      final failed = await ctrl.fetchSingleQuote(const Instrument.bist('ASELS', name: 'Aselsan'));
      expect(failed, isNull);
      expect(container.read(pusulaControllerProvider).toastPositive, isFalse);
    });

    test('askıda asenkron işlem varken controller dispose edildiğinde hata fırlatmaz', () async {
      final completer = Completer<CandleSeries>();
      final fixedNow = DateTime.utc(2026, 4, 15, 12, 0);

      final container = ProviderContainer(
        overrides: [
          storageBundleProvider.overrideWithValue(StorageBundle.inMemory()),
          notificationGatewayProvider.overrideWithValue(MemoryNotificationGateway()),
          demoSeedProvider.overrideWithValue(false),
          liveNetworkEnabledProvider.overrideWithValue(false),
          dataServiceFactoryProvider.overrideWithValue(
            () => MarketDataService(
              clock: () => fixedNow,
              providers: [
                _StubProvider((ins, iv, limit, now) => completer.future),
              ],
            ),
          ),
        ],
      );

      final ctrl = container.read(pusulaControllerProvider.notifier);
      await ctrl.ready;

      final pending = ctrl.fetchSingleQuote(const Instrument.bist('THYAO', name: 'Türk Hava Yolları'));
      container.dispose();

      completer.complete(
        CandleSeries(
          instrument: const Instrument.bist('THYAO', name: 'Türk Hava Yolları'),
          interval: BarInterval.d1,
          closed: [_bar(0, 300.0)],
          forming: null,
          lastPrice: 300.0,
          source: 'yahoo',
          fetchedAt: fixedNow,
          dataDelay: Duration.zero,
        ),
      );

      final res = await pending;
      expect(res?.lastPrice, 300.0);
    });

    test('triggerSampleNotification ve requestBatteryExemption mevcut durumu bozmadan tamamlanır', () async {
      final container = ProviderContainer(
        overrides: [
          storageBundleProvider.overrideWithValue(StorageBundle.inMemory()),
          notificationGatewayProvider.overrideWithValue(MemoryNotificationGateway()),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(pusulaControllerProvider.notifier);
      await ctrl.ready;

      await ctrl.triggerSampleNotification();
      expect(container.read(pusulaControllerProvider).recentNotifications, isNotEmpty);

      await ctrl.requestBatteryExemption();
      expect(container.read(pusulaControllerProvider).scheduleSnapshot.periodicIntervalMinutes, 15);
    });

    test('refreshLiveMarketData hidrasyonu bekler ve eşzamanlı çağrıları tek taramada birleştirir', () async {
      final fixedNow = DateTime.utc(2026, 4, 15, 12, 0);
      final settingsCompleter = Completer<AppSettings>();
      final delayedStore = _DelayedSettingsStore(settingsCompleter);
      final bundle = StorageBundle(
        candleCache: MemoryCandleCache(),
        journalStore: MemorySignalJournalStore(),
        reportStore: MemoryWeeklyReportStore(),
        settingsStore: delayedStore,
        strategyVersionStore: MemoryStrategyVersionStore(),
        notificationStore: MemoryNotificationStore(),
        isPersistentSqlite: false,
      );

      final fetchedSymbols = <String>[];
      var factoryCalls = 0;
      final scanBarrier = Completer<void>();

      final ctrl = PusulaController(
        storage: bundle,
        notificationGateway: MemoryNotificationGateway(),
        enableLiveNetwork: false,
        demoSeed: false,
        clock: () => fixedNow,
        dataServiceFactory: () {
          factoryCalls++;
          return MarketDataService(
            clock: () => fixedNow,
            providers: [
              _StubProvider((ins, iv, limit, now) async {
                fetchedSymbols.add('${ins.symbol}:${iv.code}');
                if (!scanBarrier.isCompleted) {
                  await scanBarrier.future;
                }
                return CandleSeries(
                  instrument: ins,
                  interval: iv,
                  closed: [for (var i = 0; i < 40; i++) _bar(i, 100.0 + i)],
                  forming: null,
                  lastPrice: 139.0,
                  source: 'binance',
                  fetchedAt: fixedNow,
                  dataDelay: Duration.zero,
                );
              }),
            ],
          );
        },
      );
      addTearDown(ctrl.dispose);

      // Hidrasyon tamamlanmadan önce iki kez art arda tarama tetiklenir.
      final f1 = ctrl.refreshLiveMarketData(forceRefresh: true);
      final f2 = ctrl.refreshLiveMarketData(forceRefresh: true);

      // Ayar yüklemesi yalnızca BTCUSDT favorisi ile tamamlanır.
      settingsCompleter.complete(
        const AppSettings(
          budgetAmount: 250000,
          scanOnlyFavorites: true,
          favoriteSymbols: ['BTCUSDT'],
        ),
      );
      await ctrl.ready;

      // İlk sağlayıcı çağrısını serbest bırak ve her iki çağrının tamamlanmasını bekle.
      scanBarrier.complete();
      await Future.wait([f1, f2]);

      expect(ctrl.state.settings.budgetAmount, 250000);
      expect(ctrl.state.isLoading, isFalse);
      // Yalnızca 1 tarama turu çalışmış olmalı ve BIST hisseleri taranmamış olmalı.
      expect(factoryCalls, 1);
      expect(fetchedSymbols.any((s) => s.startsWith('BTCUSDT:')), isTrue);
      expect(fetchedSymbols.any((s) => s.startsWith('THYAO:')), isFalse);
    });

    test('onAppResumed Android pil muafiyeti değişimini ve sessiz saat özetini günceller', () async {
      var now = DateTime.utc(2026, 4, 15, 21, 30); // 00:30 TRT (sessiz saat)
      var batteryIgnored = false;
      const channel = MethodChannel('app.pusula/background_resume_test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async {
          switch (call.method) {
            case 'schedulePeriodicScan':
            case 'scheduleExactAlarms':
              return true;
            case 'setLiveMonitor':
              return (call.arguments as Map?)?['enabled'] ?? false;
            case 'isIgnoringBatteryOptimizations':
              return batteryIgnored;
            default:
              return null;
          }
        },
      );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null),
      );

      final ctrl = PusulaController(
        storage: StorageBundle.inMemory(),
        notificationGateway: MemoryNotificationGateway(),
        demoSeed: false,
        enableLiveNetwork: false,
        scheduler: BackgroundScheduler(channel: channel, clock: () => now, isWebOverride: false),
        clock: () => now,
      );
      addTearDown(ctrl.dispose);
      await ctrl.ready;

      expect(ctrl.state.scheduleSnapshot.batteryOptimizationIgnored, isFalse);

      // Gece saatinde bildirim kuyruğa alınır.
      await ctrl.triggerSampleNotification();
      expect(ctrl.state.recentNotifications, isEmpty);

      // Kullanıcı sabah uygulamaya döner ve pil muafiyetini açmıştır.
      now = DateTime.utc(2026, 4, 16, 6, 0); // 09:00 TRT (sessiz saat dışı)
      batteryIgnored = true;
      await ctrl.onAppResumed();

      expect(ctrl.state.scheduleSnapshot.batteryOptimizationIgnored, isTrue);
      expect(ctrl.state.recentNotifications.length, 1);
      expect(ctrl.state.recentNotifications.first.title, contains('Sessiz saat özeti'));
    });

    test('checkForAppUpdate eşzamanlı çağrıları birleştirir ve indirme durumunu ezmez', () async {
      var requestCount = 0;
      final apiCompleter = Completer<String>();
      final updater = AppUpdateService(
        isWebOverride: true,
        fetcher: _FakeHttpFetcher((_) {
          requestCount++;
          return apiCompleter.future;
        }),
      );

      final ctrl = PusulaController(
        storage: StorageBundle.inMemory(),
        notificationGateway: MemoryNotificationGateway(),
        updateService: updater,
      );
      addTearDown(ctrl.dispose);
      await ctrl.ready;
      await ctrl.updateGitHubRepo('eren/kripto-trader');

      final c1 = ctrl.checkForAppUpdate();
      final c2 = ctrl.checkForAppUpdate();
      await pumpEventQueue();
      expect(requestCount, 1);

      apiCompleter.complete(
        jsonEncode({
          'draft': false,
          'tag_name': 'v1.4.0+9',
          'assets': [
            {
              'name': 'pusula-v1.4.0+9.apk',
              'size': 10485760,
              'browser_download_url': 'https://github.com/eren/kripto-trader/releases/download/v1.4.0+9/pusula.apk',
            },
          ],
        }),
      );
      await Future.wait([c1, c2]);

      expect(requestCount, 1);
      expect(ctrl.state.updateState.status, UpdateStatus.available);
      expect(ctrl.state.updateState.availableRelease?.version.label, 'v1.4.0+9');
    });
  });

  group('OrderSizingPlan & HorizonBudgetBreakdown finansal sınır testleri', () {
    SignalRecord makeSig(
      Instrument ins, {
      double entry = 100.0,
      double stop = 95.0,
      double target1 = 105.0,
      double target2 = 110.0,
      bool weekly = false,
    }) =>
        SignalRecord(
          id: '${ins.id}|1h|1',
          instrument: ins,
          interval: BarInterval.h1,
          strategy: SetupType.orb,
          allSetups: const [SetupType.orb],
          strategyVersion: kStrategyVersion,
          entryZoneLow: entry * 0.995,
          entryZoneHigh: entry * 1.005,
          entryPrice: entry,
          initialStop: stop,
          currentStop: stop,
          target1: target1,
          target2: target2,
          rewardRisk: 2.0,
          confidence: const ConfidenceBreakdown(
            setupConfluence: 20,
            volumeConfirmation: 10,
            regimeAlignment: 15,
            higherTimeframeAlignment: 15,
            monteCarloScore: 10,
            rewardRiskScore: 10,
            reasons: ['test'],
          ),
          rationale: 'test',
          invalidationRule: 'test',
          regime: MarketRegime.bull,
          dataSource: 'test',
          dataAgeMs: 0,
          dataStale: false,
          createdAt: DateTime.utc(2026, 4, 15, 12),
          expiresAt: DateTime.utc(2026, 4, 16, 12),
          status: SignalStatus.open,
          isWeeklyProposal: weekly,
        );

    test('OrderSizingPlan BIST tam lot ve kripto kesirli adet kurallarını korur, geçersiz seviyede 0 döner', () {
      const thyao = Instrument.bist('THYAO');
      const btc = Instrument.crypto('BTCUSDT');

      // BIST: 1000 TL / 313.75 TL -> 3 tam lot; T1=2, T2=1
      final bistPlan = OrderSizingPlan.fromSignal(
        signal: makeSig(thyao, entry: 313.75, stop: 301.25, target1: 326.25, target2: 338.75),
        allocatedTry: 1000.0,
        usdTryRate: 36.5,
      );
      expect(bistPlan.buyQuantity, 3.0);
      expect(bistPlan.sellQtyTarget1, 2.0);
      expect(bistPlan.sellQtyTarget2, 1.0);
      expect(bistPlan.qtyBuyLabel(), '3 adet');

      // BIST 1 lot: T1=1, T2=0
      final oneLot = OrderSizingPlan.fromSignal(
        signal: makeSig(thyao, entry: 313.75, stop: 301.25, target1: 326.25, target2: 338.75),
        allocatedTry: 400.0,
        usdTryRate: 36.5,
      );
      expect(oneLot.buyQuantity, 1.0);
      expect(oneLot.sellQtyTarget1, 1.0);
      expect(oneLot.sellQtyTarget2, 0.0);

      // Kripto küçük bütçe: 0,000001 gibi mikro miktar sıfır olarak yuvarlanmaz
      final btcPlan = OrderSizingPlan.fromSignal(
        signal: makeSig(btc, entry: 90000.0, stop: 88000.0, target1: 92000.0, target2: 94000.0),
        allocatedTry: 100.0,
        usdTryRate: 36.5,
      );
      expect(btcPlan.buyQuantity, greaterThan(0));
      expect(btcPlan.qtyBuyLabel(), isNot('0,00000 adet'));

      // NaN / negatif bütçe ve geçersiz long seviyesi (stop >= entry) -> 0 adet
      final nanPlan = OrderSizingPlan.fromSignal(
        signal: makeSig(thyao, entry: 313.75, stop: 301.25, target1: 326.25, target2: 338.75),
        allocatedTry: double.nan,
        usdTryRate: 36.5,
      );
      expect(nanPlan.buyQuantity, 0.0);
      expect(nanPlan.allocatedTry, 0.0);

      final shortTrap = OrderSizingPlan.fromSignal(
        signal: makeSig(thyao, entry: 100.0, stop: 105.0, target1: 95.0, target2: 90.0),
        allocatedTry: 10000.0,
        usdTryRate: 36.5,
      );
      expect(shortTrap.buyQuantity, 0.0);
      expect(OrderSizingPlan.formatQty(double.nan, Market.crypto), '0 adet');
    });

    test('HorizonBudgetBreakdown 4+ günlük sinyalde günlük limiti aşmaz ve NaN bütçede 0 döner', () {
      const alloc = PortfolioAllocationResult(
        appetite: RiskAppetite.balanced,
        totalBudget: 100000,
        recommendations: [],
        bistRecommendations: [],
        cryptoRecommendations: [],
        investedWeightPct: 0,
        bistTotalWeightPct: 0,
        cryptoTotalWeightPct: 0,
        cashWeightPct: 100,
        cashAmount: 100000,
        totalOpenRiskPct: 0,
        scalingNotes: [],
        summaryMessage: '',
      );

      final daily4 = [
        makeSig(const Instrument.crypto('SOLUSDT')),
        makeSig(const Instrument.crypto('BTCUSDT')),
        makeSig(const Instrument.crypto('ETHUSDT')),
        makeSig(const Instrument.bist('ASELS')),
      ];
      final bd = HorizonBudgetBreakdown.compute(
        totalBudget: 100000,
        allocation: alloc,
        activeDailySignals: daily4,
      );
      expect(bd.dailySignalsCount, 4);
      expect(bd.dailyPerSignalTry * 4, closeTo(bd.dailyLimitTry, 0.01));
      expect(bd.mainInvestedTry + bd.dailyLimitTry + bd.cashReserveTry, closeTo(100000.0, 0.01));

      final nanBd = HorizonBudgetBreakdown.compute(
        totalBudget: double.nan,
        allocation: alloc,
        activeDailySignals: daily4,
      );
      expect(nanBd.totalBudgetTry, 0.0);
      expect(nanBd.dailyLimitTry, 0.0);
      expect(nanBd.cashReserveTry, 0.0);
    });

    test('PusulaController exportBackupJson, importBackupJson ve deleteAllLocalData tam veri yaşam döngüsünü yönetir',
        () async {
      DateTime fixedClock() => DateTime.utc(2026, 5, 1, 11, 0); // 14:00 TRT (sessiz saat dışı)
      final srcStorage = StorageBundle.inMemory();
      final srcCtrl = PusulaController(
        storage: srcStorage,
        notificationGateway: MemoryNotificationGateway(),
        demoSeed: false,
        enableLiveNetwork: false,
        clock: fixedClock,
      );
      addTearDown(srcCtrl.dispose);
      await srcCtrl.ready;
      await srcCtrl.updateBudget(325000);
      await srcCtrl.triggerSampleNotification();

      final backupJson = await srcCtrl.exportBackupJson();
      final decoded = jsonDecode(backupJson) as Map<String, Object?>;
      expect((decoded['settings'] as Map)['budgetAmount'], 325000);

      final dstStorage = StorageBundle.inMemory();
      final dstCtrl = PusulaController(
        storage: dstStorage,
        notificationGateway: MemoryNotificationGateway(),
        demoSeed: false,
        enableLiveNetwork: false,
        clock: fixedClock,
      );
      addTearDown(dstCtrl.dispose);
      await dstCtrl.ready;

      final imported = await dstCtrl.importBackupJson(backupJson);
      expect(imported.settingsImported, isTrue);
      expect(imported.notificationsImported, 1);
      expect(dstCtrl.state.settings.budgetAmount, 325000);
      expect(dstCtrl.state.recentNotifications.length, 1);

      await dstCtrl.deleteAllLocalData();
      expect(dstCtrl.state.settings, const AppSettings());
      expect(dstCtrl.state.allSignals, isEmpty);
      expect(dstCtrl.state.archivedReports, isEmpty);
      expect(dstCtrl.state.recentNotifications, isEmpty);
      expect(await dstStorage.settingsStore.load(), const AppSettings());
      expect(await dstStorage.notificationStore!.recent(), isEmpty);
    });

    test('updateBudget ve updateUsdTryRate NaN/Infinity veya sınır dışı değerleri yoksayar', () async {
      final ctrl = PusulaController(
        storage: StorageBundle.inMemory(),
        notificationGateway: MemoryNotificationGateway(),
        demoSeed: false,
        enableLiveNetwork: false,
      );
      addTearDown(ctrl.dispose);
      await ctrl.ready;

      final baseSettings = ctrl.state.settings;
      await ctrl.updateBudget(double.nan);
      await ctrl.updateBudget(double.infinity);
      await ctrl.updateBudget(1e15);
      await ctrl.updateUsdTryRate(double.nan);
      await ctrl.updateUsdTryRate(double.infinity);
      await ctrl.updateUsdTryRate(1e9);

      expect(ctrl.state.settings.budgetAmount, baseSettings.budgetAmount);
      expect(ctrl.state.settings.usdTryRate, baseSettings.usdTryRate);
    });

    test('deleteAllLocalData devam eden tarama sırasında çağrıldığında eski tarama durumunun üstüne yazmasını engeller',
        () async {
      final gate = Completer<CandleSeries>();
      final fixedNow = DateTime.utc(2026, 5, 1, 11, 0);
      final storage = StorageBundle.inMemory();
      final ctrl = PusulaController(
        storage: storage,
        notificationGateway: MemoryNotificationGateway(),
        demoSeed: false,
        enableLiveNetwork: false,
        clock: () => fixedNow,
        dataServiceFactory: () => MarketDataService(
          clock: () => fixedNow,
          providers: [
            _StubProvider((ins, iv, limit, now) => gate.future),
          ],
        ),
      );
      addTearDown(ctrl.dispose);
      await ctrl.ready;
      await ctrl.updateBudget(250000);

      final scanFuture = ctrl.refreshLiveMarketData(forceRefresh: true);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.state.isLoading, isTrue);

      final deleteFuture = ctrl.deleteAllLocalData();
      gate.completeError(ProviderException('stub', 'iptal'));

      await Future.wait([scanFuture, deleteFuture]);
      expect(ctrl.state.isLoading, isFalse);
      expect(ctrl.state.settings, const AppSettings());
      expect(ctrl.state.statusMessage, 'Tüm yerel veriler silindi.');
      expect(ctrl.state.allSignals, isEmpty);
    });
  });
}
