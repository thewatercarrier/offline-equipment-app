/// The app's single state object. The UI only listens to it and calls it.
///
/// This class holds NO BUSINESS RULES: validation, the local view, sync
/// pre-checks and retry times are all asked of the engine's [Device] class.
/// Only the "when" and "where to write" decisions (database, network,
/// timers) live here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:equipment_sync/equipment_sync.dart';
import 'package:flutter/widgets.dart';

import 'local_db.dart';
import 'system.dart';

/// The result of the last operation attempt (shown on the operation screen).
class OperationResult {
  final String type;
  final Operation? operation;
  final String? code;

  /// A warning the person did not override: nothing was saved.
  final bool isWarning;
  final DateTime time = DateTime.now();
  OperationResult.saved(Operation this.operation)
      : type = operation.type,
        code = null,
        isWarning = false;
  OperationResult.rejected(this.type, String this.code)
      : operation = null,
        isWarning = false;
  OperationResult.warning(this.type, String this.code)
      : operation = null,
        isWarning = true;
  bool get succeeded => code == null;
}

/// The result of the last sync attempt.
class SyncResult {
  final SyncSummary? summary;
  final String? code;
  final bool automatic;
  final DateTime time = DateTime.now();
  SyncResult.succeeded(SyncSummary this.summary, {this.automatic = false})
      : code = null;
  SyncResult.rejected(String this.code, {this.automatic = false}) : summary = null;
  bool get succeeded => code == null;
}

class AppState extends ChangeNotifier {
  final LocalDb db;
  final SystemSensors sensors;
  final ServerClient client;

  AppState._(this.db, this.sensors, this.client);

  Setup? setup;
  Device? device;

  bool get isSetUp => device != null;

  // ------------------------------------------------------ test panel
  /// When null, the value read from the operating system is used.
  String? networkOverride;
  int? batteryOverride;
  bool loseNextResponse = false;
  bool crashOnNextSave = false;

  /// Shifts this tablet's wall clock (to demo a tablet with a wrong clock).
  Duration clockOffset = Duration.zero;

  // ------------------------------------------------------ lab manager
  /// Unlocked with the manager PIN; only then can flags be resolved.
  /// It locks again on its own: [managerTimeout] after the last manager
  /// action, when the app goes to the background, or when the app closes.
  bool managerUnlocked = false;
  static const managerTimeout = Duration(minutes: 2);
  Timer? _managerTimer;

  bool get hasManagerPin => setup?.settings.managerPinSha256 != null;

  /// Checks [pin] against the hash in the setup file and unlocks.
  bool unlockManager(String pin) {
    final hash = setup?.settings.managerPinSha256;
    if (hash == null) return false;
    final ok = sha256.convert(utf8.encode('lab-equipment:$pin')).toString() == hash;
    if (ok) {
      managerUnlocked = true;
      touchManager();
      notifyListeners();
    }
    return ok;
  }

  /// Restarts the auto-lock countdown (called on every manager action).
  void touchManager() {
    _managerTimer?.cancel();
    if (managerUnlocked) _managerTimer = Timer(managerTimeout, lockManager);
  }

  void lockManager() {
    _managerTimer?.cancel();
    if (!managerUnlocked) return;
    managerUnlocked = false;
    notifyListeners();
  }

  String get network => networkOverride ?? sensors.network;
  int get battery => batteryOverride ?? sensors.battery ?? 100;
  bool get batteryUnknown => batteryOverride == null && sensors.battery == null;

  // ------------------------------------------------------ feedback
  OperationResult? lastOperation;
  SyncResult? lastSync;
  bool syncing = false;

  /// Count used for the "not yet synced" badge.
  int get pendingCount => device?.pending.length ?? 0;

  Timer? _retryTimer;
  Timer? _countdown;
  StreamSubscription<void>? _sensorSub;
  AppLifecycleListener? _lifecycle;
  String _lastNetwork = Network.none;
  int _lastBattery = 100;

  // ================================================================ startup

  static Future<AppState> start() async {
    final db = await LocalDb.open();
    final sensors = SystemSensors();
    await sensors.start();
    final saved = await db.readSetup();
    final s = AppState._(
        db, sensors, ServerClient(saved?.serverUrl ?? 'http://localhost:8080'));
    if (saved != null) {
      await s._loadDevice(saved.setup, saved.deviceId);
    }
    s._lastNetwork = s.network;
    s._lastBattery = s.battery;
    s._sensorSub = sensors.changed.listen((_) => s._environmentChanged());
    s._lifecycle = AppLifecycleListener(
      onResume: s._environmentChanged,
      // Leaving the app (home button, screen lock) locks the manager mode.
      onHide: s.lockManager,
    );
    if (s.isSetUp) {
      // The setup file on the server may have changed (try in the background).
      unawaited(s.refreshSetup(quiet: true));
      // A reopened app may try to sync right away.
      if (s.pendingCount > 0) unawaited(s.sync(automatic: true));
    }
    return s;
  }

  Future<void> _loadDevice(Setup setup, String deviceId) async {
    final info = setup.device(deviceId);
    if (info == null) throw StateError('Device $deviceId is not in the setup data');
    final d = Device(info, setup)
      ..now = () => DateTime.now().add(clockOffset).millisecondsSinceEpoch;
    d.load(await db.readPersistentData());
    // In-memory values (error count, next retry) start at zero in a new process.
    this.setup = setup;
    device = d;
  }

  // ================================================================ setup

  /// First launch: fetches the setup data from the server (needs a connection).
  Future<Setup> connect(String url) async {
    client.url = url;
    return client.fetchSetup();
  }

  Future<void> finishSetup(String url, Setup s, String deviceId) async {
    await db.writeSetup(deviceId, url, s);
    await _loadDevice(s, deviceId);
    notifyListeners();
    // Sync once right away: if this tablet was set up before (or its data
    // was deleted), the server's log tells it which operation ids it has
    // already used, so none is reused.
    await sync(automatic: true);
  }

  /// Fetches the setup data from the server again. Since no value is
  /// hard-coded, the app follows the new values.
  Future<bool> refreshSetup({bool quiet = false}) async {
    final d = device;
    if (d == null) return false;
    try {
      final s = await client.fetchSetup();
      await db.writeSetupData(s);
      final old = d;
      await _loadDevice(s, old.id);
      // Keep the in-memory retry state.
      device!
        ..errorCount = old.errorCount
        ..nextRetry = old.nextRetry;
      notifyListeners();
      return true;
    } catch (_) {
      if (!quiet) rethrow;
      return false;
    }
  }

  Future<void> changeServerUrl(String url) async {
    client.url = url;
    await db.writeServerUrl(url);
    notifyListeners();
  }

  /// For demos: deletes the local database and goes back to the setup screen.
  Future<void> resetDevice() async {
    _retryTimer?.cancel();
    await db.deleteAll();
    device = null;
    setup = null;
    lastOperation = null;
    lastSync = null;
    notifyListeners();
  }

  // ================================================================ operations

  /// Passes the network type and battery level to the engine's device object.
  void _pushEnvironment() {
    device!
      ..network = network
      ..battery = battery;
  }

  /// Records an operation. A warning is returned without saving anything
  /// and without changing the screen: the UI asks "Save anyway?" and calls
  /// this again with `force: true`, or calls [cancelWarning].
  Future<OperationResult> record(OperationRequest req) async {
    final d = device!;
    _pushEnvironment();
    final draft = d.prepare(req); // every check, in order
    if (draft.isWarning) return OperationResult.warning(req.type, draft.code!);
    if (!draft.isValid) {
      return _operationDone(OperationResult.rejected(req.type, draft.code!));
    }
    final op = draft.operation!;
    final crash = crashOnNextSave;
    // Atomic write first, then the in-memory state. If the write is cut off
    // (the process dies), memory is gone anyway and the database rolls back.
    await db.saveOperation(op, d.clock.max(op.hlc), d.counter + 1,
        crashWhileWriting: crash);
    d.save(op);
    return _operationDone(OperationResult.saved(op));
  }

  /// The person chose "Cancel" on a warning: show that nothing was saved.
  void cancelWarning(OperationResult r) => _operationDone(r);

  OperationResult _operationDone(OperationResult r) {
    lastOperation = r;
    notifyListeners();
    return r;
  }

  // ================================================================ sync

  static num _now() => DateTime.now().millisecondsSinceEpoch / 1000;

  /// Seconds left until the next automatic retry (0 if none).
  int get secondsUntilRetry {
    final d = device;
    if (d == null || d.nextRetry == 0) return 0;
    return math.max(0, (d.nextRetry - _now()).ceil());
  }

  Future<SyncResult?> sync({bool automatic = false}) async {
    final d = device;
    if (d == null || syncing) return null;
    _pushEnvironment();

    // DEVICE_OFF, RETRY_TOO_EARLY, NO_CONNECTION, LOW_BATTERY
    final preCheck = d.checkSync(_now());
    if (preCheck != null) {
      return _syncDone(SyncResult.rejected(preCheck, automatic: automatic));
    }

    final outgoing = d.toSend();
    syncing = true;
    notifyListeners();
    final SyncResponse response;
    try {
      response = await client.sync(d.id, outgoing);
    } catch (_) {
      // Could not reach the server: a network error.
      syncing = false;
      d.networkError(_now());
      return _syncDone(SyncResult.rejected(Code.noConnection, automatic: automatic));
    }
    syncing = false;

    if (loseNextResponse) {
      // Test panel: the request reached the server; the response is dropped.
      loseNextResponse = false;
      d.networkError(_now());
      return _syncDone(SyncResult.rejected(Code.responseLost, automatic: automatic));
    }

    // Memory first, then one atomic write. If the write is cut off, the
    // pending operations go out again on the next sync and the server counts
    // them as duplicates; nothing is lost.
    final summary = d.applyResponse(outgoing, response);
    await db.saveSync(
      sentIds: outgoing.map((op) => op.opId),
      log: d.known,
      clock: d.clock,
      counter: d.counter,
    );
    final result = _syncDone(SyncResult.succeeded(summary, automatic: automatic));
    // If a value in the setup file changed (e.g. battery_threshold), the app
    // picks it up without a code change.
    unawaited(refreshSetup(quiet: true));
    return result;
  }

  SyncResult _syncDone(SyncResult r) {
    lastSync = r;
    _setTimers();
    notifyListeners();
    return r;
  }

  /// After a network error, retries automatically at the time the engine
  /// computed.
  void _setTimers() {
    _retryTimer?.cancel();
    _countdown?.cancel();
    final d = device;
    if (d == null || d.nextRetry == 0) return;
    final waitMs = ((d.nextRetry - _now()) * 1000).ceil();
    _retryTimer = Timer(Duration(milliseconds: math.max(0, waitMs) + 50), () {
      if (pendingCount > 0) sync(automatic: true);
    });
    _countdown = Timer.periodic(const Duration(seconds: 1), (t) {
      if (secondsUntilRetry == 0) t.cancel();
      notifyListeners();
    });
  }

  /// The network or battery changed. If the connection came back or the
  /// battery rose above the threshold, a sync is tried for pending operations.
  void _environmentChanged() {
    final d = device;
    final newNetwork = network, newBattery = battery;
    final connected = _lastNetwork == Network.none && newNetwork != Network.none;
    final threshold = setup?.settings.batteryThreshold ?? 0;
    final batteryUp = _lastBattery < threshold && newBattery >= threshold;
    _lastNetwork = newNetwork;
    _lastBattery = newBattery;
    // Once the battery is above the threshold, an old LOW_BATTERY message no
    // longer applies.
    if (lastSync?.code == Code.lowBattery && newBattery >= threshold) lastSync = null;
    notifyListeners();
    if (d != null && (connected || batteryUp) && pendingCount > 0) {
      // If the wait is not over the engine says RETRY_TOO_EARLY; the timer
      // is already set.
      if (secondsUntilRetry == 0) sync(automatic: true);
    }
  }

  // ================================================================ panel

  void setNetworkOverride(String? value) {
    networkOverride = value;
    _environmentChanged();
  }

  void setBatteryOverride(int? value) {
    batteryOverride = value;
    _environmentChanged();
  }

  void setLoseNextResponse(bool v) {
    loseNextResponse = v;
    notifyListeners();
  }

  void setCrashOnNextSave(bool v) {
    crashOnNextSave = v;
    notifyListeners();
  }

  void setClockOffset(Duration v) {
    clockOffset = v;
    notifyListeners();
  }

  // ================================================================ view

  /// Local view: the known log + pending operations, replayed by the engine.
  ReplayResult? get local => device?.localReplay();

  /// Open flags in the local view (the "Needs attention" list).
  List<Flag> get openFlags => local?.openFlags ?? const [];

  @override
  void dispose() {
    _retryTimer?.cancel();
    _countdown?.cancel();
    _managerTimer?.cancel();
    _sensorSub?.cancel();
    _lifecycle?.dispose();
    sensors.dispose();
    super.dispose();
  }
}
