import 'dart:convert';
import 'dart:io';

import 'package:xu_bridge/agent_pipe.dart';

Future<void> main() async {
  final pipe = AgentPipe();
  pipe.start((raw) async => jsonEncode({'relay': jsonDecode(raw)['name']}));
  stdout.writeln('ready');
  await Future<void>.delayed(const Duration(seconds: 10));
  pipe.stop();
}
