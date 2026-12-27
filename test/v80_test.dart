import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/files.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/notices.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/timetable.dart';

void main() {
  test('默认关闭、设备设置往返、同时段合并与隐私', () {
    expect(AlertPrefs.parse(null).enabled, false);
    final prefs = AlertPrefs(enabled: true, minutes: 15, private: true);
    prefs.kinds[2] = false;
    expect(AlertPrefs.parse(prefs.encode()).kinds[2], false);
    final queue = platformQueue([
      const Notice(11, 1, '私人待办'),
      const Notice(11, 0, '私人聚餐'),
      const Notice(12, 3, '私人截止'),
    ], prefs);
    expect(queue.length, 3);
    expect(queue.toString(), isNot(contains('私人')));
    expect(queue.toString(), contains('2 项提醒'));
    expect(
      platformQueue(List.generate(300, (i) => Notice(i, 2, '课')), prefs).length,
      257,
    );
  });
  test('跨年零点课程提前、截止与时段去重、完成后取消', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final now = DateTime(2026, 12, 31, 21), d = dayOf(now) + 1;
    final draft = Draft(blank());
    final id = draft.put({...item(0, '阅读'), 'due': d});
    draft.raw['slots'] = [
      {'id': 2, 'k': 2, 'd': d, 't': 5, 'name': '夜课', 'len': 45, 'loc': '教室'},
      {'id': 3, 'k': 1, 'tid': id, 'd': d, 't': 600, 'len': 30},
      {'id': 4, 'k': 0, 'name': '晚餐', 'd': d, 't': 1080, 'len': 60},
    ];
    final p = AlertPrefs(enabled: true);
    final w = s.commit(draft.raw);
    final alerts = buildNotices(w, p, null, now);
    expect(alerts.map((n) => n.kind), [2, 1, 0]);
    expect(alerts.first.time, DateTime(2026, 12, 31, 23, 55));
    expect(alerts.first.body, contains('教室'));
    p.kinds[1] = false;
    expect(buildNotices(w, p, null, now).map((n) => n.kind), [2, 3, 0]);
    finishOnce(draft.at(id), true, d - 1);
    p.kinds[1] = true;
    expect(buildNotices(s.commit(draft.raw), p, null, now).map((n) => n.kind), [
      2,
      0,
    ]);
  });
  test('重复待办跳过、暂停、已完成、关闭及到期过滤', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final d = Draft(blank());
    final id = d.put({...item(0, '晨读'), 'rule': '每天', 'begin': 0});
    record(d.at(id), 1, 'skip');
    record(d.at(id), 2, 'done');
    final w = s.commit(d.raw);
    final p = AlertPrefs(enabled: true);
    final now = localTime(0, 600);
    expect(buildNotices(w, p, null, now).length, 28);
    expect(buildNotices(w, AlertPrefs(), null, now), isEmpty);
    d.at(id)['paused'] = true;
    expect(buildNotices(s.commit(d.raw), p, null, now), isEmpty);
  });
  test('专注暂停取消、继续重算，到达目标后不再发第二次', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final d = Draft(blank());
    d.put(item(0, '试讲'));
    final w = s.commit(d.raw);
    final p = AlertPrefs(enabled: true);
    final now = localTime(0, 600), ms = now.millisecondsSinceEpoch;
    final run = FocusRun.start(w.nodes[1]!, 0, 20, ms - 60000);
    expect(buildNotices(w, p, run, now).single.due, ms + 19 * 60000);
    final paused = run.pause(ms);
    expect(buildNotices(w, p, paused, now), isEmpty);
    final resumed = paused.resume(ms + 120000);
    expect(
      buildNotices(w, p, resumed, localTime(0, 602)).single.time,
      localTime(0, 621),
    );
    expect(buildNotices(w, p, resumed, localTime(0, 621)), isEmpty);
  });
  for (final width in [320.0, 1250.0]) {
    testWidgets('今天页、设备提醒、打卡取消、旧版本不修改本机设置 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 780);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      final handler =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <MethodCall>[];
      handler.setMockMethodCallHandler(bridge, (c) async {
        calls.add(c);
        return true;
      });
      addTearDown(() => handler.setMockMethodCallHandler(bridge, null));
      final d = Draft(blank());
      final id = d.put({...item(0, '读短文'), 'rule': '每天', 'begin': today});
      d.put({...item(0, '早交作业'), 'due': today - 1});
      await t.pumpWidget(XuApp(s.commit(d.raw), s));
      await t.pumpAndSettle();
      Future<void> tap(Finder x) async {
        await t.ensureVisible(x.first);
        await t.pumpAndSettle();
        await t.tap(x.first);
        await t.pumpAndSettle();
      }

      await tap(find.byTooltip('今天与提醒'));
      expect(find.text('早交作业'), findsOneWidget);
      await tap(find.byTooltip('提醒设置'));
      await tap(find.text('本机提醒'));
      expect(AlertPrefs.parse(s.read('reminders8')).enabled, true);
      expect(calls.last.method, 'alerts');
      expect(calls.last.arguments.toString(), contains('读短文'));
      await tap(find.text('试发通知'));
      expect(calls.last.method, 'alertTest');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap(find.byTooltip('完成今天的待办'));
      expect(s.load().nodes[id]!.checked(today), true);
      await tap(find.byTooltip('提醒设置'));
      await tap(find.text('本机提醒'));
      expect(calls.last.arguments, [false]);
      expect(t.takeException(), isNull);
    });
  }
}
