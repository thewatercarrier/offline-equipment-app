/// Command-line simulation: the server and every device run inside the same
/// program as plain objects. Each command produces one result line.
library;

import 'device.dart';
import 'model.dart';
import 'server.dart';

class Simulation {
  final Setup setup;
  final Server server;
  final Map<String, Device> devices;

  /// Simulation time in seconds, shared by all devices (used for backoff).
  num time = 0;

  Simulation(this.setup)
      : server = Server(setup),
        devices = {} {
    for (final info in setup.devices) {
      devices[info.id] = Device(info, setup, replayer: server.replayer);
    }
  }

  /// Runs one command and returns its result line.
  Map<String, dynamic> run(Map<String, dynamic> c, int line) {
    final command = c['command'] as String?;
    final r = <String, dynamic>{'line': line, 'command': command};

    Map<String, dynamic> reject(String code) => r
      ..['status'] = 'REJECTED'
      ..['code'] = code;
    Map<String, dynamic> ok([Map<String, dynamic> extra = const {}]) => r
      ..['status'] = 'OK'
      ..addAll(extra);

    if (command == 'time') {
      final s = c['seconds'] as num;
      if (s < time) return reject(Code.timeBackwards);
      time = s;
      return ok();
    }

    if (command == 'query' && c['target'] == 'SERVER') {
      return ok(_serverQuery());
    }

    // Every other command is aimed at a device.
    final deviceId = command == 'query' ? c['target'] : c['device'];
    final d = devices[deviceId];
    if (d == null) return reject(Code.notFound);

    switch (command) {
      case 'device_state':
        if (c.containsKey('network')) d.network = c['network'] as String;
        if (c.containsKey('battery')) d.battery = c['battery'] as num;
        return ok();

      case 'close':
        d.close();
        return ok();

      case 'open':
        d.open();
        return ok();

      case 'query':
        final v = d.localView;
        return ok({
          'open': d.isOpen,
          'clock': d.clock,
          'equipment': v.equipment,
          'stock': v.stock,
          'pending': [for (final op in d.pending) op.opId],
          'next_retry': d.nextRetry,
        });

      case 'operation':
        final draft = d.prepare(OperationRequest(
          type: c['type'] as String,
          qr: c['qr'],
          user: c['user'] as String?,
          supply: c['supply'] as String?,
          quantity: c['quantity'],
        ));
        if (!draft.isValid) return reject(draft.code!);
        if (c['crash'] == true) {
          // The app was killed while writing to the local database.
          // The atomic write never finished, so nothing is saved.
          d.close();
          return reject(Code.appTerminated);
        }
        final op = draft.operation!;
        d.save(op);
        return ok({'op_id': op.opId, 'clock': op.clock});

      case 'sync':
        final error = d.checkSync(time);
        if (error != null) return reject(error);
        final outgoing = d.toSend();
        final response = server.sync(outgoing);
        if (c['lose_response'] == true) {
          // The server processed the request but the response never reached
          // the device. This counts as a network error.
          d.networkError(time);
          return reject(Code.responseLost);
        }
        return ok(d.applyResponse(outgoing, response).toJson());
    }
    // Command files are assumed to be well-formed.
    return ok();
  }

  Map<String, dynamic> _serverQuery() {
    final s = server.current;
    return {
      'equipment': s.inventory.equipment,
      'stock': s.inventory.stock,
      'operations': [
        for (final op in s.ordered)
          {
            'op_id': op.opId,
            'clock': op.clock,
            'status': s.statusOf(op.opId).status,
            if (s.codes[op.opId] != null) 'code': s.codes[op.opId],
          }
      ],
    };
  }

  /// Runs all commands in order.
  List<Map<String, dynamic>> runAll(Iterable<Map<String, dynamic>> commands) {
    var line = 0;
    return [for (final c in commands) run(c, ++line)];
  }
}
