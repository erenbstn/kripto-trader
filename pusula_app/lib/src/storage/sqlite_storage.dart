import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:pusula_core/pusula_core.dart';
import 'package:sqflite/sqflite.dart';

import '../notifications/notification_engine.dart';
import 'app_settings.dart';

/// JSON yedek içe aktarım özeti.
class BackupImportResult {
  const BackupImportResult({
    required this.settingsImported,
    required this.signalsImported,
    required this.reportsImported,
    required this.strategyVersionsImported,
    required this.notificationsImported,
    required this.skippedMalformedCount,
  });

  final bool settingsImported;
  final int signalsImported;
  final int reportsImported;
  final int strategyVersionsImported;
  final int notificationsImported;
  final int skippedMalformedCount;
}

/// Uygulamanın tüm kalıcı depolarını bir arada tutan sarmalayıcı.
class StorageBundle {
  const StorageBundle({
    required this.candleCache,
    required this.journalStore,
    required this.reportStore,
    required this.settingsStore,
    required this.isPersistentSqlite,
    this.strategyVersionStore,
    this.notificationStore,
    Database? database,
  // ignore: prefer_initializing_formals
  }) : _database = database;

  /// SQLite veritabanı şema sürümü.
  static const int schemaVersion = 2;

  /// Yedek JSON içe aktarım güvenlik sınırları (DoS / OOM koruması).
  static const int maxBackupJsonChars = 5 * 1024 * 1024;
  static const int maxBackupSignals = 10000;
  static const int maxBackupReports = 1000;
  static const int maxBackupStrategyVersions = 500;
  static const int maxBackupNotifications = 2000;

  final CandleCache candleCache;
  final SignalJournalStore journalStore;
  final WeeklyReportStore reportStore;
  final SettingsStore settingsStore;
  final bool isPersistentSqlite;
  final StrategyVersionStore? strategyVersionStore;
  final NotificationStore? notificationStore;
  final Database? _database;

  factory StorageBundle.inMemory() => StorageBundle(
        candleCache: MemoryCandleCache(),
        journalStore: MemorySignalJournalStore(),
        reportStore: MemoryWeeklyReportStore(),
        settingsStore: MemorySettingsStore(),
        strategyVersionStore: MemoryStrategyVersionStore(),
        notificationStore: MemoryNotificationStore(),
        isPersistentSqlite: false,
      );

  /// Açık bir [Database] örneği üzerinden kalıcı depo paketini kurar.
  factory StorageBundle.fromDatabase(Database db) => StorageBundle(
        candleCache: SqliteCandleCache(db),
        journalStore: SqliteSignalJournalStore(db),
        reportStore: SqliteWeeklyReportStore(db),
        settingsStore: SqliteSettingsStore(db),
        strategyVersionStore: SqliteStrategyVersionStore(db),
        notificationStore: SqliteNotificationStore(db),
        isPersistentSqlite: true,
        database: db,
      );

  /// Veritabanı açılış öncesi PRAGMA ayarları (`foreign_keys`, `busy_timeout`).
  @visibleForTesting
  static Future<void> configureDatabase(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
    try {
      await db.rawQuery('PRAGMA busy_timeout = 5000');
    } catch (_) {}
  }

  /// Veritabanı açıldıktan sonra WAL ve senkronizasyon PRAGMA ayarları.
  @visibleForTesting
  static Future<void> openDatabasePragmas(Database db) async {
    try {
      await db.rawQuery('PRAGMA journal_mode = WAL');
    } catch (_) {}
    try {
      await db.rawQuery('PRAGMA synchronous = NORMAL');
    } catch (_) {}
  }

  /// Güncel v2 şemasını ve tüm sorgu indekslerini oluşturur.
  @visibleForTesting
  static Future<void> createSchema(Database db, int version) async {
    final batch = db.batch();
    batch.execute('''
      CREATE TABLE IF NOT EXISTS candle_cache (
        cache_key TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE IF NOT EXISTS signal_journal (
        id TEXT PRIMARY KEY,
        market TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        is_active INTEGER NOT NULL,
        is_weekly INTEGER NOT NULL,
        status TEXT NOT NULL DEFAULT 'open',
        payload TEXT NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE IF NOT EXISTS weekly_reports (
        id TEXT PRIMARY KEY,
        generated_at INTEGER NOT NULL,
        payload TEXT NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE IF NOT EXISTS app_settings (
        id INTEGER PRIMARY KEY CHECK (id = 1),
        payload TEXT NOT NULL,
        updated_at INTEGER NOT NULL DEFAULT 0
      )
    ''');
    batch.execute('''
      CREATE TABLE IF NOT EXISTS strategy_versions (
        version TEXT PRIMARY KEY,
        parent_version TEXT,
        created_at INTEGER NOT NULL,
        is_active INTEGER NOT NULL DEFAULT 0,
        payload TEXT NOT NULL
      )
    ''');
    batch.execute('''
      CREATE TABLE IF NOT EXISTS notifications (
        id INTEGER PRIMARY KEY,
        channel TEXT NOT NULL,
        symbol TEXT,
        dedup_key TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        payload TEXT NOT NULL
      )
    ''');
    _enqueueIndexStatements(batch);
    await batch.commit(noResult: true);
  }

  /// Eski şema sürümlerinden veri kaybı olmadan güvenli geçiş (`v1 -> v2`).
  @visibleForTesting
  static Future<void> upgradeSchema(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      if (!await _columnExists(db, 'signal_journal', 'status')) {
        await db.execute("ALTER TABLE signal_journal ADD COLUMN status TEXT NOT NULL DEFAULT 'open'");
      }
      await _backfillSignalStatuses(db);

      if (!await _columnExists(db, 'app_settings', 'updated_at')) {
        await db.execute('ALTER TABLE app_settings ADD COLUMN updated_at INTEGER NOT NULL DEFAULT 0');
      }

      final batch = db.batch();
      batch.execute('''
        CREATE TABLE IF NOT EXISTS strategy_versions (
          version TEXT PRIMARY KEY,
          parent_version TEXT,
          created_at INTEGER NOT NULL,
          is_active INTEGER NOT NULL DEFAULT 0,
          payload TEXT NOT NULL
        )
      ''');
      batch.execute('''
        CREATE TABLE IF NOT EXISTS notifications (
          id INTEGER PRIMARY KEY,
          channel TEXT NOT NULL,
          symbol TEXT,
          dedup_key TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          payload TEXT NOT NULL
        )
      ''');
      _enqueueIndexStatements(batch);
      await batch.commit(noResult: true);
    }
  }

  static void _enqueueIndexStatements(Batch batch) {
    batch.execute('CREATE INDEX IF NOT EXISTS idx_candle_cache_updated_at ON candle_cache (updated_at)');
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_signal_journal_status_created ON signal_journal (status, created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_signal_journal_active_created ON signal_journal (is_active, created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_signal_journal_active_market_created '
      'ON signal_journal (is_active, market, created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_signal_journal_market_created ON signal_journal (market, created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_signal_journal_weekly_created ON signal_journal (is_weekly, created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_signal_journal_created_at ON signal_journal (created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_weekly_reports_generated_at ON weekly_reports (generated_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_strategy_versions_active ON strategy_versions (is_active, created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_strategy_versions_created_at ON strategy_versions (created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_notifications_created_at ON notifications (created_at DESC)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_notifications_dedup_key ON notifications (dedup_key)',
    );
    batch.execute(
      'CREATE INDEX IF NOT EXISTS idx_notifications_symbol_created ON notifications (symbol, created_at DESC)',
    );
  }

  static const Set<String> _knownMigratedTables = {'signal_journal', 'app_settings'};

  static Future<bool> _columnExists(Database db, String table, String column) async {
    if (!_knownMigratedTables.contains(table)) {
      throw ArgumentError.value(table, 'table', 'Desteklenmeyen tablo adı');
    }
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    return cols.any((row) => row['name'] == column);
  }

  static Future<void> _backfillSignalStatuses(Database db) async {
    final rows = await db.query('signal_journal', columns: ['id', 'is_active', 'payload']);
    if (rows.isEmpty) return;
    final batch = db.batch();
    var hasUpdates = false;
    for (final row in rows) {
      final id = row['id'];
      if (id is! String || id.isEmpty) continue;
      final isActive = (row['is_active'] as num?)?.toInt() == 1;
      var statusName = isActive ? SignalStatus.open.name : SignalStatus.expired.name;
      final map = _decodeJsonMap(row['payload']);
      final rawStatus = map?['status'];
      if (rawStatus is String && SignalStatus.values.any((s) => s.name == rawStatus)) {
        statusName = rawStatus;
      }
      batch.update(
        'signal_journal',
        {'status': statusName},
        where: 'id = ?',
        whereArgs: [id],
      );
      hasUpdates = true;
    }
    if (hasUpdates) {
      await batch.commit(noResult: true);
    }
  }

  /// Android cihazda SQLite veritabanını açar; Web önizlemesinde veya masaüstü testte
  /// güvenli biçimde bellek içi depolara düşer.
  static Future<StorageBundle> open() async {
    if (kIsWeb) {
      return StorageBundle.inMemory();
    }
    try {
      final dbDir = await getDatabasesPath();
      final dbPath = p.join(dbDir, 'pusula_local.db');
      final db = await openDatabase(
        dbPath,
        version: schemaVersion,
        onConfigure: configureDatabase,
        onCreate: createSchema,
        onUpgrade: upgradeSchema,
        onOpen: openDatabasePragmas,
      );
      return StorageBundle.fromDatabase(db);
    } catch (_) {
      return StorageBundle.inMemory();
    }
  }

  /// Açık SQLite bağlantısını temiz biçimde kapatır.
  Future<void> close() async {
    final db = _database;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }

  /// Tüm kullanıcı verilerini (ayarlar, sinyal günlüğü, haftalık raporlar, strateji sürümleri ve bildirimler)
  /// JSON metni olarak dışa aktarır (K6).
  Future<String> exportToJson() async {
    final results = await Future.wait<Object?>([
      settingsStore.load(),
      journalStore.allSignals(),
      reportStore.allReports(),
      strategyVersionStore?.history() ?? Future.value(const <StrategyVersionRecord>[]),
      strategyVersionStore?.active() ?? Future.value(null),
      notificationStore?.recent(limit: 200) ?? Future.value(const <LocalNotificationItem>[]),
    ]);
    final settings = results[0] as AppSettings;
    final signals = results[1] as List<SignalRecord>;
    final reports = results[2] as List<WeeklyReport>;
    final versions = results[3] as List<StrategyVersionRecord>;
    final activeVersion = results[4] as StrategyVersionRecord?;
    final notifications = results[5] as List<LocalNotificationItem>;

    return const JsonEncoder.withIndent('  ').convert({
      'schemaVersion': schemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'settings': settings.toJson(),
      'signals': [for (final s in signals) s.toJson()],
      'reports': [for (final r in reports) r.toJson()],
      if (versions.isNotEmpty) 'strategyVersions': [for (final v in versions) v.toJson()],
      if (activeVersion != null) 'activeStrategyVersion': activeVersion.version,
      if (notifications.isNotEmpty) 'notifications': [for (final n in notifications) n.toJson()],
    });
  }

  /// Dışa aktarılmış JSON yedeğini atomik biçimde içe aktarır.
  Future<void> importFromJson(String jsonText) async {
    await importFromJsonWithReport(jsonText);
  }

  /// Dışa aktarılmış JSON yedeğini doğrular, bozuk tekil satırları atlayarak atomik biçimde içe aktarır
  /// ve içe aktarım raporunu döndürür.
  Future<BackupImportResult> importFromJsonWithReport(String jsonText) async {
    if (jsonText.length > maxBackupJsonChars) {
      throw const FormatException('Yedek dosyası çok büyük.');
    }
    final Object? doc;
    try {
      doc = jsonDecode(jsonText);
    } on FormatException {
      throw const FormatException('Geçersiz yedek dosyası');
    }
    if (doc is! Map) {
      throw const FormatException('Geçersiz yedek dosyası');
    }

    final rawSchemaVersion = doc['schemaVersion'];
    if (rawSchemaVersion != null) {
      if (rawSchemaVersion is! num || rawSchemaVersion.toInt() < 1 || rawSchemaVersion.toInt() > schemaVersion) {
        throw const FormatException('Desteklenmeyen yedek şema sürümü');
      }
    }

    var skipped = 0;
    AppSettings? parsedSettings;
    final rawSettings = doc['settings'];
    if (rawSettings != null) {
      if (rawSettings is Map) {
        try {
          parsedSettings = AppSettings.fromJson(rawSettings.cast<String, Object?>());
        } catch (_) {
          skipped++;
        }
      } else {
        skipped++;
      }
    }

    final parsedSignals = <SignalRecord>[];
    final rawSignals = doc['signals'];
    if (rawSignals is List) {
      if (rawSignals.length > maxBackupSignals) {
        throw const FormatException('Yedek dosyası izin verilen sinyal sınırını aşıyor.');
      }
      for (final row in rawSignals) {
        if (row is! Map) {
          skipped++;
          continue;
        }
        try {
          parsedSignals.add(SignalRecord.fromJson(row.cast<String, Object?>()));
        } catch (_) {
          skipped++;
        }
      }
    } else if (rawSignals != null) {
      skipped++;
    }

    final parsedReports = <WeeklyReport>[];
    final rawReports = doc['reports'];
    if (rawReports is List) {
      if (rawReports.length > maxBackupReports) {
        throw const FormatException('Yedek dosyası izin verilen rapor sınırını aşıyor.');
      }
      for (final row in rawReports) {
        if (row is! Map) {
          skipped++;
          continue;
        }
        try {
          parsedReports.add(WeeklyReport.fromJson(row.cast<String, Object?>()));
        } catch (_) {
          skipped++;
        }
      }
    } else if (rawReports != null) {
      skipped++;
    }

    final parsedVersions = <StrategyVersionRecord>[];
    final rawVersions = doc['strategyVersions'];
    if (rawVersions is List) {
      if (rawVersions.length > maxBackupStrategyVersions) {
        throw const FormatException('Yedek dosyası izin verilen strateji sürümü sınırını aşıyor.');
      }
      for (final row in rawVersions) {
        if (row is! Map) {
          skipped++;
          continue;
        }
        try {
          parsedVersions.add(StrategyVersionRecord.fromJson(row.cast<String, Object?>()));
        } catch (_) {
          skipped++;
        }
      }
    } else if (rawVersions != null) {
      skipped++;
    }
    final rawActiveVer = doc['activeStrategyVersion'] is String ? (doc['activeStrategyVersion'] as String).trim() : null;
    final activeVer = (rawActiveVer != null && parsedVersions.any((v) => v.version == rawActiveVer))
        ? rawActiveVer
        : null;

    final parsedNotifications = <LocalNotificationItem>[];
    final rawNotifications = doc['notifications'];
    if (rawNotifications is List) {
      if (rawNotifications.length > maxBackupNotifications) {
        throw const FormatException('Yedek dosyası izin verilen bildirim sınırını aşıyor.');
      }
      for (final row in rawNotifications) {
        if (row is! Map) {
          skipped++;
          continue;
        }
        try {
          parsedNotifications.add(LocalNotificationItem.fromJson(row.cast<String, Object?>()));
        } catch (_) {
          skipped++;
        }
      }
    } else if (rawNotifications != null) {
      skipped++;
    }

    final db = _database;
    if (db != null) {
      await db.transaction((txn) async {
        if (parsedSettings != null) {
          await SqliteSettingsStore.saveWithExecutor(txn, parsedSettings);
        }
        if (parsedSignals.isNotEmpty) {
          await SqliteSignalJournalStore.saveAllWithExecutor(txn, parsedSignals);
        }
        if (parsedReports.isNotEmpty) {
          await SqliteWeeklyReportStore.saveAllWithExecutor(txn, parsedReports);
        }
        if (parsedVersions.isNotEmpty) {
          await SqliteStrategyVersionStore.saveAllWithExecutor(
            txn,
            parsedVersions,
            activeVersion: activeVer,
          );
        }
        if (parsedNotifications.isNotEmpty) {
          await SqliteNotificationStore.saveAllWithExecutor(txn, parsedNotifications);
        }
      });
    } else {
      if (parsedSettings != null) {
        await settingsStore.save(parsedSettings);
      }
      if (parsedSignals.isNotEmpty) {
        final js = journalStore;
        if (js is SqliteSignalJournalStore) {
          await js.saveAll(parsedSignals);
        } else {
          for (final s in parsedSignals) {
            await js.save(s);
          }
        }
      }
      if (parsedReports.isNotEmpty) {
        final rs = reportStore;
        if (rs is SqliteWeeklyReportStore) {
          await rs.saveAll(parsedReports);
        } else {
          for (final r in parsedReports) {
            await rs.save(r);
          }
        }
      }
      final vs = strategyVersionStore;
      if (vs != null && parsedVersions.isNotEmpty) {
        final ordered = parsedVersions.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
        for (final v in ordered) {
          await vs.applyNewVersion(v);
        }
        if (activeVer != null) {
          await vs.rollbackToVersion(activeVer);
        }
      }
      final ns = notificationStore;
      if (ns != null && parsedNotifications.isNotEmpty) {
        await ns.saveAll(parsedNotifications);
      }
    }

    return BackupImportResult(
      settingsImported: parsedSettings != null,
      signalsImported: parsedSignals.length,
      reportsImported: parsedReports.length,
      strategyVersionsImported: parsedVersions.length,
      notificationsImported: parsedNotifications.length,
      skippedMalformedCount: skipped,
    );
  }

  /// Tüm yerel uygulama verilerini (mum önbelleği, sinyal günlüğü, haftalık raporlar,
  /// ayarlar, strateji sürümleri ve bildirim geçmişi) atomik biçimde siler.
  Future<void> clearAllData() async {
    final db = _database;
    if (db != null) {
      await db.transaction((txn) async {
        final batch = txn.batch();
        batch.delete('candle_cache');
        batch.delete('signal_journal');
        batch.delete('weekly_reports');
        batch.delete('app_settings');
        batch.delete('strategy_versions');
        batch.delete('notifications');
        await batch.commit(noResult: true);
      });
      return;
    }

    await candleCache.clear();
    await journalStore.clear();
    await reportStore.clear();
    await notificationStore?.clear();
    final ss = settingsStore;
    if (ss is SqliteSettingsStore) {
      await ss.clear();
    } else if (ss is MemorySettingsStore) {
      await ss.clear();
    } else {
      await ss.save(const AppSettings());
    }
    final vs = strategyVersionStore;
    if (vs is SqliteStrategyVersionStore) {
      await vs.clear();
    } else if (vs is MemoryStrategyVersionStore) {
      await vs.clear();
    }
  }
}

Map<String, Object?>? _decodeJsonMap(Object? raw) {
  if (raw is! String || raw.isEmpty) return null;
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return decoded.cast<String, Object?>();
    }
  } catch (_) {}
  return null;
}

/// SQLite tabanlı mum önbelleği (`CandleCache`).
class SqliteCandleCache implements CandleCache {
  SqliteCandleCache(this._db);
  final Database _db;

  @override
  Future<CandleSeries?> read(String key) async {
    final rows = await _db.query(
      'candle_cache',
      columns: ['payload'],
      where: 'cache_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    final map = _decodeJsonMap(rows.first['payload']);
    if (map == null) {
      await _deleteCorruptRow(key);
      return null;
    }
    try {
      return CandleSeries.fromJson(map);
    } catch (_) {
      await _deleteCorruptRow(key);
      return null;
    }
  }

  Future<void> _deleteCorruptRow(String key) async {
    try {
      await _db.delete('candle_cache', where: 'cache_key = ?', whereArgs: [key]);
    } catch (_) {}
  }

  @override
  Future<void> write(String key, CandleSeries series) async {
    await _db.insert(
      'candle_cache',
      _toRow(key, series),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Birden fazla mum serisini tek işlem (transaction + batch) içinde önbelleğe yazar.
  Future<void> writeAll(Map<String, CandleSeries> entries) async {
    if (entries.isEmpty) return;
    await _db.transaction((txn) async {
      final batch = txn.batch();
      for (final e in entries.entries) {
        batch.insert(
          'candle_cache',
          _toRow(e.key, e.value),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  /// Verilen tarihten eski önbellek kayıtlarını indeks üzerinden siler.
  Future<int> pruneOlderThan(DateTime cutoff) async {
    return _db.delete(
      'candle_cache',
      where: 'updated_at < ?',
      whereArgs: [cutoff.toUtc().millisecondsSinceEpoch],
    );
  }

  static Map<String, Object?> _toRow(String key, CandleSeries series) => {
        'cache_key': key,
        'payload': jsonEncode(series.toJson()),
        'updated_at': series.fetchedAt.toUtc().millisecondsSinceEpoch,
      };

  @override
  Future<void> clear() async {
    await _db.delete('candle_cache');
  }
}

/// SQLite tabanlı sinyal günlüğü (`SignalJournalStore`).
class SqliteSignalJournalStore implements SignalJournalStore {
  SqliteSignalJournalStore(this._db);
  final Database _db;

  static Map<String, Object?> _toRow(SignalRecord record) => {
        'id': record.id,
        'market': record.instrument.market.name,
        'created_at': record.createdAt.toUtc().millisecondsSinceEpoch,
        'is_active': record.isActive ? 1 : 0,
        'is_weekly': record.isWeeklyProposal ? 1 : 0,
        'status': record.status.name,
        'payload': jsonEncode(record.toJson()),
      };

  static SignalRecord? _tryDecode(Object? raw) {
    final map = _decodeJsonMap(raw);
    if (map == null) return null;
    try {
      return SignalRecord.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static List<SignalRecord> _decodeRows(List<Map<String, Object?>> rows) {
    final out = <SignalRecord>[];
    for (final row in rows) {
      final parsed = _tryDecode(row['payload']);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  /// Verilen executor üzerinde toplu yazım gerçekleştirir (mevcut transaction ile uyumlu).
  static Future<void> saveAllWithExecutor(DatabaseExecutor executor, List<SignalRecord> records) async {
    if (records.isEmpty) return;
    final batch = executor.batch();
    for (final record in records) {
      batch.insert(
        'signal_journal',
        _toRow(record),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> save(SignalRecord record) async {
    await _db.insert(
      'signal_journal',
      _toRow(record),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Birden fazla sinyal kaydını tek işlem (transaction + batch) içinde kaydeder.
  Future<void> saveAll(Iterable<SignalRecord> records) async {
    final list = records.toList();
    if (list.isEmpty) return;
    await _db.transaction((txn) => saveAllWithExecutor(txn, list));
  }

  @override
  Future<SignalRecord?> byId(String id) async {
    final rows = await _db.query(
      'signal_journal',
      columns: ['payload'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return _tryDecode(rows.first['payload']);
  }

  @override
  Future<List<SignalRecord>> activeSignals({Market? market}) async {
    final where = market == null ? 'is_active = 1' : 'is_active = 1 AND market = ?';
    final args = market == null ? null : [market.name];
    final rows = await _db.query(
      'signal_journal',
      columns: ['payload'],
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
    return _decodeRows(rows);
  }

  /// Belirli bir [SignalStatus] durumundaki sinyalleri indeksli biçimde döndürür.
  Future<List<SignalRecord>> signalsByStatus(SignalStatus status, {Market? market}) async {
    final where = market == null ? 'status = ?' : 'status = ? AND market = ?';
    final args = market == null ? [status.name] : [status.name, market.name];
    final rows = await _db.query(
      'signal_journal',
      columns: ['payload'],
      where: where,
      whereArgs: args,
      orderBy: 'created_at DESC',
    );
    return _decodeRows(rows);
  }

  @override
  Future<List<SignalRecord>> allSignals({
    Market? market,
    DateTime? since,
    DateTime? until,
    bool? weeklyProposalsOnly,
  }) async {
    final clauses = <String>[];
    final args = <Object?>[];
    if (market != null) {
      clauses.add('market = ?');
      args.add(market.name);
    }
    if (since != null) {
      clauses.add('created_at >= ?');
      args.add(since.toUtc().millisecondsSinceEpoch);
    }
    if (until != null) {
      clauses.add('created_at <= ?');
      args.add(until.toUtc().millisecondsSinceEpoch);
    }
    if (weeklyProposalsOnly != null) {
      clauses.add('is_weekly = ?');
      args.add(weeklyProposalsOnly ? 1 : 0);
    }
    final rows = await _db.query(
      'signal_journal',
      columns: ['payload'],
      where: clauses.isEmpty ? null : clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'created_at DESC',
    );
    return _decodeRows(rows);
  }

  @override
  Future<void> clear() async {
    await _db.delete('signal_journal');
  }
}

/// SQLite tabanlı haftalık rapor arşivi (`WeeklyReportStore`).
class SqliteWeeklyReportStore implements WeeklyReportStore {
  SqliteWeeklyReportStore(this._db);
  final Database _db;

  static Map<String, Object?> _toRow(WeeklyReport report) => {
        'id': report.id,
        'generated_at': report.generatedAt.toUtc().millisecondsSinceEpoch,
        'payload': jsonEncode(report.toJson()),
      };

  static WeeklyReport? _tryDecode(Object? raw) {
    final map = _decodeJsonMap(raw);
    if (map == null) return null;
    try {
      return WeeklyReport.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAllWithExecutor(DatabaseExecutor executor, List<WeeklyReport> reports) async {
    if (reports.isEmpty) return;
    final batch = executor.batch();
    for (final report in reports) {
      batch.insert(
        'weekly_reports',
        _toRow(report),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<void> save(WeeklyReport report) async {
    await _db.insert(
      'weekly_reports',
      _toRow(report),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Birden fazla haftalık raporu tek işlem (transaction + batch) içinde kaydeder.
  Future<void> saveAll(Iterable<WeeklyReport> reports) async {
    final list = reports.toList();
    if (list.isEmpty) return;
    await _db.transaction((txn) => saveAllWithExecutor(txn, list));
  }

  /// Rapor kimliğinin arşivde var olup olmadığını payload JSON'u çözmeden kontrol eder.
  Future<bool> exists(String id) async {
    final rows = await _db.query(
      'weekly_reports',
      columns: ['id'],
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<WeeklyReport?> latest() async {
    final topRows = await _db.query(
      'weekly_reports',
      columns: ['payload'],
      orderBy: 'generated_at DESC',
      limit: 5,
    );
    for (final r in topRows) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) return parsed;
    }
    if (topRows.length < 5) return null;

    final allRows = await _db.query(
      'weekly_reports',
      columns: ['payload'],
      orderBy: 'generated_at DESC',
    );
    for (final r in allRows) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) return parsed;
    }
    return null;
  }

  @override
  Future<List<WeeklyReport>> allReports() async {
    final rows = await _db.query(
      'weekly_reports',
      columns: ['payload'],
      orderBy: 'generated_at DESC',
    );
    final out = <WeeklyReport>[];
    for (final r in rows) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  @override
  Future<void> clear() async {
    await _db.delete('weekly_reports');
  }
}

/// SQLite tabanlı ayarlar deposu (`SettingsStore`).
class SqliteSettingsStore implements SettingsStore {
  SqliteSettingsStore(this._db);
  final Database _db;

  static Future<void> saveWithExecutor(DatabaseExecutor executor, AppSettings settings) async {
    await executor.insert(
      'app_settings',
      {
        'id': 1,
        'payload': jsonEncode(settings.toJson()),
        'updated_at': DateTime.now().toUtc().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<AppSettings> load() async {
    final rows = await _db.query('app_settings', columns: ['payload'], where: 'id = 1', limit: 1);
    if (rows.isEmpty) return const AppSettings();
    final map = _decodeJsonMap(rows.first['payload']);
    if (map == null) return const AppSettings();
    try {
      return AppSettings.fromJson(map);
    } catch (_) {
      return const AppSettings();
    }
  }

  @override
  Future<void> save(AppSettings settings) async {
    await saveWithExecutor(_db, settings);
  }

  /// Kayıtlı kullanıcı ayarlarını siler (sonraki okumada varsayılan döner).
  Future<void> clear() async {
    await _db.delete('app_settings');
  }
}

/// SQLite tabanlı sürümlü strateji yapılandırma deposu (`StrategyVersionStore`).
class SqliteStrategyVersionStore implements StrategyVersionStore {
  SqliteStrategyVersionStore(this._db);
  final Database _db;

  static Map<String, Object?> _toRow(StrategyVersionRecord record, {required bool isActive}) => {
        'version': record.version,
        'parent_version': record.parentVersion,
        'created_at': record.createdAt.toUtc().millisecondsSinceEpoch,
        'is_active': isActive ? 1 : 0,
        'payload': jsonEncode(record.toJson()),
      };

  static StrategyVersionRecord? _tryDecode(Object? raw) {
    final map = _decodeJsonMap(raw);
    if (map == null) return null;
    try {
      return StrategyVersionRecord.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAllWithExecutor(
    DatabaseExecutor executor,
    List<StrategyVersionRecord> versions, {
    String? activeVersion,
  }) async {
    if (versions.isEmpty) return;
    final ordered = versions.toList()..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final effectiveActive = activeVersion ?? ordered.last.version;
    await executor.update('strategy_versions', {'is_active': 0}, where: 'is_active = 1');
    final batch = executor.batch();
    for (final v in ordered) {
      batch.insert(
        'strategy_versions',
        _toRow(v, isActive: v.version == effectiveActive),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  @override
  Future<StrategyVersionRecord> active() async {
    final activeRows = await _db.query(
      'strategy_versions',
      columns: ['payload'],
      where: 'is_active = 1',
      orderBy: 'created_at DESC',
      limit: 1,
    );
    for (final r in activeRows) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) return parsed;
    }

    final all = await _db.query(
      'strategy_versions',
      columns: ['payload'],
      orderBy: 'created_at DESC',
    );
    for (final r in all) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) return parsed;
    }
    return StrategyVersionRecord.baseline();
  }

  @override
  Future<List<StrategyVersionRecord>> history() async {
    final rows = await _db.query(
      'strategy_versions',
      columns: ['payload'],
      orderBy: 'created_at DESC',
    );
    final out = <StrategyVersionRecord>[];
    for (final r in rows) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) out.add(parsed);
    }
    if (out.isEmpty) {
      return [StrategyVersionRecord.baseline()];
    }
    return List.unmodifiable(out);
  }

  @override
  Future<void> applyNewVersion(StrategyVersionRecord nextVersion) async {
    await _db.transaction((txn) async {
      final existing = await txn.query('strategy_versions', columns: ['version'], limit: 1);
      if (existing.isEmpty && nextVersion.version != kStrategyVersion) {
        final base = StrategyVersionRecord.baseline();
        await txn.insert(
          'strategy_versions',
          _toRow(base, isActive: false),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await txn.update('strategy_versions', {'is_active': 0}, where: 'is_active = 1');
      await txn.insert(
        'strategy_versions',
        _toRow(nextVersion, isActive: true),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
  }

  @override
  Future<StrategyVersionRecord?> rollbackToPrevious() async {
    final current = await active();
    if (current.parentVersion != null) {
      return rollbackToVersion(current.parentVersion!);
    }
    final list = await history();
    final idx = list.indexWhere((v) => v.version == current.version);
    if (idx >= 0 && idx + 1 < list.length) {
      return rollbackToVersion(list[idx + 1].version);
    }
    return null;
  }

  @override
  Future<StrategyVersionRecord?> rollbackToVersion(String version) async {
    return _db.transaction((txn) async {
      final rows = await txn.query(
        'strategy_versions',
        columns: ['payload'],
        where: 'version = ?',
        whereArgs: [version],
        limit: 1,
      );
      if (rows.isEmpty) return null;
      final parsed = _tryDecode(rows.first['payload']);
      if (parsed == null) return null;
      await txn.update('strategy_versions', {'is_active': 0}, where: 'is_active = 1');
      await txn.update(
        'strategy_versions',
        {'is_active': 1},
        where: 'version = ?',
        whereArgs: [version],
      );
      return parsed;
    });
  }

  /// Kayıtlı tüm strateji sürümlerini siler (sonraki okumada taban sürüm döner).
  Future<void> clear() async {
    await _db.delete('strategy_versions');
  }
}

/// SQLite tabanlı yerel bildirim geçmişi deposu (`NotificationStore`).
class SqliteNotificationStore implements NotificationStore {
  SqliteNotificationStore(this._db, {this.maxRetained = 200});

  final Database _db;
  final int maxRetained;

  static Map<String, Object?> _toRow(LocalNotificationItem item) => {
        'id': item.id,
        'channel': item.channel.name,
        'symbol': item.symbol,
        'dedup_key': item.dedupKey,
        'created_at': item.createdAt.toUtc().millisecondsSinceEpoch,
        'payload': jsonEncode(item.toJson()),
      };

  static LocalNotificationItem? _tryDecode(Object? raw) {
    final map = _decodeJsonMap(raw);
    if (map == null) return null;
    try {
      return LocalNotificationItem.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> saveAllWithExecutor(
    DatabaseExecutor executor,
    List<LocalNotificationItem> items, {
    int maxRetained = 200,
  }) async {
    if (items.isEmpty) return;
    final batch = executor.batch();
    for (final item in items) {
      batch.insert(
        'notifications',
        _toRow(item),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
    await _pruneOldRows(executor, maxRetained: maxRetained);
  }

  static Future<void> _pruneOldRows(DatabaseExecutor executor, {required int maxRetained}) async {
    if (maxRetained <= 0) return;
    await executor.rawDelete(
      'DELETE FROM notifications WHERE id NOT IN '
      '(SELECT id FROM notifications ORDER BY created_at DESC, id DESC LIMIT ?)',
      [maxRetained],
    );
  }

  @override
  Future<void> save(LocalNotificationItem item) async {
    await _db.transaction((txn) => saveAllWithExecutor(txn, [item], maxRetained: maxRetained));
  }

  @override
  Future<void> saveAll(Iterable<LocalNotificationItem> items) async {
    final list = items.toList();
    if (list.isEmpty) return;
    await _db.transaction((txn) => saveAllWithExecutor(txn, list, maxRetained: maxRetained));
  }

  @override
  Future<List<LocalNotificationItem>> recent({int limit = 50}) async {
    final rows = await _db.query(
      'notifications',
      columns: ['payload'],
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    final out = <LocalNotificationItem>[];
    for (final r in rows) {
      final parsed = _tryDecode(r['payload']);
      if (parsed != null) out.add(parsed);
    }
    return List.unmodifiable(out);
  }

  @override
  Future<bool> hasDedupKey(String dedupKey) async {
    final rows = await _db.query(
      'notifications',
      columns: ['id'],
      where: 'dedup_key = ?',
      whereArgs: [dedupKey],
      limit: 1,
    );
    return rows.isNotEmpty;
  }

  @override
  Future<void> clear() async {
    await _db.delete('notifications');
  }
}
