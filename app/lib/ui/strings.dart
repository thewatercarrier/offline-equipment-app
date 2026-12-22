/// Human-readable text: code descriptions, flag descriptions, times and
/// display names (UI only).
library;

import 'package:equipment_sync/equipment_sync.dart';

const codeDescriptions = <String, String>{
  Code.notFound: 'This equipment, user, supply, device or flag is not defined.',
  Code.invalidValue: 'Quantity must be a whole number of 1 or more.',
  Code.timeBackwards: 'Time cannot go backwards.',
  Code.limitExceeded: 'This user has reached their checkout limit.',
  Code.alreadyOnLoan: 'This tablet thinks someone else has this equipment.',
  Code.notOnLoan: 'This tablet thinks this equipment is not on loan.',
  Code.insufficientStock: 'This tablet thinks there is not enough in stock.',
  Code.invalidQr: 'The QR code could not be read or its check digits are wrong.',
  Code.deviceOff: 'The app is closed.',
  Code.appTerminated:
      'The app closed while saving. The operation was not saved.',
  Code.retryTooEarly: 'Cannot retry before the wait time is over.',
  Code.noConnection: 'Could not reach the server.',
  Code.lowBattery: 'Sync was postponed because the battery is low.',
  Code.responseLost:
      'The server got the request but the response was lost. The operations will be sent again.',
};

String describeCode(String code) => codeDescriptions[code] ?? code;

const typeNames = <String, String>{
  OpType.checkout: 'Checkout',
  OpType.returnItem: 'Return',
  OpType.consume: 'Use',
  OpType.restock: 'Restock',
  OpType.recount: 'Recount',
  OpType.resolve: 'Resolution',
};

const networkNames = <String, String>{
  Network.wifi: 'Wi-Fi',
  Network.mobile: 'Mobile',
  Network.none: 'No connection',
};

const flagTitles = <String, String>{
  FlagKind.doubleCheckout: 'Checked out twice',
  FlagKind.overLimit: 'Over the limit',
  FlagKind.returnNotOnLoan: 'Returned but not on loan',
  FlagKind.negativeStock: 'Stock below zero',
  FlagKind.clockAhead: 'Tablet clock is wrong',
};

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "14:32" today, "21 Dec 14:32" on another day.
String formatTime(int ms) {
  final t = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  String two(int n) => n.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  if (t.year == now.year && t.month == now.month && t.day == now.day) return hm;
  return '${t.day} ${_months[t.month - 1]} $hm';
}

/// "14:32 · Lab tablet 1"
String whenAndWhere(Operation op, Setup s) =>
    '${formatTime(op.orderTime)} · ${s.device(op.device)?.name ?? op.device}';

/// A flag explained in plain words, using the log for times and places.
String describeFlag(Flag f, Setup s, List<Operation> ordered) {
  String user(String? id) => s.user(id)?.name ?? id ?? 'nobody';
  String equipment(String? id) {
    for (final e in s.equipment) {
      if (e.id == id) return e.name;
    }
    return id ?? '';
  }

  String supply(String? id) {
    for (final x in s.supplies) {
      if (x.id == id) return x.name;
    }
    return id ?? '';
  }

  final i = ordered.indexWhere((op) => op.opId == f.opId);
  final op = i < 0 ? null : ordered[i];
  final at = op == null ? '' : ' (${whenAndWhere(op, s)})';

  switch (f.kind) {
    case FlagKind.doubleCheckout:
      // The earlier checkout of the same equipment, for its time and place.
      Operation? earlier;
      for (var j = i - 1; j >= 0; j--) {
        final o = ordered[j];
        if (o.equipment == f.equipment && o.type == OpType.checkout) {
          earlier = o;
          break;
        }
      }
      final before = earlier == null ? '' : ' (${whenAndWhere(earlier, s)})';
      return '${equipment(f.equipment)} was checked out to ${user(f.previousUser)}$before '
          'and then to ${user(f.user)}$at without being returned. '
          'It now shows as with ${user(f.user)}.';
    case FlagKind.overLimit:
      return '${user(f.user)} now holds ${f.value} items$at, more than their role allows.';
    case FlagKind.returnNotOnLoan:
      return '${equipment(f.equipment)} was returned$at, but nobody had it checked out.';
    case FlagKind.negativeStock:
      return 'After this use$at, ${supply(f.supply)} is at ${f.value}. '
          'Count the shelf and set the real number.';
    case FlagKind.clockAhead:
      final dev = s.device(f.device)?.name ?? f.device;
      return 'The clock on $dev was ahead of the server when it saved ${f.opId}. '
          'Its time was corrected; check the tablet\'s date and time settings.';
  }
  return f.id;
}

/// A resolution in plain words: "Stock fixed: microSD card set to 5".
String describeResolution(Operation op, Setup s) {
  String equipment(String? id) =>
      s.equipment.where((e) => e.id == id).firstOrNull?.name ?? id ?? '';
  String supply(String? id) =>
      s.supplies.where((x) => x.id == id).firstOrNull?.name ?? id ?? '';
  if (op.equipment != null) {
    return 'Fixed: ${equipment(op.equipment)} is with ${s.user(op.user)?.name ?? 'nobody'}';
  }
  if (op.supply != null) return 'Stock fixed: ${supply(op.supply)} set to ${op.quantity}';
  final kind = op.ref?.split('/').last;
  return 'Confirmed: ${flagTitles[kind] ?? op.ref}';
}
