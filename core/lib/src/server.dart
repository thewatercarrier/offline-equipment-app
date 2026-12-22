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

  /// The whole server log, in total order, with `received_at` set.
  final List<Operation> log;

  /// op_id -> RECORDED or DUPLICATE, in request order.
  final List<(String, String)> results;

  /// Flags that are open after this request.
  final List<Flag> openFlags;

  /// The server's clock (ms) when it answered.
  final int serverTime;

  SyncResponse({
    required this.serverTime,
    required this.sent,
    required this.duplicates,
    required this.log,
    required this.results,
    required this.openFlags,
  });

  Map<String, dynamic> toJson() => {
        'sent': sent,
        'duplicates': duplicates,
        'log': [for (final op in log) op.toJson()],
        'results': [
          for (final (id, status) in results) {'op_id': id, 'status': status}
        ],
        'open_flags': [for (final f in openFlags) f.toJson()],
        'server_time': serverTime,
      };

  factory SyncResponse.fromJson(Map<String, dynamic> j) => SyncResponse(
        serverTime: (j['server_time'] as num).toInt(),
        sent: (j['sent'] as num).toInt(),
        duplicates: (j['duplicates'] as num).toInt(),
        log: [
          for (final e in j['log'] as List)
            Operation.fromJson(e as Map<String, dynamic>)
        ],
        results: [
          for (final e in j['results'] as List)
            ((e as Map<String, dynamic>)['op_id'] as String, e['status'] as String)
        ],
        openFlags: [
          for (final e in j['open_flags'] as List)
            Flag.fromJson(e as Map<String, dynamic>)
        ],
      );
}

/// The server log. Stored operations are never rejected or removed.
class Server {
  final Setup setup;
  final Replayer replayer;

  final List<Operation> _log = [];
  final Set<String> _ids = {};
  ReplayResult _last;

  /// Called with each newly added operation, before the response is built
  /// (the HTTP server uses it to append the operation to its file).
  void Function(Operation op)? onAdded;

  Server(this.setup, {Iterable<Operation> restore = const []})
      : replayer = Replayer(setup),
        _last = Replayer(setup).replay(const []) {
    for (final op in restore) {
      if (_ids.add(op.opId)) _log.add(op);
    }
    _last = replayer.replay(_log);
  }

  /// The current replay result of the server log (for queries).
  ReplayResult get current => _last;

  /// Every stored operation, in arrival order (for saving).
  List<Operation> get stored => List.unmodifiable(_log);

  /// Adds incoming operations to the log (counting duplicates), stamps them
  /// with the server time [now] (ms), replays the log and builds the response.
  SyncResponse sync(List<Operation> incoming, int now) {
    var sent = 0, duplicates = 0;
    final results = <(String, String)>[];
    for (final op in incoming) {
      if (_ids.contains(op.opId)) {
        duplicates++;
        results.add((op.opId, 'DUPLICATE'));
      } else {
        final stamped = op.withReceivedAt(now);
        _log.add(stamped);
        _ids.add(op.opId);
        onAdded?.call(stamped);
        sent++;
        results.add((op.opId, 'RECORDED'));
      }
    }
    _last = replayer.replay(_log);
    return SyncResponse(
      serverTime: now,
      sent: sent,
      duplicates: duplicates,
      log: List.unmodifiable(_last.ordered),
      results: results,
      openFlags: _last.openFlags,
    );
  }
}
