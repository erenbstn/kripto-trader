import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pusula_app/src/notifications/notification_engine.dart';
import 'package:pusula_app/src/storage/app_settings.dart';
import 'package:pusula_app/src/storage/sqlite_storage.dart';
import 'package:pusula_core/pusula_core.dart';
import 'package:sqflite/sqflite.dart';

/// sqflite [Database] sözleşmesini bellek içinde tam olarak simüle eden test veritabanı.
/// SQLite DDL, PRAGMA, index, transaction (atomik geri alma) ve batch çağrılarını doğrular.
class _FakeSqliteDatabase implements Database {
  final Map<String, List<String>> tables = {};
  final Map<String, List<Map<String, Object?>>> rows = {};
  final Set<String> indexes = {};
  final List<String> executedPragmas = [];
  final List<String> rawQueryPragmas = [];
  final Set<String> failPragmas = {};

  int transactionCount = 0;
  int batchCommitCount = 0;
  bool inTransaction = false;
  bool failNextCommit = false;

  @override
  bool isOpen = true;

  @override
  String get path => ':memory:';

  @override
  Future<void> close() async {
    isOpen = false;
  }

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) async {
    _applySql(sql, arguments);
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) async {
    final trimmed = sql.trim();
    final upper = trimmed.toUpperCase();
    if (upper.startsWith('PRAGMA TABLE_INFO(')) {
      final table = trimmed.substring(trimmed.indexOf('(') + 1, trimmed.indexOf(')')).trim();
      final cols = tables[table] ?? const [];
      return [
        for (var i = 0; i < cols.length; i++) {'cid': i, 'name': cols[i]},
      ];
    }
    if (upper.startsWith('PRAGMA ')) {
      rawQueryPragmas.add(trimmed);
      for (final f in failPragmas) {
        if (upper.contains(f.toUpperCase())) {
          throw StateError('Simulated pragma failure: $trimmed');
        }
      }
      return [
        {'result': 'ok'},
      ];
    }
    return const [];
  }

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) async {
    final upper = sql.trim().toUpperCase();
    if (upper.startsWith('DELETE FROM NOTIFICATIONS WHERE ID NOT IN')) {
      final limit = (arguments != null && arguments.isNotEmpty) ? (arguments.first as num).toInt() : 200;
      final list = rows['notifications'] ?? [];
      if (list.length <= limit) return 0;
      list.sort((a, b) {
        final cmp = ((b['created_at'] as num?) ?? 0).compareTo((a['created_at'] as num?) ?? 0);
        if (cmp != 0) return cmp;
        return ((b['id'] as num?) ?? 0).compareTo((a['id'] as num?) ?? 0);
      });
      final removed = list.length - limit;
      rows['notifications'] = list.sublist(0, limit);
      return removed;
    }
    return 0;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final source = List<Map<String, Object?>>.from(rows[table] ?? const []);
    final filtered = [
      for (final r in source)
        if (_matchesWhere(r, where, whereArgs)) Map<String, Object?>.from(r),
    ];
    if (orderBy != null && orderBy.trim().isNotEmpty) {
      _sortRows(filtered, orderBy);
    }
    final sliced = (limit != null && filtered.length > limit) ? filtered.sublist(0, limit) : filtered;
    if (columns == null) return sliced;
    return [
      for (final r in sliced) {for (final c in columns) c: r[c]},
    ];
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    _insertRow(table, values, conflictAlgorithm: conflictAlgorithm);
    return 1;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final list = rows[table];
    if (list == null) return 0;
    var count = 0;
    for (final r in list) {
      if (_matchesWhere(r, where, whereArgs)) {
        r.addAll(values);
        count++;
      }
    }
    return count;
  }

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) async {
    final list = rows[table];
    if (list == null) return 0;
    final before = list.length;
    list.removeWhere((r) => _matchesWhere(r, where, whereArgs));
    return before - list.length;
  }

  @override
  Batch batch() => _FakeBatch(this);

  @override
  Future<T> transaction<T>(Future<T> Function(Transaction txn) action, {bool? exclusive}) async {
    if (inTransaction) {
      throw StateError('Nested db.transaction detected (deadlocks in sqflite)!');
    }
    inTransaction = true;
    transactionCount++;
    final snapshotTables = {
      for (final e in tables.entries) e.key: List<String>.from(e.value),
    };
    final snapshotRows = {
      for (final e in rows.entries)
        e.key: [for (final r in e.value) Map<String, Object?>.from(r)],
    };
    final snapshotIndexes = Set<String>.from(indexes);
    try {
      final result = await action(_FakeTransaction(this));
      return result;
    } catch (_) {
      tables
        ..clear()
        ..addAll(snapshotTables);
      rows
        ..clear()
        ..addAll(snapshotRows);
      indexes
        ..clear()
        ..addAll(snapshotIndexes);
      rethrow;
    } finally {
      inTransaction = false;
    }
  }

  void _applySql(String sql, List<Object?>? arguments) {
    final trimmed = sql.trim().replaceAll(RegExp(r'\s+'), ' ');
    final upper = trimmed.toUpperCase();
    if (upper.startsWith('PRAGMA ')) {
      executedPragmas.add(trimmed);
      return;
    }
    if (upper.startsWith('CREATE TABLE ')) {
      final match = RegExp(r'^CREATE TABLE (?:IF NOT EXISTS )?(\w+)\s*\((.+)\)$', caseSensitive: false)
          .firstMatch(trimmed);
      if (match != null) {
        final name = match.group(1)!;
        if (!tables.containsKey(name)) {
          final body = match.group(2)!;
          final cols = <String>[];
          for (final part in body.split(',')) {
            final colName = part.trim().split(' ').first.trim();
            if (colName.isNotEmpty && !colName.toUpperCase().startsWith('CHECK')) {
              cols.add(colName);
            }
          }
          tables[name] = cols;
          rows[name] = [];
        }
      }
      return;
    }
    if (upper.startsWith('ALTER TABLE ')) {
      final match = RegExp(r'^ALTER TABLE (\w+) ADD COLUMN (\w+)', caseSensitive: false).firstMatch(trimmed);
      if (match != null) {
        final table = match.group(1)!;
        final col = match.group(2)!;
        final cols = tables.putIfAbsent(table, () => []);
        if (!cols.contains(col)) cols.add(col);
        for (final r in rows[table] ?? const <Map<String, Object?>>[]) {
          r.putIfAbsent(col, () => col == 'status' ? 'open' : 0);
        }
      }
      return;
    }
    if (upper.startsWith('CREATE INDEX ')) {
      final match = RegExp(r'^CREATE INDEX (?:IF NOT EXISTS )?(\w+)\s+ON', caseSensitive: false).firstMatch(trimmed);
      if (match != null) {
        indexes.add(match.group(1)!);
      }
    }
  }

  void _insertRow(
    String table,
    Map<String, Object?> values, {
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    final pk = _primaryKeyFor(table);
    final list = rows.putIfAbsent(table, () => []);
    final keyVal = values[pk];
    final idx = list.indexWhere((r) => r[pk] == keyVal);
    if (idx >= 0) {
      if (conflictAlgorithm == ConflictAlgorithm.ignore) return;
      list[idx] = Map<String, Object?>.from(values);
    } else {
      list.add(Map<String, Object?>.from(values));
    }
  }

  static String _primaryKeyFor(String table) {
    switch (table) {
      case 'candle_cache':
        return 'cache_key';
      case 'strategy_versions':
        return 'version';
      default:
        return 'id';
    }
  }

  static bool _matchesWhere(Map<String, Object?> row, String? where, List<Object?>? args) {
    if (where == null || where.trim().isEmpty) return true;
    final parts = where.split(RegExp(r'\s+AND\s+', caseSensitive: false));
    var argIdx = 0;
    for (final rawClause in parts) {
      final clause = rawClause.trim();
      final eqMatch = RegExp(r'^(\w+)\s*=\s*\?$').firstMatch(clause);
      if (eqMatch != null) {
        final col = eqMatch.group(1)!;
        final expected = args![argIdx++];
        if (row[col] != expected) return false;
        continue;
      }
      final eqLiteral = RegExp(r'^(\w+)\s*=\s*(\d+)$').firstMatch(clause);
      if (eqLiteral != null) {
        final col = eqLiteral.group(1)!;
        final expected = int.parse(eqLiteral.group(2)!);
        if (row[col] != expected) return false;
        continue;
      }
      final gteMatch = RegExp(r'^(\w+)\s*>=\s*\?$').firstMatch(clause);
      if (gteMatch != null) {
        final col = gteMatch.group(1)!;
        final bound = args![argIdx++] as num;
        final val = row[col] as num?;
        if (val == null || val < bound) return false;
        continue;
      }
      final lteMatch = RegExp(r'^(\w+)\s*<=\s*\?$').firstMatch(clause);
      if (lteMatch != null) {
        final col = lteMatch.group(1)!;
        final bound = args![argIdx++] as num;
        final val = row[col] as num?;
        if (val == null || val > bound) return false;
        continue;
      }
      final ltMatch = RegExp(r'^(\w+)\s*<\s*\?$').firstMatch(clause);
      if (ltMatch != null) {
        final col = ltMatch.group(1)!;
        final bound = args![argIdx++] as num;
        final val = row[col] as num?;
        if (val == null || val >= bound) return false;
        continue;
      }
    }
    return true;
  }

  static void _sortRows(List<Map<String, Object?>> list, String orderBy) {
    final specs = [
      for (final part in orderBy.split(','))
        (
          col: part.trim().split(RegExp(r'\s+')).first,
          desc: part.trim().toUpperCase().endsWith('DESC'),
        ),
    ];
    list.sort((a, b) {
      for (final s in specs) {
        final av = a[s.col];
        final bv = b[s.col];
        if (av is Comparable && bv is Comparable) {
          final cmp = av.compareTo(bv);
          if (cmp != 0) return s.desc ? -cmp : cmp;
        }
      }
      return 0;
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeTransaction implements Transaction {
  _FakeTransaction(this._db);
  final _FakeSqliteDatabase _db;

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) => _db.execute(sql, arguments);

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) => _db.rawQuery(sql, arguments);

  @override
  Future<int> rawDelete(String sql, [List<Object?>? arguments]) => _db.rawDelete(sql, arguments);

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) =>
      _db.query(
        table,
        distinct: distinct,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        groupBy: groupBy,
        having: having,
        orderBy: orderBy,
        limit: limit,
        offset: offset,
      );

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) =>
      _db.insert(table, values, nullColumnHack: nullColumnHack, conflictAlgorithm: conflictAlgorithm);

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) =>
      _db.update(table, values, where: where, whereArgs: whereArgs, conflictAlgorithm: conflictAlgorithm);

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _db.delete(table, where: where, whereArgs: whereArgs);

  @override
  Batch batch() => _db.batch();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeBatch implements Batch {
  _FakeBatch(this._db);
  final _FakeSqliteDatabase _db;
  final List<Future<void> Function()> _ops = [];

  @override
  void execute(String sql, [List<Object?>? arguments]) {
    _ops.add(() => _db.execute(sql, arguments));
  }

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _ops.add(() => _db.insert(table, values, nullColumnHack: nullColumnHack, conflictAlgorithm: conflictAlgorithm));
  }

  @override
  void update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _ops.add(() => _db.update(table, values, where: where, whereArgs: whereArgs, conflictAlgorithm: conflictAlgorithm));
  }

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) {
    _ops.add(() => _db.delete(table, where: where, whereArgs: whereArgs));
  }

  @override
  Future<List<Object?>> commit({bool? exclusive, bool? noResult, bool? continueOnError}) async {
    _db.batchCommitCount++;
    if (_db.failNextCommit) {
      _db.failNextCommit = false;
      throw StateError('Simulated SQLite batch commit failure');
    }
    for (final op in _ops) {
      await op();
    }
    return const [];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SignalRecord _makeSignal(
  String id, {
  Instrument instrument = const Instrument.crypto('BTCUSDT', name: 'Bitcoin'),
  SignalStatus status = SignalStatus.open,
  bool isWeeklyProposal = false,
  DateTime? createdAt,
}) {
  final ts = (createdAt ?? DateTime.utc(2026, 5, 1, 10, 0)).toUtc();
  return SignalRecord(
    id: id,
    instrument: instrument,
    interval: BarInterval.h1,
    strategy: SetupType.orb,
    allSetups: const [SetupType.orb],
    strategyVersion: kStrategyVersion,
    entryZoneLow: 99.0,
    entryZoneHigh: 101.0,
    entryPrice: 100.0,
    initialStop: 95.0,
    currentStop: 95.0,
    target1: 105.0,
    target2: 110.0,
    rewardRisk: 2.0,
    confidence: const ConfidenceBreakdown(
      setupConfluence: 20,
      volumeConfirmation: 10,
      regimeAlignment: 15,
      higherTimeframeAlignment: 15,
      monteCarloScore: 10,
      rewardRiskScore: 10,
      reasons: ['test'],
    ),
    rationale: 'test',
    invalidationRule: 'test',
    regime: MarketRegime.bull,
    dataSource: 'test',
    dataAgeMs: 0,
    dataStale: false,
    createdAt: ts,
    expiresAt: ts.add(const Duration(hours: 24)),
    status: status,
    isWeeklyProposal: isWeeklyProposal,
    closedAt: status.isTerminal ? ts.add(const Duration(hours: 4)) : null,
    realizedR: status.isTerminal ? 1.5 : null,
    realizedPct: status.isTerminal ? 3.0 : null,
  );
}

WeeklyReport _makeReport(String id, DateTime generatedAt) {
  final alloc = const PortfolioWeightAllocator().allocate(
    const [],
    appetite: RiskAppetite.balanced,
    totalBudget: 100000,
  );
  return WeeklyReport(
    id: id,
    weekStart: generatedAt.subtract(const Duration(days: 7)),
    weekEnd: generatedAt,
    generatedAt: generatedAt,
    lastWeekReview: const LastWeekReview.empty(),
    shortTermReport: const ShortTermWeeklyReport(
      crypto: ShortTermMarketSummary.empty(Market.crypto),
      bist: ShortTermMarketSummary.empty(Market.bist),
    ),
    newAllocation: alloc,
  );
}

CandleSeries _makeSeries(Instrument ins, DateTime fetchedAt) => CandleSeries(
      instrument: ins,
      interval: BarInterval.h1,
      closed: [
        Candle(
          openTimeMs: fetchedAt.subtract(const Duration(hours: 1)).millisecondsSinceEpoch,
          open: 100,
          high: 102,
          low: 99,
          close: 101,
          volume: 500,
          quoteVolume: 50500,
        ),
      ],
      forming: null,
      lastPrice: 101,
      source: 'binance',
      fetchedAt: fetchedAt,
      dataDelay: Duration.zero,
    );

void main() {
  group('SQLite Şema, PRAGMA ve Geçiş Güvenliği', () {
    test('configureDatabase, openDatabasePragmas ve createSchema tüm tabloları ve indeksleri kurar', () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.configureDatabase(db);
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      await StorageBundle.openDatabasePragmas(db);

      expect(db.executedPragmas, contains('PRAGMA foreign_keys = ON'));
      expect(db.rawQueryPragmas, contains('PRAGMA busy_timeout = 5000'));
      expect(db.rawQueryPragmas, contains('PRAGMA journal_mode = WAL'));
      expect(db.rawQueryPragmas, contains('PRAGMA synchronous = NORMAL'));

      expect(
        db.tables.keys,
        containsAll([
          'candle_cache',
          'signal_journal',
          'weekly_reports',
          'app_settings',
          'strategy_versions',
          'notifications',
        ]),
      );
      expect(db.tables['signal_journal'], contains('status'));
      expect(db.tables['app_settings'], contains('updated_at'));

      expect(
        db.indexes,
        containsAll([
          'idx_candle_cache_updated_at',
          'idx_signal_journal_status_created',
          'idx_signal_journal_active_created',
          'idx_signal_journal_active_market_created',
          'idx_signal_journal_market_created',
          'idx_signal_journal_weekly_created',
          'idx_signal_journal_created_at',
          'idx_weekly_reports_generated_at',
          'idx_strategy_versions_active',
          'idx_strategy_versions_created_at',
          'idx_notifications_created_at',
          'idx_notifications_dedup_key',
          'idx_notifications_symbol_created',
        ]),
      );

      // WAL hatası açılsa bile openDatabasePragmas çökmez
      db.failPragmas.add('journal_mode');
      await StorageBundle.openDatabasePragmas(db);
    });

    test('v1 -> v2 upgradeSchema mevcut satırları korur, status sütununu doldurur ve idempotenttir', () async {
      final db = _FakeSqliteDatabase();
      // v1 şemasını elle kur
      await db.execute('''
        CREATE TABLE candle_cache (
          cache_key TEXT PRIMARY KEY,
          payload TEXT NOT NULL,
          updated_at INTEGER NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE signal_journal (
          id TEXT PRIMARY KEY,
          market TEXT NOT NULL,
          created_at INTEGER NOT NULL,
          is_active INTEGER NOT NULL,
          is_weekly INTEGER NOT NULL,
          payload TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE weekly_reports (
          id TEXT PRIMARY KEY,
          generated_at INTEGER NOT NULL,
          payload TEXT NOT NULL
        )
      ''');
      await db.execute('''
        CREATE TABLE app_settings (
          id INTEGER PRIMARY KEY CHECK (id = 1),
          payload TEXT NOT NULL
        )
      ''');

      final t1Sig = _makeSignal('sig_t1', status: SignalStatus.target1);
      final stopSig = _makeSignal('sig_stop', status: SignalStatus.stop);
      await db.insert('signal_journal', {
        'id': t1Sig.id,
        'market': 'crypto',
        'created_at': t1Sig.createdAt.millisecondsSinceEpoch,
        'is_active': 1,
        'is_weekly': 0,
        'payload': jsonEncode(t1Sig.toJson()),
      });
      await db.insert('signal_journal', {
        'id': stopSig.id,
        'market': 'crypto',
        'created_at': stopSig.createdAt.millisecondsSinceEpoch,
        'is_active': 0,
        'is_weekly': 0,
        'payload': jsonEncode(stopSig.toJson()),
      });
      await db.insert('signal_journal', {
        'id': 'sig_corrupt',
        'market': 'bist',
        'created_at': 1000,
        'is_active': 0,
        'is_weekly': 0,
        'payload': '{bozuk_json',
      });

      await StorageBundle.upgradeSchema(db, 1, 2);
      // İkinci kez çağrıldığında da hatasız ve idempotent kalır
      await StorageBundle.upgradeSchema(db, 1, 2);

      expect(db.tables['signal_journal'], contains('status'));
      expect(db.tables['app_settings'], contains('updated_at'));
      expect(db.tables.keys, containsAll(['strategy_versions', 'notifications']));

      final migrated = await db.query('signal_journal', columns: ['id', 'status']);
      final byId = {for (final r in migrated) r['id'] as String: r['status'] as String};
      expect(byId['sig_t1'], 'target1');
      expect(byId['sig_stop'], 'stop');
      expect(byId['sig_corrupt'], 'expired');
    });
  });

  group('Toplu İşlemler (Batch/Transaction), Strateji Sürümü ve Bildirim Deposu', () {
    test('saveAll ve writeAll çoklu yazımları tek transaction + batch içinde yapar', () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      final bundle = StorageBundle.fromDatabase(db);
      final journal = bundle.journalStore as SqliteSignalJournalStore;
      final reports = bundle.reportStore as SqliteWeeklyReportStore;
      final cache = bundle.candleCache as SqliteCandleCache;

      final s1 = _makeSignal('s1', status: SignalStatus.open, createdAt: DateTime.utc(2026, 5, 1, 10));
      final s2 = _makeSignal(
        's2',
        instrument: const Instrument.bist('THYAO'),
        status: SignalStatus.target1,
        createdAt: DateTime.utc(2026, 5, 1, 11),
      );
      final s3 = _makeSignal('s3', status: SignalStatus.target2, createdAt: DateTime.utc(2026, 5, 1, 12));

      final txBefore = db.transactionCount;
      final batchBefore = db.batchCommitCount;
      await journal.saveAll([s1, s2, s3]);
      expect(db.transactionCount, txBefore + 1);
      expect(db.batchCommitCount, batchBefore + 1);

      expect((await journal.signalsByStatus(SignalStatus.target1)).map((e) => e.id), ['s2']);
      expect((await journal.activeSignals()).map((e) => e.id), ['s2', 's1']);

      final r1 = _makeReport('weekly_20260426', DateTime.utc(2026, 4, 26, 6));
      final r2 = _makeReport('weekly_20260503', DateTime.utc(2026, 5, 3, 6));
      await reports.saveAll([r1, r2]);
      expect(await reports.exists('weekly_20260503'), isTrue);
      expect(await reports.exists('weekly_missing'), isFalse);
      expect((await reports.latest())?.id, 'weekly_20260503');

      final oldTime = DateTime.utc(2026, 4, 1);
      final newTime = DateTime.utc(2026, 5, 1);
      await cache.writeAll({
        'old': _makeSeries(const Instrument.crypto('BTCUSDT'), oldTime),
        'new': _makeSeries(const Instrument.crypto('ETHUSDT'), newTime),
      });
      final deleted = await cache.pruneOlderThan(DateTime.utc(2026, 4, 15));
      expect(deleted, 1);
      expect(await cache.read('old'), isNull);
      expect(await cache.read('new'), isNotNull);

      await bundle.close();
      expect(db.isOpen, isFalse);
    });

    test('SqliteStrategyVersionStore sürüm uygulama ve geri alma işlemlerini kalıcı olarak korur', () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      final store = SqliteStrategyVersionStore(db);

      expect((await store.active()).version, kStrategyVersion);

      final vNext = StrategyVersionRecord(
        version: '2.2.0',
        parentVersion: kStrategyVersion,
        createdAt: DateTime.utc(2026, 5, 2, 9),
        rationale: 'Güven eşiği artırıldı',
        byStrategy: {for (final s in SetupType.values) s: const StrategyParameters(minConfidenceScore: 60)},
      );
      await store.applyNewVersion(vNext);

      // Yeni store örneği ile yeniden okuma (yeniden başlatma simülasyonu)
      final reopened = SqliteStrategyVersionStore(db);
      expect((await reopened.active()).version, '2.2.0');
      expect((await reopened.history()).map((e) => e.version), ['2.2.0', kStrategyVersion]);

      final rolledBack = await reopened.rollbackToPrevious();
      expect(rolledBack?.version, kStrategyVersion);
      expect((await reopened.active()).version, kStrategyVersion);
    });

    test('SqliteNotificationStore ve NotificationCoordinator yeniden başlatmada geçmişi ve dedup anahtarlarını korur',
        () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      final store = SqliteNotificationStore(db, maxRetained: 3);
      var now = DateTime.utc(2026, 5, 1, 11, 0);
      const settings = AppSettings(quietHoursEnabled: false);

      final coord1 = NotificationCoordinator(
        gateway: MemoryNotificationGateway(),
        store: store,
        clock: () => now,
      );
      await coord1.dispatch(
        channel: NotificationChannelType.signal,
        title: 'BTC',
        body: 'Yeni kurulum',
        dedupKey: 'k1',
        settings: settings,
        symbol: 'BTCUSDT',
      );
      now = now.add(const Duration(minutes: 20));
      await coord1.dispatch(
        channel: NotificationChannelType.outcome,
        title: 'ETH',
        body: 'Hedef',
        dedupKey: 'k2',
        settings: settings,
        symbol: 'ETHUSDT',
      );

      // Yeniden başlatma: yeni coordinator aynı store'dan beslenir
      final coord2 = NotificationCoordinator(
        gateway: MemoryNotificationGateway(),
        store: store,
        clock: () => now.add(const Duration(minutes: 30)),
      );
      await coord2.hydrateFromStore();
      expect(coord2.recentNotifications.length, 2);

      // Eski dedupKey tekrar düşürülür
      final dup = await coord2.dispatch(
        channel: NotificationChannelType.signal,
        title: 'BTC',
        body: 'Tekrar',
        dedupKey: 'k1',
        settings: settings,
      );
      expect(dup, NotificationDecision.droppedDuplicate);

      // Yeni bildirim eski ID'leri (1000, 1001) ezmeden 1002 alır
      final d3 = await coord2.dispatch(
        channel: NotificationChannelType.system,
        title: 'SOL',
        body: 'Bilgi',
        dedupKey: 'k3',
        settings: settings,
      );
      expect(d3, NotificationDecision.sentImmediately);
      expect(coord2.recentNotifications.first.id, 1002);

      // maxRetained=3 sınırı 4. kayıtta en eskiyi budar
      await coord2.dispatch(
        channel: NotificationChannelType.system,
        title: 'AVAX',
        body: 'Bilgi 4',
        dedupKey: 'k4',
        settings: settings,
      );
      expect((await store.recent(limit: 10)).length, 3);
    });
  });

  group('Bozuk Satır Kurtarma ve JSON Yedek Dayanıklılığı', () {
    test('Bozuk SQLite satırları sağlam kayıtların okunmasını engellemez', () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      final bundle = StorageBundle.fromDatabase(db);

      // 1. Bozuk mum önbelleği silinir ve null döner
      await db.insert('candle_cache', {
        'cache_key': 'corrupt_key',
        'payload': 'not-json',
        'updated_at': 123,
      });
      expect(await bundle.candleCache.read('corrupt_key'), isNull);
      expect(await db.query('candle_cache'), isEmpty);

      // 2. Bozuk sinyal satırı atlanır, sağlam sinyal döner
      final validSig = _makeSignal('valid_1');
      await bundle.journalStore.save(validSig);
      await db.insert('signal_journal', {
        'id': 'bad_sig',
        'market': 'crypto',
        'created_at': 9999999999999,
        'is_active': 1,
        'is_weekly': 0,
        'status': 'open',
        'payload': '{"id": 123}',
      });
      expect(await bundle.journalStore.byId('bad_sig'), isNull);
      expect((await bundle.journalStore.allSignals()).map((s) => s.id), ['valid_1']);
      expect((await bundle.journalStore.activeSignals()).map((s) => s.id), ['valid_1']);

      // 3. En yeni rapor bozuksa latest() bir sonraki sağlam raporu döndürür
      final validReport = _makeReport('weekly_ok', DateTime.utc(2026, 4, 26, 6));
      await bundle.reportStore.save(validReport);
      await db.insert('weekly_reports', {
        'id': 'weekly_corrupt',
        'generated_at': DateTime.utc(2026, 5, 3, 6).millisecondsSinceEpoch,
        'payload': '{corrupt',
      });
      expect((await bundle.reportStore.latest())?.id, 'weekly_ok');
      expect((await bundle.reportStore.allReports()).map((r) => r.id), ['weekly_ok']);

      // 4. Bozuk ayar satırı varsayılan AppSettings() döndürür
      await db.insert('app_settings', {
        'id': 1,
        'payload': '{invalid',
        'updated_at': 1,
      });
      expect(await bundle.settingsStore.load(), const AppSettings());
    });

    test('AppSettings.fromJson yanlış tipli ve sınır dışı değerleri güvenli biçimde normalize eder', () {
      final parsed = AppSettings.fromJson({
        'budgetAmount': -500,
        'usdTryRate': 0.2,
        'quietStartHourTrt': 99,
        'quietEndHourTrt': -4,
        'maxDailyNotifications': -3,
        'darkMode': 'false',
        'favoriteSymbols': ['thyao', ' THYAO ', 42, ''],
      });
      expect(parsed.budgetAmount, 100000.0);
      expect(parsed.usdTryRate, 36.50);
      expect(parsed.quietStartHourTrt, 23);
      expect(parsed.quietEndHourTrt, 0);
      expect(parsed.maxDailyNotifications, 1);
      expect(parsed.darkMode, isFalse);
      expect(parsed.favoriteSymbols, ['THYAO']);

      const a = AppSettings(favoriteSymbols: ['THYAO', 'BTCUSDT']);
      const b = AppSettings(favoriteSymbols: ['THYAO', 'BTCUSDT']);
      const c = AppSettings(favoriteSymbols: ['THYAO']);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a == c, isFalse);
    });

    test('JSON dışa/içe aktarım tüm depoları tek transaction içinde taşır, bozuk satırları atlar ve hata durumunda geri alır',
        () async {
      final srcDb = _FakeSqliteDatabase();
      await StorageBundle.createSchema(srcDb, StorageBundle.schemaVersion);
      final src = StorageBundle.fromDatabase(srcDb);

      await src.settingsStore.save(const AppSettings(budgetAmount: 350000, darkMode: false));
      await src.journalStore.save(_makeSignal('sig_1'));
      await src.reportStore.save(_makeReport('rep_1', DateTime.utc(2026, 5, 3, 6)));
      await src.strategyVersionStore!.applyNewVersion(
        StrategyVersionRecord(
          version: '2.3.0',
          parentVersion: kStrategyVersion,
          createdAt: DateTime.utc(2026, 5, 3, 10),
          rationale: 'Test sürümü',
          byStrategy: {for (final s in SetupType.values) s: const StrategyParameters()},
        ),
      );
      await src.notificationStore!.save(
        LocalNotificationItem(
          id: 1005,
          channel: NotificationChannelType.signal,
          title: 'BTC',
          body: 'Kurulum',
          createdAt: DateTime.utc(2026, 5, 3, 11),
          dedupKey: 'k_1005',
          symbol: 'BTCUSDT',
        ),
      );

      final exported = await src.exportToJson();
      final decoded = jsonDecode(exported) as Map<String, Object?>;
      // Bozuk tekil kayıt ekle
      (decoded['signals'] as List).add({'id': 'bad_signal_missing_fields'});
      (decoded['reports'] as List).add('not-a-map');

      final dstDb = _FakeSqliteDatabase();
      await StorageBundle.createSchema(dstDb, StorageBundle.schemaVersion);
      final dst = StorageBundle.fromDatabase(dstDb);

      final txBefore = dstDb.transactionCount;
      final res = await dst.importFromJsonWithReport(jsonEncode(decoded));
      expect(dstDb.transactionCount, txBefore + 1);
      expect(res.settingsImported, isTrue);
      expect(res.signalsImported, 1);
      expect(res.reportsImported, 1);
      expect(res.strategyVersionsImported, 2);
      expect(res.notificationsImported, 1);
      expect(res.skippedMalformedCount, 2);

      expect((await dst.settingsStore.load()).budgetAmount, 350000);
      expect((await dst.journalStore.byId('sig_1'))?.id, 'sig_1');
      expect((await dst.reportStore.latest())?.id, 'rep_1');
      expect((await dst.strategyVersionStore!.active()).version, '2.3.0');
      expect((await dst.notificationStore!.recent()).first.id, 1005);

      // Geçersiz şema sürümü reddedilir
      expect(
        () => dst.importFromJson(jsonEncode({'schemaVersion': 99})),
        throwsFormatException,
      );

      // Atomik geri alma: batch commit hatasında hedef DB yarım yazılmaz
      final failDb = _FakeSqliteDatabase();
      await StorageBundle.createSchema(failDb, StorageBundle.schemaVersion);
      final failBundle = StorageBundle.fromDatabase(failDb);
      failDb.failNextCommit = true;
      await expectLater(
        () => failBundle.importFromJson(exported),
        throwsStateError,
      );
      expect(await failBundle.settingsStore.load(), const AppSettings());
      expect(await failBundle.journalStore.allSignals(), isEmpty);
      expect(await failBundle.reportStore.allReports(), isEmpty);
    });

    test('Güvenlik: Aşırı büyük JSON, fazla kayıt ve manipüle edilmiş ayarlar reddedilir veya normalize edilir',
        () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      final bundle = StorageBundle.fromDatabase(db);

      // 1. Aşırı büyük yedek JSON reddedilir
      final oversized = 'x' * (StorageBundle.maxBackupJsonChars + 1);
      await expectLater(() => bundle.importFromJsonWithReport(oversized), throwsFormatException);

      // 2. Aşırı sayıda sinyal içeren yedek reddedilir
      final tooManySignals = jsonEncode({
        'schemaVersion': 2,
        'signals': List.generate(StorageBundle.maxBackupSignals + 1, (_) => const <String, Object?>{}),
      });
      await expectLater(() => bundle.importFromJsonWithReport(tooManySignals), throwsFormatException);

      // 3. Kötü amaçlı updateRepo, yol geçişli semboller ve sınır dışı sayılar güvenli biçimde normalize edilir
      final parsed = AppSettings.fromJson({
        'updateRepo': 'https://evil.com/../../payload',
        'budgetAmount': 1e20,
        'usdTryRate': 1e9,
        'favoriteSymbols': ['THYAO', '../EVIL', 'BTC/USDT', 'SOLUSDT'],
        'customBistSymbols': ['ASELS', 'X?Y=1', '..'],
      });
      expect(parsed.updateRepo, 'erenbstn/kripto-trader');
      expect(parsed.budgetAmount, 100000.0);
      expect(parsed.usdTryRate, 36.50);
      expect(parsed.favoriteSymbols, ['THYAO', 'SOLUSDT']);
      expect(parsed.customBistSymbols, ['ASELS']);

      // 4. Geçersiz activeStrategyVersion içe aktarımında aktif sürüm kaybolmaz
      final backupWithBadActive = jsonEncode({
        'schemaVersion': 2,
        'strategyVersions': [
          StrategyVersionRecord(
            version: '2.0.0',
            createdAt: DateTime.utc(2026, 5, 1),
            rationale: 'Taban',
            byStrategy: {for (final s in SetupType.values) s: const StrategyParameters()},
          ).toJson(),
        ],
        'activeStrategyVersion': 'non-existent-99.0',
      });
      await bundle.importFromJsonWithReport(backupWithBadActive);
      expect((await bundle.strategyVersionStore!.active()).version, '2.0.0');
    });

    test('Gizlilik: clearAllData hem SQLite (6 tablo) hem bellek içi tüm yerel verileri atomik siler', () async {
      final db = _FakeSqliteDatabase();
      await StorageBundle.createSchema(db, StorageBundle.schemaVersion);
      final bundle = StorageBundle.fromDatabase(db);

      await bundle.candleCache.write('btc_h1', _makeSeries(const Instrument.crypto('BTCUSDT'), DateTime.utc(2026, 5, 1)));
      await bundle.settingsStore.save(const AppSettings(budgetAmount: 420000, darkMode: false));
      await bundle.journalStore.save(_makeSignal('sig_wipe'));
      await bundle.reportStore.save(_makeReport('rep_wipe', DateTime.utc(2026, 5, 3, 6)));
      await bundle.strategyVersionStore!.applyNewVersion(
        StrategyVersionRecord(
          version: '2.4.0',
          parentVersion: kStrategyVersion,
          createdAt: DateTime.utc(2026, 5, 3, 10),
          rationale: 'Silinecek sürüm',
          byStrategy: {for (final s in SetupType.values) s: const StrategyParameters()},
        ),
      );
      await bundle.notificationStore!.save(
        LocalNotificationItem(
          id: 2001,
          channel: NotificationChannelType.signal,
          title: 'BTC',
          body: 'Silinecek bildirim',
          createdAt: DateTime.utc(2026, 5, 3, 11),
          dedupKey: 'wipe_key',
        ),
      );

      final txBefore = db.transactionCount;
      await bundle.clearAllData();
      expect(db.transactionCount, txBefore + 1);

      expect(await db.query('candle_cache'), isEmpty);
      expect(await db.query('signal_journal'), isEmpty);
      expect(await db.query('weekly_reports'), isEmpty);
      expect(await db.query('app_settings'), isEmpty);
      expect(await db.query('strategy_versions'), isEmpty);
      expect(await db.query('notifications'), isEmpty);
      expect(await bundle.settingsStore.load(), const AppSettings());
      expect((await bundle.strategyVersionStore!.active()).version, kStrategyVersion);

      // Bellek içi depo da tüm kayıtları temizler
      final mem = StorageBundle.inMemory();
      await mem.settingsStore.save(const AppSettings(budgetAmount: 550000));
      await mem.journalStore.save(_makeSignal('mem_1'));
      await mem.reportStore.save(_makeReport('mem_rep', DateTime.utc(2026, 5, 3, 6)));
      await mem.notificationStore!.save(
        LocalNotificationItem(
          id: 1,
          channel: NotificationChannelType.system,
          title: 'Test',
          body: 'Test',
          createdAt: DateTime.utc(2026, 5, 3, 12),
          dedupKey: 'mem_k',
        ),
      );
      await mem.clearAllData();
      expect(await mem.settingsStore.load(), const AppSettings());
      expect(await mem.journalStore.allSignals(), isEmpty);
      expect(await mem.reportStore.allReports(), isEmpty);
      expect(await mem.notificationStore!.recent(), isEmpty);
    });
  });
}
