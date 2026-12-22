/// A small HTTP server. It only calls the engine.
///
///   dart run bin/server.dart [setup.json] [port] [log file]
///
/// Endpoints:
///   GET  /setup  -> setup data (settings, roles, users, ...)
///   POST /sync   -> {"device": "T1", "operations": [...]}  =>  SyncResponse
///   GET  /state  -> inventory, the log and every flag (for demos and debugging)
///
/// Every new operation is appended to the log file (one JSON object per
/// line) before the response is sent, and the file is loaded again on start,
/// so a restart loses nothing. Delete the file to start from scratch.
///
/// The setup file is checked on every request: if it changed, it is read
/// again and the log is replayed with the new values, without a restart.
import 'dart:convert';
import 'dart:io';

import 'package:equipment_sync/equipment_sync.dart';

late String _file;
late File _logFile;
late Setup _setup;
late Server _server;
DateTime? _fileTime;

Future<void> main(List<String> args) async {
  _file = args.isNotEmpty ? args[0] : '../example_setup.json';
  final port = args.length > 1 ? int.parse(args[1]) : 8080;
  _logFile = File(args.length > 2 ? args[2] : 'server_log.jsonl');

  _setup = _read();
  _server = _newServer(_setup, _loadLog());

  final http = await HttpServer.bind(InternetAddress.anyIPv4, port);
  stdout.writeln('Server is running. Setup file: $_file');
  stdout.writeln('Log file: ${_logFile.path} (${_server.stored.length} operations loaded)');
  stdout.writeln('Addresses you can use in the app:');
  stdout.writeln('  http://localhost:$port   (simulator)');
  for (final iface in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
    for (final a in iface.addresses) {
      if (!a.isLoopback) stdout.writeln('  http://${a.address}:$port   (${iface.name})');
    }
  }

  await for (final req in http) {
    try {
      _reloadIfChanged();
      await _handle(req);
    } catch (e) {
      _json(req.response, {'error': e.toString()}, HttpStatus.badRequest);
    }
  }
}

Setup _read() {
  final f = File(_file);
  _fileTime = f.lastModifiedSync();
  return Setup.fromJson(
      jsonDecode(f.readAsStringSync(encoding: utf8)) as Map<String, dynamic>);
}

/// Reads the saved log. A half-written last line (the process was killed
/// while writing) is skipped.
List<Operation> _loadLog() {
  if (!_logFile.existsSync()) return [];
  final ops = <Operation>[];
  for (final line in _logFile.readAsLinesSync(encoding: utf8)) {
    if (line.trim().isEmpty) continue;
    try {
      ops.add(Operation.fromJson(jsonDecode(line) as Map<String, dynamic>));
    } catch (_) {
      _log('Skipped an unreadable line in ${_logFile.path}.');
    }
  }
  return ops;
}

Server _newServer(Setup setup, List<Operation> restore) {
  final s = Server(setup, restore: restore);
  // Written and flushed before the sync response goes out.
  s.onAdded = (op) => _logFile.writeAsStringSync('${jsonEncode(op.toJson())}\n',
      mode: FileMode.append, encoding: utf8, flush: true);
  return s;
}

/// Reads the file again if it changed; the log is kept and replayed with the
/// new values.
void _reloadIfChanged() {
  final time = File(_file).lastModifiedSync();
  if (time == _fileTime) return;
  try {
    final setup = _read();
    final log = _server.stored;
    _setup = setup;
    _server = _newServer(setup, log);
    _log('Setup file changed and was reloaded '
        '(${log.length} operations replayed with the new values).');
  } catch (e) {
    // The file may have been saved half-way while editing; keep the old values.
    _fileTime = time;
    _log('Could not read the setup file, keeping the old values: $e');
  }
}

Future<void> _handle(HttpRequest req) async {
  final path = req.uri.path;
  final method = req.method;
  _log('$method $path');

  if (method == 'GET' && path == '/setup') {
    return _json(req.response, _setup.toJson());
  }

  if (method == 'POST' && path == '/sync') {
    final body = jsonDecode(await utf8.decoder.bind(req).join())
        as Map<String, dynamic>;
    final device = body['device'] as String?;
    if (_setup.device(device) == null) {
      return _json(req.response, {'error': Code.notFound}, HttpStatus.notFound);
    }
    final ops = [
      for (final e in body['operations'] as List)
        Operation.fromJson(e as Map<String, dynamic>)
    ];
    final response = _server.sync(ops, DateTime.now().millisecondsSinceEpoch);
    _log('  $device: sent ${response.sent}, duplicates ${response.duplicates}, '
        'open flags ${response.openFlags.length}');
    return _json(req.response, response.toJson());
  }

  if (method == 'GET' && path == '/state') {
    final s = _server.current;
    return _json(req.response, {
      'equipment': s.inventory.equipment,
      'stock': s.inventory.stock,
      'operations': [for (final op in s.ordered) op.toJson()],
      'flags': [for (final f in s.flags) f.toJson()],
    });
  }

  _json(req.response, {'error': 'not found'}, HttpStatus.notFound);
}

void _json(HttpResponse r, Object body, [int status = HttpStatus.ok]) {
  r
    ..statusCode = status
    ..headers.contentType = ContentType.json
    ..add(utf8.encode(jsonEncode(body)))
    ..close();
}

void _log(String s) {
  final t = DateTime.now().toIso8601String().substring(11, 19);
  stdout.writeln('[$t] $s');
}
