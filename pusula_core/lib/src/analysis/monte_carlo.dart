import 'dart:math' as math;
import 'dart:typed_data';

import '../model/candle.dart';
import 'exit_plan.dart';

class MonteCarloException implements Exception {
  const MonteCarloException(this.message);
  final String message;

  @override
  String toString() => 'MonteCarloException: $message';
}

/// Tek bir mumun önceki kapanışa göre oran dörtlüsü.
class BarRatio {
  const BarRatio({
    required this.openRatio,
    required this.highRatio,
    required this.lowRatio,
    required this.closeRatio,
  });

  final double openRatio;
  final double highRatio;
  final double lowRatio;
  final double closeRatio;
}

/// Blok önyüklemeli (block bootstrap) Monte Carlo süzgeci sonucu.
///
/// Not: `replay_historical_sessions` proje kısıtı gereği (Kısıt 2 & 3, K7) taşınmamıştır.
class MonteCarloResult {
  const MonteCarloResult({
    required this.replays,
    required this.seed,
    required this.blockSize,
    required this.barsSimulated,
    required this.pTarget,
    required this.pTarget1,
    required this.pStop,
    required this.pNeither,
    required this.pGreen,
    required this.avgR,
    required this.avgRConfidenceLow,
    required this.avgRConfidenceHigh,
    required this.winShareOfDecided,
    required this.breakevenShareNeeded,
    required this.p5Close,
    required this.medianClose,
    required this.p95Close,
    required this.approved,
    required this.verdict,
  });

  final int replays;
  final int seed;
  final int blockSize;
  final int barsSimulated;

  /// Ana hedefe (target2) stop'tan önce ulaşma olasılığı (0–1).
  final double pTarget;

  /// En az 1. hedefe (1R) ulaşma olasılığı (0–1).
  final double pTarget1;

  /// Stop seviyesine değme olasılığı (aynı mumda ikisi de görülürse muhafazakâr olarak stop sayılır).
  final double pStop;

  /// Süre sonunda ne stop ne ana hedefe ulaşmış olma olasılığı.
  final double pNeither;

  /// İşlemin kârda kapanma olasılığı.
  final double pGreen;

  /// Senaryoların ortalama R getirisi.
  final double avgR;

  /// Ortalama R için %95 güven aralığı alt sınırı.
  final double avgRConfidenceLow;

  /// Ortalama R için %95 güven aralığı üst sınırı.
  final double avgRConfidenceHigh;

  final double winShareOfDecided;
  final double breakevenShareNeeded;
  final double p5Close;
  final double medianClose;
  final double p95Close;
  final bool approved;
  final String verdict;

  Map<String, Object?> toJson() => {
        'replays': replays,
        'seed': seed,
        'blockSize': blockSize,
        'barsSimulated': barsSimulated,
        'pTarget': pTarget,
        'pTarget1': pTarget1,
        'pStop': pStop,
        'pNeither': pNeither,
        'pGreen': pGreen,
        'avgR': avgR,
        'avgRConfidenceLow': avgRConfidenceLow,
        'avgRConfidenceHigh': avgRConfidenceHigh,
        'winShareOfDecided': winShareOfDecided,
        'breakevenShareNeeded': breakevenShareNeeded,
        'p5Close': p5Close,
        'medianClose': medianClose,
        'p95Close': p95Close,
        'approved': approved,
        'verdict': verdict,
      };
}

/// Blok önyükleme (block bootstrap) tabanlı Monte Carlo simülatörü.
///
/// Python referansındaki `i % seans` dilimlemesi yerine ardışık mum blokları örneklenir (R4).
/// Böylece oynaklık kümelenmesi korunur ve sahte saat dilimi varsayımı ortadan kalkar.
class MonteCarloSimulator {
  const MonteCarloSimulator({
    this.replays = 2500,
    this.blockSize = 4,
    this.seed = 19,
    this.minAvgR = 0.05,
    this.minHistoryBars = 50,
  });

  final int replays;
  final int blockSize;
  final int seed;
  final double minAvgR;
  final int minHistoryBars;

  static const double _coinFlipThreshold = 0.04;
  static const double _strongThreshold = 0.14;
  static const double _z95 = 1.959963984540054;

  static double _roundFinite(double value, int decimals, {double fallback = 0.0}) {
    final safe = value.isFinite ? value : fallback;
    return double.parse(safe.toStringAsFixed(decimals));
  }

  /// Sıralı dizide doğrusal interpolasyonlu yüzdelik dilim (Hyndman & Fan Tip 7).
  static double _percentile(List<double> sorted, double q) {
    if (sorted.isEmpty) return 0.0;
    final clampedQ = q.clamp(0.0, 1.0);
    final pos = clampedQ * (sorted.length - 1);
    final lo = pos.floor();
    final hi = pos.ceil();
    if (lo == hi) return sorted[lo];
    final frac = pos - lo;
    return sorted[lo] + (sorted[hi] - sorted[lo]) * frac;
  }

  /// Geçmiş kapanmış mumlardan (son giriş mumu hariç) ardışık oran dizisi üretir.
  List<BarRatio> buildRatioSeries(List<Candle> closedBars) {
    if (blockSize < 1) {
      throw const MonteCarloException('Blok boyutu en az 1 olmalı');
    }
    if (closedBars.length < minHistoryBars) {
      throw MonteCarloException(
        'Monte Carlo için en az $minHistoryBars kapanmış mum gerekli (mevcut: ${closedBars.length})',
      );
    }
    final histEnd = closedBars.length - 1;
    final ratios = <BarRatio>[];
    for (var i = 1; i < histEnd; i++) {
      final pc = closedBars[i - 1].close;
      final b = closedBars[i];
      if (!pc.isFinite ||
          pc <= 0 ||
          !b.open.isFinite ||
          !b.high.isFinite ||
          !b.low.isFinite ||
          !b.close.isFinite ||
          b.open <= 0 ||
          b.high <= 0 ||
          b.low <= 0 ||
          b.close <= 0 ||
          b.high < b.low) {
        continue;
      }
      ratios.add(BarRatio(
        openRatio: b.open / pc,
        highRatio: b.high / pc,
        lowRatio: b.low / pc,
        closeRatio: b.close / pc,
      ));
    }
    if (ratios.length < blockSize + 2) {
      throw const MonteCarloException('Yeterli geçerli mum oranı üretilemedi');
    }
    return ratios;
  }

  /// Çıkış planını blok önyükleme ile [replays] kez simüle eder.
  MonteCarloResult simulate(
    ExitPlan plan,
    List<Candle> closedBars, {
    int? overrideSeed,
    int? overrideReplays,
  }) {
    final nReplays = overrideReplays ?? replays;
    if (nReplays <= 0) {
      throw const MonteCarloException('Simülasyon tekrar sayısı (replays) pozitif olmalı');
    }
    final barsToReplay = plan.maxHoldBars;
    if (barsToReplay <= 0) {
      throw const MonteCarloException('Simüle edilecek mum sayısı pozitif olmalı');
    }
    if (blockSize < 1) {
      throw const MonteCarloException('Blok boyutu en az 1 olmalı');
    }
    if (closedBars.length < minHistoryBars) {
      throw MonteCarloException(
        'Monte Carlo için en az $minHistoryBars kapanmış mum gerekli (mevcut: ${closedBars.length})',
      );
    }

    final histEnd = closedBars.length - 1;
    final hiRatios = Float64List(histEnd);
    final loRatios = Float64List(histEnd);
    final clRatios = Float64List(histEnd);
    var ratioCount = 0;
    for (var i = 1; i < histEnd; i++) {
      final pc = closedBars[i - 1].close;
      final b = closedBars[i];
      if (!pc.isFinite ||
          pc <= 0 ||
          !b.open.isFinite ||
          !b.high.isFinite ||
          !b.low.isFinite ||
          !b.close.isFinite ||
          b.open <= 0 ||
          b.high <= 0 ||
          b.low <= 0 ||
          b.close <= 0 ||
          b.high < b.low) {
        continue;
      }
      hiRatios[ratioCount] = b.high / pc;
      loRatios[ratioCount] = b.low / pc;
      clRatios[ratioCount] = b.close / pc;
      ratioCount++;
    }
    if (ratioCount < blockSize + 2) {
      throw const MonteCarloException('Yeterli geçerli mum oranı üretilemedi');
    }

    final entry = plan.entryPrice;
    final stop = plan.stop;
    final target1 = plan.target1;
    final target2 = plan.target2;
    final risk = entry - stop;
    if (!entry.isFinite ||
        !stop.isFinite ||
        !target1.isFinite ||
        !target2.isFinite ||
        entry <= 0 ||
        stop <= 0 ||
        risk <= 0) {
      throw const MonteCarloException('Risk sıfır veya negatif olamaz');
    }
    if (target2 <= entry || target1 <= entry || target2 < target1) {
      throw const MonteCarloException('Hedef fiyatı giriş fiyatının üzerinde olmalı');
    }

    final rTarget2 = (target2 - entry) / risk;
    final usedSeed = overrideSeed ?? seed;
    final effBlock = math.max(1, math.min(blockSize, ratioCount));
    final maxStartIdx = ratioCount - effBlock;

    final rng = math.Random(usedSeed);

    var cntTarget = 0;
    var cntTarget1 = 0;
    var cntStop = 0;
    var cntNeither = 0;
    var cntGreen = 0;

    final rValues = Float64List(nReplays);
    final closes = Float64List(nReplays);

    for (var n = 0; n < nReplays; n++) {
      var p = entry;
      // 0 = none, 1 = target, 2 = stop
      var outcome = 0;
      var hitT1 = false;
      var step = 0;

      while (step < barsToReplay) {
        final startIdx = maxStartIdx > 0 ? rng.nextInt(maxStartIdx + 1) : 0;
        for (var j = 0; j < effBlock && step < barsToReplay; j++, step++) {
          final idx = startIdx + j;
          final hi = p * hiRatios[idx];
          final lo = p * loRatios[idx];
          final cl = p * clRatios[idx];

          if (outcome == 0) {
            // Muhafazakâr kural: aynı mumda hem stop hem hedef görülürse STOP sayılır!
            if (lo <= stop) {
              outcome = 2;
            } else {
              if (hi >= target1) hitT1 = true;
              if (hi >= target2) {
                outcome = 1;
              }
            }
          }
          p = cl.isFinite && cl > 0 ? cl : p;
        }
      }

      if (hitT1) cntTarget1++;
      closes[n] = p;

      if (outcome == 1) {
        cntTarget++;
        cntGreen++;
        rValues[n] = rTarget2;
      } else if (outcome == 2) {
        cntStop++;
        rValues[n] = -1.0;
      } else {
        cntNeither++;
        if (p > entry) cntGreen++;
        final rEnd = (p - entry) / risk;
        rValues[n] = rEnd.isFinite ? rEnd : 0.0;
      }
    }

    final pTarget = (cntTarget / nReplays).clamp(0.0, 1.0);
    final pTarget1 = (cntTarget1 / nReplays).clamp(0.0, 1.0);
    final pStop = (cntStop / nReplays).clamp(0.0, 1.0);
    final pNeither = (cntNeither / nReplays).clamp(0.0, 1.0);
    final pGreen = (cntGreen / nReplays).clamp(0.0, 1.0);

    var sumR = 0.0;
    for (final rv in rValues) {
      sumR += rv;
    }
    final avgR = sumR / nReplays;

    var sqDiff = 0.0;
    for (final rv in rValues) {
      final d = rv - avgR;
      sqDiff += d * d;
    }
    final stdR = nReplays > 1 ? math.sqrt(sqDiff / (nReplays - 1)) : 0.0;
    final halfWidth = nReplays > 1 ? _z95 * (stdR / math.sqrt(nReplays)) : 0.0;
    final ciLow = avgR - halfWidth;
    final ciHigh = avgR + halfWidth;

    closes.sort();
    final p5Close = _percentile(closes, 0.05);
    final medianClose = _percentile(closes, 0.50);
    final p95Close = _percentile(closes, 0.95);

    final evenShare = 1.0 / (1.0 + rTarget2);
    final decided = pTarget + pStop;
    final winShare = decided > 0 ? (pTarget / decided).clamp(0.0, 1.0) : 0.0;
    final diff = winShare - evenShare;

    final String head;
    if (decided <= 0) {
      head = 'Hedef veya Stopa Ulaşmadı (Nötr)';
    } else if (diff >= _strongThreshold) {
      head = 'Güçlü Hedef Eğilimi';
    } else if (diff >= _coinFlipThreshold) {
      head = 'Hedef Eğilimli';
    } else if (diff > -_coinFlipThreshold) {
      head = 'Başabaşa Yakın / Yazı-Tura';
    } else if (diff > -_strongThreshold) {
      head = 'Stop Eğilimli';
    } else {
      head = 'Güçlü Stop Eğilimi';
    }

    final approved = decided > 0 && avgR.isFinite && (avgR >= minAvgR) && (diff >= -0.01 || pGreen >= 0.54);
    final verdict = '$head: Hedef %${(pTarget * 100).toStringAsFixed(1)} vs Stop %${(pStop * 100).toStringAsFixed(1)} · '
        'Ort. R ${avgR >= 0 ? '+' : ''}${avgR.toStringAsFixed(2)}R '
        '(%95 GA: [${ciLow.toStringAsFixed(2)}R, ${ciHigh.toStringAsFixed(2)}R])';

    return MonteCarloResult(
      replays: nReplays,
      seed: usedSeed,
      blockSize: effBlock,
      barsSimulated: barsToReplay,
      pTarget: _roundFinite(pTarget, 4),
      pTarget1: _roundFinite(pTarget1, 4),
      pStop: _roundFinite(pStop, 4),
      pNeither: _roundFinite(pNeither, 4),
      pGreen: _roundFinite(pGreen, 4),
      avgR: _roundFinite(avgR, 3),
      avgRConfidenceLow: _roundFinite(ciLow, 3),
      avgRConfidenceHigh: _roundFinite(ciHigh, 3),
      winShareOfDecided: _roundFinite(winShare, 4),
      breakevenShareNeeded: _roundFinite(evenShare, 4),
      p5Close: _roundFinite(p5Close, 6, fallback: entry),
      medianClose: _roundFinite(medianClose, 6, fallback: entry),
      p95Close: _roundFinite(p95Close, 6, fallback: entry),
      approved: approved,
      verdict: verdict,
    );
  }
}

