import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show Key, MaterialApp, Scaffold;
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/timetable.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/store.dart';

void main() {
  test('单周、双周、离散周、日期换年与节次', () {
    expect(weeksOf('5-15周(单)'), [5, 7, 9, 11, 13, 15]);
    expect(weeksOf('第6周,11周'), [6, 11]);
    expect(weeksOf('6-10周（双）'), [6, 8, 10]);
    expect(weeksOf('第10周'), [10]);
    expect(dayOf(DateTime(2026, 9, 7)), -98);
    expect(monday(-1), -7);
    expect(weekday(-98), '周一');
    expect(calendarDate(18), '2027年1月1日  周五');
    expect(periods(defaultTimes(blank())).last.end, 1255);
    expect(() => periods('18:30-19:15\n19:00-19:45'), throwsFormatException);
    expect(() => parsePdf(utf8.encode('not a pdf')), throwsFormatException);
  });
  test('同一份课表不会重复写入，已有独立事件优先保留', () {
    final data = blank(), d = Draft(data);
    d.raw['slots'] = <ObjectMap>[
      {
        'id': 1,
        'k': 0,
        'name': '用餐',
        'loc': '',
        'color': 0,
        't': 1110,
        'len': 45,
        'd': 3,
      },
    ];
    d.raw['next'] = 2;
    final store = LocalStore.memory();
    addTearDown(store.close);
    final first = store.commit(d.raw);
    final rules = [Lesson('口语', 3, 10, 12, '1-5周(单)', 'B3', '')];
    final rows = periods(defaultTimes(first));
    final plan = ImportPlan(first, rules, 0, rows);
    expect(plan.conflicts.length, 1);
    expect(plan.additions.length, 2);
    plan.apply(d, ['实践/3-5周/无']);
    final updated = store.commit(d.raw);
    expect(updated.tasks, 0);
    expect(updated.blocks.length, 3);
    final copy = ImportPlan(updated, rules, 0, rows);
    expect(copy.duplicates, 2);
    expect(copy.additions, isEmpty);
  });
  for (final w in [360.0, 1200.0]) {
    testWidgets('四种日期视图、独立事件、冲突和单次撤销 $w', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(w, 800);
      addTearDown(t.view.reset);
      final store = LocalStore.memory();
      addTearDown(store.close);
      final d = Draft(blank());
      d.put(item(0, '记单词'));
      await t.pumpWidget(XuApp(store.commit(d.raw), store));
      await t.pumpAndSettle();
      Future<void> tap(String name) async {
        await t.ensureVisible(find.text(name).first);
        await t.pumpAndSettle();
        await t.tap(find.text(name).first);
        await t.pumpAndSettle();
      }

      if (w < 900) await tap('记单词');
      await tap('安排时间');
      await tap('保存安排');
      expect(store.load().blocks.single.taskId, 1);
      await tap('任务');
      if (w < 900) await tap('记单词');
      await tap('安排时间');
      await t.enterText(find.byKey(const Key('start')), '16:00');
      await t.enterText(find.byKey(const Key('end')), '16:30');
      await tap('保存安排');
      expect(store.load().timings[1]!.length, 2);
      await tap(w < 900 ? '安排' : '新建安排');
      await t.enterText(find.byKey(const Key('event')), '聚餐');
      await tap('保存安排');
      expect(find.textContaining('重叠'), findsOneWidget);
      await t.enterText(find.byKey(const Key('start')), '18:00');
      await t.enterText(find.byKey(const Key('end')), '19:00');
      await tap('保存安排');
      expect(store.load().tasks, 1);
      expect(store.load().blocks.length, 3);
      await tap('年');
      await tap('月');
      await tap('周');
      await tap('日');
      await tap('记单词');
      await tap('移除此时段');
      await tap('移除');
      expect(store.load().tasks, 1);
      expect(store.load().timings[1]!.length, 1);
      expect(store.load().blocks.last.title, '聚餐');
    });
  }
  testWidgets('核对后才写入，未选择的规则不生成时段', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    final sheet = Sheet()..year = 2026;
    sheet.lessons.addAll([
      Lesson('课程甲', 0, 3, 5, '第15周', 'A', '甲'),
      Lesson('课程乙', 2, 10, 12, '第15周', 'B', '乙'),
    ]);
    final store = LocalStore.memory();
    addTearDown(store.close);
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SemesterDialog(blank(), false, sheet, store.commit),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(store.load().blocks, isEmpty);
    final second = find.textContaining('课程乙');
    await t.ensureVisible(second);
    await t.pumpAndSettle();
    await t.tap(second);
    await t.pumpAndSettle();
    await t.tap(find.text('检查重复与冲突'));
    await t.pumpAndSettle();
    expect(store.load().blocks, isEmpty);
    await t.tap(find.text('确认导入'));
    await t.pumpAndSettle();
    expect(store.load().blocks.single.title, '课程甲');
    expect(store.load().blocks.single.day, 0);
  });
  final sample = Platform.environment['XU_TIMETABLE_SAMPLE'];
  if (sample != null) {
    final file = File(sample).readAsBytesSync();
    final sheet = parsePdf(file);
    test('三页真实样本，空白库导入和导出读回', () {
      final data = blank();
      final times = periods(defaultTimes(data));
      final plan = ImportPlan(data, sheet.lessons, -98, times);
      final draft = Draft(data);
      plan.apply(draft, sheet.notes);
      final restored = Workspace.decode(utf8.encode(jsonEncode(draft.raw)));
      expect(sheet.lessons.length, 18);
      expect(sheet.notes.length, 1);
      expect(restored.blocks.length, 114);
      expect(restored.blocks.where((b) => monday(b.day) == 0).length, 10);
      expect(
        restored.blocks
            .where((b) => b.day == 3 && b.start == 1110)
            .single
            .minutes,
        145,
      );
      expect(
        restored.blocks.where((b) => b.day == 10 && b.start == 1110),
        isEmpty,
      );
      final evening = restored.blocks.where(
        (b) => b.day % 7 == 1 && b.start == 1110,
      );
      expect(evening.map((b) => b.location).toSet().length, 2);
      expect(evening.length, 11);
      expect(ImportPlan(restored, sheet.lessons, -98, times).duplicates, 114);
    });
    for (final w in [340.0, 1250.0]) {
      testWidgets('完整课程周视图及月份切换 $w', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(w, 740);
        addTearDown(t.view.reset);
        final data = blank(), store = LocalStore.memory();
        addTearDown(store.close);
        final d = Draft(data);
        ImportPlan(
          data,
          sheet.lessons,
          -98,
          periods(defaultTimes(data)),
        ).apply(d, sheet.notes);
        await t.pumpWidget(XuApp(store.commit(d.raw), store));
        await t.pumpAndSettle();
        for (final option in ['排布', '月', '周', '年', '日', '列表']) {
          await t.tap(find.text(option).first);
          await t.pumpAndSettle();
        }
      });
    }
  }
}
