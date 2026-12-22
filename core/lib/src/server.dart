/// Server side: the server log and the server's part of a sync.
library;

import 'model.dart';
import 'rules.dart';

/// The server's answer to a sync request. Also sent as JSON over HTTP.
class SyncResponse {
  /// Number of operations newly added to the log.
  final int sent;

  /// Number of operations not added because they were already in the log.
  final int duplicates;

  /// The whole server log, in total order.
  final List<Operation> log;

  /// Status of every operation in the log (op_id -> rejection code, null if
  /// ACCEPTED).
  final Map<String, String?> codes;

  /// Results of the sent and duplicate operations, in request order.
  final List<OpStatus> results;

  /// Operations that were already in the log before this request and whose
  /// status or code changed, in total order.
  final List<OpStatus> changed;

  SyncResponse({
    required this.sent,
    required this.duplicates,
    required this.log,
    required this.codes,
    required this.results,
    required this.changed,
  });

  Map<String, dynamic> toJson() => {
        'sent': sent,
        'duplicates': duplicates,
        'log': [
          for (final op in log)
            {...op.toJson(), ...OpStatus(op.opId, codes[op.opId]).toJson()}
        ],
        'results': [for (final s in results) s.toJson()],
        'changed': [for (final s in changed) s.toJson()],
      };

  factory SyncResponse.fromJson(Map<String, dynamic> j) {
    final log = <Operation>[];
    final codes = <String, String?>{};
    for (final e in j['log'] as List) {
      final m = e as Map<String, dynamic>;
      final op = Operation.fromJson(m);
      log.add(op);
      codes[op.opId] = m['code'] as String?;
    }
    List<OpStatus> list(String field) => [
          for (final e in j[field] as List)
            OpStatus.fromJson(e as Map<String, dynamic>)
        ];
    return SyncResponse(
      sent: (j['sent'] as num).toInt(),
      duplicates: (j['duplicates'] as num).toInt(),
      log: log,
      codes: codes,
      results: list('results'),
      changed: list('changed'),
    );
  }
}

/// The server log. Kept in memory.
class Server {
  final Setup setup;
  final Replayer replayer;

  final List<Operation> _log = [];
  final Set<String> _ids = {};
  ReplayResult _last;

  Server(this.setup)
      : replayer = Replayer(setup),
        _last = Replayer(setup).replay(const []);

  /// The current replay result of the server log (for queries).
  ReplayResult get current => _last;

  /// Adds incoming operations to the log (counting duplicates), replays the
  /// whole log and builds the response.
  SyncResponse sync(List<Operation> incoming) {
    final before = _last.codes; // statuses before this request
    var sent = 0, duplicates = 0;
    for (final op in incoming) {
      if (_ids.contains(op.opId)) {
        duplicates++;
      } else {
        _log.add(op);
        _ids.add(op.opId);
        sent++;
      }
    }
    _last = replayer.replay(_log);

    final changed = <OpStatus>[];
    for (final op in _last.ordered) {
      if (before.containsKey(op.opId) &&
          before[op.opId] != _last.codes[op.opId]) {
        changed.add(_last.statusOf(op.opId));
      }
    }
    return SyncResponse(
      sent: sent,
      duplicates: duplicates,
      log: List.unmodifiable(_last.ordered),
      codes: Map.unmodifiable(_last.codes),
      results: [for (final op in incoming) _last.statusOf(op.opId)],
      changed: changed,
    );
  }
}
