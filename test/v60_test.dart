import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xu_flutter/actions.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/report.dart';
import 'package:xu_flutter/timetable.dart';

Workspace decode(ObjectMap m) => Workspace.decode(utf8.encode(jsonEncode(m)));
void main() {
  test('保留旧累计，按天补记、修正、清空和任务包导出', () {
    final d = Draft(blank());
    final id = d.put({...item(0, '复习'), 'actual': 130});
    final row = d.at(id);
    setDayMinutes(row, -1, 25);
    setDayMinutes(row, 0, 30);
    setDayMinutes(row, 0, 50);
    expect(row['actual'], 205);
    final data = decode(d.raw);
    expect(PeriodReport(data, 0, 2, 2).spent, 50);
    expect(PeriodReport(data, 0, 2, 2).undated, 130);
    expect(decode(BatchSet(data, {id}).subset()).nodes[id]!.spentOn(-1), 25);
    setDayMinutes(row, 0, 0);
    expect(TaskNode(row).actual, 155);
    finishOnce(row, true, -1);
    finishOnce(row, true, 1);
    expect(PeriodReport(decode(d.raw), -1, 1, 2).count, 1);
    finishOnce(row, false, 1);
    expect(PeriodReport(decode(d.raw), -1, 1, 2).count, 0);
  });
  test('跨年周、闰月、暂停、跳过和未来日期不误计，课程和事件不占投入', () {
    final d = Draft(blank());
    final start = dayOf(DateTime.utc(2026, 12, 28));
    final id = d.put({...item(0, '精听'), 'begin': start, 'rule': '每天'});
    d.put({...item(0, '已暂停'), 'rule': '每天', 'paused': true, 'begin': start});
    record(d.at(id), start, 'done');
    record(d.at(id), start + 1, 'skip');
    d.raw['slots'] = [
      for (int i = 0; i < 3; i++)
        {
          'id': 3 + i,
          'k': i,
          'name': '其他',
          'd': start,
          't': 420 + 60 * i,
          'len': 45,
          if (i == 1) 'tid': id,
        },
    ];
    d.raw['reflections'] = {'$start': '今天的小记', '${start - 1}': '上期小记'};
    final w = decode(d.raw);
    final r = PeriodReport(w, start + 5, 2, start + 2);
    expect(r.title, contains('2027年'));
    expect(
      [r.planned, r.spent, r.count, r.active, r.repeats, r.skips, r.pending],
      [45, 0, 1, 1, 1, 1, 1],
    );
    expect(r.markdown(), contains('今天的小记'));
    expect(r.markdown(), isNot(contains('上期小记')));
    expect(
      PeriodReport(w, dayOf(DateTime.utc(2028, 2, 8)), 3, start).days.length,
      29,
    );
  });
  test('损坏的日期和分钟记录不会替换旧空间', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final d = Draft(blank());
    final id = d.put(item(0, '正常'));
    s.commit(d.raw);
    d.at(id)['dailyMinutes'] = {'1': 20};
    expect(() => s.commit(d.raw), throwsFormatException);
    d.at(id).remove('dailyMinutes');
    d.raw['reflections'] = {'bad': '无效'};
    expect(() => s.commit(d.raw), throwsFormatException);
    expect(s.load().nodes[id]!.title, '正常');
  });

  for (final width in [320.0, 1250.0]) {
    testWidgets('周月回顾、按日修正和保存小记 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 800);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      final d = Draft(blank());
      final id = d.put(item(0, '早读'));
      setDayMinutes(d.at(id), today, 15);
      await t.pumpWidget(XuApp(s.commit(d.raw), s));
      await t.pumpAndSettle();
      Future<void> tap(Finder f) async {
        await t.ensureVisible(f.last);
        await t.pumpAndSettle();
        await t.tap(f.last);
        await t.pumpAndSettle();
      }

      await tap(find.text('回顾'));
      await tap(find.text('周'));
      await tap(find.byKey(ValueKey('drill-$today')));
      await tap(find.byTooltip('修改当日用时'));
      await t.enterText(find.byKey(ValueKey('minutes-$today')), '28');
      await tap(find.text('保存用时'));
      expect(s.load().nodes[id]!.actual, 28);
      await tap(find.textContaining('今天有哪些收获'));
      await t.enterText(find.byKey(const Key('note')), '明天继续');
      await tap(find.text('保存小记'));
      expect(s.load().reflections['$today'], '明天继续');
      await tap(find.text('月'));
      await tap(find.byKey(ValueKey('drill-$today')));
      expect(find.text('明天继续'), findsOneWidget);
      await tap(find.text('查看当天排布'));
      expect(t.takeException(), isNull);
    });
  }
}
