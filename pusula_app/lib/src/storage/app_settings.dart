import 'package:flutter/foundation.dart';
import 'package:pusula_core/pusula_core.dart';

/// Uygulama içi kullanıcı ayarları.
///
/// K6 Gizlilik Kuralı: Kullanıcının bütçe tutarı yalnızca cihazda yerel olarak saklanır;
/// loglara veya dış ağ isteklerine asla yazılmaz.
class AppSettings {
  const AppSettings({
    this.budgetAmount = 100000.0,
    this.riskAppetite = RiskAppetite.balanced,
    this.darkMode = true,
    this.reduceAnimations = false,
    this.batterySaverMode = false,
    this.notifySignal = true,
    this.notifyOutcome = true,
    this.notifyReport = true,
    this.notifySystem = true,
    this.quietHoursEnabled = true,
    this.quietStartHourTrt = 23,
    this.quietEndHourTrt = 8,
    this.maxDailyNotifications = 20,
    this.liveMonitorEnabled = false,
    this.activeStrategyVersion = kStrategyVersion,
    this.updateRepo = 'erenbstn/kripto-trader',
    this.autoCheckUpdates = true,
    this.favoriteSymbols = const ['THYAO', 'ASELS', 'BTCUSDT', 'SOLUSDT'],
    this.customBistSymbols = const [],
    this.scanOnlyFavorites = false,
    this.scanAllBistUniverse = false,
    this.usdTryRate = 36.50,
  });

  /// Kullanıcının referans portföy bütçesi (TL). Yalnızca ağırlık tutarı gösterimi içindir.
  final double budgetAmount;
  final RiskAppetite riskAppetite;

  /// Varsayılan açık tema ("GÜNDÜZ"); true ise koyu tema kullanılır.
  final bool darkMode;

  /// "Animasyonları azalt" erişilebilirlik tercihi.
  final bool reduceAnimations;

  /// Pil tasarrufu modu (açıksa 3D halka düz 2D çizilir ve geçişler anlık olur).
  final bool batterySaverMode;

  final bool notifySignal;
  final bool notifyOutcome;
  final bool notifyReport;
  final bool notifySystem;

  final bool quietHoursEnabled;
  final int quietStartHourTrt;
  final int quietEndHourTrt;
  final int maxDailyNotifications;

  /// Kullanıcı tarafından açılan kalıcı bildirimli "Canlı İzleme" ön plan servisi.
  final bool liveMonitorEnabled;

  final String activeStrategyVersion;

  /// GitHub Releases otomatik APK güncelleme deposu ("kullanici/depo"). Boşsa denetim yapılmaz.
  final String updateRepo;

  /// Uygulama açılışında GitHub Releases üzerinden sessiz güncelleme denetimi.
  final bool autoCheckUpdates;

  /// Kullanıcının yıldızladığı favori hisse ve kripto sembolleri.
  final List<String> favoriteSymbols;

  /// Kullanıcının BIST kataloğu dışında veya hızlı erişim için eklediği ek hisse kodları.
  final List<String> customBistSymbols;

  /// true ise piyasa taramasında yalnızca favori varlıklar taranır.
  final bool scanOnlyFavorites;

  /// true ise BIST tarafında tüm Borsa İstanbul hisse kataloğu taranır.
  final bool scanAllBistUniverse;

  /// Kripto ($) emir miktarı hesabı için referans USD/TRY kuru.
  final double usdTryRate;

  /// Animasyonların sadeleştirilmesi gerekiyor mu? (Kısıt 10).
  bool get shouldSimplifyAnimations => reduceAnimations || batterySaverMode;

  /// true = Kendim Seçeyim modu; false = Otomatik Seçim (tüm evren).
  bool get isUserSelectedMode => scanOnlyFavorites;

  bool isFavorite(String symbol) {
    final clean = symbol.trim().toUpperCase();
    if (clean.isEmpty) return false;
    return favoriteSymbols.any((s) => s.trim().toUpperCase() == clean);
  }

  AppSettings copyWith({
    double? budgetAmount,
    RiskAppetite? riskAppetite,
    bool? darkMode,
    bool? reduceAnimations,
    bool? batterySaverMode,
    bool? notifySignal,
    bool? notifyOutcome,
    bool? notifyReport,
    bool? notifySystem,
    bool? quietHoursEnabled,
    int? quietStartHourTrt,
    int? quietEndHourTrt,
    int? maxDailyNotifications,
    bool? liveMonitorEnabled,
    String? activeStrategyVersion,
    String? updateRepo,
    bool? autoCheckUpdates,
    List<String>? favoriteSymbols,
    List<String>? customBistSymbols,
    bool? scanOnlyFavorites,
    bool? scanAllBistUniverse,
    double? usdTryRate,
  }) =>
      AppSettings(
        budgetAmount: budgetAmount ?? this.budgetAmount,
        riskAppetite: riskAppetite ?? this.riskAppetite,
        darkMode: darkMode ?? this.darkMode,
        reduceAnimations: reduceAnimations ?? this.reduceAnimations,
        batterySaverMode: batterySaverMode ?? this.batterySaverMode,
        notifySignal: notifySignal ?? this.notifySignal,
        notifyOutcome: notifyOutcome ?? this.notifyOutcome,
        notifyReport: notifyReport ?? this.notifyReport,
        notifySystem: notifySystem ?? this.notifySystem,
        quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
        quietStartHourTrt: quietStartHourTrt ?? this.quietStartHourTrt,
        quietEndHourTrt: quietEndHourTrt ?? this.quietEndHourTrt,
        maxDailyNotifications: maxDailyNotifications ?? this.maxDailyNotifications,
        liveMonitorEnabled: liveMonitorEnabled ?? this.liveMonitorEnabled,
        activeStrategyVersion: activeStrategyVersion ?? this.activeStrategyVersion,
        updateRepo: updateRepo ?? this.updateRepo,
        autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
        favoriteSymbols: favoriteSymbols ?? this.favoriteSymbols,
        customBistSymbols: customBistSymbols ?? this.customBistSymbols,
        scanOnlyFavorites: scanOnlyFavorites ?? this.scanOnlyFavorites,
        scanAllBistUniverse: scanAllBistUniverse ?? this.scanAllBistUniverse,
        usdTryRate: usdTryRate ?? this.usdTryRate,
      );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettings &&
          other.budgetAmount == budgetAmount &&
          other.riskAppetite == riskAppetite &&
          other.darkMode == darkMode &&
          other.reduceAnimations == reduceAnimations &&
          other.batterySaverMode == batterySaverMode &&
          other.notifySignal == notifySignal &&
          other.notifyOutcome == notifyOutcome &&
          other.notifyReport == notifyReport &&
          other.notifySystem == notifySystem &&
          other.quietHoursEnabled == quietHoursEnabled &&
          other.quietStartHourTrt == quietStartHourTrt &&
          other.quietEndHourTrt == quietEndHourTrt &&
          other.maxDailyNotifications == maxDailyNotifications &&
          other.liveMonitorEnabled == liveMonitorEnabled &&
          other.activeStrategyVersion == activeStrategyVersion &&
          other.updateRepo == updateRepo &&
          other.autoCheckUpdates == autoCheckUpdates &&
          listEquals(other.favoriteSymbols, favoriteSymbols) &&
          listEquals(other.customBistSymbols, customBistSymbols) &&
          other.scanOnlyFavorites == scanOnlyFavorites &&
          other.scanAllBistUniverse == scanAllBistUniverse &&
          other.usdTryRate == usdTryRate;

  @override
  int get hashCode => Object.hashAll([
        budgetAmount,
        riskAppetite,
        darkMode,
        reduceAnimations,
        batterySaverMode,
        notifySignal,
        notifyOutcome,
        notifyReport,
        notifySystem,
        quietHoursEnabled,
        quietStartHourTrt,
        quietEndHourTrt,
        maxDailyNotifications,
        liveMonitorEnabled,
        activeStrategyVersion,
        updateRepo,
        autoCheckUpdates,
        Object.hashAll(favoriteSymbols),
        Object.hashAll(customBistSymbols),
        scanOnlyFavorites,
        scanAllBistUniverse,
        usdTryRate,
      ]);

  Map<String, Object?> toJson() => {
        'budgetAmount': budgetAmount,
        'riskAppetite': riskAppetite.name,
        'darkMode': darkMode,
        'reduceAnimations': reduceAnimations,
        'batterySaverMode': batterySaverMode,
        'notifySignal': notifySignal,
        'notifyOutcome': notifyOutcome,
        'notifyReport': notifyReport,
        'notifySystem': notifySystem,
        'quietHoursEnabled': quietHoursEnabled,
        'quietStartHourTrt': quietStartHourTrt,
        'quietEndHourTrt': quietEndHourTrt,
        'maxDailyNotifications': maxDailyNotifications,
        'liveMonitorEnabled': liveMonitorEnabled,
        'activeStrategyVersion': activeStrategyVersion,
        'updateRepo': updateRepo,
        'autoCheckUpdates': autoCheckUpdates,
        'favoriteSymbols': favoriteSymbols,
        'customBistSymbols': customBistSymbols,
        'scanOnlyFavorites': scanOnlyFavorites,
        'scanAllBistUniverse': scanAllBistUniverse,
        'usdTryRate': usdTryRate,
      };

  static bool _readBool(Object? raw, bool fallback) {
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    if (raw is String) {
      final lower = raw.trim().toLowerCase();
      if (lower == 'true' || lower == '1') return true;
      if (lower == 'false' || lower == '0') return false;
    }
    return fallback;
  }

  static double _readDouble(
    Object? raw,
    double fallback, {
    required double minExclusive,
    double? maxInclusive,
  }) {
    final parsed = raw is num ? raw.toDouble() : (raw is String ? double.tryParse(raw.trim()) : null);
    if (parsed == null || !parsed.isFinite || parsed <= minExclusive) {
      return fallback;
    }
    if (maxInclusive != null && parsed > maxInclusive) {
      return fallback;
    }
    return parsed;
  }

  static int _readInt(Object? raw, int fallback, {required int min, required int max}) {
    final parsed = raw is num ? raw.toInt() : (raw is String ? int.tryParse(raw.trim()) : null);
    if (parsed == null) return fallback;
    return parsed.clamp(min, max);
  }

  static String _readString(Object? raw, String fallback, {int maxLength = 64}) {
    if (raw is! String) return fallback;
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.length > maxLength) return fallback;
    return trimmed;
  }

  static final RegExp _symbolRx = RegExp(r'^[A-Z0-9._-]{1,24}$');
  static final RegExp _repoRx = RegExp(r'^[A-Za-z0-9_.-]{1,100}/[A-Za-z0-9_.-]{1,100}$');
  static const int _maxSymbolListCount = 250;

  static String _readUpdateRepo(Object? raw, String fallback) {
    if (raw is! String) return fallback;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    if (!_repoRx.hasMatch(trimmed) || trimmed.contains('..')) return fallback;
    return trimmed;
  }

  static List<String>? _readStringList(Object? raw) {
    if (raw is! List) return null;
    final seen = <String>{};
    final out = <String>[];
    for (final item in raw) {
      if (out.length >= _maxSymbolListCount) break;
      if (item is! String) continue;
      final clean = item.trim().toUpperCase();
      if (clean.isNotEmpty && !clean.contains('..') && _symbolRx.hasMatch(clean) && seen.add(clean)) {
        out.add(clean);
      }
    }
    return out;
  }

  static AppSettings fromJson(Map<String, Object?> j) => AppSettings(
        budgetAmount: _readDouble(j['budgetAmount'], 100000.0, minExclusive: 0.0, maxInclusive: 1e12),
        riskAppetite: j['riskAppetite'] is String
            ? RiskAppetite.values.firstWhere(
                (e) => e.name == j['riskAppetite'],
                orElse: () => RiskAppetite.balanced,
              )
            : RiskAppetite.balanced,
        darkMode: _readBool(j['darkMode'], true),
        reduceAnimations: _readBool(j['reduceAnimations'], false),
        batterySaverMode: _readBool(j['batterySaverMode'], false),
        notifySignal: _readBool(j['notifySignal'], true),
        notifyOutcome: _readBool(j['notifyOutcome'], true),
        notifyReport: _readBool(j['notifyReport'], true),
        notifySystem: _readBool(j['notifySystem'], true),
        quietHoursEnabled: _readBool(j['quietHoursEnabled'], true),
        quietStartHourTrt: _readInt(j['quietStartHourTrt'], 23, min: 0, max: 23),
        quietEndHourTrt: _readInt(j['quietEndHourTrt'], 8, min: 0, max: 23),
        maxDailyNotifications: _readInt(j['maxDailyNotifications'], 20, min: 1, max: 500),
        liveMonitorEnabled: _readBool(j['liveMonitorEnabled'], false),
        activeStrategyVersion: _readString(j['activeStrategyVersion'], '2.0.0'),
        updateRepo: _readUpdateRepo(j['updateRepo'], 'erenbstn/kripto-trader'),
        autoCheckUpdates: _readBool(j['autoCheckUpdates'], true),
        favoriteSymbols: _readStringList(j['favoriteSymbols']) ?? const ['THYAO', 'ASELS', 'BTCUSDT', 'SOLUSDT'],
        customBistSymbols: _readStringList(j['customBistSymbols']) ?? const [],
        scanOnlyFavorites: _readBool(j['scanOnlyFavorites'], false),
        scanAllBistUniverse: _readBool(j['scanAllBistUniverse'], false),
        usdTryRate: _readDouble(j['usdTryRate'], 36.50, minExclusive: 1.0, maxInclusive: 100000.0),
      );
}

/// Ayarlar deposu soyut arayüzü.
abstract class SettingsStore {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

class MemorySettingsStore implements SettingsStore {
  AppSettings _current = const AppSettings();

  @override
  Future<AppSettings> load() async => _current;

  @override
  Future<void> save(AppSettings settings) async {
    _current = settings;
  }

  Future<void> clear() async {
    _current = const AppSettings();
  }
}

