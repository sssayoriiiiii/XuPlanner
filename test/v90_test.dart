import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/exchange.dart';
import 'package:xu_flutter/files.dart';
import 'package:xu_flutter/main.dart';

Workspace seed(LocalStore s) {
  final d = Draft(blank());
  d.put({...item(0, '英语笔记', body: '原文'), 'type': 'doc'});
  d.put({...item(0, '早读'), 'rule': '每天', 'begin': 0, 'link': 1});
  d.raw['slots'] = [
    {'id': 3, 'k': 1, 'd': 0, 't': 600, 'len': 60, 'tid': 2},
  ];
  d.raw['next'] = 4;
  d.raw['reflections'] = {'0': '今天'};
  return s.commit(d.raw);
}

Parcel send(LocalStore s, [String system = 'Windows']) {
  final p = s.prepare(s.load(), system);
  s.sent(p);
  return Parcel.parse(p.bytes());
}

Workspace receive(LocalStore s, Parcel p) => s.accept(s.compare(s.load(), p));

void main() {
  late LocalStore a, b;
  setUp(() {
    a = LocalStore.memory();
    b = LocalStore.memory();
    seed(a);
  });
  tearDown(() {
    a.close();
    b.close();
  });
  test('首次导入、回传、同时新增同号任务、保留文档和时段关联', () {
    b.write('reminders8', 'local');
    final p = send(a);
    expect(() => a.compare(a.load(), p), throwsFormatException);
    final w = receive(b, p);
    expect(w.nodes[w.blocks.single.taskId]!.title, '早读');
    expect(b.read('reminders8'), 'local');
    expect(() => receive(b, p), throwsFormatException);
    final pc = Draft(a.load()), mobile = Draft(b.load());
    pc.put(item(0, '电脑新增'));
    mobile.put(item(0, '手机新增'));
    pc.at(1)['body'] = '新正文';
    setDayMinutes(pc.at(2), 0, 33);
    setDayMinutes(mobile.at(2), 1, 20);
    record(mobile.at(2), 1, 'done');
    a.commit(pc.raw);
    b.commit(mobile.raw);
    final result = receive(a, send(b, 'Android'));
    expect(result.tasks, 3);
    expect(result.nodes[2]!.actual, 53);
    expect(result.nodes[2]!.checked(1), true);
    expect(result.nodes[result.nodes[2]!.link]!.body, '新正文');
    final back = receive(b, send(a));
    expect(back.tasks, 3);
    expect(
      back.nodes.values.map((n) => n.title),
      containsAll(['电脑新增', '手机新增']),
    );
    expect(back.nodes[back.blocks.single.taskId]!.actual, 53);
    final round = a.compare(a.load(), send(b, 'Android'));
    expect(round.changes, isEmpty);
  });
  test('旧包和同包不重复写入，冲突需选择，预览取消、本机回退', () {
    final old = send(a);
    receive(b, send(a));
    expect(() => receive(b, old), throwsFormatException);
    for (final s in [a, b]) {
      final d = Draft(s.load());
      d.raw['reflections']['0'] = s == a ? '电脑' : '手机';
      setDayMinutes(d.at(2), 0, s == a ? 14 : 24);
      d.raw['slots'][0]['t'] = s == a ? 700 : 900;
      s.commit(d.raw);
    }
    final p = b.compare(b.load(), send(a));
    expect(p.conflicts, 3);
    expect(() => b.accept(p), throwsFormatException);
    expect(b.load().nodes[2]!.actual, 24);
    for (final c in p.changes) {
      c.takeOther = c.label.contains('小记');
    }
    final w = b.accept(p);
    expect(w.reflections['0'], '电脑');
    expect(w.nodes[2]!.actual, 24);
    expect(w.blocks.single.start, 900);
    expect(b.restoreCheckpoint().reflections['0'], '手机');
  });
  test('一端删除，另一端编辑需要明确选择；删除全部不会复活旧条目', () {
    receive(b, send(a));
    final phone = Draft(b.load())..remove({1, 2});
    b.commit(phone.raw);
    final pc = Draft(a.load());
    pc.at(1)['body'] = '修改';
    a.commit(pc.raw);
    final p = b.compare(b.load(), send(a));
    expect(p.unanswered, 1);
    p.changes.single.takeOther = false;
    expect(b.accept(p).nodes, isEmpty);
    expect(receive(a, send(b, 'Android')).nodes, isEmpty);
  });
  test('本机首次已有内容，显式选择合并或替换；外来普通备份和损坏包被拒绝', () {
    final d = Draft(blank());
    d.put(item(0, '本机'));
    b.commit(d.raw);
    final p = send(a);
    final merge = b.compare(b.load(), p);
    expect(merge.firstPair, true);
    expect(merge.ready, false);
    merge.approvedUnion = true;
    expect(merge.result().tasks, 2);
    merge.replace = true;
    expect(merge.result().tasks, 1);
    expect(
      () => Parcel.parse(utf8.encode(jsonEncode(d.raw))),
      throwsFormatException,
    );
    final raw = jsonDecode(utf8.decode(p.bytes()));
    raw['space']['nodes'][1]['link'] = 234;
    expect(
      () => Parcel.parse(utf8.encode(jsonEncode(raw))),
      throwsFormatException,
    );
    expect(b.load().tasks, 1);
  });
  test('预览期间再次编辑或开启专注，不允许过期写入', () {
    final p = send(a);
    final old = b.compare(b.load(), p);
    seed(b);
    expect(() => b.accept(old), throwsFormatException);
    final run = FocusRun.start(b.load().nodes[2]!, 1, 20, 0);
    b.updateRun(null, run);
    expect(() => send(b), throwsFormatException);
    expect(() => b.compare(b.load(), p), throwsFormatException);
  });
  test('只传当前数据，不传旧记录、通知偏好、设备草稿', () {
    a.write('reminders8', '私有标记');
    a.write('draft-0-0', '手机草稿');
    send(a);
    final d = Draft(a.load());
    d.at(1)['body'] = '新内容';
    a.commit(d.raw);
    final text = utf8.decode(send(a).bytes());
    expect(text, isNot(contains('原文')));
    expect(text, isNot(contains('私有标记')));
    expect(text, isNot(contains('手机草稿')));
    expect(text, contains('新内容'));
  });
  test('本机新增子项，传入已删父项，断链阻止写入且可改选保留父项', () {
    receive(b, send(a));
    final pc = Draft(a.load())..remove({2});
    a.commit(pc.raw);
    final phone = Draft(b.load());
    phone.put(item(2, '保留子项'));
    b.commit(phone.raw);
    final plan = b.compare(b.load(), send(a));
    expect(() => b.accept(plan), throwsFormatException);
    expect(b.load().tasks, 2);
    plan.changes.firstWhere((e) => e.label.contains('早读')).takeOther = false;
    expect(b.accept(plan).tasks, 2);
  });
  test('已交换空间清空后可以传递删除，并恢复接收前版本', () {
    receive(b, send(a));
    final empty = Draft(a.load())..remove({1, 2});
    empty.raw.remove('reflections');
    a.commit(empty.raw);
    final p = b.compare(b.load(), send(a));
    expect(p.removals, greaterThan(0));
    expect(b.accept(p).hasContent, isFalse);
    expect(b.restoreCheckpoint().nodes.length, 2);
  });
  test('设备交换历史限制、独立设置留在本机', () {
    final d = Draft(a.load());
    d.raw['start'] = 2;
    d.raw['prefs'] = SchedulePrefs({'gap': 17}).json();
    a.commit(d.raw);
    receive(b, send(a));
    expect(b.load().prefs.gap, 17);
    expect(b.load().raw['start'], 0);
    for (int i = 0; i < 12; i++) {
      send(a);
    }
    expect(a.exchanges.length, 10);
    expect(b.compare(b.load(), send(a)).related, isFalse);
  });
  for (final width in [320.0, 1250.0]) {
    testWidgets('预览、取消、重新接收和只写一次 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 780);
      addTearDown(t.view.reset);
      final dir = Directory.systemTemp.createTempSync('xu_exchange_test');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/transfer.json');
      file.writeAsBytesSync(send(a).bytes());
      final handler =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      handler.setMockMethodCallHandler(bridge, (call) async => file.path);
      addTearDown(() => handler.setMockMethodCallHandler(bridge, null));
      await t.pumpWidget(XuApp(b.load(), b));
      await t.pumpAndSettle();
      Future<void> tap(String name) async {
        final f = find.text(name).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        if (name != '接收交换包') await t.pumpAndSettle();
      }

      await tap('其他');
      await tap('双端交换');
      Future<void> open() async {
        await tap('接收交换包');
        for (int i = 0; i < 100 && find.text('核对交换包').evaluate().isEmpty; i++) {
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await t.pump(const Duration(milliseconds: 30));
        }
        await t.pumpAndSettle();
        expect(find.text('核对交换包'), findsOneWidget);
      }

      await open();
      expect(b.load().tasks, 0);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      expect(b.exchanges, isEmpty);
      await open();
      await tap('核对结果并接收');
      await tap('确认接收');
      expect(b.load().tasks, 1);
      expect(b.exchanges.length, 1);
      expect(t.takeException(), isNull);
    });
  }
}
