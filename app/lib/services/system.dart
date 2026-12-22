/// Reads the network type and battery level from the operating system, and
/// the server client.
library;

import 'dart:async';
import 'dart:convert';

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:equipment_sync/equipment_sync.dart';
import 'package:http/http.dart' as http;

/// Reads the network type and battery level from the OS and reports changes.
class SystemSensors {
  final _connectivity = Connectivity();
  final _battery = Battery();

  String network = Network.none;

  /// null if it could not be read (e.g. the iOS simulator).
  int? battery;

  final _changed = StreamController<void>.broadcast();
  Stream<void> get changed => _changed.stream;

  StreamSubscription<List<ConnectivityResult>>? _networkSub;
  StreamSubscription<BatteryState>? _batterySub;
  Timer? _batteryTimer;

  Future<void> start() async {
    network = _convert(await _connectivity.checkConnectivity());
    await _readBattery();
    _networkSub = _connectivity.onConnectivityChanged.listen((r) {
      network = _convert(r);
      _changed.add(null);
    });
    _batterySub = _battery.onBatteryStateChanged.listen((_) => _readBattery());
    _batteryTimer =
        Timer.periodic(const Duration(seconds: 30), (_) => _readBattery());
  }

  Future<void> _readBattery() async {
    int? level;
    try {
      final b = await _battery.batteryLevel;
      level = (b >= 0 && b <= 100) ? b : null;
    } catch (_) {
      level = null;
    }
    if (level != battery) {
      battery = level;
      _changed.add(null);
    }
  }

  static String _convert(List<ConnectivityResult> r) {
    if (r.contains(ConnectivityResult.wifi) ||
        r.contains(ConnectivityResult.ethernet)) {
      return Network.wifi;
    }
    if (r.contains(ConnectivityResult.mobile)) return Network.mobile;
    // A VPN or similar on its own still counts as a connection.
    if (r.any((x) => x != ConnectivityResult.none)) return Network.wifi;
    return Network.none;
  }

  void dispose() {
    _networkSub?.cancel();
    _batterySub?.cancel();
    _batteryTimer?.cancel();
    _changed.close();
  }
}

/// HTTP client for the server. The server only calls the engine.
class ServerClient {
  String url;
  ServerClient(this.url);

  static const _timeout = Duration(seconds: 6);

  Uri _uri(String path) => Uri.parse('${url.replaceAll(RegExp(r'/+$'), '')}$path');

  Future<Setup> fetchSetup() async {
    final r = await http.get(_uri('/setup')).timeout(_timeout);
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return Setup.fromJson(
        jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }

  Future<SyncResponse> sync(String device, List<Operation> ops) async {
    final r = await http
        .post(
          _uri('/sync'),
          headers: {'Content-Type': 'application/json; charset=utf-8'},
          body: jsonEncode({
            'device': device,
            'operations': [for (final op in ops) op.toJson()],
          }),
        )
        .timeout(_timeout);
    if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');
    return SyncResponse.fromJson(
        jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>);
  }
}
