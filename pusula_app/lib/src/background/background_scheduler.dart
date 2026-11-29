import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pusula_core/pusula_core.dart';

/// Arka plan zamanlama özeti: sonraki kesin alarmların zamanları ve canlı izleme durumu.
class BackgroundScheduleSnapshot {
  const BackgroundScheduleSnapshot({
    required this.periodicIntervalMinutes,
    required this.nextSundayReportUtc,
    required this.nextBistOpenUtc,
    required this.nextBistCloseUtc,
    required this.liveMonitorActive,
    required this.batteryOptimizationIgnored,
  });

  final int periodicIntervalMinutes;
  final DateTime nextSundayReportUtc;
  final DateTime nextBistOpenUtc;
  final DateTime nextBistCloseUtc;
  final bool liveMonitorActive;
  final bool batteryOptimizationIgnored;
}

/// Üretici bazlı pil optimizasyonu muafiyeti yönergesi (K1).
class OemBatteryGuideItem {
  const OemBatteryGuideItem({
    required this.brand,
    required this.steps,
  });

  final String brand;
  final String steps;
}

/// Android arka plan zamanlayıcısı (K1):
/// 1. WorkManager 15 dk periyodik tarama/izleme
/// 2. Pazar raporu (Pazar 09:00 TRT) ve BIST açılış (10:00 TRT) / kapanış (18:10 TRT) için kesin alarm
/// 3. Kullanıcı açarsa kalıcı bildirimli "Canlı İzleme" ön plan servisi (`dataSync`).
class BackgroundScheduler {
  BackgroundScheduler({
    this.calendar = const BistCalendar(),
    Clock? clock,
    MethodChannel? channel,
    this.isWebOverride,
  })  : _clock = clock ?? systemClock,
        _channel = channel ?? _defaultChannel;

  static const MethodChannel _defaultChannel = MethodChannel('app.pusula/background');

  final BistCalendar calendar;
  final Clock _clock;
  final MethodChannel _channel;
  final bool? isWebOverride;

  bool get _isWeb => isWebOverride ?? kIsWeb;

  static const List<OemBatteryGuideItem> oemGuides = [
    OemBatteryGuideItem(
      brand: 'Genel Android (AOSP / Pixel)',
      steps: 'Ayarlar → Uygulamalar → Pusula → Pil → "Kısıtlanmamış" (Unrestricted) seçeneğini işaretleyin.',
    ),
    OemBatteryGuideItem(
      brand: 'Samsung (One UI)',
      steps: 'Ayarlar → Pil ve Cihaz Bakımı → Pil → Arka Plan Kullanım Sınırları → "Hiç uyku moduna geçmeyen uygulamalar" listesine Pusula\'yı ekleyin.',
    ),
    OemBatteryGuideItem(
      brand: 'Xiaomi / Redmi / POCO (MIUI & HyperOS)',
      steps: 'Ayarlar → Uygulamalar → Uygulamaları Yönet → Pusula → "Otomatik Başlatma"yı açın ve Pil Tasarrufu kısmında "Kısıtlama yok" seçin.',
    ),
    OemBatteryGuideItem(
      brand: 'Oppo / Realme / OnePlus (ColorOS)',
      steps: 'Ayarlar → Pil → Daha Fazla Ayar → Uygulama Pil Yönetimi → Pusula → "Arka plan etkinliğine izin ver" ve "Otomatik başlatma"yı açın.',
    ),
  ];

  /// [from] anından sonraki ilk Pazar günü saat 09:00 TRT (06:00 UTC) zamanını hesaplar.
  static DateTime nextSundayReportUtc(DateTime from) {
    final trt = BistCalendar.toTrt(from);
    // Pazar = DateTime.sunday (7)
    var daysUntilSunday = (DateTime.sunday - trt.weekday) % 7;
    var candidateTrt = DateTime.utc(trt.year, trt.month, trt.day, 9, 0).add(Duration(days: daysUntilSunday));
    final candidateUtc = candidateTrt.subtract(BistCalendar.trtOffset);
    if (!candidateUtc.isAfter(from.toUtc())) {
      candidateTrt = candidateTrt.add(const Duration(days: 7));
      return candidateTrt.subtract(BistCalendar.trtOffset);
    }
    return candidateUtc;
  }

  /// [from] anından sonraki ilk BIST sürekli işlem açılışını (10:00 TRT) döndürür.
  DateTime nextBistOpenUtc(DateTime from) => calendar.nextOpen(from);

  /// [from] anından sonraki ilk BIST seans kapanışını (normal 18:10 TRT, yarım gün 12:40 TRT) döndürür.
  DateTime nextBistCloseUtc(DateTime from) {
    final u = from.toUtc();
    final todaySession = calendar.sessionOn(u);
    if (todaySession != null && todaySession.close.isAfter(u)) {
      return todaySession.close;
    }
    final nextOpen = calendar.nextOpen(u);
    final nextSession = calendar.sessionOn(nextOpen);
    return nextSession?.close ?? nextOpen.add(const Duration(hours: 8, minutes: 10));
  }

  /// Platform kanalını tekil yöntem bazında güvenli çağırır; bir OEM/izin hatası diğer adımları engellemez.
  Future<({T? value, bool missingPlugin, bool platformFailed})> _invokeSafe<T>(
    String method, [
    Object? arguments,
  ]) async {
    try {
      final res = await _channel.invokeMethod<T>(method, arguments);
      return (value: res, missingPlugin: false, platformFailed: false);
    } on MissingPluginException {
      return (value: null, missingPlugin: true, platformFailed: false);
    } on PlatformException {
      return (value: null, missingPlugin: false, platformFailed: true);
    }
  }

  /// Tüm zamanlamaları hesaplar ve Android platform kanalına bildirir.
  Future<BackgroundScheduleSnapshot> syncSchedule({required bool liveMonitorEnabled}) async {
    final now = _clock().toUtc();
    final sundayUtc = nextSundayReportUtc(now);
    final bistOpenUtc = nextBistOpenUtc(now);
    final bistCloseUtc = nextBistCloseUtc(now);

    var batteryIgnored = false;
    var liveMonitorActive = liveMonitorEnabled;
    if (!_isWeb) {
      final periodicRes = await _invokeSafe<Object?>('schedulePeriodicScan', {'intervalMinutes': 15});
      if (!periodicRes.missingPlugin) {
        await _invokeSafe<Object?>('scheduleExactAlarms', {
          'sundayReportMs': sundayUtc.millisecondsSinceEpoch,
          'bistOpenMs': bistOpenUtc.millisecondsSinceEpoch,
          'bistCloseMs': bistCloseUtc.millisecondsSinceEpoch,
        });
        final liveRes = await _invokeSafe<bool>('setLiveMonitor', {'enabled': liveMonitorEnabled});
        if (liveRes.platformFailed) {
          liveMonitorActive = false;
        } else if (liveRes.value != null) {
          liveMonitorActive = liveRes.value!;
        }
        final batteryRes = await _invokeSafe<bool>('isIgnoringBatteryOptimizations');
        batteryIgnored = batteryRes.value ?? false;
      }
    }

    return BackgroundScheduleSnapshot(
      periodicIntervalMinutes: 15,
      nextSundayReportUtc: sundayUtc,
      nextBistOpenUtc: bistOpenUtc,
      nextBistCloseUtc: bistCloseUtc,
      liveMonitorActive: liveMonitorActive,
      batteryOptimizationIgnored: batteryIgnored,
    );
  }

  /// Android sistem pil optimizasyonu muafiyet penceresini açar.
  Future<bool> requestIgnoreBatteryOptimizations() async {
    if (_isWeb) return false;
    try {
      return (await _channel.invokeMethod<bool>('requestIgnoreBatteryOptimizations')) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Tüm yerel arka plan kalıntılarını (SharedPreferences, zamanlanmış görevler, ön plan servisi
  /// ve önbelleğe alınmış APK dosyaları) temizler.
  Future<bool> clearLocalArtifacts() async {
    if (_isWeb) return true;
    final res = await _invokeSafe<bool>('clearLocalArtifacts');
    return res.missingPlugin || (res.value ?? false);
  }
}

