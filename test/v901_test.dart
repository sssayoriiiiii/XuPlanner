import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/cloud.dart';
import 'package:xu_flutter/dav.dart';
import 'package:xu_flutter/exchange.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/main.dart';

class Drive implements Remote {
  final files = <String, Uint8List>{};
  final dirs = <String>{};
  bool lose = false;
  Future<void> Function()? barrier;
  @override
  Future<void> mkdir(String p) async {
    dirs.add(p);
  }

  @override
  Future<List<String>> list(String p) async => [
    for (final k in [...files.keys, ...dirs])
      if (k.startsWith('$p/') && !k.substring(p.length + 1).contains('/'))
        k.substring(p.length + 1),
  ];
  @override
  Future<Uint8List?> read(String p) async => files[p];
  @override
  Future<bool> publish(String p, Uint8List bytes) async {
    final race = barrier;
    barrier = null;
    if (race != null) await race();
    if (files.containsKey(p)) return false;
    files[p] = bytes;
    if (lose) {
      lose = false;
      throw TimeoutException('lost');
    }
    return true;
  }
}

void main() {
  late LocalStore pc, m;
  late Directory tmp;
  late Drive drive;
  CloudSync engine(
    LocalStore s, {
    Future<bool> Function(ExchangePlan)? review,
  }) => CloudSync(
    s,
    drive,
    s == pc ? 'Windows' : 'Android',
    safe: () => true,
    applied: (_) {},
    review: review,
  );
  Future<void> sync(LocalStore s) => engine(s).run(s.load());
  void modify(LocalStore s, void Function(Draft d) action) {
    final d = Draft(s.load());
    action(d);
    s.commit(d.raw);
  }

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('xu901_');
    pc = LocalStore.memory();
    m = LocalStore.open(tmp.path);
    drive = Drive();
    modify(pc, (d) {
      d.put(item(0, '作业'));
      d.put({...item(0, '课件', body: '原文'), 'type': 'doc'});
      d.at(1)['link'] = 2;
      d.raw['slots'] = [
        {'id': 3, 'k': 1, 'd': 0, 't': 600, 'len': 60, 'tid': 1},
      ];
      d.raw['next'] = 4;
      d.raw['reflections'] = {'0': '小记'};
      d.raw['start'] = 2;
    });
    await engine(pc).run(pc.load(), create: true);
    await engine(m, review: (p) async => true).run(m.load(), join: true);
  });
  tearDown(() {
    pc.close();
    m.close();
    tmp.deleteSync(recursive: true);
  });
  test('首次加入和独立设置、重启补传与资料往返，无回传循环', () async {
    expect(m.load().raw['start'], 0);
    modify(pc, (d) {
      d.at(1)['due'] = 8;
      d.at(2)['body'] = '新版';
    });
    modify(m, (d) {
      finishOnce(d.at(1), true, 2);
      setDayMinutes(d.at(1), 1, 34);
      d.raw['reflections']['2'] = '复盘';
    });
    m.close();
    m = LocalStore.open(tmp.path);
    expect(m.read('cloudDirty'), '1');
    await sync(pc);
    await sync(m);
    await sync(pc);
    for (final s in [pc, m]) {
      final w = s.load();
      expect(w.nodes[1]!.done, true);
      expect(w.nodes[1]!.due, 8);
      expect(w.nodes[w.nodes[1]!.link]!.body, '新版');
      expect(w.nodes[1]!.actual, 34);
      expect(w.reflections['2'], '复盘');
      expect(w.blocks.single.taskId, 1);
      expect(s.read('cloudDirty'), null);
      await sync(s);
    }
    expect(drive.files.length, 4);
    expect(pc.load().raw['start'], 2);
  });
  test('并发发布同一版本，一个获胜，另一端重新合并并补传', () async {
    modify(pc, (d) => d.put(item(0, '电脑')));
    modify(m, (d) => d.put(item(0, '手机')));
    drive.barrier = () => sync(pc);
    await sync(m);
    await sync(pc);
    expect(pc.load().tasks, 3);
    expect(m.load().tasks, 3);
    expect(pc.read('cloudTip'), '3');
  });
  test('写入成功回复丢失，之后继续编辑并重启', () async {
    modify(m, (d) => d.put(item(0, '新增')));
    drive.lose = true;
    await expectLater(sync(m), throwsA(isA<TimeoutException>()));
    modify(m, (d) => d.at(1)['due'] = 5);
    m.close();
    m = LocalStore.open(tmp.path);
    await sync(m);
    await sync(pc);
    expect(pc.load().tasks, 2);
    expect(pc.load().nodes[1]!.due, 5);
    expect(pc.read('cloudTip'), '3');
    expect(m.blob('cloudPending'), null);
  });
  test('离线跨越十次以上、同字段冲突、明确选择与回传', () async {
    for (var i = 1; i < 14; i++) {
      modify(pc, (d) => d.at(1)['due'] = i);
      await sync(pc);
    }
    modify(m, (d) => d.at(1)['due'] = 19);
    await expectLater(sync(m), throwsA(isA<CloudError>()));
    expect(m.load().nodes[1]!.due, 19);
    await engine(
      m,
      review: (p) async {
        expect(p.conflicts, 1);
        p.changes.single.takeOther = false;
        return true;
      },
    ).run(m.load());
    await sync(pc);
    expect(pc.load().nodes[1]!.due, 19);
  });
  test('删除与修改相遇不自动复活，恢复后强制核对', () async {
    modify(pc, (d) => d.remove({1}));
    modify(m, (d) => d.at(1)['due'] = 3);
    await sync(pc);
    await expectLater(sync(m), throwsA(isA<CloudError>()));
    await engine(
      m,
      review: (p) async {
        for (final c in p.changes) {
          c.takeOther = true;
        }
        return true;
      },
    ).run(m.load());
    expect(m.load().tasks, 0);
    m.restoreCheckpoint();
    expect(m.read('cloudPause'), 'restore');
    await expectLater(sync(m), throwsA(isA<CloudError>()));
    expect(m.load().tasks, 1);
    expect(pc.load().tasks, 0);
  });
  test('损坏、缺失和身份变化阻止写入', () async {
    modify(pc, (d) => d.at(1)['due'] = 1);
    await sync(pc);
    final path = drive.files.keys.singleWhere((p) => p.endsWith('/2.xu'));
    drive.files[path]![100] ^= 1;
    await expectLater(sync(m), throwsA(isA<CloudError>()));
    drive.files.removeWhere((p, v) => p.endsWith('/1.xu'));
    await expectLater(sync(m), throwsA(isA<CloudError>()));
    drive.files.remove('$root/manifest.json');
    await expectLater(sync(m), throwsA(isA<CloudError>()));
    expect(m.load().nodes[1]!.due, null);
    expect(m.read('cloudTip'), '1');
  });
  test('上传过程中有编辑，确认原批次再补传后续更改', () async {
    modify(pc, (d) => d.at(1)['due'] = 1);
    drive.barrier = () async {
      modify(pc, (d) => d.at(1)['due'] = 2);
    };
    await expectLater(sync(pc), throwsA(isA<CloudError>()));
    await sync(pc);
    await sync(m);
    expect(m.load().nodes[1]!.due, 2);
    expect(m.read('cloudTip'), '3');
  });
  test('新设备拒绝加入、断开与重新绑定', () async {
    m.unbind();
    expect(m.load().tasks, 1);
    await expectLater(
      engine(m, review: (_) async => false).run(m.load(), join: true),
      throwsA(isA<CloudError>()),
    );
    expect(m.read('cloudId'), null);
    await engine(m, review: (_) async => true).run(m.load(), join: true);
    expect(m.read('cloudTip'), '1');
  });
  test('WebDAV 207 目录解析拒绝无权限项', () {
    const response =
        '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/XuPlanner-v1/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>';
    expect(NutDav.parseDirectory(utf8.encode(response), root), isEmpty);
    expect(
      () => NutDav.parseDirectory(
        utf8.encode(response.replaceAll('200', '403')),
        root,
      ),
      throwsA(isA<CloudError>()),
    );
  });
  for (final width in [320.0, 1260.0]) {
    testWidgets('默认不联网，云同步入口与授权说明 $width', (t) async {
      m.unbind();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 780);
      addTearDown(t.view.reset);
      await t.pumpWidget(XuApp(m.load(), m));
      await t.pumpAndSettle();
      await t.tap(find.text('其他').last);
      await t.pumpAndSettle();
      await t.tap(find.text('云同步').last);
      await t.pumpAndSettle();
      expect(find.text('应用密码'), findsOneWidget);
      expect(find.text('验证连接与防覆盖能力'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
