import 'dart:convert';
import 'dart:io';

import 'package:xu_bridge/agent_pipe.dart';
import 'package:xu_bridge/agent_tools.dart';

Future<void> main() async {
  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    Args response;
    try {
      final msg = jsonDecode(line);
      if (msg is! Args) throw const FormatException();
      if (!msg.containsKey('id')) continue;
      response = handleRpc(
        msg,
        (p) => jsonDecode(relay(jsonEncode(p))) as Args,
      );
    } catch (_) {
      response = {
        'jsonrpc': '2.0',
        'id': null,
        'error': {'code': -32700, 'message': 'Invalid JSON-RPC'},
      };
    }
    stdout.add(utf8.encode('${jsonEncode(response)}\n'));
    await stdout.flush();
  }
}
