/// Local database (SQLite). Everything that must survive the app being
/// closed is kept here: pending operations, the known log, the logical
/// clock and the operation counter. The setup data fetched on first launch
/// and the chosen device are stored here too.
///
/// Schema:
///   meta(key TEXT PRIMARY KEY, value TEXT)
///     device_id, server_url, setup_json, clock_at, clock_seq, counter
///   pending(pos INTEGER PRIMARY KEY AUTOINCREMENT, op_id TEXT UNIQUE,
///           device, at, seq, received_at, type, equipment, user, supply, quantity, ref)
///   known(pos INTEGER PRIMARY KEY, same columns as pending)
library;

import 'dart:convert';
import 'dart:io';

import 'package:equipment_sync/equipment_sync.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

class LocalDb {
  final Database _db;
  LocalDb._(this._db);

  static Future<LocalDb> open() async {
    final path = p.join(await getDatabasesPath(), 'equipment.db');
    Future<void> create(Database db) async {
      await db.execute(
          'CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
      const opColumns = 'op_id TEXT NOT NULL UNIQUE, '
          'device TEXT NOT NULL, at INTEGER NOT NULL, seq INTEGER NOT NULL, '
          'received_at INTEGER, type TEXT NOT NULL, '
          'equipment TEXT, user TEXT, supply TEXT, quantity INTEGER, ref TEXT';
      await db.execute('CREATE TABLE pending('
          'pos INTEGER PRIMARY KEY AUTOINCREMENT, $opColumns)');
      await db.execute('CREATE TABLE known('
          'pos INTEGER PRIMARY KEY, $opColumns)');
    }

    final db = await openDatabase(
      path,
      version: 2,
      onCreate: (db, _) => create(db),
      // Version 1 used a different model (logical clock only). Its data
      // cannot be converted, so the tables are recreated and the device
      // goes back to the setup screen.
      onUpgrade: (db, from, _) async {
        await db.execute('DROP TABLE IF EXISTS meta');
        await db.execute('DROP TABLE IF EXISTS pending');
        await db.execute('DROP TABLE IF EXISTS known');
        await create(db);
      },
    );
    return LocalDb._(db);
  }

  // ---------------------------------------------------------------- meta

  Future<Map<String, String>> _meta([DatabaseExecutor? e]) async {
    final rows = await (e ?? _db).query('meta');
    return {for (final r in rows) r['key'] as String: r['value'] as String};
  }

  Future<void> _writeMeta(DatabaseExecutor e, Map<String, Object> values) async {
    for (final v in values.entries) {
      await e.insert('meta', {'key': v.key, 'value': '${v.value}'},
          conflictAlgorithm: ConflictAlgorithm.replace);
    }
  }

  /// Setup info: the chosen device, the server address and the setup data.
  Future<({String deviceId, String serverUrl, Setup setup})?> readSetup() async {
    final m = await _meta();
    final id = m['device_id'], url = m['server_url'], s = m['setup_json'];
    if (id == null || url == null || s == null) return null;
    return (
      deviceId: id,
      serverUrl: url,
      setup: Setup.fromJson(jsonDecode(s) as Map<String, dynamic>),
    );
  }

  Future<void> writeSetup(String deviceId, String url, Setup s) =>
      _db.transaction((t) => _writeMeta(t, {
            'device_id': deviceId,
            'server_url': url,
            'setup_json': jsonEncode(s.toJson()),
          }));

  Future<void> writeServerUrl(String url) =>
      _db.transaction((t) => _writeMeta(t, {'server_url': url}));

  /// Replaces the setup data (e.g. when the file on the server changed).
  Future<void> writeSetupData(Setup s) => _db.transaction(
      (t) => _writeMeta(t, {'setup_json': jsonEncode(s.toJson())}));

  // ------------------------------------------------ persistent device data

  Future<PersistentData> readPersistentData() async {
    final m = await _meta();
    final pending = await _db.query('pending', orderBy: 'pos');
    final known = await _db.query('known', orderBy: 'pos');
    return PersistentData(
      Hlc(int.tryParse(m['clock_at'] ?? '') ?? Hlc.zero.at,
          int.tryParse(m['clock_seq'] ?? '') ?? Hlc.zero.seq),
      int.tryParse(m['counter'] ?? '') ?? 0,
      [for (final r in pending) _operation(r)],
      [for (final r in known) _operation(r)],
    );
  }

  /// A new operation, the clock and the counter are saved in ONE ATOMIC WRITE.
  ///
  /// [crashWhileWriting] is for the test panel: after the row is inserted and
  /// before the transaction finishes, the process is killed. SQLite rolls
  /// back the open transaction on the next launch, so the operation is not
  /// saved and the clock and counter do not move.
  Future<void> saveOperation(Operation op, Hlc newClock, int newCounter,
      {bool crashWhileWriting = false}) async {
    await _db.transaction((t) async {
      await t.insert('pending', op.toJson());
      if (crashWhileWriting) {
        // The process dies here; COMMIT never runs.
        exit(0);
      }
      await _writeMeta(t, {
        'clock_at': newClock.at,
        'clock_seq': newClock.seq,
        'counter': newCounter,
      });
    });
  }

  /// After a sync: sent operations leave the pending list, the known log
  /// becomes the whole server log, and the clock and counter are updated.
  /// All in one atomic write.
  Future<void> saveSync({
    required Iterable<String> sentIds,
    required List<Operation> log,
    required Hlc clock,
    required int counter,
  }) async {
    await _db.transaction((t) async {
      final b = t.batch();
      for (final id in sentIds) {
        b.delete('pending', where: 'op_id = ?', whereArgs: [id]);
      }
      b.delete('known');
      var pos = 0;
      for (final op in log) {
        b.insert('known', {...op.toJson(), 'pos': pos++});
      }
      await b.commit(noResult: true);
      await _writeMeta(t, {'clock_at': clock.at, 'clock_seq': clock.seq, 'counter': counter});
    });
  }

  /// For demos: deletes the device data and the setup.
  Future<void> deleteAll() => _db.transaction((t) async {
        await t.delete('meta');
        await t.delete('pending');
        await t.delete('known');
      });

  static Operation _operation(Map<String, Object?> r) => Operation(
        opId: r['op_id'] as String,
        device: r['device'] as String,
        at: r['at'] as int,
        seq: r['seq'] as int,
        receivedAt: r['received_at'] as int?,
        type: r['type'] as String,
        equipment: r['equipment'] as String?,
        user: r['user'] as String?,
        supply: r['supply'] as String?,
        quantity: r['quantity'] as int?,
        ref: r['ref'] as String?,
      );
}
