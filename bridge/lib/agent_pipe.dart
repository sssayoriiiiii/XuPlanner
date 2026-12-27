import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:async';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';

// One framed message per connection. Both processes verify the actual peer
// image, not a client-supplied path or MCP clientInfo.
final _k = DynamicLibrary.open('kernel32.dll');
final _create = _k
    .lookupFunction<
      IntPtr Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Uint32,
        Pointer<Void>,
      ),
      int Function(Pointer<Utf16>, int, int, int, int, int, int, Pointer<Void>)
    >('CreateNamedPipeW');
final _open = _k
    .lookupFunction<
      IntPtr Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<Void>,
        Uint32,
        Uint32,
        IntPtr,
      ),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
    >('CreateFileW');
final _connect = _k
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Void>),
      int Function(int, Pointer<Void>)
    >('ConnectNamedPipe');
final _disconnect = _k
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'DisconnectNamedPipe',
    );
final _close = _k.lookupFunction<Int32 Function(IntPtr), int Function(int)>(
  'CloseHandle',
);
final _free = _k
    .lookupFunction<
      Pointer<Void> Function(Pointer<Void>),
      Pointer<Void> Function(Pointer<Void>)
    >('LocalFree');
final _error = _k.lookupFunction<Uint32 Function(), int Function()>(
  'GetLastError',
);
final _acl = DynamicLibrary.open('advapi32.dll')
    .lookupFunction<
      Int32 Function(
        Pointer<Utf16>,
        Uint32,
        Pointer<Pointer<Void>>,
        Pointer<Uint32>,
      ),
      int Function(Pointer<Utf16>, int, Pointer<Pointer<Void>>, Pointer<Uint32>)
    >('ConvertStringSecurityDescriptorToSecurityDescriptorW');
typedef _IO = Int32 Function(
  IntPtr,
  Pointer<Uint8>,
  Uint32,
  Pointer<Uint32>,
  Pointer<Void>,
);
typedef _Op = int Function(
  int,
  Pointer<Uint8>,
  int,
  Pointer<Uint32>,
  Pointer<Void>,
);
final _read = _k.lookupFunction<_IO, _Op>('ReadFile');
final _write = _k.lookupFunction<_IO, _Op>('WriteFile');
final _peek = _k
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Void>,
        Uint32,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Uint32>,
      ),
      int Function(
        int,
        Pointer<Void>,
        int,
        Pointer<Uint32>,
        Pointer<Uint32>,
        Pointer<Uint32>,
      )
    >('PeekNamedPipe');
final _process = _k
    .lookupFunction<
      IntPtr Function(Uint32, Int32, Uint32),
      int Function(int, int, int)
    >('OpenProcess');
final _image = _k
    .lookupFunction<
      Int32 Function(IntPtr, Uint32, Pointer<Utf16>, Pointer<Uint32>),
      int Function(int, int, Pointer<Utf16>, Pointer<Uint32>)
    >('QueryFullProcessImageNameW');
typedef _Pid = Int32 Function(IntPtr, Pointer<Uint32>);
typedef _GetPid = int Function(int, Pointer<Uint32>);
final _server = _k.lookupFunction<_Pid, _GetPid>('GetNamedPipeServerProcessId');
final _client = _k.lookupFunction<_Pid, _GetPid>('GetNamedPipeClientProcessId');

final class _SA extends Struct {
  @Uint32()
  external int size;
  external Pointer<Void> descriptor;
  @Int32()
  external int inherit;
}

String get _dir => File(Platform.resolvedExecutable).parent.path.toLowerCase();
String get _pipe =>
    '\\\\.\\pipe\\XuPlanner-${sha256.convert(utf8.encode(_dir))}';
bool _peer(int h, bool server) => using((arena) {
  final id = arena<Uint32>();
  if ((server ? _server : _client)(h, id) == 0) return false;
  final p = _process(0x1000, 0, id.value);
  if (p == 0) return false;
  try {
    final len = arena<Uint32>()..value = 32768;
    final path = arena<Uint16>(32768).cast<Utf16>();
    if (_image(p, 0, path, len) == 0) return false;
    final name = server ? 'xu_flutter.exe' : 'xu_agent.exe';
    return path.toDartString(length: len.value).toLowerCase() == '$_dir\\$name';
  } finally {
    _close(p);
  }
});

const _max = 512 * 1024;
void _send(int h, String line) => using((arena) {
  final bytes = utf8.encode(line);
  if (bytes.length > _max) throw const FormatException('结果过长，请缩小查询范围。');
  final buf = arena<Uint8>(bytes.length);
  buf.asTypedList(bytes.length).setAll(0, bytes);
  final n = arena<Uint32>();
  if (_write(h, buf, bytes.length, n, nullptr) == 0 ||
      n.value != bytes.length) {
    throw const FormatException('连接已断开。');
  }
});
String? _take(int h, int max) => using((arena) {
  final n = arena<Uint32>();
  if (_peek(h, nullptr, 0, nullptr, n, nullptr) == 0 || n.value > max) {
    throw const FormatException('本机通道已关闭或请求过大。');
  }
  if (n.value == 0) return null;
  final buf = arena<Uint8>(n.value);
  if (_read(h, buf, n.value, n, nullptr) == 0) {
    throw const FormatException('读取失败');
  }
  return utf8.decode(buf.asTypedList(n.value));
});

String relay(String request) {
  if (utf8.encode(request).length > 65536) throw const FormatException('请求过大');
  int h = -1;
  for (var i = 0; i < 12 && h == -1; i++) {
    if (i > 0) sleep(const Duration(milliseconds: 35));
    h = using(
      (a) => _open(
        _pipe.toNativeUtf16(allocator: a),
        0xc0000000,
        0,
        nullptr,
        3,
        0x100000,
        0,
      ),
    );
  }
  if (h == -1) {
    throw const FormatException('请打开同目录的《序》并在「其他 → AI 助手接入」授权。通道忙时请稍后再试。');
  }
  try {
    if (!_peer(h, true)) throw const FormatException('未能验证《序》的进程。');
    _send(h, request);
    final timer = Stopwatch()..start();
    while (timer.elapsed.inSeconds < 49) {
      final reply = _take(h, _max);
      if (reply != null) return reply;
      sleep(const Duration(milliseconds: 30));
    }
    throw const FormatException('等待超时。写入请先用 get_operation 核对。');
  } finally {
    _close(h);
  }
}

class AgentPipe {
  int _handle = -1;
  Timer? _timer;
  bool _busy = false, _connected = false, _sent = false;
  final watch = Stopwatch();
  void start(Future<String> Function(String) handle) {
    stop();
    _handle = using((a) {
      final sd = a<Pointer<Void>>();
      if (_acl('D:P(A;;GA;;;OW)'.toNativeUtf16(allocator: a), 1, sd, nullptr) ==
          0) {
        return -1;
      }
      final sa = a<_SA>();
      sa.ref.size = sizeOf<_SA>();
      sa.ref.descriptor = sd.value;
      try {
        // First instance, duplex, message mode, nonblocking, local peers only.
        return _create(
          _pipe.toNativeUtf16(allocator: a),
          0x80003,
          15,
          1,
          _max,
          65536,
          0,
          sa.cast(),
        );
      } finally {
        _free(sd.value);
      }
    });
    if (_handle == -1) throw const FormatException('无法开启本机通道，请关闭其他《序》窗口后重试。');
    final h = _handle;
    _timer = Timer.periodic(const Duration(milliseconds: 90), (timer) async {
      if (_busy) return;
      try {
        if (!_connected) {
          final ok = _connect(h, nullptr);
          if (ok == 0) {
            final e = _error();
            if (e == 536) return;
            if (e != 535) {
              _reset();
              return;
            }
          }
          if (!_peer(h, false)) {
            _reset();
            return;
          }
          _connected = true;
          watch
            ..reset()
            ..start();
        }
        final request = _take(h, 65536);
        if (_sent || request == null) {
          if (watch.elapsed.inSeconds >= 4) _reset();
          return;
        }
        _busy = true;
        final response = await handle(request);
        if (!timer.isActive) return;
        _send(h, response);
        _sent = true;
        watch.reset();
      } catch (_) {
        if (timer.isActive) _reset();
      } finally {
        if (timer.isActive) _busy = false;
      }
    });
  }

  void _reset() {
    _disconnect(_handle);
    _connected = false;
    _busy = false;
    _sent = false;
  }

  void stop() {
    _timer?.cancel();
    if (_handle != -1) {
      _reset();
      _close(_handle);
      _handle = -1;
    }
  }
}
