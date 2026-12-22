/// Domain model: the definitions read from the setup file and the
/// operation log.
///
/// The classes in this file only carry data; they contain no business
/// rules. The rules live in `rules.dart`, `device.dart` and `server.dart`.
library;

/// Result codes. Some block a save, some are warnings that can be
/// overridden with "Save anyway" (see [Code.isWarning]).
abstract final class Code {
  static const notFound = 'NOT_FOUND';
  static const invalidValue = 'INVALID_VALUE';
  static const timeBackwards = 'TIME_BACKWARDS';
  static const limitExceeded = 'LIMIT_EXCEEDED';
  static const invalidQr = 'INVALID_QR';

  // Warnings: the tablet's local view disagrees, but the person at the
  // tablet may know better. The operation is saved if they insist.
  static const alreadyOnLoan = 'ALREADY_ON_LOAN';
  static const notOnLoan = 'NOT_ON_LOAN';
  static const insufficientStock = 'INSUFFICIENT_STOCK';

  static bool isWarning(String code) =>
      code == alreadyOnLoan || code == notOnLoan || code == insufficientStock;

  static const deviceOff = 'DEVICE_OFF';
  static const appTerminated = 'APP_TERMINATED';
  static const retryTooEarly = 'RETRY_TOO_EARLY';
  static const noConnection = 'NO_CONNECTION';
  static const lowBattery = 'LOW_BATTERY';
  static const responseLost = 'RESPONSE_LOST';
}

/// Operation types.
abstract final class OpType {
  static const checkout = 'CHECKOUT';
  static const returnItem = 'RETURN';
  static const consume = 'CONSUME';
  static const restock = 'RESTOCK';

  /// Sets a supply's stock to a counted value (to fix stock after a count).
  static const recount = 'RECOUNT';

  /// Marks a flag as handled.
  static const resolve = 'RESOLVE';

  static bool usesEquipment(String type) => type == checkout || type == returnItem;
  static bool usesSupply(String type) =>
      type == consume || type == restock || type == recount;
}

/// Kinds of flags: things in the log that don't add up and need a person.
abstract final class FlagKind {
  static const doubleCheckout = 'DOUBLE_CHECKOUT';
  static const overLimit = 'OVER_LIMIT';
  static const returnNotOnLoan = 'RETURN_NOT_ON_LOAN';
  static const negativeStock = 'NEGATIVE_STOCK';
  static const clockAhead = 'CLOCK_AHEAD';
}

/// Network types.
abstract final class Network {
  static const wifi = 'WIFI';
  static const mobile = 'MOBILE';
  static const none = 'NONE';
}

class Settings {
  final num batteryThreshold;
  final int mobileBatch;
  final num initialBackoffS;
  final num maxBackoffS;

  /// How far ahead of the server a tablet's clock may be before its
  /// operations are flagged with CLOCK_AHEAD.
  final num maxClockSkewS;

  /// SHA-256 (hex) of "lab-equipment:" + the lab manager's PIN. Only the
  /// manager can resolve flags. Optional; without it nobody can.
  final String? managerPinSha256;

  const Settings({
    required this.batteryThreshold,
    required this.mobileBatch,
    required this.initialBackoffS,
    required this.maxBackoffS,
    this.maxClockSkewS = 300,
    this.managerPinSha256,
  });

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        batteryThreshold: j['battery_threshold'] as num,
        mobileBatch: (j['mobile_batch'] as num).toInt(),
        initialBackoffS: j['initial_backoff_s'] as num,
        maxBackoffS: j['max_backoff_s'] as num,
        maxClockSkewS: (j['max_clock_skew_s'] as num?) ?? 300,
        managerPinSha256: j['manager_pin_sha256'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'battery_threshold': batteryThreshold,
        'mobile_batch': mobileBatch,
        'initial_backoff_s': initialBackoffS,
        'max_backoff_s': maxBackoffS,
        'max_clock_skew_s': maxClockSkewS,
        if (managerPinSha256 != null) 'manager_pin_sha256': managerPinSha256,
      };
}

class User {
  final String id, name, role;
  const User(this.id, this.name, this.role);
  factory User.fromJson(Map<String, dynamic> j) =>
      User(j['id'] as String, j['name'] as String, j['role'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'role': role};
}

class Equipment {
  final String id, name;
  const Equipment(this.id, this.name);
  factory Equipment.fromJson(Map<String, dynamic> j) =>
      Equipment(j['id'] as String, j['name'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'name': name};
}

class Supply {
  final String id, name;
  final int stock;
  const Supply(this.id, this.name, this.stock);
  factory Supply.fromJson(Map<String, dynamic> j) =>
      Supply(j['id'] as String, j['name'] as String, (j['stock'] as num).toInt());
  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'stock': stock};
}

class DeviceInfo {
  final String id, name;
  final int number;
  const DeviceInfo(this.id, this.number, this.name);
  factory DeviceInfo.fromJson(Map<String, dynamic> j) => DeviceInfo(
      j['id'] as String, (j['number'] as num).toInt(), j['name'] as String);
  Map<String, dynamic> toJson() => {'id': id, 'number': number, 'name': name};
}

/// The whole setup file. No value is hard-coded.
class Setup {
  final Settings settings;

  /// role name -> max_equipment
  final Map<String, int> roles;
  final List<User> users;
  final List<Equipment> equipment;
  final List<Supply> supplies;
  final List<DeviceInfo> devices;

  final Map<String, User> _userById;
  final Map<String, DeviceInfo> _deviceById;
  final Set<String> _equipmentIds;
  final Set<String> _supplyIds;

  Setup({
    required this.settings,
    required this.roles,
    required this.users,
    required this.equipment,
    required this.supplies,
    required this.devices,
  })  : _userById = {for (final u in users) u.id: u},
        _deviceById = {for (final d in devices) d.id: d},
        _equipmentIds = {for (final e in equipment) e.id},
        _supplyIds = {for (final s in supplies) s.id};

  factory Setup.fromJson(Map<String, dynamic> j) {
    final roles = <String, int>{};
    (j['roles'] as Map<String, dynamic>).forEach((name, v) {
      roles[name] = ((v as Map<String, dynamic>)['max_equipment'] as num).toInt();
    });
    List<T> list<T>(String field, T Function(Map<String, dynamic>) f) =>
        (j[field] as List).map((e) => f(e as Map<String, dynamic>)).toList();
    return Setup(
      settings: Settings.fromJson(j['settings'] as Map<String, dynamic>),
      roles: roles,
      users: list('users', User.fromJson),
      equipment: list('equipment', Equipment.fromJson),
      supplies: list('supplies', Supply.fromJson),
      devices: list('devices', DeviceInfo.fromJson),
    );
  }

  Map<String, dynamic> toJson() => {
        'settings': settings.toJson(),
        'roles': {
          for (final e in roles.entries) e.key: {'max_equipment': e.value}
        },
        'users': [for (final u in users) u.toJson()],
        'equipment': [for (final e in equipment) e.toJson()],
        'supplies': [for (final s in supplies) s.toJson()],
        'devices': [for (final d in devices) d.toJson()],
      };

  User? user(String? id) => id == null ? null : _userById[id];
  DeviceInfo? device(String? id) => id == null ? null : _deviceById[id];
  bool hasEquipment(String? id) => _equipmentIds.contains(id);
  bool hasSupply(String? id) => _supplyIds.contains(id);
}

/// A hybrid logical clock timestamp: wall time in milliseconds, plus a
/// counter for operations that would otherwise share the same millisecond.
class Hlc implements Comparable<Hlc> {
  final int at;
  final int seq;
  const Hlc(this.at, this.seq);

  /// Before any operation.
  static const zero = Hlc(0, -1);

  /// The timestamp for a new operation at wall time [now] (ms).
  Hlc next(int now) => now > at ? Hlc(now, 0) : Hlc(at, seq + 1);

  Hlc max(Hlc other) => compareTo(other) >= 0 ? this : other;

  @override
  int compareTo(Hlc o) => at != o.at ? at.compareTo(o.at) : seq.compareTo(o.seq);

  Map<String, dynamic> toJson() => {'at': at, 'seq': seq};

  @override
  bool operator ==(Object o) => o is Hlc && o.at == at && o.seq == seq;
  @override
  int get hashCode => Object.hash(at, seq);
}

/// One logged operation.
class Operation {
  final String opId;
  final String device;

  /// When the tablet saved it (device wall clock, ms) and the HLC counter.
  final int at;
  final int seq;

  /// When the server first stored it (server clock, ms). null until synced.
  final int? receivedAt;

  final String type;
  final String? equipment;
  final String? user;
  final String? supply;
  final int? quantity;

  /// For RESOLVE: the id of the flag it resolves.
  final String? ref;

  const Operation({
    required this.opId,
    required this.device,
    required this.at,
    required this.seq,
    required this.type,
    this.receivedAt,
    this.equipment,
    this.user,
    this.supply,
    this.quantity,
    this.ref,
  });

  Hlc get hlc => Hlc(at, seq);

  /// The time used for ordering: never later than when the server first saw
  /// the operation, so a tablet with a clock far in the future cannot jump
  /// ahead of everyone.
  int get orderTime => receivedAt == null || at <= receivedAt! ? at : receivedAt!;

  /// The timestamp other devices should take into account after a sync.
  Hlc get effectiveHlc => Hlc(orderTime, seq);

  Operation withReceivedAt(int t) => Operation(
        opId: opId,
        device: device,
        at: at,
        seq: seq,
        type: type,
        receivedAt: t,
        equipment: equipment,
        user: user,
        supply: supply,
        quantity: quantity,
        ref: ref,
      );

  factory Operation.fromJson(Map<String, dynamic> j) => Operation(
        opId: j['op_id'] as String,
        device: j['device'] as String,
        at: (j['at'] as num).toInt(),
        seq: (j['seq'] as num).toInt(),
        receivedAt: (j['received_at'] as num?)?.toInt(),
        type: j['type'] as String,
        equipment: j['equipment'] as String?,
        user: j['user'] as String?,
        supply: j['supply'] as String?,
        quantity: (j['quantity'] as num?)?.toInt(),
        ref: j['ref'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'op_id': opId,
        'device': device,
        'at': at,
        'seq': seq,
        if (receivedAt != null) 'received_at': receivedAt,
        'type': type,
        if (equipment != null) 'equipment': equipment,
        if (user != null) 'user': user,
        if (supply != null) 'supply': supply,
        if (quantity != null) 'quantity': quantity,
        if (ref != null) 'ref': ref,
      };

  @override
  String toString() => '$opId($type, $at.$seq)';
}

/// Something in the log that doesn't add up. A flag is computed by the
/// replay, so every device and the server see the same flags.
class Flag {
  /// "<op_id>/<kind>", e.g. "T1-4/DOUBLE_CHECKOUT".
  String get id => '$opId/$kind';

  final String kind;

  /// The operation that raised it.
  final String opId;

  final String? equipment;
  final String? supply;
  final String? user;

  /// DOUBLE_CHECKOUT: who had the equipment before.
  final String? previousUser;

  /// OVER_LIMIT: how many the user holds; NEGATIVE_STOCK: the stock level.
  final int? value;

  /// CLOCK_AHEAD: the device whose clock is wrong.
  final String? device;

  final bool resolved;

  const Flag({
    required this.kind,
    required this.opId,
    this.equipment,
    this.supply,
    this.user,
    this.previousUser,
    this.value,
    this.device,
    this.resolved = false,
  });

  Flag asResolved() => Flag(
        kind: kind,
        opId: opId,
        equipment: equipment,
        supply: supply,
        user: user,
        previousUser: previousUser,
        value: value,
        device: device,
        resolved: true,
      );

  factory Flag.fromJson(Map<String, dynamic> j) => Flag(
        kind: j['kind'] as String,
        opId: j['op_id'] as String,
        equipment: j['equipment'] as String?,
        supply: j['supply'] as String?,
        user: j['user'] as String?,
        previousUser: j['previous_user'] as String?,
        value: (j['value'] as num?)?.toInt(),
        device: j['device'] as String?,
        resolved: j['resolved'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind,
        'op_id': opId,
        if (equipment != null) 'equipment': equipment,
        if (supply != null) 'supply': supply,
        if (user != null) 'user': user,
        if (previousUser != null) 'previous_user': previousUser,
        if (value != null) 'value': value,
        if (device != null) 'device': device,
        if (resolved) 'resolved': true,
      };
}
