/// Pure rules: QR parsing, total order, local checks, replay and flags.
/// Nothing here keeps state between calls.
library;

import 'model.dart';

/// QR check digits: the sum of the ASCII codes of the equipment id,
/// modulo 100, written with two digits.
String checkDigits(String equipmentId) {
  var sum = 0;
  for (final c in equipmentId.codeUnits) {
    sum += c;
  }
  return (sum % 100).toString().padLeft(2, '0');
}

/// Builds the QR text for a piece of equipment (used for demo QR codes).
String qrText(String equipmentId) =>
    'EQP-$equipmentId-${checkDigits(equipmentId)}';

final _qrPattern = RegExp(r'^EQP-([A-Za-z0-9]+)-([0-9]{2})$');

/// Reads the equipment id from a QR text.
/// Returns null if the format is wrong or the check digits do not match
/// (INVALID_QR). Whether the equipment exists in the setup file is not
/// checked here; that check happens during validation as NOT_FOUND.
String? parseQr(Object? qr) {
  if (qr is! String) return null;
  final m = _qrPattern.firstMatch(qr);
  if (m == null) return null;
  final id = m.group(1)!;
  return checkDigits(id) == m.group(2) ? id : null;
}

/// Who holds which equipment, and how much of each supply is left.
class Inventory {
  /// equipment -> user holding it (null when available)
  final Map<String, String?> equipment;

  /// supply -> remaining quantity (can go below zero; that raises a flag)
  final Map<String, int> stock;

  Inventory(this.equipment, this.stock);

  factory Inventory.initial(Setup s) => Inventory(
        {for (final e in s.equipment) e.id: null},
        {for (final x in s.supplies) x.id: x.stock},
      );

  int heldBy(String user) => equipment.values.where((u) => u == user).length;
}

/// The result of a replay.
class ReplayResult {
  final Inventory inventory;

  /// Operations in total order.
  final List<Operation> ordered;

  /// Every flag raised by the log, in order, with its resolved state.
  final List<Flag> flags;

  ReplayResult(this.inventory, this.ordered, this.flags);

  List<Flag> get openFlags => [for (final f in flags) if (!f.resolved) f];

  Flag? flag(String id) {
    for (final f in flags) {
      if (f.id == id) return f;
    }
    return null;
  }
}

/// Total order, local checks and replay. The server and every device use
/// the same object, so the same result is computed everywhere.
class Replayer {
  final Setup setup;
  Replayer(this.setup);

  /// Total order: by order time (real time, capped at when the server first
  /// saw the operation), then by the tablet's own timestamp, then by device
  /// number. Two operations of the same device always keep their order.
  int compare(Operation x, Operation y) {
    var c = x.orderTime.compareTo(y.orderTime);
    if (c != 0) return c;
    c = x.hlc.compareTo(y.hlc);
    if (c != 0) return c;
    return _deviceNumber(x.device).compareTo(_deviceNumber(y.device));
  }

  int _deviceNumber(String id) => setup.device(id)?.number ?? 1 << 30;

  List<Operation> sort(Iterable<Operation> ops) => ops.toList()..sort(compare);

  /// Checks a new operation against the tablet's local view, without
  /// changing it. Returns null if it looks fine, otherwise a code:
  /// NOT_FOUND / LIMIT_EXCEEDED block the save; the warnings
  /// (see [Code.isWarning]) can be overridden.
  String? check(ReplayResult view, Operation op) {
    final inv = view.inventory;
    switch (op.type) {
      case OpType.checkout:
        final e = op.equipment;
        final u = setup.user(op.user);
        if (e == null || !inv.equipment.containsKey(e) || u == null) {
          return Code.notFound;
        }
        final holder = inv.equipment[e];
        // Taking an item from someone else does not add to their count.
        final held = inv.heldBy(u.id) - (holder == u.id ? 1 : 0);
        if (held >= (setup.roles[u.role] ?? 0)) return Code.limitExceeded;
        if (holder != null) return Code.alreadyOnLoan;
        return null;
      case OpType.returnItem:
        final e = op.equipment;
        if (e == null || !inv.equipment.containsKey(e)) return Code.notFound;
        if (inv.equipment[e] == null) return Code.notOnLoan;
        return null;
      case OpType.consume:
        final x = op.supply;
        if (x == null || !inv.stock.containsKey(x)) return Code.notFound;
        if (inv.stock[x]! < (op.quantity ?? 0)) return Code.insufficientStock;
        return null;
      case OpType.restock:
      case OpType.recount:
        final x = op.supply;
        if (x == null || !inv.stock.containsKey(x)) return Code.notFound;
        return null;
      case OpType.resolve:
        final f = op.ref == null ? null : view.flag(op.ref!);
        if (f == null || f.resolved) return Code.notFound;
        if (op.equipment != null && !inv.equipment.containsKey(op.equipment)) return Code.notFound;
        if (op.user != null && setup.user(op.user) == null) return Code.notFound;
        if (op.supply != null && !inv.stock.containsKey(op.supply)) return Code.notFound;
        return null;
      default:
        return null;
    }
  }

  /// Replay: starts from the initial inventory and applies every operation
  /// in total order. Nothing is skipped; things that don't add up raise flags.
  ReplayResult replay(Iterable<Operation> ops) {
    final inv = Inventory.initial(setup);
    final ordered = sort(ops);
    final flags = <Flag>[];
    final resolvedIds = {
      for (final op in ordered)
        if (op.type == OpType.resolve && op.ref != null) op.ref!
    };
    final skewMs = (setup.settings.maxClockSkewS * 1000).round();

    for (final op in ordered) {
      if (op.receivedAt != null && op.at - op.receivedAt! > skewMs) {
        flags.add(Flag(kind: FlagKind.clockAhead, opId: op.opId, device: op.device));
      }
      switch (op.type) {
        case OpType.checkout:
          final e = op.equipment, u = op.user;
          if (e == null || !inv.equipment.containsKey(e) || setup.user(u) == null) break;
          final previous = inv.equipment[e];
          if (previous != null && previous != u) {
            flags.add(Flag(
                kind: FlagKind.doubleCheckout,
                opId: op.opId,
                equipment: e,
                user: u,
                previousUser: previous));
          }
          inv.equipment[e] = u; // the latest checkout is who has it now
          final held = inv.heldBy(u!);
          final limit = setup.roles[setup.user(u)!.role] ?? 0;
          if (held > limit) {
            flags.add(Flag(kind: FlagKind.overLimit, opId: op.opId, user: u, value: held));
          }
        case OpType.returnItem:
          final e = op.equipment;
          if (e == null || !inv.equipment.containsKey(e)) break;
          if (inv.equipment[e] == null) {
            flags.add(Flag(kind: FlagKind.returnNotOnLoan, opId: op.opId, equipment: e));
          }
          inv.equipment[e] = null;
        case OpType.consume:
          final x = op.supply;
          if (x == null || !inv.stock.containsKey(x)) break;
          inv.stock[x] = inv.stock[x]! - (op.quantity ?? 0);
          if (inv.stock[x]! < 0) {
            flags.add(Flag(
                kind: FlagKind.negativeStock, opId: op.opId, supply: x, value: inv.stock[x]));
          }
        case OpType.restock:
          final x = op.supply;
          if (x == null || !inv.stock.containsKey(x)) break;
          inv.stock[x] = inv.stock[x]! + (op.quantity ?? 0);
        case OpType.recount:
          final x = op.supply;
          if (x == null || !inv.stock.containsKey(x)) break;
          inv.stock[x] = op.quantity ?? 0;
        case OpType.resolve:
          // A resolution may carry a correction. It is the manager's word,
          // so it raises no flags of its own.
          final e = op.equipment;
          if (e != null && inv.equipment.containsKey(e)) {
            inv.equipment[e] = setup.user(op.user) == null ? null : op.user;
          }
          final x = op.supply;
          if (x != null && inv.stock.containsKey(x)) inv.stock[x] = op.quantity ?? 0;
        default:
          // Unknown types have no effect.
          break;
      }
    }
    return ReplayResult(inv, ordered,
        [for (final f in flags) resolvedIds.contains(f.id) ? f.asResolved() : f]);
  }
}
