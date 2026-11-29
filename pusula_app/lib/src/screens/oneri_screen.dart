import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pusula_core/pusula_core.dart';

import '../state/pusula_controller.dart';
import '../theme/gunduz_theme.dart';
import '../widgets/common.dart';
import '../widgets/recommendation_card.dart';
import '../widgets/signal_card.dart';

/// Sekme 2 — Öneri + Geçmiş (Sadece Spot · Vade & Kalan Limit Planı).
class OneriScreen extends ConsumerStatefulWidget {
  const OneriScreen({super.key});

  @override
  ConsumerState<OneriScreen> createState() => _OneriScreenState();
}

class _OneriScreenState extends ConsumerState<OneriScreen> {
  bool _showHistoryTab = false;
  Market? _marketFilter;
  InvestmentHorizon? _horizonFilter;

  Future<void> _openBudgetDialog(BuildContext context, PusulaController controller, double currentBudget) =>
      showDialog<void>(
        context: context,
        builder: (_) => _OneriBudgetDialog(
          initialBudget: currentBudget,
          onApply: controller.updateBudget,
        ),
      );

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(pusulaControllerProvider);
    final controller = ref.read(pusulaControllerProvider.notifier);
    final tabs = _TabSwitch(
      showHistory: _showHistoryTab,
      onChanged: (v) => setState(() => _showHistoryTab = v),
    );

    final header = <Widget>[const DisclaimerBanner(), const Gap(12), tabs];

    if (_showHistoryTab) {
      return PageBody(
        primary: [...header, const Gap(14), _PerformanceCard(state: state)],
        secondary: [
          const SectionTitle('Haftalık rapor arşivi'),
          ..._archive(context, state),
        ],
      );
    }

    return PageBody(
      primaryFlex: 4,
      secondaryFlex: 7,
      primary: [...header, const Gap(14), _LastWeekCard(review: state.currentReport.lastWeekReview)],
      secondary: _recommendations(context, state, controller),
    );
  }

  List<Widget> _recommendations(BuildContext context, PusulaAppState state, PusulaController controller) {
    final alloc = state.currentReport.newAllocation;
    final query = ref.watch(searchQueryProvider).trim().toLowerCase();
    bool matches(Instrument ins) =>
        query.isEmpty ||
        ins.symbol.toLowerCase().contains(query) ||
        ins.short.toLowerCase().contains(query) ||
        ins.name.toLowerCase().contains(query);

    final shortTermSignals = state.effectiveShortTermSignals;
    final dailySignals = [
      for (final s in shortTermSignals)
        if (classifyHorizon(s) == InvestmentHorizon.daily &&
            (_marketFilter == null || s.instrument.market == _marketFilter) &&
            matches(s.instrument))
          s,
    ];
    final breakdown = HorizonBudgetBreakdown.compute(
      totalBudget: state.settings.budgetAmount,
      allocation: alloc,
      activeDailySignals: shortTermSignals,
    );

    final recs = <WeeklyRecommendation>[
      if (_marketFilter == null || _marketFilter == Market.bist)
        for (final r in alloc.bistRecommendations)
          if (matches(r.instrument) &&
              (_horizonFilter == null || classifyHorizon(r.signal) == _horizonFilter))
            r,
      if (_marketFilter == null || _marketFilter == Market.crypto)
        for (final r in alloc.cryptoRecommendations)
          if (matches(r.instrument) &&
              (_horizonFilter == null || classifyHorizon(r.signal) == _horizonFilter))
            r,
    ];
    final showDaily = _horizonFilter == null || _horizonFilter == InvestmentHorizon.daily;
    final scan = state.lastScan;
    final weeklyMisses = scan == null ? const <ScanCandidate>[] : [for (final c in scan.nearMisses) if (c.weekly) c];

    final hasActiveFilters = _horizonFilter != null || _marketFilter != null;
    final hasAnyUnfiltered = alloc.recommendations.isNotEmpty || breakdown.dailySignalsCount > 0;
    final priceLookup = (recs.isEmpty && (!showDaily || dailySignals.isEmpty))
        ? const <Instrument, double>{}
        : state.buildPriceLookup();

    return [
      SectionTitle(
        '2. Bu Haftanın Yeni Önerileri',
        subtitle: query.isNotEmpty
            ? 'Arama: "$query" · Sadece Spot'
            : 'Sadece Spot · Vade planı, alım ₺ ve adet',
      ),
      HorizonBudgetSummaryCard(
        breakdown: breakdown,
        userSelectedMode: state.settings.isUserSelectedMode,
        selectedCount: state.settings.favoriteSymbols.length,
        onModeChanged: (userSel) => controller.setPortfolioSelectionMode(userSelected: userSel),
        onEditBudget: () => _openBudgetDialog(context, controller, state.settings.budgetAmount),
      ),
      const Gap(10),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            FilterPillChip(
              key: const Key('filter_horizon_all'),
              label: 'Tüm Vadeler',
              selected: _horizonFilter == null,
              onTap: () => setState(() => _horizonFilter = null),
            ),
            const SizedBox(width: 8),
            FilterPillChip(
              key: const Key('filter_horizon_daily'),
              label: 'Günlük',
              selected: _horizonFilter == InvestmentHorizon.daily,
              onTap: () => setState(() => _horizonFilter = InvestmentHorizon.daily),
            ),
            const SizedBox(width: 8),
            FilterPillChip(
              key: const Key('filter_horizon_weekly'),
              label: 'Haftalık',
              selected: _horizonFilter == InvestmentHorizon.weekly,
              onTap: () => setState(() => _horizonFilter = InvestmentHorizon.weekly),
            ),
            const SizedBox(width: 8),
            FilterPillChip(
              key: const Key('filter_horizon_multiweek'),
              label: 'Birkaç Haftalık',
              selected: _horizonFilter == InvestmentHorizon.multiWeek,
              onTap: () => setState(() => _horizonFilter = InvestmentHorizon.multiWeek),
            ),
            const SizedBox(width: 8),
            FilterPillChip(
              key: const Key('filter_horizon_monthly'),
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
              selected: {_marketFilter},
              onSelectionChanged: (sel) => setState(() => _marketFilter = sel.first),
            ),
          ),
          if (hasActiveFilters)
            ActionChip(
              key: const Key('btn_oneri_reset_filters'),
              avatar: const Icon(Icons.restart_alt, size: 16),
              label: const Text('Filtreleri Sıfırla'),
              onPressed: () => setState(() {
                _horizonFilter = null;
                _marketFilter = null;
              }),
            ),
        ],
      ),
      const Gap(12),
      if (recs.isEmpty && (!showDaily || dailySignals.isEmpty))
        _buildEmptyRecommendations(
          state: state,
          controller: controller,
          query: query,
          hasActiveFilters: hasActiveFilters,
          hasAnyUnfiltered: hasAnyUnfiltered,
          scan: scan,
        )
      else ...[
        if (recs.isNotEmpty)
          LayoutBuilder(
            builder: (context, c) {
              final twoCol = c.maxWidth >= 720 && recs.length > 1;
              final w = twoCol ? (c.maxWidth - 14) / 2 : c.maxWidth;
              return Wrap(
                spacing: 14,
                runSpacing: 12,
                children: [
                  for (final rec in recs)
                    SizedBox(
                      width: w,
                      child: RecommendationDetailCard(
                        recommendation: rec,
                        budgetAmount: state.settings.budgetAmount,
                        usdTryRate: state.settings.usdTryRate,
                        currentPrice: priceLookup[rec.instrument],
                      ),
                    ),
                ],
              );
            },
          ),
        if (showDaily && dailySignals.isNotEmpty) ...[
          SectionTitle(
            'Günlük Al-Sat · Kalan Limit (${dailySignals.length})',
            subtitle: 'Günlük limit: ${Fmt.currencyTry(breakdown.dailyLimitTry)} · İşlem başı ~${Fmt.currencyTry(breakdown.dailyPerSignalTry)}',
          ),
          for (final sig in dailySignals) ...[
            SignalCard(
              signal: sig,
              currentPrice: priceLookup[sig.instrument],
              allocatedTry: breakdown.dailyPerSignalTry,
              usdTryRate: state.settings.usdTryRate,
            ),
            const Gap(10),
          ],
        ],
      ],
      if (weeklyMisses.isNotEmpty) ...[
        const SectionTitle('Elenen adaylar'),
        Card(
          child: Column(
            children: [
              for (final (i, c) in weeklyMisses.take(8).indexed) ...[
                if (i > 0) const Divider(),
                _CandidateRow(candidate: c),
              ],
            ],
          ),
        ),
      ],
    ];
  }

  Widget _buildEmptyRecommendations({
    required PusulaAppState state,
    required PusulaController controller,
    required String query,
    required bool hasActiveFilters,
    required bool hasAnyUnfiltered,
    required ScanOutcome? scan,
  }) {
    if (query.isNotEmpty) {
      return EmptyNote(
        icon: Icons.search_off_rounded,
        title: '"$query" için eşleşen öneri yok',
        body: hasAnyUnfiltered
            ? 'Arama sorgusunu veya aktif filtreleri temizleyerek mevcut önerileri görebilirsiniz.'
            : 'Bu aramayla eşleşen spot kurulumu bulunamadı.',
        action: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const Key('btn_oneri_clear_search'),
              onPressed: () => ref.read(searchQueryProvider.notifier).state = '',
              icon: const Icon(Icons.clear, size: 16),
              label: const Text('Aramayı Temizle'),
            ),
            if (hasActiveFilters)
              FilledButton.tonalIcon(
                key: const Key('btn_oneri_empty_reset_filters'),
                onPressed: () => setState(() {
                  _horizonFilter = null;
                  _marketFilter = null;
                }),
                icon: const Icon(Icons.restart_alt, size: 16),
                label: const Text('Filtreleri Sıfırla'),
              ),
          ],
        ),
      );
    }

    if (hasActiveFilters) {
      return EmptyNote(
        icon: Icons.filter_alt_off_outlined,
        title: 'Seçili filtrede öneri yok',
        body: hasAnyUnfiltered
            ? 'Diğer vade veya piyasa seçeneklerinde aktif spot önerileri bulunuyor.'
            : 'Seçili vade ve piyasada eşik üstü spot kurulumu çıkmadı.',
        action: FilledButton.tonalIcon(
          key: const Key('btn_oneri_empty_reset_filters'),
          onPressed: () => setState(() {
            _horizonFilter = null;
            _marketFilter = null;
          }),
          icon: const Icon(Icons.restart_alt, size: 16),
          label: const Text('Filtreleri Sıfırla'),
        ),
      );
    }

    if (scan != null && scan.noData) {
      return EmptyNote(
        icon: Icons.cloud_off_outlined,
        title: 'Piyasa verisi alınamadı',
        body: 'Veri kaynaklarına erişilemediği için fırsat değerlendirmesi yapılamadı.',
        action: FilledButton.tonalIcon(
          onPressed: state.isLoading ? null : () => controller.refreshLiveMarketData(forceRefresh: true),
          icon: const Icon(Icons.refresh, size: 16),
          label: Text(state.isLoading ? 'Taranıyor…' : 'Tekrar Tara'),
        ),
      );
    }

    if (scan == null && !state.isDemo) {
      return EmptyNote(
        icon: Icons.travel_explore,
        title: state.isLoading ? 'Piyasa taranıyor…' : 'Tarama bekleniyor',
        body: state.isLoading
            ? 'Kapanmış mumlarla spot kurulumlar taranıyor…'
            : 'İlk piyasa taraması tamamlandığında onaylanan spot önerileri burada listelenir.',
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
      body: 'Eşik üstü spot kurulumu çıkmadı. Sermayeyi korumak için portföy nakitte tutuluyor.',
    );
  }

  List<Widget> _archive(BuildContext context, PusulaAppState state) {
    final p = PusulaPalette.of(context);
    if (state.archivedReports.isEmpty) {
      return const [
        EmptyNote(
          icon: Icons.inventory_2_outlined,
          title: 'Arşiv boş',
          body: 'Her hafta üretilen rapor burada saklanır.',
        ),
      ];
    }
    return [
      Card(
        child: Column(
          children: [
            for (final (i, rep) in state.archivedReports.indexed) ...[
              if (i > 0) const Divider(),
              ListTile(
                title: Text(
                  '${Fmt.dateTrt(rep.weekStart)} haftası',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                ),
                subtitle: Text(
                  '${rep.newAllocation.bistRecommendations.length} BIST, '
                  '${rep.newAllocation.cryptoRecommendations.length} kripto önerisi · '
                  'nakit ${Fmt.pct(rep.newAllocation.cashWeightPct, decimals: 0)}',
                ),
                trailing: rep.lastWeekReview.hasData
                    ? ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 165),
                        child: SignedMetricChip(
                          value: rep.lastWeekReview.weightedPortfolioReturnPct,
                          suffix: '',
                          prefix: '%',
                        ),
                      )
                    : Text('sonuç yok', style: TextStyle(fontSize: 11.5, color: p.textDim)),
              ),
            ],
          ],
        ),
      ),
    ];
  }
}

/// İki seçenekli sekme anahtarı (Bu hafta / Geçmiş).
class _TabSwitch extends StatelessWidget {
  const _TabSwitch({required this.showHistory, required this.onChanged});

  final bool showHistory;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = PusulaPalette.of(context);

    Widget tab(Key key, String label, IconData icon, bool selected, VoidCallback onTap) => Expanded(
          child: Semantics(
            button: true,
            selected: selected,
            label: label,
            excludeSemantics: true,
            child: InkWell(
              key: key,
              borderRadius: BorderRadius.circular(10),
              onTap: onTap,
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? p.card : Colors.transparent,
                  borderRadius: BorderRadius.circular(10),
                  border: selected ? Border.all(color: p.border) : null,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 16, color: selected ? p.accent : p.textDim),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                          color: selected ? p.accent : p.textDim,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: p.subtle, borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: [
          tab(const Key('tab_oneri_current'), 'Bu Hafta', Icons.event_available_outlined, !showHistory,
              () => onChanged(false)),
          tab(const Key('tab_oneri_history'), 'Geçmiş', Icons.history, showHistory, () => onChanged(true)),
        ],
      ),
    );
  }
}

class _LastWeekCard extends StatelessWidget {
  const _LastWeekCard({required this.review});

  final LastWeekReview review;

  @override
  Widget build(BuildContext context) {
    final p = PusulaPalette.of(context);
    final textScale = (MediaQuery.textScalerOf(context).scale(14) / 14.0).clamp(1.0, 2.5);
    return Card(
      key: const Key('last_week_review_card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CardHeader(icon: Icons.fact_check_outlined, title: '1. Geçen Hafta Önerilerinin Sonucu'),
            const Gap(12),
            if (!review.hasData) ...[
              Text(review.emptyMessage, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
              const Gap(6),
              Text(
                'Sadece ileriye dönük · Gerçekleşen spot haftalık sonuçlar · Backtest yok.',
                style: TextStyle(fontSize: 12, color: p.textDim, height: 1.35),
              ),
            ] else ...[
              Row(
                children: [
                  Expanded(
                    child: StatTile(
                      label: 'Ağırlıklı getiri',
                      value: Fmt.pct(review.weightedPortfolioReturnPct, decimals: 2, signed: true),
                      valueColor: review.weightedPortfolioReturnPct > 0
                          ? p.profit
                          : (review.weightedPortfolioReturnPct < 0 ? p.loss : p.text),
                      hint: review.weightedPortfolioReturnPct > 0
                          ? 'kazanç'
                          : (review.weightedPortfolioReturnPct < 0 ? 'kayıp' : 'başabaş'),
                      big: true,
                    ),
                  ),
                  Expanded(
                    child: StatTile(
                      label: 'İsabet',
                      value: Fmt.pct(review.winRatePct, decimals: 0),
                      hint: '${review.outcomes.length} öneri',
                      big: true,
                    ),
                  ),
                ],
              ),
              const Gap(12),
              for (final o in review.outcomes)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: textScale >= 1.4
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    o.instrument.short,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: SignedMetricChip(value: o.realizedPct, suffix: '', prefix: '%', decimals: 2),
                                ),
                              ],
                            ),
                            if (o.note.isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                o.note,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: p.textDim),
                              ),
                            ],
                          ],
                        )
                      : Row(
                          children: [
                            SizedBox(
                              width: 64 * textScale,
                              child: Text(o.instrument.short, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                            ),
                            Expanded(
                              child: Text(
                                o.note,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11.5, color: p.textDim),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: SignedMetricChip(value: o.realizedPct, suffix: '', prefix: '%', decimals: 2),
                            ),
                          ],
                        ),
                ),
              if (review.lessonsLearned.isNotEmpty) ...[
                const Gap(8),
                const Text('Ne öğrendik', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                const Gap(4),
                for (final l in review.lessonsLearned)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text('• $l', style: TextStyle(fontSize: 12, color: p.textDim, height: 1.35)),
                  ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _PerformanceCard extends StatelessWidget {
  const _PerformanceCard({required this.state});

  final PusulaAppState state;

  @override
  Widget build(BuildContext context) {
    final p = PusulaPalette.of(context);
    final textScale = (MediaQuery.textScalerOf(context).scale(14) / 14.0).clamp(1.0, 2.5);
    final curve = state.performanceCurve;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CardHeader(icon: Icons.show_chart, title: 'İleriye Dönük Performans Eğrisi'),
            const Gap(4),
            Text('100 bazlı bileşik endeks · yalnızca gerçekleşen haftalar', style: TextStyle(fontSize: 12, color: p.textDim)),
            const Gap(12),
            if (curve.isEmpty)
              Text(
                'Tamamlanmış hafta verisi yok · İleriye dönük spot gerçekleşmeleri eklenir.',
                style: TextStyle(fontSize: 12.5, color: p.textDim, height: 1.35),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: StatTile(
                      label: 'Endeks',
                      value: Fmt.number(curve.last.cumulativeIndex),
                      big: true,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: SignedMetricChip(value: curve.last.cumulativeReturnPct, suffix: ' toplam', prefix: '%', decimals: 2),
                  ),
                ],
              ),
              const Gap(10),
              Sparkline(values: [for (final pt in curve) pt.cumulativeIndex]),
              const Gap(10),
              for (final pt in curve.reversed.take(8))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: textScale >= 1.4
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  Fmt.dateTrt(pt.date),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontFeatures: GunduzTheme.tabularFigures,
                                  ),
                                ),
                                Text(
                                  Fmt.number(pt.cumulativeIndex),
                                  style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    fontFeatures: GunduzTheme.tabularFigures,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            SignedMetricChip(value: pt.weeklyReturnPct, suffix: ' hf', prefix: '%', decimals: 2),
                          ],
                        )
                      : Row(
                          children: [
                            Text(
                              Fmt.dateTrt(pt.date),
                              style: const TextStyle(
                                fontSize: 12,
                                fontFeatures: GunduzTheme.tabularFigures,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Align(
                                alignment: Alignment.centerRight,
                                child: SignedMetricChip(value: pt.weeklyReturnPct, suffix: ' hf', prefix: '%', decimals: 2),
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 58 * textScale,
                              child: Text(
                                Fmt.number(pt.cumulativeIndex),
                                textAlign: TextAlign.right,
                                style: const TextStyle(
                                  fontSize: 12.5,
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
        ),
      ),
    );
  }
}

/// Elenen aday satırı: varlık, bulunan kurulum ve reddeden süzgeç.
class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.candidate});

  final ScanCandidate candidate;

  @override
  Widget build(BuildContext context) {
    final p = PusulaPalette.of(context);
    final c = candidate;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              MarketTag(c.instrument.market),
              Text(
                '${c.instrument.short} · ${c.interval.code}',
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
              ),
              Tag(c.stageLabel, color: p.neutral),
            ],
          ),
          const Gap(4),
          if (c.setups.isNotEmpty)
            Text(
              c.setups.map((s) => s.label).join(' + '),
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: p.textDim),
            ),
          Text(c.reason, style: TextStyle(fontSize: 12, color: p.textDim, height: 1.35)),
        ],
      ),
    );
  }
}

/// Sinyal ekranının da kullandığı elenen aday listesi kartı.
class RejectedCandidatesCard extends StatelessWidget {
  const RejectedCandidatesCard({super.key, required this.candidates, this.limit = 8});

  final List<ScanCandidate> candidates;
  final int limit;

  @override
  Widget build(BuildContext context) => Card(
        child: Column(
          children: [
            for (final (i, c) in candidates.take(limit).indexed) ...[
              if (i > 0) const Divider(),
              _CandidateRow(candidate: c),
            ],
          ],
        ),
      );
}

class _OneriBudgetDialog extends StatefulWidget {
  const _OneriBudgetDialog({required this.initialBudget, required this.onApply});

  final double initialBudget;
  final ValueChanged<double> onApply;

  @override
  State<_OneriBudgetDialog> createState() => _OneriBudgetDialogState();
}

class _OneriBudgetDialogState extends State<_OneriBudgetDialog> {
  late final TextEditingController _ctrl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialBudget.round().toString());
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final parsed = parseTryInput(_ctrl.text);
    if (parsed == null || parsed < 1000) {
      setState(() => _errorText = 'En az ₺1.000 geçerli bir tutar girin');
      return;
    }
    widget.onApply(parsed);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Portföy Bütçesi (₺)'),
      content: TextField(
        key: const Key('input_oneri_budget_try'),
        controller: _ctrl,
        keyboardType: TextInputType.number,
        textInputAction: TextInputAction.done,
        onChanged: (_) {
          if (_errorText != null) {
            setState(() => _errorText = null);
          }
        },
        onSubmitted: (_) => _submit(),
        decoration: InputDecoration(
          prefixText: '₺ ',
          hintText: 'Örn. 200000',
          helperText: 'En az ₺1.000 · Sadece Spot',
          errorText: _errorText,
          isDense: true,
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Vazgeç')),
        FilledButton(
          key: const Key('btn_oneri_budget_apply'),
          onPressed: _submit,
          child: const Text('Uygula'),
        ),
      ],
    );
  }
}
