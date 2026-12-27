import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'exchange.dart';

const root = 'XuPlanner-v1';
const maxFile = 32000000;

class CloudError implements Exception {
  final String message;
  final bool stop;
  final int? wait;
  const CloudError(this.message, {this.stop = true, this.wait});
}

abstract interface class Remote {
  Future<Uint8List?> read(String path);
  Future<void> mkdir(String path);
  Future<List<String>> list(String path);
  Future<bool> publish(String path, Uint8List bytes);
}

class NutDav implements Remote {
  final HttpClient client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..autoUncompress = false;
  static final server = Uri.parse('https://dav.jianguoyun.com/dav/');
  final String _auth;
  final Uri _endpoint;
  NutDav(String user, String password)
    : _endpoint = server,
      _auth = 'Basic ${base64Encode(utf8.encode('$user:$password'))}';
  // Integration tests only. Never send actual credentials to a custom endpoint.
  NutDav.loopback(int port)
    : _endpoint = Uri.parse('http://127.0.0.1:$port/dav/'),
      _auth = 'Basic dGVzdDp0ZXN0';
  void close() => client.close(force: true);
  Future<(int, Uint8List)> call(
    String verb,
    String path, {
    String? to,
    Uint8List? body,
    int? depth,
    List<int> allow = const [],
  }) async {
    if (!RegExp(r'^[\w./-]*$').hasMatch(path) ||
        path.contains('..') ||
        path.startsWith('/')) {
      throw const CloudError('同步路径错误');
    }
    final dest = _endpoint.resolve(path);
    if (dest.origin != _endpoint.origin || !dest.path.startsWith('/dav/')) {
      throw const CloudError('同步路径错误');
    }
    final req = await client.openUrl(verb, dest);
    req.followRedirects = false;
    req.headers.set('Authorization', _auth);
    req.headers.set('Accept-Encoding', 'identity');
    req.headers.set('Cache-Control', 'no-cache');
    if (depth != null) {
      req.headers.set('Depth', '$depth');
      req.headers.set('Content-Type', 'application/xml; charset=utf-8');
      body = utf8.encode(
        '<D:propfind xmlns:D="DAV:"><D:prop><D:resourcetype/></D:prop></D:propfind>',
      );
    }
    if (to != null) {
      req.headers.set('Destination', _endpoint.resolve(to).toString());
      req.headers.set('Overwrite', 'F');
    }
    if (body != null) {
      req.contentLength = body.length;
      req.add(body);
    } else if (verb != 'GET') {
      req.contentLength = 0;
    }
    final res = await req.close().timeout(const Duration(seconds: 25));
    final code = res.statusCode;
    final raw = BytesBuilder(copy: false);
    await for (final part in res.timeout(const Duration(seconds: 20))) {
      if (raw.length + part.length > (verb == 'GET' ? maxFile : 2000000)) {
        throw const CloudError('云端响应过大，已停止。');
      }
      raw.add(part);
    }
    if (!allow.contains(code)) {
      if (code == 401 || code == 403) {
        throw const CloudError('授权失败，请检查账号、应用密码和目录权限，重新验证。');
      }
      if (code == 429 || code == 423 || code == 408 || code >= 500) {
        final retry = res.headers.value('retry-after');
        int? seconds = int.tryParse(retry ?? '');
        if (retry != null && seconds == null) {
          try {
            seconds =
                HttpDate.parse(retry).difference(DateTime.now()).inSeconds + 1;
          } catch (_) {}
        }
        throw CloudError('服务繁忙或访问受限（$code）', stop: false, wait: seconds);
      }
      throw CloudError('坚果云请求未完成（$verb $code），请检查专用目录和授权。');
    }
    return (code, raw.takeBytes());
  }

  @override
  Future<Uint8List?> read(String path) async {
    final r = await call('GET', path, allow: [200, 404]);
    return r.$1 == 404 ? null : r.$2;
  }

  static List<String> parseDirectory(Uint8List bytes, String path) {
    final xml = utf8.decode(bytes);
    if (xml.contains('<!DOCTYPE')) throw const CloudError('目录格式不受支持');
    final document = XmlDocument.parse(xml);
    final result = <String>[];
    var found = false;
    String trim(String v) => v.replaceFirst(RegExp(r'/+$'), '');
    final expected = trim(server.resolve(path).path);
    for (final row in document.rootElement.childElements.where(
      (e) => e.name.local == 'response',
    )) {
      final href = row.childElements
          .firstWhere((e) => e.name.local == 'href')
          .innerText;
      final current = trim(Uri.parse(href).path);
      final ok = row.childElements
          .where((e) => e.name.local == 'propstat')
          .where(
            (e) => e.childElements.any(
              (c) =>
                  c.name.local == 'status' &&
                  RegExp(r'\s200\b').hasMatch(c.innerText),
            ),
          );
      if (ok.isEmpty) throw const CloudError('云目录中有无法读取的项目。');
      if (current == expected) {
        found = ok.any(
          (s) => s.descendants.whereType<XmlElement>().any(
            (e) => e.name.local == 'collection',
          ),
        );
      } else if (current.startsWith('$expected/')) {
        result.add(current.substring(expected.length + 1));
      } else {
        throw const CloudError('目录返回了范围外的内容。');
      }
    }
    if (!found || result.length >= 749) {
      throw const CloudError('目录未确认或列表可能不完整。');
    }
    return result;
  }

  @override
  Future<List<String>> list(String path, {int depth = 1}) async {
    final r = await call(
      'PROPFIND',
      path.isEmpty ? '' : '$path/',
      depth: depth,
      allow: [207],
    );
    return parseDirectory(r.$2, path);
  }

  @override
  Future<void> mkdir(String path) async {
    final label = path == root
        ? '同步目录 $root'
        : path.split('/').length == 2
        ? '数据目录'
        : '版本目录';
    // A failed MKCOL may be an existing collection or a competing creator.
    // Never treat HTTP 400 itself as evidence of a directory.
    Future<bool> exists() async {
      for (final url in ['$path/', path]) {
        final (code, body) = await call(
          'PROPFIND',
          url,
          depth: 0,
          allow: [207, 301, 308, 400, 404, 409],
        );
        if (code == 207) {
          try {
            parseDirectory(body, path);
          } catch (_) {
            throw CloudError('无法确认$label 是可读文件夹（PROPFIND 207）。请检查是否存在同名文件。');
          }
          return true;
        }
        if (code == 404) return false;
      }
      throw CloudError('无法读取$label（PROPFIND）。请检查目录和访问权限。');
    }

    if (await exists()) return;
    final codes = <int>[];
    for (final url in [path, '$path/']) {
      final (code, _) = await call(
        'MKCOL',
        url,
        allow: [200, 201, 204, 301, 308, 400, 404, 405, 409],
      );
      codes.add(code);
      if (await exists()) return;
      if (code >= 200 && code < 300) {
        throw CloudError('$label 已提交创建，但暂时读不到，请稍后重试。', stop: false);
      }
    }
    final hint = path == root
        ? '请在坚果云网页版根目录新建或确认文件夹 $root，再重新验证。请勿删除已有文件。'
        : '请检查 $root 的写入权限，保留已有文件。';
    throw CloudError('无法创建$label（MKCOL ${codes.join("/")}）。$hint');
  }

  Future<bool> _move(String from, String to) async {
    final r = await call('MOVE', from, to: to, allow: [201, 204, 409, 412]);
    return r.$1 == 201 || r.$1 == 204;
  }

  Future<void> _put(String path, Uint8List data) async {
    await call('PUT', path, body: data, allow: [201, 204, 200]);
  }

  Future<void> _cleanup(String path) async {
    try {
      await call('DELETE', path, allow: [200, 204, 404]);
    } catch (_) {}
  }

  @override
  Future<bool> publish(String path, Uint8List bytes) async {
    final tmp = '$root/tmp-${cloudToken()}.bin';
    await _put(tmp, bytes);
    final ok = await _move(tmp, path);
    if (!ok) await _cleanup(tmp);
    return ok;
  }

  // Test only random files at the app root, outside all datasets. Do not
  // require permission to create a new top-level collection per login.
  Future<void> probe({bool bound = false}) async {
    if (bound) {
      await list(root, depth: 0);
    } else {
      await mkdir(root);
    }
    final prefix = '$root/check-${cloudToken().substring(0, 20)}';
    try {
      for (var i = 0; i < 2; i++) {
        final a = '$prefix-a$i', b = '$prefix-b$i', dest = '$prefix-test$i';
        final x = cloudToken(), y = cloudToken();
        try {
          await Future.wait([_put(a, utf8.encode(x)), _put(b, utf8.encode(y))]);
          final results = await Future.wait([_move(a, dest), _move(b, dest)]);
          final expected = results.first ? x : y;
          Future<String> check() async => utf8.decode(await read(dest) ?? []);
          if (results.first == results.last ||
              await check() != expected ||
              await _move(results.first ? b : a, dest) ||
              await check() != expected ||
              !(await list(root)).contains(dest.split('/').last)) {
            throw const CloudError('未通过防覆盖验证，请继续使用手动交换。');
          }
        } finally {
          for (final name in [a, b, dest]) {
            await _cleanup(name);
          }
        }
      }
    } on CloudError catch (e) {
      throw CloudError(
        '验证 $root 中的测试文件时出错：${e.message}',
        stop: e.stop,
        wait: e.wait,
      );
    }
  }
}
