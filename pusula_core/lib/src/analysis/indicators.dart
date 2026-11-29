import 'dart:math' as math;
import 'dart:typed_data';

import '../model/candle.dart';

/// ADX ve yönlü hareket göstergesi çıktısı.
class AdxResult {
  const AdxResult({
    required this.adx,
    required this.plusDi,
    required this.minusDi,
  });

  final double adx;
  final double plusDi;
  final double minusDi;
}

/// Gerçekleşen oynaklık çıktısı.
class RealizedVolatility {
  const RealizedVolatility({
    required this.barStdPct,
    required this.annualizedPct,
  });

  /// Mum başına yüzde getiri standart sapması (%).
  final double barStdPct;

  /// Yıllıklandırılmış oynaklık (%).
  final double annualizedPct;
}

/// Teknik analiz göstergeleri.
///
/// `wilderRsi` ve `computeAtr` Python referans motorundaki (`agents/scanner_agent.py`)
/// formüllerle birebir aynı sonucu üretir.
class Indicators {
  const Indicators._();

  /// Wilder RSI hesaplaması. Yeterli kapanış yoksa (`closes.length < period + 1`) `null` döner.
  static double? wilderRsi(List<double> closes, {int period = 14}) =>
      wilderRsiPair(closes, period: period).current;

  /// Son ve bir önceki kapanış için Wilder RSI değerlerini tek geçişte hesaplar.
  ///
  /// `previous` değeri `wilderRsi(closes.sublist(0, closes.length - 1), period: period)` ile
  /// birebir aynıdır; ancak ek liste kopyası ve ikinci tarama yapmaz.
  static ({double? current, double? previous}) wilderRsiPair(
    List<double> closes, {
    int period = 14,
  }) {
    if (period <= 0 || closes.length < period + 1) {
      return (current: null, previous: null);
    }
    final first = closes[0];
    if (!first.isFinite) return (current: null, previous: null);

    var avgG = 0.0;
    var avgL = 0.0;
    var prevClose = first;
    for (var i = 1; i <= period; i++) {
      final cur = closes[i];
      if (!cur.isFinite) return (current: null, previous: null);
      final diff = cur - prevClose;
      if (diff > 0) {
        avgG += diff;
      } else if (diff < 0) {
        avgL -= diff;
      }
      prevClose = cur;
    }
    avgG /= period;
    avgL /= period;

    double rsiFrom(double g, double l) => l == 0.0 ? 100.0 : 100.0 - (100.0 / (1.0 + g / l));

    final lastIdx = closes.length - 1;
    double? previous;
    for (var i = period + 1; i < closes.length; i++) {
      if (i == lastIdx) {
        previous = rsiFrom(avgG, avgL);
      }
      final cur = closes[i];
      if (!cur.isFinite) {
        return (current: null, previous: i == lastIdx ? previous : null);
      }
      final diff = cur - prevClose;
      final gain = diff > 0 ? diff : 0.0;
      final loss = diff < 0 ? -diff : 0.0;
      avgG = (avgG * (period - 1) + gain) / period;
      avgL = (avgL * (period - 1) + loss) / period;
      prevClose = cur;
    }

    return (current: rsiFrom(avgG, avgL), previous: previous);
  }

  /// Son [period] mumun Gerçek Ortalama Aralığı (ATR).
  /// Python referansındaki `compute_atr` ile birebir uyumludur.
  static double computeAtr(List<Candle> bars, {int period = 14}) {
    if (bars.isEmpty || period <= 0) return 0.0;
    final ring = Float64List(period);
    var head = 0;
    var count = 0;
    double? prevC;
    for (var i = 0; i < bars.length; i++) {
      final b = bars[i];
      if (!b.high.isFinite || !b.low.isFinite || !b.close.isFinite) continue;
      var tr = b.high - b.low;
      if (prevC != null) {
        final hc = (b.high - prevC).abs();
        final lc = (b.low - prevC).abs();
        if (hc > tr) tr = hc;
        if (lc > tr) tr = lc;
      }
      ring[head] = tr;
      head = (head + 1) % period;
      if (count < period) count++;
      prevC = b.close;
    }
    if (count == 0) return 0.0;
    var sum = 0.0;
    for (var i = 0; i < count; i++) {
      sum += ring[i];
    }
    return sum / count;
  }

  /// Basit hareketli ortalama (SMA). Yeterli veri yoksa `null` döner.
  ///
  /// İsteğe bağlı [end] verilirse `values[0..end-1]` öneki üzerinde hesaplanır.
  static double? sma(List<double> values, int period, {int? end}) {
    final len = end ?? values.length;
    if (period <= 0 || len < period || len > values.length) return null;
    var sum = 0.0;
    for (var i = len - period; i < len; i++) {
      final v = values[i];
      if (!v.isFinite) return null;
      sum += v;
    }
    return sum / period;
  }

  /// Üstel hareketli ortalama (EMA) dizisi. İlk [period] eleman SMA ile başlatılır.
  static List<double> emaSeries(List<double> values, int period) {
    if (period <= 0 || values.length < period) return const [];
    final k = 2.0 / (period + 1);
    final oneMinusK = 1.0 - k;
    var sum = 0.0;
    for (var i = 0; i < period; i++) {
      final v = values[i];
      if (!v.isFinite) return const [];
      sum += v;
    }
    var cur = sum / period;
    final outLen = values.length - period + 1;
    final out = Float64List(outLen);
    out[0] = cur;
    for (var i = period, outIdx = 1; i < values.length; i++, outIdx++) {
      final v = values[i];
      if (!v.isFinite) return const [];
      cur = v * k + cur * oneMinusK;
      out[outIdx] = cur;
    }
    return out;
  }

  /// Son EMA değeri. Yeterli veri yoksa `null` döner.
  static double? ema(List<double> values, int period) {
    final s = emaSeries(values, period);
    return s.isEmpty ? null : s.last;
  }

  /// Hacim ağırlıklı ortalama fiyat (VWAP). Son [lookback] mum üzerinden hesaplanır.
  static double vwap(List<Candle> bars, {int lookback = 24}) {
    if (bars.isEmpty || lookback <= 0) return 0.0;
    final start = bars.length > lookback ? bars.length - lookback : 0;
    var totV = 0.0;
    var totPv = 0.0;
    for (var i = start; i < bars.length; i++) {
      final b = bars[i];
      if (!b.volume.isFinite || b.volume < 0 || !b.typical.isFinite) continue;
      totV += b.volume;
      totPv += b.typical * b.volume;
    }
    if (totV > 0) return totPv / totV;
    final lastC = bars.last.close;
    return lastC.isFinite ? lastC : 0.0;
  }

  /// Wilder ADX (Ortalama Yönlü Endeks) hesaplaması.
  /// En az `2 * period + 1` mum gerekir; aksi halde `null` döner.
  static AdxResult? adx(List<Candle> bars, {int period = 14}) {
    if (period <= 0 || bars.length < 2 * period + 1) return null;

    var smoothTr = 0.0;
    var smoothPlus = 0.0;
    var smoothMinus = 0.0;
    var prev = bars[0];

    for (var i = 1; i <= period; i++) {
      final cur = bars[i];
      final upMove = cur.high - prev.high;
      final downMove = prev.low - cur.low;
      if (upMove > downMove && upMove > 0) smoothPlus += upMove;
      if (downMove > upMove && downMove > 0) smoothMinus += downMove;
      final hl = cur.high - cur.low;
      final hc = (cur.high - prev.close).abs();
      final lc = (cur.low - prev.close).abs();
      smoothTr += math.max(hl, math.max(hc, lc));
      prev = cur;
    }

    var lastPlusDi = 0.0;
    var lastMinusDi = 0.0;

    double computeDx() {
      if (smoothTr <= 0) return 0.0;
      lastPlusDi = 100.0 * (smoothPlus / smoothTr);
      lastMinusDi = 100.0 * (smoothMinus / smoothTr);
      final denom = lastPlusDi + lastMinusDi;
      return denom <= 0 ? 0.0 : 100.0 * (lastPlusDi - lastMinusDi).abs() / denom;
    }

    var dxCount = 1;
    var adxSum = computeDx();
    var adxVal = 0.0;

    for (var i = period + 1; i < bars.length; i++) {
      final cur = bars[i];
      final upMove = cur.high - prev.high;
      final downMove = prev.low - cur.low;
      final pDm = (upMove > downMove && upMove > 0) ? upMove : 0.0;
      final mDm = (downMove > upMove && downMove > 0) ? downMove : 0.0;
      final hl = cur.high - cur.low;
      final hc = (cur.high - prev.close).abs();
      final lc = (cur.low - prev.close).abs();
      final tr = math.max(hl, math.max(hc, lc));

      smoothTr = smoothTr - (smoothTr / period) + tr;
      smoothPlus = smoothPlus - (smoothPlus / period) + pDm;
      smoothMinus = smoothMinus - (smoothMinus / period) + mDm;
      prev = cur;

      final dx = computeDx();
      if (dxCount < period) {
        adxSum += dx;
        dxCount++;
        if (dxCount == period) {
          adxVal = adxSum / period;
        }
      } else {
        adxVal = (adxVal * (period - 1) + dx) / period;
        dxCount++;
      }
    }

    if (dxCount < period) return null;
    return AdxResult(adx: adxVal, plusDi: lastPlusDi, minusDi: lastMinusDi);
  }

  /// Gerçekleşen oynaklık: son [period] kapanış getirisinin örneklem standart sapması.
  static RealizedVolatility? realizedVolatility(
    List<Candle> bars, {
    int period = 20,
    double barsPerYear = 252.0,
  }) {
    if (period < 2 || bars.length < period + 1 || !barsPerYear.isFinite || barsPerYear <= 0) {
      return null;
    }
    final rets = Float64List(period);
    var count = 0;
    var sum = 0.0;
    for (var i = bars.length - period; i < bars.length; i++) {
      final prev = bars[i - 1].close;
      final cur = bars[i].close;
      if (!prev.isFinite || !cur.isFinite || prev <= 0 || cur <= 0) continue;
      final r = (cur / prev - 1.0) * 100.0;
      rets[count++] = r;
      sum += r;
    }
    if (count < 2) return null;
    final mean = sum / count;
    var sq = 0.0;
    for (var i = 0; i < count; i++) {
      final d = rets[i] - mean;
      sq += d * d;
    }
    final stdPct = math.sqrt(sq / (count - 1));
    return RealizedVolatility(
      barStdPct: stdPct,
      annualizedPct: stdPct * math.sqrt(barsPerYear),
    );
  }
}

