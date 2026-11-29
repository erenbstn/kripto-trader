import 'dart:convert';
import 'dart:io';

import 'package:pusula_core/pusula_core.dart';
import 'package:test/test.dart';

import 'helpers.dart';

void main() {
  const btc = Instrument.crypto('BTCUSDT');
  const thy = Instrument.bist('THYAO');

  group('model', () {
    test('kısa ad, kimlik ve JSON gidiş-dönüş', () {
      expect(const Instrument.crypto('SOLUSDT').short, 'SOL');
      expect(thy.short, 'THYAO');
      expect(Instrument.parseId('bist:THYAO'), thy);
      expect(BarInterval.parse('4h'), BarInterval.h4);
      expect(() => BarInterval.parse('7m'), throwsArgumentError);

      final s = seriesOf(thy, BarInterval.d1,
          syntheticCandles(start: DateTime.utc(2026, 11, 2, 7), interval: BarInterval.d1, count: 3), DateTime.utc(2026, 11, 10));
      final back = CandleSeries.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, Object?>);
      expect(back.instrument, thy);
      expect(back.closed.length, 3);
      expect(back.closed.last.close, s.closed.last.close);
      expect(back.fetchedAt, s.fetchedAt);
    });

    test('veri yaşı gecikmeyi içerir', () {
      final s = CandleSeries(
        instrument: thy,
        interval: BarInterval.h1,
        closed: const [],
        forming: null,
        lastPrice: 1,
        source: 'yahoo',
        fetchedAt: DateTime.utc(2026, 11, 10, 10),
        dataDelay: const Duration(minutes: 15),
      );
      expect(s.ageAt(DateTime.utc(2026, 11, 10, 10, 2)), const Duration(minutes: 17));
    });
  });

  group('BinanceProvider', () {
    final now = DateTime.utc(2026, 11, 10, 12, 2);
    String rows() => jsonEncode([
          binanceRow(DateTime.utc(2026, 11, 10, 10), BarInterval.h1, 100, 102, 99, 101),
          binanceRow(DateTime.utc(2026, 11, 10, 11), BarInterval.h1, 101, 104, 100, 103),
          binanceRow(DateTime.utc(2026, 11, 10, 12), BarInterval.h1, 103, 105, 102, 104.5),
        ]);

    test('kapanmış ve oluşan mumu ayırır', () async {
      final f = FakeFetcher((_) => rows());
      final s = await BinanceProvider(f).fetchCandles(btc, BarInterval.h1, limit: 50, now: now);
      expect(s.closed.length, 2);
      expect(s.forming!.close, 104.5);
      expect(s.lastPrice, 104.5);
      expect(s.source, 'binance');
      expect(s.dataDelay, Duration.zero);
      expect(s.closed.first.takerBuyQuote, isNotNull);
      expect(f.calls.single.host, 'data-api.binance.vision');
      expect(f.calls.single.queryParameters['symbol'], 'BTCUSDT');
    });

    test('yalnızca Binance Spot uçlarını sorgular ve 400/404 durumunda futures uca geçmez', () async {
      final f = FakeFetcher((_) => HttpFetchException('HTTP 400', status: 400));
      await expectLater(
        () => BinanceProvider(f).fetchCandles(const Instrument.crypto('XAGUSDT'), BarInterval.h1, limit: 50, now: now),
        throwsA(isA<ProviderException>()),
      );
      expect(f.calls.length, 1);
      expect(f.calls.every((u) => u.host != 'fapi.binance.com' && u.path == '/api/v3/klines'), isTrue);
    });

    test('ağ hatasında sıradaki sunucuya geçer', () async {
      var n = 0;
      final f = FakeFetcher((_) => n++ == 0 ? HttpFetchException('bağlantı hatası') : rows());
      final s = await BinanceProvider(f).fetchCandles(btc, BarInterval.h1, limit: 50, now: now);
      expect(s.closed.length, 2);
      expect(f.calls.map((u) => u.host).toList(), ['data-api.binance.vision', 'api.binance.com']);
    });

    test('429 hız sınırı olarak işaretlenir', () async {
      final f = FakeFetcher((_) => HttpFetchException('HTTP 429', status: 429));
      expect(
        () => BinanceProvider(f).fetchCandles(btc, BarInterval.h1, limit: 50, now: now),
        throwsA(isA<ProviderException>().having((e) => e.rateLimited, 'rateLimited', true)),
      );
    });

    test('BIST varlığını desteklemez', () {
      expect(BinanceProvider(FakeFetcher((_) => '')).supports(thy, BarInterval.d1), isFalse);
    });
  });

  group('YahooProvider', () {
    test('sembol eşlemesi', () {
      expect(YahooProvider.yahooSymbol(thy), 'THYAO.IS');
      expect(YahooProvider.yahooSymbol(const Instrument.crypto('SOLUSDT')), 'SOL-USD');
    });

    test('BIST saatlik: 15 dk gecikme dolmadan mum kapanmış sayılmaz, boş değer atlanır', () async {
      final opens = [for (var h = 6; h <= 11; h++) DateTime.utc(2026, 11, 10, h, 30)];
      final f = FakeFetcher((_) => yahooBody(opens, [310, 311, null, 312, 313, 314], marketPrice: 314.2));
      final p = YahooProvider(f);

      // 14:50 TRT: 10:30 UTC mumu 11:30'da biter, +15 dk = 11:45 <= 11:50 → kapanmış.
      var s = await p.fetchCandles(thy, BarInterval.h1, limit: 100, now: DateTime.utc(2026, 11, 10, 11, 50));
      expect(s.closed.length, 4); // 6 satır - 1 boş - 1 oluşan
      expect(s.forming!.close, 314);
      expect(s.lastPrice, 314.2);
      expect(s.dataDelay, const Duration(minutes: 15));
      expect(f.calls.single.path, contains('THYAO.IS'));

      // 11:40 UTC: 10:30 mumu bitti ama gecikme dolmadı → henüz kapanmış değil.
      s = await p.fetchCandles(thy, BarInterval.h1, limit: 100, now: DateTime.utc(2026, 11, 10, 11, 40));
      expect(s.closed.length, 3);
    });

    test('BIST günlük mum seans kapanışı + gecikmeden önce kapanmış sayılmaz', () async {
      final opens = [DateTime.utc(2026, 11, 9, 7), DateTime.utc(2026, 11, 10, 7)];
      final p = YahooProvider(FakeFetcher((_) => yahooBody(opens, [310, 313.75])));
      var s = await p.fetchCandles(thy, BarInterval.d1, limit: 100, now: DateTime.utc(2026, 11, 10, 15, 20));
      expect(s.closed.length, 1);
      expect(s.forming, isNotNull);
      s = await p.fetchCandles(thy, BarInterval.d1, limit: 100, now: DateTime.utc(2026, 11, 10, 15, 26));
      expect(s.closed.length, 2);
    });

    test('kripto 4 saatlik mum saatliklerden toplanır; BIST 4 saatlik desteklenmez', () async {
      final opens = [for (var h = 0; h < 8; h++) DateTime.utc(2026, 11, 9, h)];
      final p = YahooProvider(FakeFetcher((_) => yahooBody(opens, [10, 11, 12, 13, 14, 15, 16, 17])));
      final s = await p.fetchCandles(const Instrument.crypto('BTCUSDT'), BarInterval.h4,
          limit: 100, now: DateTime.utc(2026, 11, 10));
      expect(s.closed.length, 2);
      expect(s.closed.first.open, 9);
      expect(s.closed.first.close, 13);
      expect(s.closed.first.high, 15);
      expect(s.closed.first.volume, 4000);
      expect(p.supports(thy, BarInterval.h4), isFalse);
    });

    test('limit kadar son mum döner', () async {
      final opens = [for (var d = 1; d <= 9; d++) DateTime.utc(2026, 10, d)];
      final p = YahooProvider(FakeFetcher((_) => yahooBody(opens, [for (var d = 1; d <= 9; d++) d.toDouble()])));
      final s = await p.fetchCandles(const Instrument.crypto('BTCUSDT'), BarInterval.d1,
          limit: 3, now: DateTime.utc(2026, 11, 10));
      expect(s.closed.map((c) => c.close).toList(), [7, 8, 9]);
    });

    test('boş sonuç ve 404 sağlayıcı hatasıdır', () {
      final empty = YahooProvider(FakeFetcher((_) => '{"chart":{"result":null,"error":{"code":"Not Found"}}}'));
      expect(() => empty.fetchCandles(thy, BarInterval.d1, limit: 10, now: DateTime.utc(2026, 11, 10)),
          throwsA(isA<ProviderException>()));
      final nf = YahooProvider(FakeFetcher((_) => HttpFetchException('HTTP 404', status: 404)));
      expect(() => nf.fetchCandles(thy, BarInterval.d1, limit: 10, now: DateTime.utc(2026, 11, 10)),
          throwsA(isA<ProviderException>()));
    });
  });

  group('IsYatirimProvider', () {
    Map<String, Object> row(String date, double close, double min, double max, double hacim) => {
          'HGDG_HS_KODU': 'THYAO',
          'HGDG_TARIH': date,
          'HGDG_KAPANIS': close,
          'HGDG_AOF': (min + max) / 2,
          'HGDG_MIN': min,
          'HGDG_MAX': max,
          'HGDG_HACIM': hacim,
        };
    final body = jsonEncode({
      'ok': true,
      'value': [
        row('06-11-2026', 300, 296, 303, 9e9),
        row('09-11-2026', 310, 302, 310.25, 14.5e9),
        row('10-11-2026', 313.75, 309, 315, 8e9),
      ]
    });

    test('günlük mumu ayrıştırır, açılışı önceki kapanıştan türetir', () async {
      final f = FakeFetcher((_) => body);
      final s = await IsYatirimProvider(f)
          .fetchCandles(thy, BarInterval.d1, limit: 100, now: DateTime.utc(2026, 11, 10, 12));
      expect(s.closed.length, 2);
      expect(s.forming!.close, 313.75);
      expect(s.approximateOpen, isTrue);
      expect(s.closed[1].open, 302); // önceki kapanış 300, günün dibine sıkıştırıldı
      expect(s.closed[1].quoteVolume, 14.5e9);
      expect(s.closed[1].openTime, DateTime.utc(2026, 11, 9, 7));
      expect(f.calls.single.queryParameters['hisse'], 'THYAO');
      expect(f.calls.single.queryParameters['enddate'], '10-11-2026');
    });

    test('karışık tarih sırasıyla gelen satırları kronolojik sıralar ve son fiyatı doğru alır', () async {
      final unsortedBody = jsonEncode({
        'ok': true,
        'value': [
          row('10-11-2026', 313.75, 309, 315, 8e9),
          row('06-11-2026', 300, 296, 303, 9e9),
          row('09-11-2026', 310, 302, 310.25, 14.5e9),
        ],
      });
      final f = FakeFetcher((_) => unsortedBody);
      final s = await IsYatirimProvider(f)
          .fetchCandles(thy, BarInterval.d1, limit: 100, now: DateTime.utc(2026, 11, 10, 16));
      expect(s.closed.length, 3);
      expect(s.closed.first.close, 300);
      expect(s.closed.last.close, 313.75);
      expect(s.lastPrice, 313.75);
    });

    test('yalnızca BIST günlük desteklenir; bozuk yanıt sağlayıcı hatasıdır', () {
      final p = IsYatirimProvider(FakeFetcher((_) => '<html>bakım</html>'));
      expect(p.supports(thy, BarInterval.h1), isFalse);
      expect(p.supports(btc, BarInterval.d1), isFalse);
      expect(() => p.fetchCandles(thy, BarInterval.d1, limit: 10, now: DateTime.utc(2026, 11, 10)),
          throwsA(isA<ProviderException>()));
    });
  });

  group('Güvenlik doğrulamaları (HTTPS, boyut sınırı, sembol enjeksiyonu)', () {
    test('NetworkHttpFetcher güvensiz HTTP ve userInfo URI bağlantılarını reddeder, boyut sınırını uygular', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(server.close);
      server.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.write('{"ok":true}');
        await req.response.close();
      });

      final strictFetcher = NetworkHttpFetcher();
      addTearDown(strictFetcher.close);
      await expectLater(
        () => strictFetcher.getText(Uri.parse('http://127.0.0.1:${server.port}/test')),
        throwsA(isA<HttpFetchException>()),
      );
      await expectLater(
        () => strictFetcher.getText(Uri.parse('https://user:pass@api.binance.com/api/v3/klines')),
        throwsA(isA<HttpFetchException>()),
      );

      final loopbackFetcher = NetworkHttpFetcher(allowLoopbackHttp: true, maxResponseBytes: 5);
      addTearDown(loopbackFetcher.close);
      await expectLater(
        () => loopbackFetcher.getText(Uri.parse('http://127.0.0.1:${server.port}/test')),
        throwsA(isA<HttpFetchException>()),
      );

      final okLoopback = NetworkHttpFetcher(allowLoopbackHttp: true, maxResponseBytes: 1024);
      addTearDown(okLoopback.close);
      expect(await okLoopback.getText(Uri.parse('http://127.0.0.1:${server.port}/test')), '{"ok":true}');
    });

    test('Sağlayıcılar yol/sorgu enjeksiyonlu sembolleri ve NaN değerleri reddeder', () async {
      final now = DateTime.utc(2026, 11, 10, 12);
      final f = FakeFetcher((_) => '[]');
      const badBist = Instrument.bist('../EVIL');
      const badCrypto = Instrument.crypto('BTC?limit=1');

      await expectLater(
        () => YahooProvider(f).fetchCandles(badBist, BarInterval.d1, limit: 10, now: now),
        throwsA(isA<ProviderException>()),
      );
      await expectLater(
        () => IsYatirimProvider(f).fetchCandles(badBist, BarInterval.d1, limit: 10, now: now),
        throwsA(isA<ProviderException>()),
      );
      await expectLater(
        () => BinanceProvider(f).fetchCandles(badCrypto, BarInterval.h1, limit: 10, now: now),
        throwsA(isA<ProviderException>()),
      );
      expect(f.calls, isEmpty);

      final nanBody = jsonEncode([
        [1762768800000, 'NaN', '102', '99', '101', '10', 1762772399999, '1000', 5, '5', '500', '0'],
      ]);
      await expectLater(
        () => BinanceProvider(FakeFetcher((_) => nanBody)).fetchCandles(btc, BarInterval.h1, limit: 10, now: now),
        throwsA(isA<ProviderException>()),
      );
    });
  });
}
