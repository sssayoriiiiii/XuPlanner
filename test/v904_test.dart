import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/notices.dart';
import 'package:xu_flutter/timetable.dart';
import 'package:xu_flutter/report.dart';
import 'package:xu_flutter/main.dart';

import 'v90_test.dart' show send, receive;

void main() {
  late LocalStore s;
  late Draft d;
  setUp(() {
    s = LocalStore.memory();
    d = Draft(blank());
    d.put({
      ...item(0, '早晚洗漱'),
      'goal': 2,
      'lead': 30,
      'rule': '每天',
      'begin': today,
    });
    d.put({...item(1, '脸部清洁'), 'due': today});
    d.raw['slots'] = [
      {'id': 3, 'k': 1, 'd': today, 't': 630, 'len': 30, 'tid': 1},
    ];
    d.raw['next'] = 4;
  });
  tearDown(() => s.close());
  test('早晚分两次才完成，第一次仍有提醒，回顾按次数累计', () {
    record(d.at(1), today, null, count: 1);
    final w = s.commit(d.raw);
    expect(w.nodes[1]!.progress(today), '1/2');
    expect(PeriodReport(w, today, 1, today).repeats, 1);
    final prefs = AlertPrefs(enabled: true);
    List<Notice> alerts(Workspace w) => buildNotices(
      w,
      prefs,
      null,
      localTime(today, 480),
    ).where((e) => e.kind == 1).toList();
    expect(alerts(w).single.time, localTime(today, 600));
    d.at(1)['lead'] = -1;
    expect(alerts(s.commit(d.raw)), isEmpty);
    d.at(1)['lead'] = null;
    expect(alerts(s.commit(d.raw)).single.time, localTime(today, 620));
    record(d.at(1), today, 'done');
    final done = s.commit(d.raw);
    expect(alerts(done), isEmpty);
    expect(PeriodReport(done, today, 1, today).repeats, 2);
    expect(done.nodes[1]!.checked(today + 1), false);
    expect(done.nodes[1]!.progress(today + 1), '0/2');
  });
  test('桌面组件 7 天投影、隐私与完成过滤', () {
    final w = s.commit(d.raw);
    expect(jsonDecode(dayCards(w, today, false)).length, 7);
    expect(dayCards(w, today, false), contains('10:30   早晚洗漱'));
    expect(dayCards(w, today, true), isNot(contains('洗漱')));
    record(d.at(1), today, 'done');
    expect(
      dayCards(s.commit(d.raw), today, false),
      isNot(contains('10:30   早晚洗漱')),
    );
  });
  test('附件及多次打卡随交换包合并，不同日期独立保留', () {
    final b = LocalStore.memory();
    addTearDown(b.close);
    d.at(1)['attachments'] = [
      {'name': '示例.pdf', 'bytes': base64Encode(utf8.encode('%PDF-1.5'))},
    ];
    s.commit(d.raw);
    receive(b, send(s));
    final pc = Draft(s.load()), phone = Draft(b.load());
    record(pc.at(1), today, null, count: 1);
    record(phone.at(1), today - 1, 'done');
    s.commit(pc.raw);
    b.commit(phone.raw);
    final n = receive(s, send(b, 'Android')).nodes[1]!;
    expect(n.tally(today), 1);
    expect(n.tally(today - 1), 2);
    expect(n.files.single['name'], '示例.pdf');
    expect(n.lead, 30);
    expect(validFileName('../example.pdf'), false);
    d.at(1)['attachments'][0]['bytes'] = 'AA==';
    expect(() => s.commit(d.raw), throwsFormatException);
  });
  testWidgets('窄屏父子待办、快捷排布、打卡与撤销一步', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 760);
    addTearDown(t.view.reset);
    await t.pumpWidget(XuApp(s.commit(d.raw), s));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.subdirectory_arrow_right), findsOneWidget);
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.byTooltip('完成 · 早晚洗漱'));
    expect(s.load().nodes[1]!.progress(today), '1/2');
    await tap(find.byTooltip('完成 · 早晚洗漱'));
    expect(s.load().nodes[1]!.checked(today), true);
    await tap(find.byTooltip('撤销完成 · 早晚洗漱'));
    expect(s.load().nodes[1]!.progress(today), '1/2');
    await tap(find.byTooltip('安排时间 · 早晚洗漱'));
    expect(find.text('保存安排'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('目录默认收起，折叠状态与周表浮动锁', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 760);
    addTearDown(t.view.reset);
    final folder = d.put(item(0, '课程资料', folder: true));
    d.put({...item(folder, '听力笔记'), 'type': 'doc'});
    await t.pumpWidget(XuApp(s.commit(d.raw), s));
    await t.pumpAndSettle();
    Future<void> tap(Finder f) async {
      await t.tap(f);
      await t.pumpAndSettle();
    }

    await tap(find.text('目录'));
    expect(find.text('听力笔记'), findsNothing);
    await tap(find.byTooltip('展开'));
    expect(find.text('听力笔记'), findsOneWidget);
    expect(s.read('openFolders'), '$folder');
    await tap(find.text('排布'));
    await tap(find.byTooltip('固定沉浸模式'));
    expect(find.text('排布'), findsNothing);
    await tap(find.byTooltip('解锁并显示导航'));
    expect(find.text('排布'), findsNWidgets(2));
    expect(t.takeException(), isNull);
  });
}
