import 'package:pusula_core/pusula_core.dart';
import 'package:test/test.dart';

SignalRecord _makeClosedSignal({
  required String id,
  required SetupType strategy,
  required MarketRegime regime,
  required double realizedR,
}) {
  final now = DateTime.utc(2026, 4, 15, 12, 0);
  return SignalRecord(
    id: id,
    instrument: const Instrument.crypto('SOLUSDT'),
    interval: BarInterval.h1,
    strategy: strategy,
    allSetups: [strategy],
    strategyVersion: '2.0.0',
    entryZoneLow: 100.0,
    entryZoneHigh: 101.0,
    entryPrice: 100.5,
    initialStop: 98.5,
    currentStop: 98.5,
    target1: 102.5,
    target2: 104.5,
    rewardRisk: 2.0,
    confidence: const ConfidenceBreakdown(
      setupConfluence: 18,
      volumeConfirmation: 10,
      regimeAlignment: 12,
      higherTimeframeAlignment: 12,
      monteCarloScore: 10,
      rewardRiskScore: 10,
      reasons: ['Test'],
    ),
    rationale: 'Sentetik test sinyali',
    invalidationRule: '98,50 altı',
    regime: regime,
    dataSource: 'sentetik',
    dataAgeMs: 1000,
    dataStale: false,
    createdAt: now.subtract(const Duration(hours: 6)),
    expiresAt: now.add(const Duration(hours: 6)),
    status: realizedR > 0 ? SignalStatus.target2 : SignalStatus.stop,
    closedAt: now,
    exitPrice: realizedR > 0 ? 104.5 : 98.5,
    realizedR: realizedR,
    realizedPct: realizedR * 2.0,
  );
}

void main() {
  group('Faz 6 — Kendini Geliştirme, 30 Sinyal Aşırı Uyum Yasağı ve Sürüm Geri Alma', () {
    test('Wilson %95 güven aralığı uç ve orta değerlerde geçerli sınırlar üretir', () {
      final empty = WilsonInterval.compute95(wins: 0, total: 0);
      expect(empty.low, 0.0);
      expect(empty.high, 1.0);

      final zero = WilsonInterval.compute95(wins: 0, total: 10);
      expect(zero.low, closeTo(0.0, 1e-6));
      expect(zero.high, greaterThan(0.20));

      final full = WilsonInterval.compute95(wins: 100, total: 100);
      expect(full.high, 1.0);
      expect(full.low, inInclusiveRange(0.95, 1.0));

      final clamped = WilsonInterval.compute95(wins: 50, total: 30);
      expect(clamped.low, greaterThanOrEqualTo(0.0));
      expect(clamped.high, 1.0);
      expect(clamped.low, lessThanOrEqualTo(clamped.high));

      final half = WilsonInterval.compute95(wins: 15, total: 30);
      expect(half.low, closeTo(0.3315, 0.01));
      expect(half.high, closeTo(0.6685, 0.01));
    });

    test('Kısıt 9: 30 kapanmış sinyalin altında (29 sinyal) hiçbir parametre değiştirilmez, yalnızca gözlem üretilir',
        () async {
      final journal = MemorySignalJournalStore();
      final versionStore = MemoryStrategyVersionStore();
      final optimizer = StrategyOptimizer(
        journalStore: journal,
        versionStore: versionStore,
        clock: () => DateTime.utc(2026, 4, 19, 10, 0),
      );

      // 29 adet zararlı (-1R) kapanmış sinyal ekle (eşik = 30)
      for (var i = 0; i < 29; i++) {
        await journal.save(
          _makeClosedSignal(
            id: 'orb_loss_$i',
            strategy: SetupType.orb,
            regime: MarketRegime.sideways,
            realizedR: -1.0,
          ),
        );
      }

      final proposal = await optimizer.evaluate(autoApplyIfEligible: true);
      expect(proposal.canModifyParameters, isFalse);
      expect(proposal.proposedVersion, isNull);

      final orbStats = proposal.statsByStrategy[SetupType.orb]!;
      expect(orbStats.closedCount, 29);
      expect(orbStats.isEligibleForTuning, isFalse);
      expect(orbStats.observationNoteTr, contains('Yetersiz örneklem (29/30 kapanmış sinyal)'));
      expect(orbStats.observationNoteTr, contains('Wilson %95 GA'));

      final activeVer = await versionStore.active();
      expect(activeVer.version, '2.1.0');
    });

    test('30+ kapanmış sinyalde yeni sürüm (v2.2.0) önerilir/uygulanır ve tek adımla v2.1.0 sürümüne geri alınır',
        () async {
      final journal = MemorySignalJournalStore();
      final versionStore = MemoryStrategyVersionStore();
      final optimizer = StrategyOptimizer(
        journalStore: journal,
        versionStore: versionStore,
        clock: () => DateTime.utc(2026, 4, 19, 10, 0),
      );

      // 32 adet kapanmış sinyal (8 kazanç +2R, 24 kayıp -1R -> ort. -0.25R)
      for (var i = 0; i < 32; i++) {
        await journal.save(
          _makeClosedSignal(
            id: 'orb_32_$i',
            strategy: SetupType.orb,
            regime: i.isEven ? MarketRegime.bull : MarketRegime.sideways,
            realizedR: i < 8 ? 2.0 : -1.0,
          ),
        );
      }

      final proposal = await optimizer.evaluate(autoApplyIfEligible: true);
      expect(proposal.canModifyParameters, isTrue);
      expect(proposal.proposedVersion, isNotNull);
      expect(proposal.proposedVersion!.version, '2.2.0');
      expect(proposal.proposedVersion!.parentVersion, '2.1.0');

      // ORB güven eşiği 55 -> 60 ve hacim eşiği 1.15 -> 1.25 sıkılaştırılmış olmalı
      final newOrbParams = proposal.proposedVersion!.paramsFor(SetupType.orb);
      expect(newOrbParams.minConfidenceScore, 60);
      expect(newOrbParams.minVolumeRatio, closeTo(1.25, 1e-6));

      // Diğer stratejiler (<30 sinyal) değişmemiş olmalı
      final bullFlagParams = proposal.proposedVersion!.paramsFor(SetupType.bullFlag);
      expect(bullFlagParams.minConfidenceScore, 55);

      // Aktif sürüm 2.2.0 oldu
      expect((await versionStore.active()).version, '2.2.0');

      // Tek dokunuşla önceki sürüme (2.1.0) geri alma
      final rolledBack = await versionStore.rollbackToPrevious();
      expect(rolledBack, isNotNull);
      expect(rolledBack!.version, '2.1.0');
      expect((await versionStore.active()).version, '2.1.0');
      expect((await versionStore.active()).paramsFor(SetupType.orb).minConfidenceScore, 55);

      // Taban sürümde tekrar rollbackToPrevious() çağrısı null dönmeli (kendi üzerine/ileriye gitmemeli)
      expect(await versionStore.rollbackToPrevious(), isNull);
    });

    test('NaN realizedR kayıtlarını süzer ve örneklem standart sapması (n-1) hesaplar', () async {
      final journal = MemorySignalJournalStore();
      final versionStore = MemoryStrategyVersionStore();
      final optimizer = StrategyOptimizer(
        journalStore: journal,
        versionStore: versionStore,
        clock: () => DateTime.utc(2026, 4, 19, 10, 0),
      );

      // 2 geçerli (+2R, 0R -> ort=1R, örneklem std=sqrt(2)) + 1 NaN kayıt
      await journal.save(_makeClosedSignal(id: 'v1', strategy: SetupType.orb, regime: MarketRegime.bull, realizedR: 2.0));
      await journal.save(_makeClosedSignal(id: 'v2', strategy: SetupType.orb, regime: MarketRegime.bull, realizedR: 0.0));
      await journal.save(
        _makeClosedSignal(id: 'bad', strategy: SetupType.orb, regime: MarketRegime.bull, realizedR: double.nan),
      );

      final proposal = await optimizer.evaluate();
      final orb = proposal.statsByStrategy[SetupType.orb]!;
      expect(orb.closedCount, 2);
      expect(orb.avgR, closeTo(1.0, 1e-9));
      expect(orb.stdDevR, closeTo(1.41421356, 1e-6));
      expect(orb.avgRStandardError, closeTo(1.0, 1e-6));
    });

    test('MemoryStrategyVersionStore.clear() sürüm geçmişini taban sürüme sıfırlar', () async {
      final store = MemoryStrategyVersionStore();
      await store.applyNewVersion(
        StrategyVersionRecord(
          version: '2.9.0',
          parentVersion: kStrategyVersion,
          createdAt: DateTime.utc(2026, 5, 1),
          rationale: 'Geçici sürüm',
          byStrategy: {for (final s in SetupType.values) s: const StrategyParameters()},
        ),
      );
      expect((await store.active()).version, '2.9.0');

      await store.clear();
      expect((await store.active()).version, kStrategyVersion);
      expect((await store.history()).length, 1);
    });
  });
}

