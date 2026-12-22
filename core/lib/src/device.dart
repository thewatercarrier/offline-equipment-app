/// Device (tablet) side: the local view, the hybrid logical clock, sync
/// pre-checks, retry with backoff, and the app lifecycle.
///
/// This class is used both by the command-line simulation and by the mobile
/// app. The app writes the data to its own database; the rules are here.
library;

import 'model.dart';
import 'rules.dart';
import 'server.dart';

/// Data kept in the local database; it survives the app being closed.
class PersistentData {
  final Hlc clock;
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

  /// For RESOLVE: the flag id, and optionally the correction: who really
  /// holds [equipment] ([user], or nobody), or the counted [quantity] of
  /// [supply].
  final String? ref;
  final String? equipment;

  /// "Save anyway": save even if the local view gives a warning.
  final bool force;

  const OperationRequest({
    required this.type,
    this.qr,
    this.user,
    this.supply,
    this.quantity,
    this.ref,
    this.equipment,
    this.force = false,
  });
}

/// The result of checking a request: a blocking code, a warning that needs
/// "Save anyway", or an operation that is ready to be saved.
class OperationDraft {
  final String? code;
  final Operation? operation;

  /// The operation that would be saved if the person insists (warnings only).
  final Operation? pending;

  const OperationDraft.rejected(String this.code)
      : operation = null,
        pending = null;
  const OperationDraft.warning(String this.code, Operation this.pending)
      : operation = null;
  const OperationDraft.ready(Operation this.operation)
      : code = null,
        pending = null;

  bool get isValid => operation != null;
  bool get isWarning => pending != null;
}

/// What a successful sync looks like on the device (the result line fields).
class SyncSummary {
  final int sent, duplicates, received, remaining;
  final Hlc clock;

  /// op_id -> RECORDED or DUPLICATE, in request order.
  final List<(String, String)> results;

  /// Flags that are open now and were not open on this device before.
  final List<Flag> flagsOpened;

  /// Ids of flags that were open on this device before and are not open
  /// now (resolved, or no longer raised because the log changed).
  final List<String> flagsClosed;

  const SyncSummary({
    required this.sent,
    required this.duplicates,
    required this.received,
    required this.clock,
    required this.remaining,
    required this.results,
    required this.flagsOpened,
    required this.flagsClosed,
  });

  Map<String, dynamic> toJson() => {
        'sent': sent,
        'duplicates': duplicates,
        'received': received,
        'clock': clock.toJson(),
        'remaining': remaining,
        'results': [
          for (final (id, status) in results) {'op_id': id, 'status': status}
        ],
        'flags_opened': [for (final f in flagsOpened) f.id],
        'flags_closed': flagsClosed,
      };
}

class Device {
  final DeviceInfo info;
  final Setup setup;
  final Replayer replayer;

  // --- Kept in the local database (persistent) ---
  Hlc clock = Hlc.zero;
  int counter = 0;
  final List<Operation> pending = [];
  List<Operation> known = [];

  // --- Kept in memory only (reset when the app closes) ---
  int errorCount = 0;
  num nextRetry = 0;

  // --- Properties of the device itself ---
  bool isOpen = true;
  String network = Network.wifi;
  num battery = 100;

  /// The device's wall clock in ms. The app uses the real clock; the
  /// simulation sets it from its own time.
  int Function() now = () => DateTime.now().millisecondsSinceEpoch;

  Device(this.info, this.setup, {Replayer? replayer})
      : replayer = replayer ?? Replayer(setup);

  String get id => info.id;

  PersistentData get persistentData =>
      PersistentData(clock, counter, List.of(pending), List.of(known));

  /// Loads the data read from the local database when the app starts.
  void load(PersistentData d) {
    clock = d.clock;
    counter = d.counter;
    pending
      ..clear()
      ..addAll(d.pending);
    known = List.of(d.known);
  }

  /// Local view: the known log and the pending operations replayed together.
  ReplayResult localReplay() => replayer.replay([...known, ...pending]);

  Inventory get localView => localReplay().inventory;

  // ------------------------------------------------------------------
  // Recording an operation
  // ------------------------------------------------------------------

  /// Checks in this order: DEVICE_OFF, INVALID_VALUE, INVALID_QR, then the
  /// local view (NOT_FOUND, LIMIT_EXCEEDED, then warnings). Does NOT change
  /// the device. Returns the operation to save if it is valid; [save] does
  /// the saving.
  OperationDraft prepare(OperationRequest req) {
    if (!isOpen) return const OperationDraft.rejected(Code.deviceOff);

    String? equipment, supply;
    int? quantity;
    if (OpType.usesSupply(req.type)) {
      final q = req.quantity;
      // A recount may be zero (the shelf is empty); everything else is >= 1.
      final min = req.type == OpType.recount ? 0 : 1;
      if (q is! int || q < min) {
        return const OperationDraft.rejected(Code.invalidValue);
      }
      quantity = q;
      supply = req.supply;
    } else if (OpType.usesEquipment(req.type)) {
      equipment = parseQr(req.qr);
      if (equipment == null) return const OperationDraft.rejected(Code.invalidQr);
    } else if (req.type == OpType.resolve) {
      // A correction may set a counted stock (zero or more) or a holder.
      if (req.supply != null) {
        final q = req.quantity;
        if (q is! int || q < 0) return const OperationDraft.rejected(Code.invalidValue);
        quantity = q;
        supply = req.supply;
      }
      equipment = req.equipment;
    }

    final ts = clock.next(now());
    final op = Operation(
      opId: '$id-${counter + 1}',
      device: id,
      at: ts.at,
      seq: ts.seq,
      type: req.type,
      equipment: equipment,
      user: req.type == OpType.checkout || (req.type == OpType.resolve && equipment != null)
          ? req.user
          : null,
      supply: supply,
      quantity: quantity,
      ref: req.type == OpType.resolve ? req.ref : null,
    );

    final code = replayer.check(localReplay(), op);
    if (code == null) return OperationDraft.ready(op);
    if (Code.isWarning(code)) {
      return req.force ? OperationDraft.ready(op) : OperationDraft.warning(code, op);
    }
    return OperationDraft.rejected(code);
  }

  /// Adds the operation to the pending list; the clock and the counter move
  /// together. In the app this is called only AFTER these three changes have
  /// been written in a single database transaction (atomically).
  void save(Operation op) {
    pending.add(op);
    clock = clock.max(op.hlc);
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

    // Compare open flags before and after (what this device knew vs. now).
    final before = {for (final f in replayer.replay(known).openFlags) f.id};

    final sentIds = {for (final op in sent) op.opId};
    pending.removeWhere((op) => sentIds.contains(op.opId));
    known = List.of(r.log);

    // Never reuse an id the server already has for this device (e.g. after
    // the tablet's local data was deleted): the server would take the new
    // operation for a duplicate and drop it.
    for (final op in r.log) {
      if (op.device != id) continue;
      final n = int.tryParse(op.opId.substring(op.opId.lastIndexOf('-') + 1));
      if (n != null && n > counter) counter = n;
    }

    final open = replayer.replay(known).openFlags;
    final openIds = {for (final f in open) f.id};
    final opened = [for (final f in open) if (!before.contains(f.id)) f];
    final closed = [for (final id in before) if (!openIds.contains(id)) id];

    // HLC rule: the clock becomes the largest timestamp it has seen, using
    // the server-capped time of every operation in the log. If this device's
    // own clock ran far ahead of the server, it is pulled back, so a fixed
    // wall clock takes effect at once instead of hours later.
    final skewMs = (setup.settings.maxClockSkewS * 1000).round();
    if (clock.at - r.serverTime > skewMs) clock = Hlc.zero;
    for (final op in r.log) {
      clock = clock.max(op.effectiveHlc);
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
      flagsOpened: opened,
      flagsClosed: closed,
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

  /// "Delete this device's local data": everything kept in the database is
  /// gone, as on a freshly set up tablet.
  void reset() {
    clock = Hlc.zero;
    counter = 0;
    pending.clear();
    known = [];
    errorCount = 0;
    nextRetry = 0;
  }
}
