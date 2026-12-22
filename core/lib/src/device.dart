/// Device (tablet) side: the local view, the logical clock, sync pre-checks,
/// retry with backoff, and the app lifecycle.
///
/// This class is used both by the command-line simulation and by the mobile
/// app. The app writes the data to its own database; the rules are here.
library;

import 'model.dart';
import 'rules.dart';
import 'server.dart';

/// Data kept in the local database; it survives the app being closed.
class PersistentData {
  final int clock;
  final int counter;
  final List<Operation> pending;
  final List<Operation> known;
  const PersistentData(this.clock, this.counter, this.pending, this.known);
}

/// A request for a new operation (raw values from the UI or a command file).
class OperationRequest {
  final String type;
  final Object? qr;
  final String? user;
  final String? supply;
  final Object? quantity;
  const OperationRequest({
    required this.type,
    this.qr,
    this.user,
    this.supply,
    this.quantity,
  });
}

/// The result of validating a request: either a rejection code or an
/// operation that is ready to be saved.
class OperationDraft {
  final String? code;
  final Operation? operation;
  const OperationDraft.rejected(String this.code) : operation = null;
  const OperationDraft.ready(Operation this.operation) : code = null;
  bool get isValid => operation != null;
}

/// What a successful sync looks like on the device (the result line fields).
class SyncSummary {
  final int sent, duplicates, received, clock, remaining;
  final List<OpStatus> results;
  final List<OpStatus> changed;

  /// Operations that were ACCEPTED in this device's known log and are now
  /// REJECTED. The server's "changed" list only covers what changed during
  /// this request; an operation rolled back during another device's sync is
  /// only noticed by this comparison. Not written to the result line.
  final List<OpStatus> rolledBackHere;

  const SyncSummary({
    required this.sent,
    required this.duplicates,
    required this.received,
    required this.clock,
    required this.remaining,
    required this.results,
    required this.changed,
    this.rolledBackHere = const [],
  });

  /// Operations that were accepted before and are rejected now (rolled back):
  /// both the ones the server reported and the ones the device noticed
  /// itself, without duplicates.
  List<OpStatus> get rolledBack {
    final out = <OpStatus>[];
    final seen = <String>{};
    for (final s in [...changed, ...rolledBackHere]) {
      if (!s.accepted && seen.add(s.opId)) out.add(s);
    }
    return out;
  }

  Map<String, dynamic> toJson() => {
        'sent': sent,
        'duplicates': duplicates,
        'received': received,
        'clock': clock,
        'remaining': remaining,
        'results': [for (final s in results) s.toJson()],
        'changed': [for (final s in changed) s.toJson()],
      };
}

class Device {
  final DeviceInfo info;
  final Setup setup;
  final Replayer replayer;

  // --- Kept in the local database (persistent) ---
  int clock = 0;
  int counter = 0;
  final List<Operation> pending = [];
  List<Operation> known = [];

  /// The status of each operation in the known log as of the last sync.
  /// The UI uses it to show "accepted by server" / "rejected by server".
  Map<String, String?> knownCodes = {};

  // --- Kept in memory only (reset when the app closes) ---
  int errorCount = 0;
  num nextRetry = 0;

  // --- Properties of the device itself ---
  bool isOpen = true;
  String network = Network.wifi;
  num battery = 100;

  Device(this.info, this.setup, {Replayer? replayer})
      : replayer = replayer ?? Replayer(setup);

  String get id => info.id;

  PersistentData get persistentData =>
      PersistentData(clock, counter, List.of(pending), List.of(known));

  /// Loads the data read from the local database when the app starts.
  void load(PersistentData d, {Map<String, String?>? codes}) {
    clock = d.clock;
    counter = d.counter;
    pending
      ..clear()
      ..addAll(d.pending);
    known = List.of(d.known);
    knownCodes = codes ?? replayer.replay(known).codes;
  }

  /// Local view: the known log and the pending operations replayed together.
  ReplayResult localReplay() => replayer.replay([...known, ...pending]);

  Inventory get localView => localReplay().inventory;

  // ------------------------------------------------------------------
  // Recording an operation
  // ------------------------------------------------------------------

  /// Checks in this order: DEVICE_OFF, INVALID_VALUE, INVALID_QR, then the
  /// operation rules against the local view. Does NOT change the device.
  /// Returns the operation to save if it is valid; [save] does the saving.
  OperationDraft prepare(OperationRequest req) {
    if (!isOpen) return const OperationDraft.rejected(Code.deviceOff);

    String? equipment, supply;
    int? quantity;
    if (OpType.usesSupply(req.type)) {
      final q = req.quantity;
      if (q is! int || q < 1) {
        return const OperationDraft.rejected(Code.invalidValue);
      }
      quantity = q;
      supply = req.supply;
    } else if (OpType.usesEquipment(req.type)) {
      equipment = parseQr(req.qr);
      if (equipment == null) return const OperationDraft.rejected(Code.invalidQr);
    }

    final op = Operation(
      opId: '$id-${counter + 1}',
      device: id,
      clock: clock + 1,
      type: req.type,
      equipment: equipment,
      user: req.type == OpType.checkout ? req.user : null,
      supply: supply,
      quantity: quantity,
    );

    final code = replayer.apply(localView, op);
    if (code != null) return OperationDraft.rejected(code);
    return OperationDraft.ready(op);
  }

  /// Adds the operation to the pending list; the clock and the counter move
  /// together. In the app this is called only AFTER these three changes have
  /// been written in a single database transaction (atomically).
  void save(Operation op) {
    pending.add(op);
    clock = op.clock;
    counter++;
  }

  // ------------------------------------------------------------------
  // Sync
  // ------------------------------------------------------------------

  /// Sync pre-checks, in this order:
  /// DEVICE_OFF, RETRY_TOO_EARLY, NO_CONNECTION, LOW_BATTERY.
  /// NO_CONNECTION is a network error and pushes the next retry back.
  /// Returns null when a sync can go ahead.
  String? checkSync(num now) {
    if (!isOpen) return Code.deviceOff;
    if (now < nextRetry) return Code.retryTooEarly;
    if (network == Network.none) {
      networkError(now);
      return Code.noConnection;
    }
    if (battery < setup.settings.batteryThreshold) return Code.lowBattery;
    return null;
  }

  /// On WIFI every pending operation is sent; on MOBILE at most
  /// mobile_batch, from the front of the queue.
  List<Operation> toSend() {
    if (network == Network.mobile) {
      return pending.take(setup.settings.mobileBatch).toList();
    }
    return List.of(pending);
  }

  /// backoff = min(initial_backoff_s * 2^(errors-1), max_backoff_s)
  num backoff(int errors) {
    final s = setup.settings;
    // Stop at the cap so large error counts cannot overflow.
    num wait = s.initialBackoffS;
    for (var i = 1; i < errors && wait < s.maxBackoffS; i++) {
      wait *= 2;
    }
    return wait < s.maxBackoffS ? wait : s.maxBackoffS;
  }

  /// A network error (NO_CONNECTION or RESPONSE_LOST).
  void networkError(num now) {
    errorCount++;
    nextRetry = now + backoff(errorCount);
  }

  /// Applies the server's response.
  SyncSummary applyResponse(List<Operation> sent, SyncResponse r) {
    final knownIds = {for (final op in known) op.opId};
    final received = r.log
        .where((op) => op.device != id && !knownIds.contains(op.opId))
        .length;

    // Operations this device knew as ACCEPTED that are now REJECTED
    // (in total order).
    final oldCodes = knownCodes;
    final rolledBackHere = [
      for (final op in r.log)
        if (oldCodes.containsKey(op.opId) &&
            oldCodes[op.opId] == null &&
            r.codes[op.opId] != null)
          OpStatus(op.opId, r.codes[op.opId])
    ];

    final sentIds = {for (final op in sent) op.opId};
    pending.removeWhere((op) => sentIds.contains(op.opId));
    known = List.of(r.log);
    knownCodes = Map.of(r.codes);

    // Lamport rule: new clock = max(device clock, largest clock in the log)
    for (final op in r.log) {
      if (op.clock > clock) clock = op.clock;
    }
    errorCount = 0;
    nextRetry = 0;

    return SyncSummary(
      sent: r.sent,
      duplicates: r.duplicates,
      received: received,
      clock: clock,
      remaining: pending.length,
      results: r.results,
      changed: r.changed,
      rolledBackHere: rolledBackHere,
    );
  }

  // ------------------------------------------------------------------
  // Lifecycle
  // ------------------------------------------------------------------

  /// The app closes: in-memory values are reset, persistent data stays.
  void close() {
    isOpen = false;
    errorCount = 0;
    nextRetry = 0;
  }

  void open() {
    isOpen = true;
  }
}
