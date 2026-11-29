import 'package:pusula_core/pusula_core.dart';

import '../background/background_scheduler.dart';
import '../notifications/notification_engine.dart';
import '../storage/app_settings.dart';
import 'live_data.dart';
import 'pusula_app_state.dart';

SignalRecord _makeSeedSignal({
  required String id,
  required Instrument instrument,
  required BarInterval interval,
  required SetupType strategy,
  required String rationale,
  required double entryZoneLow,
  required double entryZoneHigh,
  required double entryPrice,
  required double stopPrice,
  required double target1,
  required double target2,
  required double rewardRisk,
  required int confidenceTotal,
  required String dataSource,
  required int dataAgeMinutes,
  required DateTime createdAt,
  SignalStatus status = SignalStatus.open,
  double? realizedR,
  double? realizedPct,
  DateTime? closedAt,
  bool isWeeklyProposal = false,
  double? allocatedWeightPct,
}) {
  final rrScore = (confidenceTotal - 70).clamp(5, 15);
  return SignalRecord(
    id: id,
    instrument: instrument,
    interval: interval,
    strategy: strategy,
    allSetups: [strategy],
    strategyVersion: kStrategyVersion,
    entryZoneLow: entryZoneLow,
    entryZoneHigh: entryZoneHigh,
    entryPrice: entryPrice,
    initialStop: stopPrice,
    currentStop: status == SignalStatus.target1 ? entryPrice : stopPrice,
    target1: target1,
    target2: target2,
    rewardRisk: rewardRisk,
    confidence: ConfidenceBreakdown(
      setupConfluence: 20,
      volumeConfirmation: 12,
      regimeAlignment: 13,
      higherTimeframeAlignment: 13,
      monteCarloScore: 12,
      rewardRiskScore: rrScore,
      reasons: const [
        'Kapanmış mum teyitli kurulum',
        'Üst zaman dilimi EMA50 üzerinde',
        'Monte Carlo ort. +0,58R (%95 GA: [+0,44R, +0,72R])',
      ],
    ),
    rationale: rationale,
    invalidationRule: '${stopPrice.toStringAsFixed(2).replaceAll('.', ',')} altı kapanış kurulumu geçersiz kılar.',
    regime: MarketRegime.bull,
    dataSource: dataSource,
    dataAgeMs: dataAgeMinutes * 60 * 1000,
    dataStale: false,
    createdAt: createdAt,
    expiresAt: createdAt.add(instrument.market == Market.bist ? const Duration(days: 5) : const Duration(hours: 12)),
    status: status,
    realizedR: realizedR,
    realizedPct: realizedPct,
    closedAt: closedAt,
    isWeeklyProposal: isWeeklyProposal,
    allocatedWeightPct: allocatedWeightPct,
  );
}

/// Ağsız önizleme ve widget testleri için örnek veri durumunu oluşturur.
/// Gerçek uygulamada (`demoSeed == false`) asla kullanılmaz.
PusulaAppState buildDemoSeedState(Clock clock) {
  final now = clock().toUtc();
  const settings = AppSettings();

  const thyao = Instrument.bist('THYAO', name: 'Türk Hava Yolları');
  const asels = Instrument.bist('ASELS', name: 'Aselsan');
  const tuprs = Instrument.bist('TUPRS', name: 'Tüpraş');
  const akbnk = Instrument.bist('AKBNK', name: 'Akbank');
  const sol = Instrument.crypto('SOLUSDT', name: 'Solana');
  const btc = Instrument.crypto('BTCUSDT', name: 'Bitcoin');
  const ondo = Instrument.crypto('ONDOUSDT', name: 'Ondo');
  const link = Instrument.crypto('LINKUSDT', name: 'Chainlink');

  // Güncel piyasa seviyeleriyle kalibre edilmiş başlangıç sinyalleri (Sadece Spot):
  // THYAO ~ 313,75 TL, ASELS ~ 337,00 TL, TUPRS ~ 331,25 TL, SOL ~ 82,90 $, BTC ~ 73.506 $, ONDO ~ 0,3628 $.
  final sThyao = _makeSeedSignal(
    id: 'sig_thyao_v2',
    instrument: thyao,
    interval: BarInterval.d1,
    strategy: SetupType.breakout20,
    rationale: '310,00 TL direnci hacimli kırıldı · Uzun vade trend.',
    entryZoneLow: 312.50,
    entryZoneHigh: 315.00,
    entryPrice: 313.75,
    stopPrice: 301.25,
    target1: 326.25,
    target2: 338.75,
    rewardRisk: 2.0,
    confidenceTotal: 84,
    dataSource: 'Yahoo Finance',
    dataAgeMinutes: 15,
    createdAt: now.subtract(const Duration(hours: 2)),
    isWeeklyProposal: true,
  );

  final sAsels = _makeSeedSignal(
    id: 'sig_asels_v2',
    instrument: asels,
    interval: BarInterval.h1,
    strategy: SetupType.bullFlag,
    rationale: 'Bayrak üst bandı kırılımı · Momentum güçlü.',
    entryZoneLow: 335.50,
    entryZoneHigh: 338.50,
    entryPrice: 337.00,
    stopPrice: 323.50,
    target1: 350.50,
    target2: 364.00,
    rewardRisk: 2.0,
    confidenceTotal: 80,
    dataSource: 'Yahoo Finance',
    dataAgeMinutes: 15,
    createdAt: now.subtract(const Duration(hours: 3)),
  );

  final sTuprs = _makeSeedSignal(
    id: 'sig_tuprs_v2',
    instrument: tuprs,
    interval: BarInterval.d1,
    strategy: SetupType.reclaimMa20,
    rationale: 'Günlük MA20 üzerinde güçlü kapanış.',
    entryZoneLow: 330.00,
    entryZoneHigh: 332.50,
    entryPrice: 331.25,
    stopPrice: 318.00,
    target1: 344.50,
    target2: 357.75,
    rewardRisk: 2.0,
    confidenceTotal: 83,
    dataSource: 'Yahoo Finance',
    dataAgeMinutes: 15,
    createdAt: now.subtract(const Duration(hours: 4)),
    isWeeklyProposal: true,
  );

  final sSol = _makeSeedSignal(
    id: 'sig_sol_v2',
    instrument: sol,
    interval: BarInterval.h1,
    strategy: SetupType.oversoldBounce,
    rationale: 'Saatlik RSI dönüş teyidi · Spot hacim artışı.',
    entryZoneLow: 82.40,
    entryZoneHigh: 83.30,
    entryPrice: 82.90,
    stopPrice: 79.60,
    target1: 86.20,
    target2: 89.50,
    rewardRisk: 2.0,
    confidenceTotal: 82,
    dataSource: 'Binance Spot',
    dataAgeMinutes: 1,
    createdAt: now.subtract(const Duration(minutes: 45)),
  );

  final sBtc = _makeSeedSignal(
    id: 'sig_btc_v2',
    instrument: btc,
    interval: BarInterval.h1,
    strategy: SetupType.vwapBreakout,
    rationale: 'VWAP üzeri hacimli spot kırılım.',
    entryZoneLow: 73200.0,
    entryZoneHigh: 73750.0,
    entryPrice: 73506.0,
    stopPrice: 71300.0,
    target1: 75712.0,
    target2: 77918.0,
    rewardRisk: 2.0,
    confidenceTotal: 78,
    dataSource: 'Binance Spot',
    dataAgeMinutes: 1,
    createdAt: now.subtract(const Duration(hours: 1)),
  );

  final sOndo = _makeSeedSignal(
    id: 'sig_ondo_v2',
    instrument: ondo,
    interval: BarInterval.h1,
    strategy: SetupType.orb,
    rationale: 'Spot açılış aralığı yukarı kırılımı.',
    entryZoneLow: 0.3590,
    entryZoneHigh: 0.3650,
    entryPrice: 0.3628,
    stopPrice: 0.3450,
    target1: 0.3806,
    target2: 0.3984,
    rewardRisk: 2.0,
    confidenceTotal: 79,
    dataSource: 'Binance Spot',
    dataAgeMinutes: 1,
    createdAt: now.subtract(const Duration(minutes: 30)),
  );

  final sLinkClosed = _makeSeedSignal(
    id: 'sig_link_closed_v2',
    instrument: link,
    interval: BarInterval.m15,
    strategy: SetupType.orb,
    rationale: 'Açılış aralığı üst bandı hacimli geçildi.',
    entryZoneLow: 9.68,
    entryZoneHigh: 9.76,
    entryPrice: 9.72,
    stopPrice: 9.43,
    target1: 10.01,
    target2: 10.30,
    rewardRisk: 2.0,
    confidenceTotal: 77,
    dataSource: 'Binance Spot',
    dataAgeMinutes: 1,
    createdAt: now.subtract(const Duration(days: 2)),
    status: SignalStatus.target2,
    realizedR: 2.0,
    realizedPct: 5.97,
    closedAt: now.subtract(const Duration(days: 1, hours: 18)),
  );

  final sAkbnkClosed = _makeSeedSignal(
    id: 'sig_akbnk_closed_v2',
    instrument: akbnk,
    interval: BarInterval.h1,
    strategy: SetupType.reclaimMa20,
    rationale: 'Saatlik MA20 üzerinde kapanış teyidi.',
    entryZoneLow: 69.50,
    entryZoneHigh: 69.90,
    entryPrice: 69.75,
    stopPrice: 68.80,
    target1: 70.70,
    target2: 71.65,
    rewardRisk: 2.0,
    confidenceTotal: 74,
    dataSource: 'Yahoo Finance',
    dataAgeMinutes: 15,
    createdAt: now.subtract(const Duration(days: 3)),
    status: SignalStatus.target1,
    realizedR: 0.5,
    realizedPct: 1.36,
    closedAt: now.subtract(const Duration(days: 2, hours: 4)),
  );

  const allocator = PortfolioWeightAllocator();
  final allocation = allocator.allocate(
    [sThyao, sTuprs, sAsels, sSol, sOndo, sBtc],
    appetite: settings.riskAppetite,
    totalBudget: settings.budgetAmount,
  );

  final allSigs = [sSol, sOndo, sBtc, sThyao, sTuprs, sAsels, sLinkClosed, sAkbnkClosed];
  final activeSigs = allSigs.where((s) => s.isActive).toList();

  const initialCryptoQuotes = <LiveMarketQuote>[
    LiveMarketQuote(
      instrument: Instrument.crypto('BTCUSDT', name: 'Bitcoin'),
      lastPrice: 73506.01,
      changePct: 0.30,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('ETHUSDT', name: 'Ethereum'),
      lastPrice: 2045.62,
      changePct: 0.18,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('SOLUSDT', name: 'Solana'),
      lastPrice: 82.90,
      changePct: -0.10,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('XRPUSDT', name: 'XRP'),
      lastPrice: 1.0678,
      changePct: -0.38,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('LINKUSDT', name: 'Chainlink'),
      lastPrice: 10.30,
      changePct: 0.11,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('PAXGUSDT', name: 'PAX Gold (altın)'),
      lastPrice: 4026.26,
      changePct: 0.09,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('XAGUSDT', name: 'Gümüş'),
      lastPrice: 51.53,
      changePct: 0.25,
      sourceLabel: 'Yahoo Finance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('ONDOUSDT', name: 'Ondo'),
      lastPrice: 0.3628,
      changePct: 0.14,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('HBARUSDT', name: 'Hedera'),
      lastPrice: 0.0660,
      changePct: 0.08,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.crypto('SIRENUSDT', name: 'Siren'),
      lastPrice: 0.0253,
      changePct: 0.20,
      sourceLabel: 'Binance Spot',
      ageMinutes: 1,
      isStale: false,
    ),
  ];

  const initialBistQuotes = <LiveMarketQuote>[
    LiveMarketQuote(
      instrument: BistUniverse.benchmark,
      lastPrice: 11661.86,
      changePct: 0.42,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('THYAO', name: 'Türk Hava Yolları'),
      lastPrice: 313.75,
      changePct: 1.21,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('ASELS', name: 'Aselsan'),
      lastPrice: 337.00,
      changePct: 1.81,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('AKBNK', name: 'Akbank'),
      lastPrice: 70.70,
      changePct: 0.86,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('GARAN', name: 'Garanti BBVA'),
      lastPrice: 155.40,
      changePct: 0.65,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('TUPRS', name: 'Tüpraş'),
      lastPrice: 331.25,
      changePct: 0.53,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('BIMAS', name: 'BİM Mağazaları'),
      lastPrice: 381.25,
      changePct: 0.40,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('KCHOL', name: 'Koç Holding'),
      lastPrice: 206.00,
      changePct: 0.49,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('ISCTR', name: 'İş Bankası (C)'),
      lastPrice: 13.66,
      changePct: 0.74,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('SAHOL', name: 'Sabancı Holding'),
      lastPrice: 87.30,
      changePct: 0.34,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('EREGL', name: 'Erdemir'),
      lastPrice: 32.52,
      changePct: 0.25,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('SISE', name: 'Şişecam'),
      lastPrice: 35.72,
      changePct: 0.17,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('TCELL', name: 'Turkcell'),
      lastPrice: 97.75,
      changePct: 0.62,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('PGSUS', name: 'Pegasus'),
      lastPrice: 154.40,
      changePct: 0.92,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
    LiveMarketQuote(
      instrument: Instrument.bist('ASTOR', name: 'Astor Enerji'),
      lastPrice: 157.10,
      changePct: 1.16,
      sourceLabel: 'Yahoo Finance (~15 dk)',
      ageMinutes: 15,
      isStale: false,
    ),
  ];

  const shortTerm = ShortTermWeeklyReport(
    crypto: ShortTermMarketSummary(
      market: Market.crypto,
      hasData: true,
      totalSignals: 3,
      closedSignals: 1,
      openSignals: 2,
      totalReturnPct: 5.97,
      winRatePct: 100.0,
      avgR: 2.0,
      bestSignalSummary: 'LINK (Açılış Aralığı Kırılımı (ORB)): +%5,97 (+2,00R)',
      worstSignalSummary: 'LINK (Açılış Aralığı Kırılımı (ORB)): +%5,97 (+2,00R)',
      byStrategy: [
        StrategyBreakdownItem(
          strategyCode: 'orb',
          strategyLabel: 'Açılış Aralığı Kırılımı (ORB)',
          signalCount: 1,
          closedCount: 1,
          winRatePct: 100.0,
          avgR: 2.0,
          totalReturnPct: 5.97,
        ),
      ],
    ),
    bist: ShortTermMarketSummary(
      market: Market.bist,
      hasData: true,
      totalSignals: 3,
      closedSignals: 1,
      openSignals: 2,
      totalReturnPct: 1.36,
      winRatePct: 100.0,
      avgR: 0.5,
      bestSignalSummary: 'AKBNK (MA20 Ortalamasını Geri Kazanım): +%1,36 (+0,50R)',
      worstSignalSummary: 'AKBNK (MA20 Ortalamasını Geri Kazanım): +%1,36 (+0,50R)',
      byStrategy: [
        StrategyBreakdownItem(
          strategyCode: 'reclaim_ma20',
          strategyLabel: 'MA20 Ortalamasını Geri Kazanım',
          signalCount: 1,
          closedCount: 1,
          winRatePct: 100.0,
          avgR: 0.5,
          totalReturnPct: 1.36,
        ),
      ],
    ),
  );

  // Kısıt 2: İlk haftada geçmişten sahte haftalık rapor üretilmez;
  // "Geçen hafta raporu: henüz veri yok" açıkça gösterilir.
  final initialReport = WeeklyReport(
    id: 'report_live_v2',
    weekStart: now.subtract(const Duration(days: 7)),
    weekEnd: now,
    generatedAt: now,
    lastWeekReview: const LastWeekReview.empty(),
    shortTermReport: shortTerm,
    newAllocation: allocation,
  );

  final seedNotifications = [
    LocalNotificationItem(
      id: 1001,
      channel: NotificationChannelType.report,
      title: 'Haftalık Pusula Raporu',
      body: NotificationFormatter.formatWeeklyReportReady(
        hasLastWeek: false,
        newRecommendationsCount: allocation.recommendations.length,
      ),
      createdAt: now.subtract(const Duration(minutes: 15)),
      dedupKey: 'seed_report_1',
    ),
    LocalNotificationItem(
      id: 1002,
      channel: NotificationChannelType.outcome,
      title: 'LINKUSDT Hedef 2 (2R)',
      body: NotificationFormatter.formatTargetHit(shortSymbol: 'LINK', pct: 6.0, rMultiple: 2.0),
      createdAt: now.subtract(const Duration(hours: 6)),
      dedupKey: 'seed_link_t2',
      symbol: 'LINKUSDT',
    ),
    LocalNotificationItem(
      id: 1003,
      channel: NotificationChannelType.signal,
      title: 'THYAO Yeni Kurulum · 20-Bar Zirve Kırılımı',
      body: 'Giriş bölgesi 312,50 – 315,00 TL · Stop 301,25 · 2R Hedef 338,75 (Veri 15 dk gecikmeli · Yahoo)',
      createdAt: now.subtract(const Duration(hours: 2)),
      dedupKey: 'seed_thyao_sig',
      symbol: 'THYAO',
    ),
  ];

  final providers = [
    ProviderHealth('binance_spot', 'Binance Spot (Kripto Birincil)')
      ..lastSuccess = now.subtract(const Duration(seconds: 40))
      ..successCount = 10,
    ProviderHealth('yahoo_finance', 'Yahoo Finance .IS / -USD (~15 dk gecikmeli)')
      ..lastSuccess = now.subtract(const Duration(minutes: 2))
      ..successCount = 17,
    ProviderHealth('is_yatirim', 'İş Yatırım HisseTekil (BIST Günlük Yedek)')
      ..lastSuccess = now.subtract(const Duration(minutes: 15))
      ..successCount = 3,
  ];

  final schedule = BackgroundScheduleSnapshot(
    periodicIntervalMinutes: 15,
    nextSundayReportUtc: BackgroundScheduler.nextSundayReportUtc(now),
    nextBistOpenUtc: const BistCalendar().nextOpen(now),
    nextBistCloseUtc: BackgroundScheduler().nextBistCloseUtc(now),
    liveMonitorActive: settings.liveMonitorEnabled,
    batteryOptimizationIgnored: false,
  );

  final baseVer = StrategyVersionRecord.baseline(createdAt: now);
  final seedProposal = StrategyOptimizationProposal(
    currentVersion: baseVer,
    statsByStrategy: {
      for (final s in SetupType.values)
        s: StrategyPerformanceStats(
          strategy: s,
          closedCount: s == SetupType.orb || s == SetupType.reclaimMa20 ? 1 : 0,
          winCount: s == SetupType.orb || s == SetupType.reclaimMa20 ? 1 : 0,
          winRate: s == SetupType.orb || s == SetupType.reclaimMa20 ? 1.0 : 0.0,
          avgR: s == SetupType.orb ? 2.0 : (s == SetupType.reclaimMa20 ? 0.5 : 0.0),
          wilson95Low: s == SetupType.orb || s == SetupType.reclaimMa20 ? 0.207 : 0.0,
          wilson95High: 1.0,
          observationNoteTr:
              '${s.label}: Yetersiz örneklem (${s == SetupType.orb || s == SetupType.reclaimMa20 ? 1 : 0}/30 kapanmış sinyal). '
              'Aşırı uyum yasağı gereği parametre değiştirilmez; yalnızca gözlem (Wilson %95 GA).',
        ),
    },
    statsByRegime: const {},
    canModifyParameters: false,
    proposedVersion: null,
    summaryReportTr:
        'Hiçbir strateji henüz 30 kapanmış sinyal eşiğine ulaşmadı. Aşırı uyum (overfitting) yasağı gereği tüm parametreler v$kStrategyVersion sürümünde korundu.',
  );

  return PusulaAppState(
    settings: settings,
    currentReport: initialReport,
    archivedReports: [initialReport],
    performanceCurve: const [],
    activeSignals: activeSigs,
    allSignals: allSigs,
    cryptoQuotes: initialCryptoQuotes,
    bistQuotes: initialBistQuotes,
    recentNotifications: seedNotifications,
    providerHealthList: providers,
    scheduleSnapshot: schedule,
    optimizationProposal: seedProposal,
    isLoading: false,
    lastRefreshedAt: now,
    isDemo: true,
    statusMessage: 'Örnek veri gösteriliyor.',
    toastMessage: 'Portföy güncel',
    toastVisible: true,
    toastPositive: true,
  );
}
