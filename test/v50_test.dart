import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xu_flutter/actions.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/timetable.dart';

Workspace read(ObjectMap m) => Workspace.decode(utf8.encode(jsonEncode(m)));
void main() {
  testWidgets('当天的分段按时段计时并汇总到计划', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    final store = LocalStore.memory();
    addTearDown(store.close);
    final d = Draft(blank());
    final p = d.put({...item(0, '计划'), 'type': 'plan', 'len': 600});
    final task = d.put({...item(p, '长时学习'), 'len': 120});
    d.raw['slots'] = [
      {'id': 3, 'tid': task, 'k': 1, 't': 840, 'd': today, 'len': 30},
    ];
    d.raw['start'] = 2;
    await t.pumpWidget(XuApp(store.commit(d.raw), store));
    await t.pumpAndSettle();
    Future<void> tap(String v) async {
      final x = find.text(v).last;
      await t.ensureVisible(x);
      await t.pumpAndSettle();
      await t.tap(x);
      await t.pumpAndSettle();
    }

    await tap('长时学习');
    await tap('专注 30 分钟');
    expect(find.textContaining('目标 30 分钟'), findsOneWidget);
    await tap('暂停');
    await tap('结束并记录');
    await t.enterText(find.byType(TextField).last, '29');
    await tap('保存记录');
    expect(store.load().nodes[task]!.actual, 29);
    expect(store.load().nodes[task]!.done, false);
    await tap('回顾');
    expect(find.textContaining('累计投入  29 分钟'), findsOneWidget);
  });
  test('示例从 0.4 升级，新增跨期和早间安排不覆盖原有时段', () {
    final initial = example(
      upgrade(Workspace.decode(File('assets/demo.json').readAsBytesSync())),
    );
    final d = Draft(read(initial));
    d.raw['term'] = -98;
    d.raw['spans'] = [
      {'name': '期末复习周', 'from': 0, 'to': 6},
    ];
    d.raw['prefs'] = SchedulePrefs({'viewFrom': 405, 'viewTo': 1260}).json();
    for (final row in [
      (0, 420, 45, '晨间阅读', 0),
      (1, 590, 145, '聆听与表达', 2),
      (2, 840, 95, '高等数学', 2),
      (3, 640, 95, '英语口语', 2),
      (4, 950, 60, '社团活动', 0),
      (5, 470, 60, '去图书馆还书', 0),
      (0, 880, 95, '大学体育', 2),
      (3, 870, 60, '写出英文提纲', 1),
      (1, 880, 80, '准备英文产品介绍', 1),
      (2, 540, 50, '整理笔记', 0),
      (6, 740, 70, '同学聚餐', 0),
      (0, 590, 140, '城市探索导论', 2),
      (3, 490, 75, '写作基础', 2),
    ]) {
      (d.raw['slots'] as List).add({
        'id': d.raw['next']++,
        'k': row.$5,
        'name': row.$4,
        'd': row.$1,
        't': row.$2,
        'len': row.$3,
        'color': row.$1,
        if (row.$5 == 1) 'tid': row.$1 == 3 ? 4 : 2,
      });
    }
    final w = read(d.raw);
    expect(w.timings[2]!.length, 3);
    expect(w.blocks.first.start, 420);
    final dir = Platform.environment['XU_V50_FIXTURE_DIR'];
    if (dir != null && !Directory(dir).existsSync()) {
      final store = LocalStore.open(dir);
      store.load();
      store.commit(initial);
      store.commit(d.raw, checkpoint: '测试');
      store.close();
    }
  });
  final mondayStart = DateTime(2026, 12, 14, 6);
  test('跨年自然周、闰年、周一跨月', () {
    expect(naturalWeek(dayOf(DateTime(2027, 1, 1))), 53);
    expect(naturalWeek(dayOf(DateTime(2027, 1, 4))), 1);
    final feb = periodWindow(dayOf(DateTime(2028, 2, 15)), 1);
    expect(feb.to - feb.from, 28);
    expect(
      periodWindow(dayOf(DateTime(2026, 12, 1)), 2).from,
      dayOf(DateTime(2026, 11, 30)),
    );
  });
  test('配置与跨期标记的旧版默认、重开和完整恢复', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final w = s.commit(blank().raw);
    expect(w.prefs.from, 480);
    expect(w.spans, isEmpty);
    final d = Draft(w);
    d.raw['prefs'] = SchedulePrefs({
      'from': 400,
      'gap': 12,
      'breaks': [
        [720, 800],
      ],
      'academic': false,
    }).json();
    d.raw['spans'] = [
      {'name': '寒假', 'from': -33, 'to': 51},
    ];
    s.commit(d.raw, checkpoint: '测试');
    final after = s.load();
    expect(after.spans.single['to'], 51);
    expect(after.hasContent, true);
    expect(after.blocks, isEmpty);
    expect(after.prefs.breaks.single, (720, 800));
    expect(after.prefs.academic, false);
    expect(s.restoreCheckpoint().spans, isEmpty);
    expect(
      () => SchedulePrefs({'from': 910, 'to': 700}),
      throwsFormatException,
    );
    expect(
      () => SchedulePrefs({
        'breaks': [
          [855, 840],
        ],
      }),
      throwsFormatException,
    );
  });
  test('只确认部分分段，避开午休、课程、缓冲与计划边界', () {
    final d = Draft(blank());
    final p = d.put({
      ...item(0, '备考'),
      'type': 'plan',
      'begin': 1,
      'due': 1,
      'len': 120,
    });
    final id = d.put({...item(p, '词汇'), 'len': 110});
    d.raw['slots'] = [
      {'id': 15, 'k': 2, 'name': '英语', 'd': 1, 't': 480, 'len': 45},
    ];
    final cfg = SchedulePrefs({
      'from': 480,
      'to': 820,
      'piece': 45,
      'breaks': [
        [580, 670],
      ],
    });
    final w = read(d.raw);
    final a = propose(w, {id, p}, mondayStart, 4, config: cfg);
    expect(a.map((v) => v.minutes), [45, 45, 20]);
    expect(a.map((v) => v.start), [535, 670, 725]);
    expect(a.every((v) => v.day == 1 && v.task.id == id), true);
    expect(w.blocks.length, 1);
    final half = read(applySchedule(w, [a.first, a.last]));
    expect(half.allocated(id), 65);
    expect(propose(half, {id}, mondayStart, 4, config: cfg).single.minutes, 45);
    expect(() => applySchedule(half, [a.first]), throwsFormatException);
  });
  test('跨月重复规则不抢占空档，跳过、已完成、已排和暂停不重复生成', () {
    final d = Draft(blank());
    final t = d.put({
      ...item(0, '听力'),
      'rule': '每天',
      'begin': 0,
      'due': 5,
      'len': 25,
    });
    record(d.at(t), 0, 'done');
    record(d.at(t), 2, 'skip');
    d.raw['slots'] = [
      {'id': 2, 'k': 1, 'tid': t, 'd': 3, 't': 420, 'len': 25},
    ];
    final w = read(d.raw);
    final options = propose(w, {t}, mondayStart, 1);
    expect(options.map((o) => o.day), [1, 4, 5]);
    expect(read(applySchedule(w, options)).blocks.length, 4);
    d.at(t)['paused'] = true;
    expect(propose(read(d.raw), {t}, mondayStart, 1), isEmpty);
  });
  test('独立计划只在确认后创建执行待办，不重复计算总预算', () {
    final d = Draft(blank());
    final id = d.put({
      ...item(0, '跑步'),
      'type': 'plan',
      'len': 100,
      'begin': 1,
      'due': 3,
    });
    final w = read(d.raw);
    final options = propose(w, {id}, mondayStart, 1);
    expect(w.tasks, 0);
    expect(options.map((v) => v.minutes), [45, 40, 15]);
    final out = read(applySchedule(w, options));
    expect(out.children(id).length, 1);
    expect(out.tasks, 1);
    expect(propose(out, out.nodes.keys.toSet(), mondayStart, 1), isEmpty);
  });
  test('没有连续空档时给出缺口，先前已投入的部分不重复安排', () {
    final d = Draft(blank());
    final id = d.put({...item(0, '阅读'), 'len': 120, 'actual': 30, 'due': 0});
    final w = read(d.raw);
    final a = propose(w, {id}, mondayStart, 1);
    expect(a.length, 2);
    expect(a.last.day, isNull);
    expect(a.last.minutes, 45);
    expect(() => applySchedule(w, a), throwsFormatException);
  });

  for (final width in [340.0, 1250.0]) {
    testWidgets('全天与沉浸切换、月历教学周、跨期记录、重复打卡 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 740);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      final d = Draft(blank());
      d.raw['term'] = monday(today) - 98;
      final id = d.put({...item(0, '听力打卡'), 'rule': '每天', 'begin': today});
      await t.pumpWidget(XuApp(s.commit(d.raw), s));
      await t.pumpAndSettle();
      Future<void> touch(Finder f) async {
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      Future<void> tap(String v) => touch(find.text(v).first);
      await tap('排布');
      expect(find.text('00:00'), findsOneWidget);
      expect(find.text('24:00'), findsOneWidget);
      if (width < 900) {
        final view = find.byType(SingleChildScrollView).last;
        await t.drag(view, const Offset(0, -110));
        await t.pumpAndSettle();
        expect(find.byTooltip('退出沉浸'), findsOneWidget);
        await touch(find.byTooltip('退出沉浸'));
      }
      await touch(find.byTooltip('锁定沉浸'));
      expect(find.text('排布'), findsNothing);
      await touch(find.byTooltip('退出沉浸'));
      await tap('月');
      await touch(find.byKey(ValueKey('week-${monday(today)}')));
      expect(find.textContaining('第 15 周'), findsOneWidget);
      await tap('本周计划');
      await tap('跨期安排');
      await t.enterText(find.byKey(const Key('span-name')), '考试周');
      await tap('保存安排');
      expect(s.load().spans.single['from'], monday(today));
      expect(s.load().blocks, isEmpty);
      await tap('本周计划');
      await tap('新建计划');
      await t.enterText(find.byKey(const Key('name')), '期末复习');
      await tap('保存');
      final plan = s.load().nodes.values.singleWhere((n) => n.plan);
      expect(plan.begin, monday(today));
      expect(plan.due, monday(today) + 6);
      await tap('日');
      await tap('今日');
      expect(find.text('听力打卡'), findsOneWidget);
      await touch(find.byIcon(Icons.circle_outlined).first);
      expect(s.load().nodes[id]!.checked(today), true);
      expect(s.load().blocks, isEmpty);
      expect(t.takeException(), isNull);
    });
    testWidgets('排程规则、独立计划、预览与确认 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 740);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      final d = Draft(blank());
      final p = d.put({
        ...item(0, '年度阅读'),
        'type': 'plan',
        'len': 120,
        'begin': today + 1,
      });
      await t.pumpWidget(XuApp(s.commit(d.raw), s));
      await t.pumpAndSettle();
      Future<void> tap(String v) async {
        final f = find.text(v).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      if (width < 900) await tap('年度阅读');
      await tap('分次排程');
      await tap('调整规则');
      await t.enterText(find.byKey(const ValueKey('policy-4')), '30');
      await tap('应用');
      await tap('预览建议');
      expect(s.load().tasks, 0);
      expect(s.load().blocks, isEmpty);
      await tap('确认安排');
      final w = s.load();
      expect(w.prefs.piece, 30);
      expect(w.blocks.length, 4);
      expect(w.children(p).length, 1);
      expect(s.restoreCheckpoint().tasks, 0);
    });
  }
}
