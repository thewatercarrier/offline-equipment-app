/// Pure rules: QR parsing, total order, operation validation and replay.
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

  /// supply -> remaining quantity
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

  /// op_id -> rejection code (null when ACCEPTED). Every operation is a key.
  final Map<String, String?> codes;

  ReplayResult(this.inventory, this.ordered, this.codes);

  OpStatus statusOf(String opId) => OpStatus(opId, codes[opId]);
}

/// Total order, validation and replay. The server and every device use the
/// same object, so the same decision is made everywhere.
class Replayer {
  final Setup setup;
  Replayer(this.setup);

  /// Total order: first the logical clock, then the device number on a tie.
  /// Wall-clock time and arrival order are never used.
  int compare(Operation x, Operation y) {
    final c = x.clock.compareTo(y.clock);
    if (c != 0) return c;
    return _deviceNumber(x.device).compareTo(_deviceNumber(y.device));
  }

  int _deviceNumber(String id) => setup.device(id)?.number ?? 1 << 30;

  List<Operation> sort(Iterable<Operation> ops) => ops.toList()..sort(compare);

  /// Validates an operation against an inventory. If it is valid, the inventory is
  /// updated and null is returned; otherwise the code of the first failing
  /// check is returned and the inventory is left unchanged.
  String? apply(Inventory s, Operation op) {
    switch (op.type) {
      case OpType.checkout:
        {
          final e = op.equipment;
          final u = setup.user(op.user);
          if (e == null || !s.equipment.containsKey(e) || u == null) {
            return Code.notFound;
          }
          if (s.equipment[e] != null) return Code.alreadyOnLoan;
          final limit = setup.roles[u.role] ?? 0;
          if (s.heldBy(u.id) >= limit) return Code.limitExceeded;
          s.equipment[e] = u.id;
          return null;
        }
      case OpType.returnItem:
        {
          final e = op.equipment;
          if (e == null || !s.equipment.containsKey(e)) return Code.notFound;
          if (s.equipment[e] == null) return Code.notOnLoan;
          s.equipment[e] = null;
          return null;
        }
      case OpType.consume:
        {
          final x = op.supply;
          if (x == null || !s.stock.containsKey(x)) return Code.notFound;
          final quantity = op.quantity ?? 0;
          if (s.stock[x]! < quantity) return Code.insufficientStock;
          s.stock[x] = s.stock[x]! - quantity;
          return null;
        }
      case OpType.restock:
        {
          final x = op.supply;
          if (x == null || !s.stock.containsKey(x)) return Code.notFound;
          s.stock[x] = s.stock[x]! + (op.quantity ?? 0);
          return null;
        }
      default:
        // Unknown types are not validated; they have no effect.
        return null;
    }
  }

  /// Replay: starts from the initial inventory and applies the operations in
  /// total order.
  ReplayResult replay(Iterable<Operation> ops) {
    final s = Inventory.initial(setup);
    final ordered = sort(ops);
    final codes = <String, String?>{};
    for (final op in ordered) {
      codes[op.opId] = apply(s, op);
    }
    return ReplayResult(s, ordered, codes);
  }
}
