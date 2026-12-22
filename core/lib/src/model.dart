/// Domain model: the definitions read from the setup file and the
/// operation log.
///
/// The classes in this file only carry data; they contain no business
/// rules. The rules live in `rules.dart`, `device.dart` and `server.dart`.
library;

/// Rejection codes.
abstract final class Code {
  static const notFound = 'NOT_FOUND';
  static const invalidValue = 'INVALID_VALUE';
  static const timeBackwards = 'TIME_BACKWARDS';
  static const alreadyOnLoan = 'ALREADY_ON_LOAN';
  static const limitExceeded = 'LIMIT_EXCEEDED';
  static const notOnLoan = 'NOT_ON_LOAN';
  static const insufficientStock = 'INSUFFICIENT_STOCK';
  static const invalidQr = 'INVALID_QR';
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

  static bool usesEquipment(String type) => type == checkout || type == returnItem;
  static bool usesSupply(String type) => type == consume || type == restock;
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

  const Settings({
    required this.batteryThreshold,
    required this.mobileBatch,
    required this.initialBackoffS,
    required this.maxBackoffS,
  });

  factory Settings.fromJson(Map<String, dynamic> j) => Settings(
        batteryThreshold: j['battery_threshold'] as num,
        mobileBatch: (j['mobile_batch'] as num).toInt(),
        initialBackoffS: j['initial_backoff_s'] as num,
        maxBackoffS: j['max_backoff_s'] as num,
      );

  Map<String, dynamic> toJson() => {
        'battery_threshold': batteryThreshold,
        'mobile_batch': mobileBatch,
        'initial_backoff_s': initialBackoffS,
        'max_backoff_s': maxBackoffS,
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

/// One logged operation (checkout, return, consume, restock).
class Operation {
  final String opId;
  final String device;
  final int clock;
  final String type;
  final String? equipment;
  final String? user;
  final String? supply;
  final int? quantity;

  const Operation({
    required this.opId,
    required this.device,
    required this.clock,
    required this.type,
    this.equipment,
    this.user,
    this.supply,
    this.quantity,
  });

  factory Operation.fromJson(Map<String, dynamic> j) => Operation(
        opId: j['op_id'] as String,
        device: j['device'] as String,
        clock: (j['clock'] as num).toInt(),
        type: j['type'] as String,
        equipment: j['equipment'] as String?,
        user: j['user'] as String?,
        supply: j['supply'] as String?,
        quantity: (j['quantity'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'op_id': opId,
        'device': device,
        'clock': clock,
        'type': type,
        if (equipment != null) 'equipment': equipment,
        if (user != null) 'user': user,
        if (supply != null) 'supply': supply,
        if (quantity != null) 'quantity': quantity,
      };

  @override
  String toString() => '$opId($type, clock $clock)';
}

/// The server-side outcome of an operation: ACCEPTED, or REJECTED with a code.
class OpStatus {
  final String opId;

  /// null means ACCEPTED; otherwise the rejection code.
  final String? code;

  const OpStatus(this.opId, this.code);

  bool get accepted => code == null;
  String get status => accepted ? 'ACCEPTED' : 'REJECTED';

  factory OpStatus.fromJson(Map<String, dynamic> j) =>
      OpStatus(j['op_id'] as String, j['code'] as String?);

  Map<String, dynamic> toJson() => {
        'op_id': opId,
        'status': status,
        if (code != null) 'code': code,
      };
}
