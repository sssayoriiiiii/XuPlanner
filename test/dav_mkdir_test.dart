import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/dav.dart';

void main() {
  for (final mode in [
    'already',
    'noSlash',
    'slash',
    'created400',
    'created200',
    'refused',
    'file',
    'denied',
    'missingAfter201',
    'boundMissing',
  ]) {
    test('坚果云目录兼容 $mode', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final dav = NutDav.loopback(server.port);
      final creates = <String>[];
      final writes = <String>[];
      var exists = mode == 'already' || mode == 'file';
      server.listen((req) async {
        final path = req.uri.path;
        final r = req.response;
        await req.drain<void>();
        if (req.method == 'PROPFIND') {
          expect(req.headers.value('Depth'), '0');
          if (mode == 'denied') {
            r.statusCode = 403;
          } else if (!exists) {
            r.statusCode = 404;
          } else {
            r.statusCode = 207;
            final type = mode == 'file' ? '' : '<D:collection/>';
            r.write(
              '<D:multistatus xmlns:D="DAV:"><D:response><D:href>/dav/$root/</D:href><D:propstat><D:prop><D:resourcetype>$type</D:resourcetype></D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat></D:response></D:multistatus>',
            );
          }
        } else if (req.method == 'MKCOL') {
          creates.add(path);
          expect(req.headers.contentLength, 0);
          if (mode == 'refused' ||
              mode == 'slash' && !path.endsWith('/') ||
              mode == 'noSlash' && path.endsWith('/')) {
            r.statusCode = 400;
            r.write('private server detail');
          } else {
            exists = mode != 'missingAfter201';
            r.statusCode = mode == 'created400'
                ? 400
                : mode == 'created200'
                ? 200
                : 201;
          }
        } else {
          writes.add(req.method);
          r.statusCode = 403;
        }
        await r.close();
      });
      try {
        switch (mode) {
          case 'boundMissing':
            await expectLater(
              dav.probe(bound: true),
              throwsA(isA<CloudError>()),
            );
            expect(creates, isEmpty);
          case 'denied':
          case 'file':
            await expectLater(dav.probe(), throwsA(isA<CloudError>()));
            expect(creates, isEmpty);
          case 'refused':
            await expectLater(
              dav.probe(),
              throwsA(
                isA<CloudError>().having(
                  (e) => e.message,
                  '诊断',
                  allOf(
                    contains('MKCOL 400/400'),
                    contains(root),
                    isNot(contains('private server detail')),
                  ),
                ),
              ),
            );
            expect(creates, ['/dav/$root', '/dav/$root/']);
          case 'missingAfter201':
            await expectLater(
              dav.mkdir(root),
              throwsA(isA<CloudError>().having((e) => e.stop, '允许稍后重试', false)),
            );
            expect(creates.length, 1);
          default:
            await dav.mkdir(root);
            expect(creates, [
              if (mode != 'already') '/dav/$root',
              if (mode == 'slash') '/dav/$root/',
            ]);
            expect(exists, isTrue);
        }
        expect(writes, isEmpty);
      } finally {
        dav.close();
        await server.close(force: true);
      }
    });
  }
}
