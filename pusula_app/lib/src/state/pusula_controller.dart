import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pusula_core/pusula_core.dart';

import '../background/background_scheduler.dart';
import '../notifications/notification_engine.dart';
import '../storage/app_settings.dart';
import '../storage/sqlite_storage.dart';
import '../update/app_updater.dart';
import 'demo_seed_builder.dart';
import 'live_data.dart';
import 'pusula_app_state.dart';
import 'scan_runner.dart';

export 'live_data.dart';
export 'pusula_app_state.dart';

final storageBundleProvider = Provider<StorageBundle>((ref) {
  return StorageBundle.inMemory();
});

final notificationGatewayProvider = Provider<LocalNotificationGateway>((ref) {
  return MemoryNotificationGateway();
});

/// Gerçek ağ yenilemesinin otomatik çalışıp çalışmayacağını belirler.
/// Birim ve widget testlerinde false (varsayılan), gerçek uygulamada (`main.dart`) true olarak verilir.
final liveNetworkEnabledProvider = Provider<bool>((ref) {
  return false;
});

/// Örnek (demo) veriyle başlatma. Ağsız widget testleri ve tasarım önizlemesi için varsayılan true;
/// gerçek uygulama (`main.dart`) bunu false yapar: örnek sinyal asla gerçek öneri gibi gösterilmez.
final demoSeedProvider = Provider<bool>((ref) {
  return true;
});

/// Testte sahte veri servisi enjekte etmek için (varsayılan: gerçek ağ sağlayıcıları).
final dataServiceFactoryProvider = Provider<MarketDataService Function()?>((ref) {
  return null;
});

/// Testte veya yerelde uygulama güncelleyici servisi enjekte etmek için.
final appUpdateServiceProvider = Provider<AppUpdateService?>((ref) {
  return null;
});

/// Alt Phantom arama çubuğundan beslenen küresel sembol/varlık filtresi.
final searchQueryProvider = StateProvider<String>((ref) => '');

final pusulaControllerProvider = StateNotifierProvider<PusulaController, PusulaAppState>((ref) {
  final storage = ref.watch(storageBundleProvider);
  final gateway = ref.watch(notificationGatewayProvider);
  final enableLive = ref.watch(liveNetworkEnabledProvider);
  final demo = ref.watch(demoSeedProvider);
  return PusulaController(
    storage: storage,
    notificationGateway: gateway,
    enableLiveNetwork: enableLive,
    demoSeed: demo,
    dataServiceFactory: ref.watch(dataServiceFactoryProvider),
    updateService: ref.watch(appUpdateServiceProvider),
  );
});

class PusulaController extends StateNotifier<PusulaAppState> {
  PusulaController({
    required this.storage,
    required LocalNotificationGateway notificationGateway,
    this.enableLiveNetwork = false,
    this.demoSeed = true,
    this.dataServiceFactory,
    AppUpdateService? updateService,
    BackgroundScheduler? scheduler,
    Clock? clock,
  })  : _clock = clock ?? (() => DateTime.now().toUtc()),
        _updater = updateService ?? AppUpdateService(),
        _ownsUpdater = updateService == null,
        _notificationCoordinator = NotificationCoordinator(
          gateway: notificationGateway,
          store: storage.notificationStore,
          clock: clock ?? (() => DateTime.now().toUtc()),
        ),
        _scheduler = scheduler ??
            BackgroundScheduler(
              clock: clock ?? (() => DateTime.now().toUtc()),
            ),
        _versionStore = storage.strategyVersionStore ?? MemoryStrategyVersionStore(),
        super(demoSeed
            ? buildDemoSeedState(clock ?? (() => DateTime.now().toUtc()))
            : _buildInitialLiveState(clock ?? (() => DateTime.now().toUtc()))) {
    ready = _init();
  }

  final StorageBundle storage;
  final bool enableLiveNetwork;

  /// true ise ağsız örnek veriyle başlar (test/önizleme); false ise yalnızca gerçek tarama sonuçları gösterilir.
  final bool demoSeed;
  final MarketDataService Function()? dataServiceFactory;
  final AppUpdateService _updater;
  final bool _ownsUpdater;
  final Clock _clock;
  final NotificationCoordinator _notificationCoordinator;
  final BackgroundScheduler _scheduler;
  final StrategyVersionStore _versionStore;
  final Completer<void> _hydrationCompleter = Completer<void>();
  Future<void>? _activeScan;
  Future<void>? _activeUpdateCheck;
  int _settingsEpoch = 0;
  int _dataEpoch = 0;
  bool _notificationPermissionPrompted = false;
  Timer? _toastTimer;

  /// Başlangıç yüklemesi (ve varsa ilk canlı tarama) tamamlandığında biten gelecek; testler bunu bekler.
  late final Future<void> ready;

  static final RegExp _bistCodePattern = RegExp(r'^[A-Z0-9]+$');

  /// Canlı izlenen başlıca BIST hisseleri ve endeks.
  static const List<Instrument> watchedBistInstruments = [BistUniverse.benchmark, ...kWatchedBistStocks];

  /// Kullanıcının ayarlarına göre tam Borsa İstanbul (BIST) hisse kataloğu.
  List<Instrument> get bistCatalog => buildBistCatalog(state.settings);

  Future<void> _init() async {
    await _hydrateFromStorage();
    if (!mounted) return;
    if (!kIsWeb) {
      await _refreshNotificationPermission(
        requestIfMissing: enableLiveNetwork && !demoSeed,
      );
      if (!mounted) return;
    }
    try {
      final installed = await _updater.installedVersion();
      if (!mounted) return;
      state = state.copyWith(
        updateState: state.updateState.copyWith(currentVersion: installed),
      );
    } catch (e) {
      debugPrint('Pusula sürüm okuma hatası (${e.runtimeType})');
    }
    if (enableLiveNetwork && !demoSeed && mounted) {
      if (!kIsWeb && state.settings.autoCheckUpdates && state.settings.updateRepo.isNotEmpty) {
        unawaited(checkForAppUpdate(silent: true));
      }
      await refreshLiveMarketData();
    }
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    if (_ownsUpdater) _updater.dispose();
    super.dispose();
  }

  void dismissToast() {
    _toastTimer?.cancel();
    if (!mounted) return;
    state = state.copyWith(toastVisible: false);
  }

  void _showToast(String message, {bool positive = true, bool autoHide = true}) {
    _toastTimer?.cancel();
    if (!mounted) return;
    state = state.copyWith(
      toastMessage: message,
      toastVisible: true,
      toastPositive: positive,
    );
    if (autoHide && !demoSeed) {
      _toastTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) dismissToast();
      });
    }
  }

  static StrategyOptimizationProposal _emptyProposal(DateTime now) => StrategyOptimizationProposal(
        currentVersion: StrategyVersionRecord.baseline(createdAt: now),
        statsByStrategy: const {},
        statsByRegime: const {},
        canModifyParameters: false,
        proposedVersion: null,
        summaryReportTr:
            'Henüz kapanmış sinyal yok. Aşırı uyum (overfitting) yasağı gereği strateji başına '
            '$kMinClosedSignalsForTuning kapanmış sinyal birikmeden hiçbir parametre değiştirilmez.',
      );

  /// Gerçek uygulamanın başlangıç durumu: hiçbir örnek sinyal, fiyat veya bildirim içermez.
  /// İlk tarama bitene kadar dürüstçe "%100 nakit · tarama bekleniyor" gösterilir.
  static PusulaAppState _buildInitialLiveState(Clock clock) {
    final now = clock().toUtc();
    const settings = AppSettings();
    final allocation = const PortfolioWeightAllocator().allocate(
      const [],
      appetite: settings.riskAppetite,
      totalBudget: settings.budgetAmount,
    );
    final weekStart = ScanRunner.weekStartUtc(now);
    final report = WeeklyReport(
      id: ScanRunner.reportIdFor(weekStart),
      weekStart: weekStart,
      weekEnd: now,
      generatedAt: now,
      lastWeekReview: const LastWeekReview.empty(),
      shortTermReport: const ShortTermWeeklyReport(
        crypto: ShortTermMarketSummary.empty(Market.crypto),
        bist: ShortTermMarketSummary.empty(Market.bist),
      ),
      newAllocation: allocation,
    );
    return PusulaAppState(
      settings: settings,
      currentReport: report,
      archivedReports: const [],
      performanceCurve: const [],
      activeSignals: const [],
      allSignals: const [],
      cryptoQuotes: const [],
      bistQuotes: const [],
      recentNotifications: const [],
      providerHealthList: const [],
      scheduleSnapshot: BackgroundScheduleSnapshot(
        periodicIntervalMinutes: 15,
        nextSundayReportUtc: BackgroundScheduler.nextSundayReportUtc(now),
        nextBistOpenUtc: const BistCalendar().nextOpen(now),
        nextBistCloseUtc: BackgroundScheduler().nextBistCloseUtc(now),
        liveMonitorActive: settings.liveMonitorEnabled,
        batteryOptimizationIgnored: false,
      ),
      optimizationProposal: _emptyProposal(now),
      isLoading: false,
      statusMessage: 'Henüz tarama yapılmadı.',
    );
  }

  /// Ayarlarda kayıtlı eski strateji sürümünü etkin taban sürüme taşır.
  static AppSettings _migrateSettings(AppSettings loaded) =>
      loaded.activeStrategyVersion == '2.0.0' ? loaded.copyWith(activeStrategyVersion: kStrategyVersion) : loaded;

  Future<void> _hydrateFromStorage() async {
    try {
      AppSettings loadedSettings = state.settings;
      try {
        loadedSettings = _migrateSettings(await storage.settingsStore.load());
      } catch (e) {
        debugPrint('Pusula ayar yükleme hatası, varsayılan kullanılıyor (${e.runtimeType})');
      }
      if (!mounted) return;

      if (demoSeed) {
        try {
          // Örnek kip: örnek kayıtlar yalnızca bellek içi depoya yazılır.
          final signalsToSeed = state.allSignals;
          final reportToSeed = state.currentReport;
          final initialSettings = state.settings;
          for (final s in signalsToSeed) {
            if (!mounted) return;
            await storage.journalStore.save(s);
          }
          if (!mounted) return;
          await storage.reportStore.save(reportToSeed);
          if (mounted && loadedSettings != initialSettings) {
            await _applySettings(loadedSettings);
          }
        } catch (e) {
          debugPrint('Pusula demo depo yazma hatası (${e.runtimeType})');
        }
        return;
      }

      try {
        // Gerçek kip: önceki sürümlerin diske yazdığı ÖRNEK sinyaller (kimliği `sig_` ile başlar) ve onlardan
        // üretilmiş raporlar temizlenir. O sürümlerde gerçek huni çalışmadığı için kaybolan gerçek kayıt yoktur.
        var signals = await storage.journalStore.allSignals();
        if (signals.any((s) => s.id.startsWith('sig_'))) {
          await storage.journalStore.clear();
          await storage.reportStore.clear();
          signals = const [];
        }
        final reports = await storage.reportStore.allReports();
        final active = signals.where((s) => s.isActive).toList();
        await _notificationCoordinator.hydrateFromStore();
        if (!mounted) return;
        state = state.copyWith(
          settings: loadedSettings,
          allSignals: signals,
          activeSignals: active,
          archivedReports: reports,
          currentReport: reports.isEmpty ? state.currentReport : reports.first,
          performanceCurve: performanceCurveFrom(reports),
          recentNotifications: _mergedNotifications(),
          statusMessage: signals.isEmpty ? 'Henüz tarama yapılmadı.' : 'Kayıtlı sinyaller yüklendi; tarama bekleniyor.',
        );
        await _applySettings(loadedSettings);
      } catch (e) {
        debugPrint('Pusula yerel veritabanı kurtarma modu (${e.runtimeType})');
        if (!mounted) return;
        state = state.copyWith(
          settings: loadedSettings,
          statusMessage: 'Yerel veritabanı sıfırlandı; canlı tarama bekleniyor.',
        );
      }
    } finally {
      if (!_hydrationCompleter.isCompleted) {
        _hydrationCompleter.complete();
      }
    }
  }

  /// Canlı veriyi çeker, analiz hunisini tüm evrende koşturur ve ekran durumunu GERÇEK sonuçla günceller.
  ///
  /// Hiçbir seviye "canlı fiyata yapıştırılmaz": giriş/stop/hedef yalnızca hunide onaylanan kapanmış
  /// mum kurulumundan gelir. Onaylanan fırsat yoksa portföy dürüstçe %100 nakit gösterilir.
  Future<void> refreshLiveMarketData({bool forceRefresh = false}) {
    if (!mounted) return Future.value();
    final existing = _activeScan;
    if (existing != null) return existing;

    final future = _runScanSafely(forceRefresh: forceRefresh);
    _activeScan = future;
    future.whenComplete(() {
      if (identical(_activeScan, future)) {
        _activeScan = null;
      }
    });
    return future;
  }

  Future<void> _runScanSafely({required bool forceRefresh}) async {
    await _hydrationCompleter.future;
    if (!mounted || state.isLoading) return;
    if (demoSeed) {
      state = state.copyWith(
        statusMessage: 'Örnek veri kipinde canlı tarama kapalıdır.',
        toastMessage: 'Örnek mod · Tarama kapalı',
        toastVisible: true,
        toastPositive: true,
      );
      return;
    }
    _toastTimer?.cancel();
    state = state.copyWith(
      isLoading: true,
      scanProgress: 0.0,
      statusMessage: 'Piyasa taranıyor…',
      toastMessage: 'Piyasa taranıyor…',
      toastVisible: true,
      toastPositive: true,
    );

    final runner = ScanRunner(
      storage: storage,
      coordinator: _notificationCoordinator,
      versionStore: _versionStore,
      clock: _clock,
      dataServiceFactory: dataServiceFactory,
    );

    final scanEpoch = _dataEpoch;
    try {
      final r = await runner.run(
        settings: state.settings,
        forceRefresh: forceRefresh,
        onProgress: (done, total) {
          if (!mounted || total <= 0 || scanEpoch != _dataEpoch) return;
          // Her adımda yeniden çizim yapmamak için ilerleme %5'lik dilimlerle yayınlanır.
          final p = ((done / total) * 20).floor() / 20.0;
          if (p != state.scanProgress) {
            state = state.copyWith(
              isLoading: true,
              scanProgress: p,
              statusMessage: 'Piyasa taranıyor… $done/$total',
            );
          }
        },
      );
      if (!mounted) return;
      if (scanEpoch != _dataEpoch) {
        state = state.copyWith(isLoading: false, clearScanProgress: true);
        return;
      }
      state = state.copyWith(
        allSignals: r.allSignals,
        activeSignals: r.activeSignals,
        currentReport: r.report,
        archivedReports: r.archive,
        performanceCurve: r.curve,
        cryptoQuotes: r.cryptoQuotes.isNotEmpty ? r.cryptoQuotes : state.cryptoQuotes,
        bistQuotes: r.bistQuotes.isNotEmpty ? r.bistQuotes : state.bistQuotes,
        providerHealthList: r.health,
        optimizationProposal: r.proposal,
        recentNotifications: _mergedNotifications(),
        lastScan: r.outcome,
        isLoading: false,
        clearScanProgress: true,
        lastRefreshedAt: _clock().toUtc(),
        statusMessage: r.outcome.summaryTr,
      );
      _showToast('Tarama tamamlandı · ${r.activeSignals.length} aktif sinyal');
    } catch (e) {
      if (!mounted) return;
      if (scanEpoch != _dataEpoch) {
        state = state.copyWith(isLoading: false, clearScanProgress: true);
        return;
      }
      // Ayrıntı (URL, sorgu) kullanıcıya/loga taşınmaz; yalnızca hata türü gösterilir.
      state = state.copyWith(
        isLoading: false,
        clearScanProgress: true,
        statusMessage: 'Tarama tamamlanamadı (${e.runtimeType}). Önceki sonuçlar korunuyor.',
      );
      _showToast('Bağlantı hatası (${e.runtimeType})', positive: false);
    }
  }

  List<LocalNotificationItem> _mergedNotifications() => [
        ..._notificationCoordinator.recentNotifications,
        ...state.recentNotifications.where(
          (old) => !_notificationCoordinator.recentNotifications.any((n) => n.id == old.id),
        ),
      ];

  Future<void> _applySettings(
    AppSettings next, {
    String? toastMessage,
    bool toastPositive = true,
  }) async {
    if (!mounted) return;
    const allocator = PortfolioWeightAllocator();
    final filteredWeekly = [
      for (final s in state.activeWeeklySignals)
        if (!next.scanOnlyFavorites || next.isFavorite(s.instrument.symbol)) s,
    ];
    final allocation = allocator.allocate(
      filteredWeekly,
      appetite: next.riskAppetite,
      totalBudget: next.budgetAmount,
    );
    final updatedReport = WeeklyReport(
      id: state.currentReport.id,
      weekStart: state.currentReport.weekStart,
      weekEnd: state.currentReport.weekEnd,
      generatedAt: state.currentReport.generatedAt,
      lastWeekReview: state.currentReport.lastWeekReview,
      shortTermReport: state.currentReport.shortTermReport,
      newAllocation: allocation,
    );
    final epoch = ++_settingsEpoch;
    state = state.copyWith(
      settings: next,
      currentReport: updatedReport,
    );
    if (toastMessage != null) {
      _showToast(toastMessage, positive: toastPositive);
    }
    try {
      await storage.settingsStore.save(next);
    } catch (e) {
      debugPrint('Pusula ayar kaydetme hatası (${e.runtimeType})');
    }
    try {
      final schedule = await _scheduler.syncSchedule(liveMonitorEnabled: next.liveMonitorEnabled);
      if (mounted && epoch == _settingsEpoch) {
        state = state.copyWith(scheduleSnapshot: schedule);
      }
    } catch (e) {
      debugPrint('Pusula zamanlama eşitleme hatası (${e.runtimeType})');
    }
  }

  Future<void> updateBudget(double budgetAmount) async {
    if (!budgetAmount.isFinite || budgetAmount <= 0 || budgetAmount > 1e12) return;
    await _applySettings(state.settings.copyWith(budgetAmount: budgetAmount));
  }

  Future<void> updateRiskAppetite(RiskAppetite appetite) async {
    await _applySettings(state.settings.copyWith(riskAppetite: appetite));
  }

  Future<void> toggleDarkMode(bool value) async {
    await _applySettings(state.settings.copyWith(darkMode: value));
  }

  Future<void> toggleReduceAnimations(bool value) async {
    await _applySettings(state.settings.copyWith(reduceAnimations: value));
  }

  Future<void> toggleBatterySaver(bool value) async {
    await _applySettings(state.settings.copyWith(batterySaverMode: value));
  }

  Future<void> toggleLiveMonitor(bool value) async {
    await _applySettings(state.settings.copyWith(liveMonitorEnabled: value));
  }

  /// Seçili hisseyi veya kripto varlığı favorilere ekler / çıkarır.
  ///
  /// Kripto tarafında yalnızca kullanıcının belirlediği 10 coin desteklenir.
  Future<void> toggleFavorite(Instrument instrument) async {
    if (!mounted) return;
    final isBist = instrument.market == Market.bist;
    final clean = isBist
        ? BistUniverse.normalizeSymbol(instrument.symbol)
        : instrument.symbol.trim().toUpperCase();
    if (clean.isEmpty || clean == BistUniverse.benchmark.symbol) return;
    if (!isBist && !CryptoUniverse.contains(clean)) {
      _showToast('Yalnızca listedeki 10 kripto favoriye eklenebilir', positive: false);
      return;
    }

    final current = List<String>.from(state.settings.favoriteSymbols);
    final existed = current.any((s) => s.trim().toUpperCase() == clean);
    if (existed) {
      current.removeWhere((s) => s.trim().toUpperCase() == clean);
    } else {
      current.add(clean);
    }

    var customBist = List<String>.from(state.settings.customBistSymbols);
    if (isBist &&
        !existed &&
        BistUniverse.nameOf(clean) == null &&
        !customBist.any((s) => s.trim().toUpperCase() == clean)) {
      customBist.add(clean);
    }

    await _applySettings(
      state.settings.copyWith(
        favoriteSymbols: List.unmodifiable(current),
        customBistSymbols: List.unmodifiable(customBist),
      ),
    );
    if (!mounted) return;
    _showToast(existed ? '${instrument.short} favorilerden çıkarıldı' : '${instrument.short} favorilere eklendi');

    if (!existed && enableLiveNetwork && !demoSeed && mounted) {
      final hasQuote = (isBist ? state.bistQuotes : state.cryptoQuotes)
          .any((q) => q.instrument.symbol.toUpperCase() == clean);
      if (!hasQuote) {
        unawaited(fetchSingleQuote(isBist ? BistUniverse.instrumentFor(clean) : instrument));
      }
    }
  }

  /// Kullanıcının elle girdiği bir BIST hisse kodunu listeye ve favorilere ekler.
  Future<bool> addCustomBistSymbol(String rawSymbol) async {
    if (!mounted) return false;
    final clean = BistUniverse.normalizeSymbol(rawSymbol);
    if (clean.length < 3 ||
        clean.length > 6 ||
        !_bistCodePattern.hasMatch(clean) ||
        CryptoUniverse.contains(clean)) {
      _showToast('Geçerli bir BIST hisse kodu girin (ör. THYAO)', positive: false);
      return false;
    }

    final favs = List<String>.from(state.settings.favoriteSymbols);
    if (!favs.any((s) => s.trim().toUpperCase() == clean)) {
      favs.add(clean);
    }
    final custom = List<String>.from(state.settings.customBistSymbols);
    if (!custom.any((s) => s.trim().toUpperCase() == clean)) {
      custom.add(clean);
    }

    await _applySettings(
      state.settings.copyWith(
        favoriteSymbols: List.unmodifiable(favs),
        customBistSymbols: List.unmodifiable(custom),
      ),
    );
    if (!mounted) return true;
    final ins = BistUniverse.instrumentFor(clean);
    _showToast('${ins.short} eklendi');

    if (enableLiveNetwork && !demoSeed && mounted) {
      unawaited(fetchSingleQuote(ins));
    }
    return true;
  }

  Future<void> toggleScanOnlyFavorites(bool value) async {
    await _applySettings(state.settings.copyWith(scanOnlyFavorites: value));
    _showToast(value ? 'Mod: Kendim Seçeyim' : 'Mod: Otomatik Seçsin');
  }

  Future<void> toggleScanAllBistUniverse(bool value) async {
    await _applySettings(state.settings.copyWith(scanAllBistUniverse: value));
    _showToast(value ? 'BIST: Tüm katalog' : 'BIST: Hızlı liste');
  }

  /// Portföy seçim modunu günceller: [userSelected] = true (Kendim Seçeyim) | false (Otomatik Seçsin).
  Future<void> setPortfolioSelectionMode({required bool userSelected}) async {
    await _applySettings(
      state.settings.copyWith(
        scanOnlyFavorites: userSelected,
        scanAllBistUniverse: userSelected ? state.settings.scanAllBistUniverse : true,
      ),
    );
    if (!mounted) return;
    _showToast(userSelected ? 'Kendim Seçeyim (${state.settings.favoriteSymbols.length} varlık)' : 'Otomatik Seçsin (Tüm Evren)');
  }

  Future<void> updateUsdTryRate(double rate) async {
    if (!rate.isFinite || rate <= 1.0 || rate > 100000.0) return;
    await _applySettings(state.settings.copyWith(usdTryRate: rate));
  }

  static String _formatQuickPrice(double v, Market m) {
    final prefix = m == Market.bist ? '₺' : '\$';
    final d = m == Market.bist ? 2 : (v >= 1000 ? 0 : (v >= 100 ? 2 : (v >= 1 ? 3 : 4)));
    return '$prefix${v.toStringAsFixed(d).replaceAll('.', ',')}';
  }

  /// Grafik okumaya gerek kalmadan tek bir BIST hissesi veya izinli kriptonun son fiyatını getirir.
  Future<LiveMarketQuote?> fetchSingleQuote(Instrument instrument) async {
    if (!mounted) return null;
    final isBist = instrument.market == Market.bist;
    final clean = isBist
        ? BistUniverse.normalizeSymbol(instrument.symbol)
        : instrument.symbol.trim().toUpperCase();
    if (clean.isEmpty) return null;
    if (!isBist && !CryptoUniverse.contains(clean)) {
      _showToast('Yalnızca listedeki 10 kripto sorgulanabilir', positive: false);
      return null;
    }

    final resolved = isBist ? BistUniverse.instrumentFor(clean) : instrument;
    if (demoSeed) {
      for (final q in isBist ? state.bistQuotes : state.cryptoQuotes) {
        if (q.instrument.symbol.toUpperCase() == clean) {
          _showToast('${resolved.short}: ${_formatQuickPrice(q.lastPrice, resolved.market)}');
          return q;
        }
      }
      _showToast('Örnek modda ${resolved.short} için ek veri indirilemez', positive: false);
      return null;
    }

    final dataBundle = createMarketDataService(
      cache: storage.candleCache,
      clock: _clock,
      dataServiceFactory: dataServiceFactory,
      limiterMinGap: const Duration(milliseconds: 50),
    );
    try {
      final interval = isBist ? BarInterval.d1 : BarInterval.h1;
      final s = await dataBundle.service.candles(resolved, interval, limit: 30, forceRefresh: true);
      final quote = quoteFromCandleSeries(resolved, s, now: _clock().toUtc());
      if (quote == null) {
        if (mounted) {
          _showToast('${resolved.short} için fiyat bulunamadı', positive: false);
        }
        return null;
      }

      if (!mounted) return quote;
      if (isBist) {
        final updated = [
          for (final q in state.bistQuotes)
            if (q.instrument.symbol.toUpperCase() != clean) q,
        ];
        final insertIdx = (updated.isNotEmpty && updated.first.instrument.symbol == BistUniverse.benchmark.symbol) ? 1 : 0;
        updated.insert(insertIdx, quote);
        state = state.copyWith(bistQuotes: updated);
      } else {
        final updated = [
          for (final q in state.cryptoQuotes)
            if (q.instrument.symbol.toUpperCase() != clean) q,
          quote,
        ];
        state = state.copyWith(cryptoQuotes: updated);
      }
      _showToast('${resolved.short}: ${_formatQuickPrice(quote.lastPrice, resolved.market)}');
      return quote;
    } catch (e) {
      if (mounted) {
        _showToast('${resolved.short} fiyatı alınamadı (${e.runtimeType})', positive: false);
      }
      return null;
    } finally {
      dataBundle.close();
    }
  }

  Future<void> updateNotificationChannels({
    bool? signal,
    bool? outcome,
    bool? report,
    bool? system,
    bool? quietHoursEnabled,
  }) async {
    await _applySettings(
      state.settings.copyWith(
        notifySignal: signal,
        notifyOutcome: outcome,
        notifyReport: report,
        notifySystem: system,
        quietHoursEnabled: quietHoursEnabled,
      ),
    );
    if (!mounted) return;
    if (!NotificationCoordinator.isQuietTime(_clock().toUtc(), state.settings) &&
        _notificationCoordinator.queuedCount > 0) {
      final summary = await _notificationCoordinator.flushQuietHoursSummary(state.settings);
      if (summary != null && mounted) {
        state = state.copyWith(recentNotifications: _mergedNotifications());
      }
    }
  }

  /// Uygulama arka plandan ön plana döndüğünde Android zamanlama/pil/bildirim izni durumunu yeniler
  /// ve sessiz saat sırasında biriken yerel bildirim özetini teslim eder.
  Future<void> onAppResumed() async {
    await _hydrationCompleter.future;
    if (!mounted) return;
    final epoch = _settingsEpoch;
    try {
      final schedule = await _scheduler.syncSchedule(
        liveMonitorEnabled: state.settings.liveMonitorEnabled,
      );
      if (mounted && epoch == _settingsEpoch) {
        state = state.copyWith(scheduleSnapshot: schedule);
      }
    } catch (e) {
      debugPrint('Pusula ön plan zamanlama yenileme hatası (${e.runtimeType})');
    }
    if (!mounted) return;
    await _refreshNotificationPermission();
    if (!mounted) return;
    if (!NotificationCoordinator.isQuietTime(_clock().toUtc(), state.settings) &&
        _notificationCoordinator.queuedCount > 0) {
      final summary = await _notificationCoordinator.flushQuietHoursSummary(state.settings);
      if (summary != null && mounted) {
        state = state.copyWith(recentNotifications: _mergedNotifications());
      }
    }
  }

  Future<void> _refreshNotificationPermission({bool requestIfMissing = false}) async {
    try {
      var enabled = await _notificationCoordinator.gateway.areNotificationsEnabled();
      if (!enabled && requestIfMissing && !_notificationPermissionPrompted) {
        _notificationPermissionPrompted = true;
        enabled = await _notificationCoordinator.gateway.requestPermission();
      }
      if (mounted && state.notificationsEnabled != enabled) {
        state = state.copyWith(notificationsEnabled: enabled);
      }
    } catch (e) {
      debugPrint('Pusula bildirim izni kontrol hatası (${e.runtimeType})');
    }
  }

  /// Android 13+ (`POST_NOTIFICATIONS`) bildirim iznini ister; kalıcı olarak reddedildiyse sistem ayarlarını açar.
  Future<bool> requestNotificationPermission() async {
    if (!mounted) return false;
    try {
      final current = await _notificationCoordinator.gateway.areNotificationsEnabled();
      if (current) {
        if (mounted) {
          state = state.copyWith(notificationsEnabled: true);
        }
        return true;
      }
      if (!_notificationPermissionPrompted) {
        _notificationPermissionPrompted = true;
        final granted = await _notificationCoordinator.gateway.requestPermission();
        if (!mounted) return granted;
        state = state.copyWith(notificationsEnabled: granted);
        if (granted) {
          _showToast('Bildirim izni etkinleştirildi');
        } else {
          _showToast('Bildirim izni verilmedi; ayarlardan açabilirsiniz', positive: false);
        }
        return granted;
      }
      await _notificationCoordinator.gateway.openNotificationSettings();
      if (mounted) {
        _showToast('Android bildirim ayarları açıldı');
      }
      return false;
    } catch (e) {
      debugPrint('Pusula bildirim izni isteme hatası (${e.runtimeType})');
      return false;
    }
  }

  /// Yerel bildirim motorunu test etmek için örnek bildirim tetikler.
  Future<void> triggerSampleNotification() async {
    if (!mounted) return;
    if (!kIsWeb) {
      var enabled = await _notificationCoordinator.gateway.areNotificationsEnabled();
      if (!enabled) {
        enabled = await requestNotificationPermission();
      }
      if (!enabled) {
        if (!mounted) return;
        state = state.copyWith(
          notificationsEnabled: false,
          statusMessage: 'Bildirim izni kapalı; Ayarlar üzerinden bildirimlere izin verin.',
        );
        return;
      }
    }
    final idx = state.recentNotifications.length + 1;
    final body = NotificationFormatter.formatTargetHit(shortSymbol: 'SOL', pct: 3.2, rMultiple: 2.0);
    await _notificationCoordinator.dispatch(
      channel: NotificationChannelType.outcome,
      title: 'SOLUSDT Hedef Bildirimi',
      body: body,
      dedupKey: 'manual_sample_$idx',
      settings: state.settings,
      symbol: 'SOLUSDT',
    );
    if (!mounted) return;
    state = state.copyWith(
      notificationsEnabled: true,
      recentNotifications: _mergedNotifications(),
      statusMessage: 'Yerel bildirim gönderildi: $body',
    );
  }

  /// Android pil optimizasyonu muafiyet penceresini açar ve zamanlama özetini yeniler.
  Future<void> requestBatteryExemption() async {
    if (!mounted) return;
    try {
      await _scheduler.requestIgnoreBatteryOptimizations();
      final schedule = await _scheduler.syncSchedule(liveMonitorEnabled: state.settings.liveMonitorEnabled);
      if (mounted) {
        state = state.copyWith(scheduleSnapshot: schedule);
      }
    } catch (e) {
      debugPrint('Pusula pil muafiyeti hatası (${e.runtimeType})');
    }
  }

  /// Önceki strateji sürümüne tek dokunuşla geri alır (Faz 6.2).
  Future<void> rollbackStrategyVersion() async {
    if (!mounted) return;
    try {
      final prev = await _versionStore.rollbackToPrevious();
      if (!mounted) return;
      if (prev == null) {
        _showToast('Zaten başlangıç strateji sürümündesiniz', positive: false);
        return;
      }
      await _applySettings(
        state.settings.copyWith(activeStrategyVersion: prev.version),
        toastMessage: 'Strateji v${prev.version} sürümüne alındı',
      );
    } catch (e) {
      debugPrint('Pusula strateji sürümü geri alma hatası (${e.runtimeType})');
    }
  }

  /// Kullanıcı ayarlarını varsayılan başlangıç değerlerine sıfırlar (Faz 7.3 çok kullanıcı denetimi).
  Future<void> resetSettingsToDefault() async {
    await _applySettings(
      const AppSettings(),
      toastMessage: 'Ayarlar varsayılana sıfırlandı',
    );
  }

  /// Tüm kullanıcı verilerini (ayarlar, sinyaller, raporlar, strateji sürümleri ve bildirimler)
  /// cihaz içi JSON yedeği olarak dışa aktarır.
  Future<String> exportBackupJson() => storage.exportToJson();

  Future<void> _drainPendingDataLifecycle() async {
    await _hydrationCompleter.future;
    while (_activeScan != null) {
      try {
        await _activeScan;
      } catch (_) {}
    }
  }

  /// Dışa aktarılmış JSON yedeğini doğrular, depoları günceller ve ekran durumunu yeniler.
  Future<BackupImportResult> importBackupJson(String jsonText) async {
    _dataEpoch++;
    await _drainPendingDataLifecycle();
    final result = await storage.importFromJsonWithReport(jsonText);
    if (!mounted) return result;
    final loadedSettings = _migrateSettings(await storage.settingsStore.load());
    final signals = await storage.journalStore.allSignals();
    final reports = await storage.reportStore.allReports();
    await _notificationCoordinator.clearAll(clearStore: false);
    await _notificationCoordinator.hydrateFromStore();
    final proposal = await StrategyOptimizer(
      journalStore: storage.journalStore,
      versionStore: _versionStore,
      clock: _clock,
    ).evaluate();
    if (!mounted) return result;
    final active = signals.where((s) => s.isActive).toList();
    state = state.copyWith(
      settings: loadedSettings,
      allSignals: signals,
      activeSignals: active,
      archivedReports: reports,
      currentReport: reports.isEmpty ? state.currentReport : reports.first,
      performanceCurve: performanceCurveFrom(reports),
      recentNotifications: List.unmodifiable(_notificationCoordinator.recentNotifications),
      optimizationProposal: proposal,
      statusMessage: 'Yedek içe aktarıldı (${result.signalsImported} sinyal, ${result.reportsImported} rapor).',
    );
    await _applySettings(
      loadedSettings,
      toastMessage: 'Yedek içe aktarıldı',
    );
    return result;
  }

  /// Tüm yerel veritabanı tablolarını, bildirim geçmişini, arka plan kalıntılarını ve önbelleği siler.
  Future<void> deleteAllLocalData() async {
    if (!mounted) return;
    _dataEpoch++;
    await _drainPendingDataLifecycle();
    if (!mounted) return;
    await storage.clearAllData();
    await _notificationCoordinator.clearAll();
    await _scheduler.clearLocalArtifacts();
    if (!mounted) return;

    final fresh = _buildInitialLiveState(_clock).copyWith(
      updateState: AppUpdateState(
        status: UpdateStatus.idle,
        currentVersion: state.updateState.currentVersion,
      ),
      statusMessage: 'Tüm yerel veriler silindi.',
    );
    state = fresh;
    _showToast('Tüm yerel veriler silindi');
    try {
      final schedule = await _scheduler.syncSchedule(liveMonitorEnabled: false);
      if (mounted) {
        state = state.copyWith(scheduleSnapshot: schedule);
      }
    } catch (e) {
      debugPrint('Pusula silme sonrası zamanlama hatası (${e.runtimeType})');
    }
  }

  /// GitHub Releases otomatik güncelleme deposunu kaydeder (`kullanici/depo`).
  Future<void> updateGitHubRepo(String repo) async {
    if (!mounted) return;
    final clean = repo.trim();
    if (clean.isNotEmpty && !AppUpdateService.isValidGitHubRepo(clean)) {
      state = state.copyWith(
        updateState: state.updateState.copyWith(
          status: UpdateStatus.error,
          message: 'Depo adı "kullanici/depo" biçiminde olmalıdır.',
        ),
      );
      return;
    }
    await _applySettings(state.settings.copyWith(updateRepo: clean));
    if (clean.isEmpty && mounted) {
      state = state.copyWith(
        updateState: state.updateState.copyWith(
          status: UpdateStatus.idle,
          clearRelease: true,
          clearProgress: true,
          clearMessage: true,
        ),
      );
    }
  }

  Future<void> toggleAutoCheckUpdates(bool value) async {
    await _applySettings(state.settings.copyWith(autoCheckUpdates: value));
  }

  /// GitHub Releases üzerinden yeni APK sürümü olup olmadığını denetler.
  Future<void> checkForAppUpdate({bool silent = false}) {
    if (!mounted) return Future.value();
    final existing = _activeUpdateCheck;
    if (existing != null) return existing;

    final future = _runCheckForAppUpdate(silent: silent);
    _activeUpdateCheck = future;
    future.whenComplete(() {
      if (identical(_activeUpdateCheck, future)) {
        _activeUpdateCheck = null;
      }
    });
    return future;
  }

  Future<void> _runCheckForAppUpdate({required bool silent}) async {
    if (!mounted) return;
    final currentStatus = state.updateState.status;
    if (silent && (currentStatus == UpdateStatus.downloading || currentStatus == UpdateStatus.readyToInstall)) {
      return;
    }
    final repo = state.settings.updateRepo.trim();
    if (repo.isEmpty) {
      if (!silent) {
        state = state.copyWith(
          updateState: state.updateState.copyWith(
            status: UpdateStatus.error,
            message: 'Önce Ayarlar → Uygulama Güncelleme bölümünden GitHub deposunu ("kullanici/depo") girin.',
          ),
        );
      }
      return;
    }

    if (!silent) {
      state = state.copyWith(
        updateState: state.updateState.copyWith(
          status: UpdateStatus.checking,
          clearProgress: true,
          message: 'GitHub Releases kontrol ediliyor…',
        ),
      );
    }

    try {
      final res = await _updater.checkLatest(repo: repo);
      if (!mounted) return;
      final latestStatus = state.updateState.status;
      if (latestStatus == UpdateStatus.downloading || latestStatus == UpdateStatus.readyToInstall) {
        return;
      }
      if (res.updateAvailable && res.latestRelease != null) {
        final rel = res.latestRelease!;
        state = state.copyWith(
          updateState: state.updateState.copyWith(
            status: UpdateStatus.available,
            currentVersion: res.currentVersion,
            availableRelease: rel,
            clearProgress: true,
            message: '${rel.version.label} sürümü hazır (${rel.sizeLabel}).',
          ),
        );
        _showToast('Güncelleme hazır · ${rel.version.label}');
      } else {
        state = state.copyWith(
          updateState: state.updateState.copyWith(
            status: silent ? UpdateStatus.idle : UpdateStatus.upToDate,
            currentVersion: res.currentVersion,
            clearRelease: true,
            clearProgress: true,
            message: silent ? null : 'Uygulama güncel (${res.currentVersion.label}).',
            clearMessage: silent,
          ),
        );
      }
    } catch (e) {
      if (!mounted || silent) return;
      final latestStatus = state.updateState.status;
      if (latestStatus == UpdateStatus.downloading || latestStatus == UpdateStatus.readyToInstall) {
        return;
      }
      state = state.copyWith(
        updateState: state.updateState.copyWith(
          status: UpdateStatus.error,
          clearProgress: true,
          message: 'Güncelleme denetlenemedi (${e.runtimeType}). İnterneti ve repo adını kontrol edin.',
        ),
      );
    }
  }

  /// Bulunan yeni APK sürümünü indirir ve Android sistem yükleme ekranını açar.
  Future<void> downloadAndInstallUpdate() async {
    if (kIsWeb) return;
    final release = state.updateState.availableRelease;
    if (!mounted || release == null) return;
    if (state.updateState.status == UpdateStatus.downloading) return;

    state = state.copyWith(
      updateState: state.updateState.copyWith(
        status: UpdateStatus.downloading,
        downloadProgress: 0.0,
        message: '${release.version.label} indiriliyor…',
      ),
    );

    try {
      final outcome = await _updater.downloadAndInstall(
        release,
        onProgress: (p) {
          if (!mounted) return;
          final snapped = (p * 20).floor() / 20.0;
          if (snapped != state.updateState.downloadProgress) {
            state = state.copyWith(
              updateState: state.updateState.copyWith(
                status: UpdateStatus.downloading,
                downloadProgress: snapped,
                message: '${release.version.label} indiriliyor… %${(p * 100).round()}',
              ),
            );
          }
        },
      );
      if (!mounted) return;
      if (outcome == UpdateStatus.permissionRequired) {
        state = state.copyWith(
          updateState: state.updateState.copyWith(
            status: UpdateStatus.permissionRequired,
            clearProgress: true,
            message: 'Açılan Android ayarlarından "Bu kaynaktan izin ver" seçeneğini açıp tekrar "İndir ve Güncelle"ye dokunun.',
          ),
        );
      } else {
        state = state.copyWith(
          updateState: state.updateState.copyWith(
            status: UpdateStatus.readyToInstall,
            downloadProgress: 1.0,
            message: 'Android kurulum ekranı açıldı. "Güncelle"ye dokunarak tamamlayın.',
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        updateState: state.updateState.copyWith(
          status: UpdateStatus.error,
          clearProgress: true,
          message: 'APK indirilemedi (${e.runtimeType}).',
        ),
      );
    }
  }
}
