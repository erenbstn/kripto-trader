import 'package:flutter/material.dart';
import 'package:pusula_core/pusula_core.dart';

import '../background/background_scheduler.dart';
import '../notifications/notification_engine.dart';
import '../storage/app_settings.dart';
import '../update/app_updater.dart';
import '../widgets/donut_3d_chart.dart';
import 'live_data.dart';

/// Uygulamanın tüm ekranlarını besleyen birleşik değişmez durum nesnesi.
class PusulaAppState {
  const PusulaAppState({
    required this.settings,
    required this.currentReport,
    required this.archivedReports,
    required this.performanceCurve,
    required this.activeSignals,
    required this.allSignals,
    required this.cryptoQuotes,
    required this.bistQuotes,
    required this.recentNotifications,
    required this.providerHealthList,
    required this.scheduleSnapshot,
    required this.optimizationProposal,
    required this.isLoading,
    this.lastRefreshedAt,
    this.statusMessage,
    this.isDemo = false,
    this.lastScan,
    this.scanProgress,
    this.updateState = const AppUpdateState.idle(),
    this.notificationsEnabled = true,
    this.toastMessage,
    this.toastVisible = false,
    this.toastPositive = true,
  });

  final AppSettings settings;
  final WeeklyReport currentReport;
  final List<WeeklyReport> archivedReports;
  final List<PerformanceCurvePoint> performanceCurve;
  final List<SignalRecord> activeSignals;
  final List<SignalRecord> allSignals;
  final List<LiveMarketQuote> cryptoQuotes;
  final List<LiveMarketQuote> bistQuotes;
  final List<LocalNotificationItem> recentNotifications;
  final List<ProviderHealth> providerHealthList;
  final BackgroundScheduleSnapshot scheduleSnapshot;
  final StrategyOptimizationProposal optimizationProposal;
  final bool isLoading;
  final DateTime? lastRefreshedAt;
  final String? statusMessage;

  /// Ağsız önizleme/test kipi: ekrandaki sinyaller ÖRNEK veridir ve öyle etiketlenir.
  /// Gerçek uygulamada her zaman false olur; hiçbir örnek sinyal gösterilmez.
  final bool isDemo;

  /// Son tarama turunun özeti (kaç varlık tarandı, kaç aday neden elendi).
  final ScanOutcome? lastScan;

  /// Devam eden taramanın ilerlemesi (0–1); tarama yokken null.
  final double? scanProgress;

  /// GitHub Releases üzerinden uygulama içi APK güncelleme durumu.
  final AppUpdateState updateState;

  /// Cihazda yerel bildirim izninin (Android 13+ `POST_NOTIFICATIONS`) açık olup olmadığı.
  final bool notificationsEnabled;

  /// Phantom tarzı üst yüzen durum kapsülü (ör. `✓ Tarama tamamlandı`).
  final String? toastMessage;
  final bool toastVisible;
  final bool toastPositive;

  /// Piyasa rejimleri (son taramadan).
  Map<Market, RegimeReport> get regimes => lastScan?.regimes ?? const {};

  /// Haftalık öneri niteliğindeki açık sinyaller (bütçe ağırlığı alanlar).
  List<SignalRecord> get activeWeeklySignals =>
      [for (final s in activeSignals) if (isDemo || s.isWeeklyProposal) s];

  /// Varlığın bilinen son fiyatı (piyasa şeridinden); yoksa null.
  double? priceOf(Instrument ins) {
    for (final q in ins.market == Market.bist ? bistQuotes : cryptoQuotes) {
      if (q.instrument == ins) return q.lastPrice;
    }
    return null;
  }

  /// Çoklu kart/satır çizimlerinde tekrarlı doğrusal taramayı önlemek için O(1) fiyat haritası kurar.
  Map<Instrument, double> buildPriceLookup() {
    if (bistQuotes.isEmpty && cryptoQuotes.isEmpty) return const {};
    return <Instrument, double>{
      for (final q in bistQuotes) q.instrument: q.lastPrice,
      for (final q in cryptoQuotes) q.instrument: q.lastPrice,
    };
  }

  /// Kısa vade (günlük) niteliğindeki açık sinyaller.
  List<SignalRecord> get activeShortTermSignals =>
      [for (final s in activeSignals) if (!s.isWeeklyProposal) s];

  /// Seçili moda göre (`Otomatik` vs `Kendim Seçeyim`) süzülen aktif sinyaller.
  List<SignalRecord> get effectiveActiveSignals => settings.scanOnlyFavorites
      ? [for (final s in activeSignals) if (settings.isFavorite(s.instrument.symbol)) s]
      : activeSignals;

  /// Seçili moda göre süzülen günlük / kısa vade aktif sinyalleri.
  List<SignalRecord> get effectiveShortTermSignals => [
        for (final s in activeShortTermSignals)
          if (!settings.scanOnlyFavorites || settings.isFavorite(s.instrument.symbol)) s,
      ];

  /// 3D / 2D halka grafik için bütçe dilimlerini üretir.
  List<DonutSliceData> get donutSlices {
    const bistPalette = [
      Color(0xFFAB9FF2),
      Color(0xFF818CF8),
      Color(0xFF6366F1),
      Color(0xFF38BDF8),
    ];
    const cryptoPalette = [
      Color(0xFF26D07C),
      Color(0xFFF7931A),
      Color(0xFFEAB308),
      Color(0xFFFB7185),
    ];

    final alloc = currentReport.newAllocation;
    final slices = <DonutSliceData>[];
    var bIdx = 0;
    for (final rec in alloc.bistRecommendations) {
      slices.add(
        DonutSliceData(
          id: 'bist_${rec.instrument.symbol}',
          label: rec.instrument.symbol,
          categoryLabel: 'BIST',
          weightPct: rec.weightPct,
          color: bistPalette[bIdx % bistPalette.length],
          subtitle: '${rec.signal.strategy.label} · Güven ${rec.confidence.total}/100',
          recommendation: rec,
        ),
      );
      bIdx++;
    }
    var cIdx = 0;
    for (final rec in alloc.cryptoRecommendations) {
      slices.add(
        DonutSliceData(
          id: 'crypto_${rec.instrument.symbol}',
          label: rec.instrument.short,
          categoryLabel: 'Kripto',
          weightPct: rec.weightPct,
          color: cryptoPalette[cIdx % cryptoPalette.length],
          subtitle: '${rec.signal.strategy.label} · Güven ${rec.confidence.total}/100',
          recommendation: rec,
        ),
      );
      cIdx++;
    }

    slices.add(
      DonutSliceData(
        id: 'cash',
        label: 'Nakit',
        categoryLabel: 'Koruma',
        weightPct: alloc.cashWeightPct,
        color: const Color(0xFF8C8A82),
        subtitle: 'Fırsat ve risk tamponu (%${alloc.cashWeightPct.toStringAsFixed(1).replaceAll('.', ',')})',
      ),
    );
    return slices;
  }

  PusulaAppState copyWith({
    AppSettings? settings,
    WeeklyReport? currentReport,
    List<WeeklyReport>? archivedReports,
    List<PerformanceCurvePoint>? performanceCurve,
    List<SignalRecord>? activeSignals,
    List<SignalRecord>? allSignals,
    List<LiveMarketQuote>? cryptoQuotes,
    List<LiveMarketQuote>? bistQuotes,
    List<LocalNotificationItem>? recentNotifications,
    List<ProviderHealth>? providerHealthList,
    BackgroundScheduleSnapshot? scheduleSnapshot,
    StrategyOptimizationProposal? optimizationProposal,
    bool? isLoading,
    DateTime? lastRefreshedAt,
    String? statusMessage,
    bool clearStatusMessage = false,
    ScanOutcome? lastScan,
    double? scanProgress,
    bool clearScanProgress = false,
    AppUpdateState? updateState,
    bool? notificationsEnabled,
    String? toastMessage,
    bool? toastVisible,
    bool? toastPositive,
  }) =>
      PusulaAppState(
        settings: settings ?? this.settings,
        currentReport: currentReport ?? this.currentReport,
        archivedReports: archivedReports ?? this.archivedReports,
        performanceCurve: performanceCurve ?? this.performanceCurve,
        activeSignals: activeSignals ?? this.activeSignals,
        allSignals: allSignals ?? this.allSignals,
        cryptoQuotes: cryptoQuotes ?? this.cryptoQuotes,
        bistQuotes: bistQuotes ?? this.bistQuotes,
        recentNotifications: recentNotifications ?? this.recentNotifications,
        providerHealthList: providerHealthList ?? this.providerHealthList,
        scheduleSnapshot: scheduleSnapshot ?? this.scheduleSnapshot,
        optimizationProposal: optimizationProposal ?? this.optimizationProposal,
        isLoading: isLoading ?? this.isLoading,
        lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
        statusMessage: clearStatusMessage ? null : (statusMessage ?? this.statusMessage),
        isDemo: isDemo,
        lastScan: lastScan ?? this.lastScan,
        scanProgress: clearScanProgress ? null : (scanProgress ?? this.scanProgress),
        updateState: updateState ?? this.updateState,
        notificationsEnabled: notificationsEnabled ?? this.notificationsEnabled,
        toastMessage: toastMessage ?? this.toastMessage,
        toastVisible: toastVisible ?? this.toastVisible,
        toastPositive: toastPositive ?? this.toastPositive,
      );
}
