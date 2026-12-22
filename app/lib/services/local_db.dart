/// Local database (SQLite). Everything that must survive the app being
/// closed is kept here: pending operations, the known log, the logical
/// clock and the operation counter. The setup data fetched on first launch
/// and the chosen device are stored here too.
///
/// Schema:
///   meta(key TEXT PRIMARY KEY, value TEXT)
///     device_id, server_url, setup_json, clock, counter
///   pending(seq INTEGER PRIMARY KEY AUTOINCREMENT, op_id TEXT UNIQUE,
///           device, clock, type, equipment, user, supply, quantity)
///   known(seq INTEGER PRIMARY KEY, op_id TEXT UNIQUE,
///         device, clock, type, equipment, user, supply, quantity, code)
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
    final db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, _) async {
        await db.execute(
            'CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
        const opColumns = 'op_id TEXT NOT NULL UNIQUE, '
            'device TEXT NOT NULL, clock INTEGER NOT NULL, type TEXT NOT NULL, '
            'equipment TEXT, user TEXT, supply TEXT, quantity INTEGER';
        await db.execute('CREATE TABLE pending('
            'seq INTEGER PRIMARY KEY AUTOINCREMENT, $opColumns)');
        await db.execute('CREATE TABLE known('
            'seq INTEGER PRIMARY KEY, $opColumns, code TEXT)');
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

  Future<(PersistentData, Map<String, String?>)> readPersistentData() async {
    final m = await _meta();
    final pending = await _db.query('pending', orderBy: 'seq');
    final known = await _db.query('known', orderBy: 'seq');
    final codes = {
      for (final r in known) r['op_id'] as String: r['code'] as String?
    };
    return (
      PersistentData(
        int.tryParse(m['clock'] ?? '') ?? 0,
        int.tryParse(m['counter'] ?? '') ?? 0,
        [for (final r in pending) _operation(r)],
        [for (final r in known) _operation(r)],
      ),
      codes,
    );
  }

  /// A new operation, the clock and the counter are saved in ONE ATOMIC WRITE.
  ///
  /// [crashWhileWriting] is for the test panel: after the row is inserted and
  /// before the transaction finishes, the process is killed. SQLite rolls
  /// back the open transaction on the next launch, so the operation is not
  /// saved and the clock and counter do not move.
  Future<void> saveOperation(Operation op, int newClock, int newCounter,
      {bool crashWhileWriting = false}) async {
    await _db.transaction((t) async {
      await t.insert('pending', op.toJson());
      if (crashWhileWriting) {
        // The process dies here; COMMIT never runs.
        exit(0);
      }
      await _writeMeta(t, {'clock': newClock, 'counter': newCounter});
    });
  }

  /// After a sync: sent operations leave the pending list, the known log
  /// becomes the whole server log and the clock is updated. All in one
  /// atomic write.
  Future<void> saveSync({
    required Iterable<String> sentIds,
    required List<Operation> log,
    required Map<String, String?> codes,
    required int clock,
  }) async {
    await _db.transaction((t) async {
      final b = t.batch();
      for (final id in sentIds) {
        b.delete('pending', where: 'op_id = ?', whereArgs: [id]);
      }
      b.delete('known');
      var seq = 0;
      for (final op in log) {
        b.insert('known', {...op.toJson(), 'seq': seq++, 'code': codes[op.opId]});
      }
      await b.commit(noResult: true);
      await _writeMeta(t, {'clock': clock});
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
        clock: r['clock'] as int,
        type: r['type'] as String,
        equipment: r['equipment'] as String?,
        user: r['user'] as String?,
        supply: r['supply'] as String?,
        quantity: r['quantity'] as int?,
      );
}
