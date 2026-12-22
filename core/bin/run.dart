/// Command-line entry point:
///   dart run bin/run.dart setup.json commands.jsonl > results.jsonl
///
/// The library is imported with a relative path so that no `pub get`
/// is needed before running.
import 'dart:convert';
import 'dart:io';

import '../lib/equipment_sync.dart';

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln('Usage: run <setup.json> <commands.jsonl>');
    exit(64);
  }
  final setup = Setup.fromJson(
      jsonDecode(File(args[0]).readAsStringSync(encoding: utf8))
          as Map<String, dynamic>);
  final sim = Simulation(setup);

  final out = StringBuffer();
  var line = 0;
  for (final text in File(args[1]).readAsLinesSync(encoding: utf8)) {
    if (text.trim().isEmpty) continue;
    final command = jsonDecode(text) as Map<String, dynamic>;
    out.writeln(jsonEncode(sim.run(command, ++line)));
  }
  // Write UTF-8 bytes so non-ASCII names survive the Windows console.
  stdout.add(utf8.encode(out.toString()));
}
