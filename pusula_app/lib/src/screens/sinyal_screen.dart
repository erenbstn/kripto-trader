import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pusula_core/pusula_core.dart';

import '../state/pusula_controller.dart';
import '../theme/gunduz_theme.dart';
import '../widgets/common.dart';
import '../widgets/signal_card.dart';
import 'oneri_screen.dart' show RejectedCandidatesCard;

enum _StatusFilter { all, open, closed }

/// Sekme 3 — Sinyal.
///
/// Kısa vade haftalık karnesi (kripto ve BIST ayrı), elenen adaylar ve tüm sinyal günlüğü.
class SinyalScreen extends ConsumerStatefulWidget {
  const SinyalScreen({super.key});

  @override
  ConsumerState<SinyalScreen> createState() => _SinyalScreenState();
}

class _SinyalScreenState extends ConsumerState<SinyalScreen> {
  Market? _market;
  _StatusFilter _status = _StatusFilter.all;
  InvestmentHorizon? _horizonFilter;

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(pusulaControllerProvider);
    final controller = ref.read(pusulaControllerProvider.notifier);
    final query = ref.watch(searchQueryProvider).trim().toLowerCase();
    final shortTerm = state.currentReport.shortTermReport;
    final scan = state.lastScan;
    final misses = scan == null ? const <ScanCandidate>[] : [for (final c in scan.nearMisses) if (!c.weekly) c];
    final alloc = state.currentReport.newAllocation;
    final breakdown = HorizonBudgetBreakdown.compute(
      totalBudget: state.settings.budgetAmount,
      allocation: alloc,
      activeDailySignals: state.effectiveShortTermSignals,
    );
    final recAllocBySymbol = <String, double>{
      for (final r in alloc.recommendations)
        r.instrument.symbol: state.settings.budgetAmount * r.weightPct / 100.0,
    };

    double? allocFor(SignalRecord sig) {
      if (!sig.isActive) return null;
      if (classifyHorizon(sig) == InvestmentHorizon.daily) {
        return breakdown.dailyPerSignalTry > 0 ? breakdown.dailyPerSignalTry : null;
      }
      final recTry = recAllocBySymbol[sig.instrument.symbol];
      return (recTry != null && recTry > 0) ? recTry : null;
    }

    final signals = [
      for (final s in state.allSignals)
        if ((_market == null || s.instrument.market == _market) &&
            (_status == _StatusFilter.all ||
                (_status == _StatusFilter.open && s.isActive) ||
                (_status == _StatusFilter.closed && s.isClosed)) &&
            (_horizonFilter == null || classifyHorizon(s) == _horizonFilter) &&
            (!state.settings.isUserSelectedMode || state.settings.favoriteSymbols.contains(s.instrument.symbol)) &&
            (query.isEmpty ||
                s.instrument.symbol.toLowerCase().contains(query) ||
                s.instrument.short.toLowerCase().contains(query) ||
                s.instrument.name.toLowerCase().contains(query)))
          s,
    ];

    final hasFilter = _market != null || _status != _StatusFilter.all || _horizonFilter != null;
    final priceLookup = signals.isEmpty ? const <Instrument, double>{} : state.buildPriceLookup();
    final countLabel = (hasFilter || query.isNotEmpty) && state.allSignals.isNotEmpty
        ? '${signals.length}/${state.allSignals.length} kayıt'
        : '${signals.length} kayıt';
    final searchSuffix = query.isNotEmpty ? ' · Arama: "$query"' : '';

    return PageBody(
      primaryFlex: 5,
      secondaryFlex: 6,
      primary: [
        const DisclaimerBanner(),
        const SectionTitle(
          'Kısa vade haftalık raporu',
          subtitle: 'Son 7 gün · Sadece Spot gerçekleşen sonuçlar',
        ),
        _MarketStatsCard(
          title: 'Kripto Kısa Vade Özeti',
          market: Market.crypto,
          stats: shortTerm.crypto,
        ),
        const Gap(10),
        _MarketStatsCard(
          title: 'Borsa İstanbul Kısa Vade Özeti',
          market: Market.bist,
          stats: shortTerm.bist,
        ),
        if (misses.isNotEmpty) ...[
          const SectionTitle(
            'Elenen kısa vade adayları',
            subtitle: 'Eşik altı · Zorla sinyal yok',
          ),
          RejectedCandidatesCard(candidates: misses),
        ],
      ],
      secondary: [
        SectionTitle(
          'Sinyal günlüğü',
          subtitle: '$countLabel$searchSuffix · Sadece Spot · Günlük kalan limit: ${Fmt.currencyTry(breakdown.dailyLimitTry)}',
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              FilterPillChip(
                key: const Key('sinyal_horizon_all'),
                label: 'Tümü',
                selected: _horizonFilter == null,
                onTap: () => setState(() => _horizonFilter = null),
              ),
              const SizedBox(width: 8),
              FilterPillChip(
                key: const Key('sinyal_horizon_daily'),
                label: 'Günlük',
                selected: _horizonFilter == InvestmentHorizon.daily,
                onTap: () => setState(() => _horizonFilter = InvestmentHorizon.daily),
              ),
              const SizedBox(width: 8),
              FilterPillChip(
                key: const Key('sinyal_horizon_weekly'),
                label: 'Haftalık',
                selected: _horizonFilter == InvestmentHorizon.weekly,
                onTap: () => setState(() => _horizonFilter = InvestmentHorizon.weekly),
              ),
              const SizedBox(width: 8),
              FilterPillChip(
                key: const Key('sinyal_horizon_multiweek'),
                label: 'Birkaç Haftalık',
                selected: _horizonFilter == InvestmentHorizon.multiWeek,
                onTap: () => setState(() => _horizonFilter = InvestmentHorizon.multiWeek),
              ),
              const SizedBox(width: 8),
              FilterPillChip(
                key: const Key('sinyal_horizon_monthly'),
                label: 'Aylık / Uzun Vade',
                selected: _horizonFilter == InvestmentHorizon.monthlyLong,
                onTap: () => setState(() => _horizonFilter = InvestmentHorizon.monthlyLong),
              ),
            ],
          ),
        ),
        const Gap(10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<Market?>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment<Market?>(value: null, label: Text('Tümü')),
                  ButtonSegment<Market?>(value: Market.bist, label: Text('BIST (₺)')),
                  ButtonSegment<Market?>(value: Market.crypto, label: Text('Kripto (\$)')),
                ],
                selected: {_market},
                onSelectionChanged: (sel) => setState(() => _market = sel.first),
              ),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<_StatusFilter>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: _StatusFilter.all, label: Text('Hepsi')),
                  ButtonSegment(value: _StatusFilter.open, label: Text('Açık')),
                  ButtonSegment(value: _StatusFilter.closed, label: Text('Kapanan')),
                ],
                selected: {_status},
                onSelectionChanged: (sel) => setState(() => _status = sel.first),
              ),
            ),
            if (hasFilter)
              ActionChip(
                key: const Key('btn_sinyal_reset_filters'),
                avatar: const Icon(Icons.restart_alt, size: 16),
                label: const Text('Filtreleri Sıfırla'),
                onPressed: () => setState(() {
                  _market = null;
                  _status = _StatusFilter.all;
                  _horizonFilter = null;
                }),
              ),
          ],
        ),
        const Gap(12),
        if (signals.isEmpty)
          _buildEmptySignals(
            state: state,
            controller: controller,
            query: query,
            hasFilter: hasFilter,
            scan: scan,
          )
        else
          for (final sig in signals) ...[
            SignalCard(
              signal: sig,
              currentPrice: priceLookup[sig.instrument],
              allocatedTry: allocFor(sig),
              usdTryRate: state.settings.usdTryRate,
            ),
            const Gap(10),
          ],
      ],
    );
  }

  Widget _buildEmptySignals({
    required PusulaAppState state,
    required PusulaController controller,
    required String query,
    required bool hasFilter,
    required ScanOutcome? scan,
  }) {
    if (query.isNotEmpty) {
      return EmptyNote(
        icon: Icons.search_off_rounded,
        title: '"$query" için eşleşen sinyal yok',
        body: state.allSignals.isNotEmpty
            ? 'Arama sorgusunu veya aktif filtreleri temizleyerek sinyal günlüğünü görebilirsiniz.'
            : 'Günlükte bu aramayla eşleşen sinyal bulunmuyor.',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('btn_sinyal_clear_search'),
              onPressed: () => ref.read(searchQueryProvider.notifier).state = '',
              icon: const Icon(Icons.clear, size: 16),
              label: const Text('Aramayı Temizle'),
            ),
            if (hasFilter)
              FilledButton.tonalIcon(
                key: const Key('btn_sinyal_empty_reset_filters'),
                onPressed: () => setState(() {
                  _market = null;
                  _status = _StatusFilter.all;
                  _horizonFilter = null;
                }),
                icon: const Icon(Icons.restart_alt, size: 16),
                label: const Text('Filtreleri Sıfırla'),
              ),
          ],
        ),
      );
    }

    if (hasFilter && state.allSignals.isNotEmpty) {
      return EmptyNote(
        icon: Icons.filter_alt_off_outlined,
        title: 'Bu süzgeçte kayıt yok',
        body: 'Günlükte ${state.allSignals.length} kayıt var, ancak seçili piyasa, durum veya vade filtresiyle eşleşen olmadı.',
        action: FilledButton.tonalIcon(
          key: const Key('btn_sinyal_empty_reset_filters'),
          onPressed: () => setState(() {
            _market = null;
            _status = _StatusFilter.all;
            _horizonFilter = null;
          }),
          icon: const Icon(Icons.restart_alt, size: 16),
          label: const Text('Filtreleri Sıfırla'),
        ),
      );
    }

    if (state.settings.isUserSelectedMode && state.allSignals.isNotEmpty) {
      return EmptyNote(
        icon: Icons.star_outline_rounded,
        title: 'Seçili favorilerde sinyal yok',
        body: 'Kendim Seçeyim modu aktif (${state.settings.favoriteSymbols.length} favori). Tüm evrendeki sinyalleri görmek için Otomatik Seçsin moduna geçebilirsiniz.',
        action: FilledButton.tonalIcon(
          onPressed: () => controller.setPortfolioSelectionMode(userSelected: false),
          icon: const Icon(Icons.auto_awesome, size: 16),
          label: const Text('Otomatik Seçsin'),
        ),
      );
    }

    if (scan != null && scan.noData && state.allSignals.isEmpty) {
      return EmptyNote(
        icon: Icons.cloud_off_outlined,
        title: 'Piyasa verisi alınamadı',
        body: 'Veri kaynaklarına erişilemediği için sinyal taraması tamamlanamadı.',
        action: FilledButton.tonalIcon(
          onPressed: state.isLoading ? null : () => controller.refreshLiveMarketData(forceRefresh: true),
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(state.isLoading ? 'Taranıyor…' : 'Tekrar Tara'),
        ),
      );
    }

    if (scan == null && !state.isDemo && state.allSignals.isEmpty) {
      return EmptyNote(
        icon: Icons.travel_explore,
        title: state.isLoading ? 'Piyasa taranıyor…' : 'Tarama bekleniyor',
        body: state.isLoading
            ? 'Kapanmış mumlar taranıyor, onaylanan spot sinyaller burada görünecek.'
            : 'İlk piyasa taraması tamamlandığında onaylanan spot sinyaller burada listelenir.',
        action: state.isLoading
            ? null
            : FilledButton.tonalIcon(
                onPressed: () => controller.refreshLiveMarketData(forceRefresh: true),
                icon: const Icon(Icons.radar, size: 16),
                label: const Text('Şimdi Tara'),
              ),
      );
    }

    return const EmptyNote(
      icon: Icons.savings_outlined,
      title: 'Fırsat yoksa nakitte kal',
      body: 'Onaylı spot kurulumu henüz oluşmadı. Zorla sinyal üretilmez.',
    );
  }
}

class _MarketStatsCard extends StatelessWidget {
  const _MarketStatsCard({
    required this.title,
    required this.market,
    required this.stats,
  });

  final String title;
  final Market market;
  final ShortTermMarketSummary stats;

  @override
  Widget build(BuildContext context) {
    final p = PusulaPalette.of(context);
    final accent = MarketTag.colorOf(context, market);
    final hasClosed = stats.closedSignals > 0;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 6,
                  height: 20,
                  decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(3)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                  ),
                ),
                if (hasClosed) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: SignedMetricChip(value: stats.totalReturnPct, suffix: '', prefix: '%', decimals: 2),
                  ),
                ],
              ],
            ),
            const Gap(12),
            if (!stats.hasData)
              Text(
                'Son 7 günde bu piyasada kısa vade sinyali üretilmedi.',
                style: TextStyle(fontSize: 12.5, color: p.textDim),
              )
            else ...[
              Row(
                children: [
                  Expanded(child: StatTile(label: 'Sinyal', value: '${stats.totalSignals}', hint: '${stats.openSignals} açık')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(
                      label: 'İsabet',
                      value: hasClosed ? Fmt.pct(stats.winRatePct, decimals: 0) : '—',
                      hint: '${stats.closedSignals} kapanan',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: StatTile(
                      label: 'Ortalama R',
                      value: hasClosed ? Fmt.r(stats.avgR) : '—',
                      valueColor: !hasClosed ? null : (stats.avgR > 0 ? p.profit : (stats.avgR < 0 ? p.loss : null)),
                    ),
                  ),
                ],
              ),
              if (stats.closedSignals > 0 && stats.closedSignals < 30) ...[
                const Gap(8),
                Text(
                  'Küçük örneklem (${stats.closedSignals} sinyal) · Düşük istatistiksel güven.',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: p.textDim,
                    height: 1.35,
                    fontFeatures: GunduzTheme.tabularFigures,
                  ),
                ),
              ],
              if (stats.byStrategy.isNotEmpty) ...[
                const Gap(10),
                for (final b in stats.byStrategy)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(b.strategyLabel, style: TextStyle(fontSize: 12, color: p.textDim)),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            '${b.signalCount} sinyal'
                            '${b.closedCount > 0 ? ' · ${Fmt.r(b.avgR)}' : ''}',
                            textAlign: TextAlign.right,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              fontFeatures: GunduzTheme.tabularFigures,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
