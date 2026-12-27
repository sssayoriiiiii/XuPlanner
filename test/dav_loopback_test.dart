import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/dav.dart';
import 'package:xu_flutter/cloud.dart';
import 'package:xu_flutter/store.dart';

void main() {
  test('本机 HTTP WebDAV 模拟服务：授权、竞写、清理、两端创建加入、限流和拒绝覆盖', () async {
    final service = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final dirs = {'/dav', '/dav/$root'};
    final created = <String>[];
    final files = <String, Uint8List>{};
    var bad = false;
    final moves = <String>[];
    service.listen((req) async {
      final path = req.uri.path.replaceFirst(RegExp(r'/$'), '');
      final body = BytesBuilder();
      await for (final b in req) {
        body.add(b);
      }
      expect(req.headers.value('Authorization'), 'Basic dGVzdDp0ZXN0');
      final r = req.response;
      switch (req.method) {
        case 'MKCOL':
          created.add(req.uri.path);
          r.statusCode =
              !path.startsWith('/dav/$root/') || req.uri.path.endsWith('/')
              ? 400
              : dirs.add(path)
              ? 201
              : 405;
        case 'GET':
          if (path == '/dav/throttle') {
            r.statusCode = 429;
            r.headers.set('Retry-After', '50');
          } else if (path == '/dav/deny') {
            r.statusCode = 401;
          } else if (files.containsKey(path)) {
            r.add(files[path]!);
          } else {
            r.statusCode = 404;
          }
        case 'PUT':
          files[path] = body.takeBytes();
          r.statusCode = 201;
        case 'MOVE':
          final to = Uri.parse(req.headers.value('Destination')!).path;
          expect(req.headers.value('Overwrite'), 'F');
          moves.add(to);
          if (!bad && files.containsKey(to)) {
            r.statusCode = 409;
          } else {
            files[to] = files.remove(path)!;
            r.statusCode = 201;
          }
        case 'PROPFIND':
          if (!dirs.contains(path)) {
            r.statusCode = 404;
            break;
          }
          r.statusCode = 207;
          r.write('<d:multistatus xmlns:d="DAV:">');
          for (final key in [...dirs, ...files.keys]) {
            if (key != path &&
                (req.headers.value('Depth') != '1' ||
                    !key.startsWith('$path/') ||
                    key.substring(path.length + 1).contains('/'))) {
              continue;
            }
            r.write(
              '<d:response><d:href>$key</d:href><d:propstat><d:prop><d:resourcetype>',
            );
            if (dirs.contains(key)) r.write('<d:collection/>');
            r.write(
              '</d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>',
            );
          }
          r.write('</d:multistatus>');
        case 'DELETE':
          expect(path, startsWith('/dav/$root/check-'));
          files.remove(path);
          dirs.remove(path);
          r.statusCode = 204;
        default:
          fail('unexpected request');
      }
      await r.close();
    });
    final dav = NutDav.loopback(service.port);
    final pc = LocalStore.memory(), mobile = LocalStore.memory();
    try {
      await dav.probe();
      expect(files, isEmpty);
      expect(dirs, {'/dav', '/dav/$root'});
      expect(created, isEmpty);
      expect(moves.length, 6);
      CloudSync engine(LocalStore s) => CloudSync(
        s,
        dav,
        s == pc ? 'Windows' : 'Android',
        safe: () => true,
        applied: (_) {},
        review: (_) async => true,
      );
      pc.commit((Draft(blank())..put(item(0, '示例'))).raw);
      await engine(pc).run(pc.load(), create: true);
      expect(created.length, 2);
      expect(created.every((name) => !name.endsWith('/')), isTrue);
      await engine(mobile).run(mobile.load(), join: true);
      final d = Draft(mobile.load());
      finishOnce(d.at(1), true, 1);
      mobile.commit(d.raw);
      await engine(mobile).run(mobile.load());
      await engine(pc).run(pc.load());
      expect(pc.load().nodes[1]!.done, true);
      expect(files.length, 3);
      await dav.probe(bound: true);
      expect(files.length, 3);
      expect(created.length, 2);
      await expectLater(
        dav.read('throttle'),
        throwsA(isA<CloudError>().having((e) => e.wait, '稍后再试', 50)),
      );
      await expectLater(
        dav.read('deny'),
        throwsA(isA<CloudError>().having((e) => e.stop, '暂停', true)),
      );
      bad = true;
      await expectLater(dav.probe(), throwsA(isA<CloudError>()));
      expect(files.length, 3);
    } finally {
      dav.close();
      await service.close(force: true);
      pc.close();
      mobile.close();
    }
  });
}
