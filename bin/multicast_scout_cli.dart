import 'dart:io';

import 'package:multicast_scout/cli/multicast_scout_cli_runner.dart';

Future<void> main(List<String> args) async {
  final runner = MulticastScoutCliRunner();
  exitCode = await runner.run(args);
}
