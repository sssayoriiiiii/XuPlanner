import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xu_flutter/actions.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/files.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/timetable.dart';

Workspace read(ObjectMap map) => Workspace.decode(utf8.encode(jsonEncode(map)));
void main() {
  test('旧备份分开保存文档、待办，原文与时段不丢失', () {
    final old = Workspace.decode(File('assets/demo.json').readAsBytesSync());
    final w = upgrade(old);
    expect(w.raw['format'], 'xu-0.4');
    expect(w.nodes[w.nodes[2]!.link]!.body, old.nodes[2]!.body);
    expect(w.tasks, old.tasks);
    expect(w.completed, old.completed);
    expect(w.timings[2]!.length, 2);
    expect(old.nodes[2]!.parent, 1);
    expect(w.nodes[2]!.parent, 0);
    expect(upgrade(w), same(w));
    expect(read(w.raw).nodes.length, w.nodes.length);
  });
  test('文档、计划、重复待办的移动、跨区导出及删除保护', () {
    final d = Draft(blank());
    final doc = importNotes(
      d,
      [
        (parts: ['资料', '笔记.md'], body: '个人正文'),
      ],
      0,
      false,
    );
    final p = d.put({...item(0, '笔记'), 'type': 'plan', 'link': doc});
    final t = d.put({...item(p, '阅读'), 'rule': '每天', 'begin': -5, 'link': doc});
    record(d.at(t), -1, 'done');
    final w = read(d.raw);
    expect(w.tasks, 1);
    expect(w.completed, 0);
    expect(BatchSet(w, {doc}).allows(t), false);
    expect(BatchSet(w, {t}).allows(1), false);
    final todoOnly = BatchSet(w, {p}).subset();
    expect(jsonEncode(todoOnly), isNot(contains('个人正文')));
    expect(read(todoOnly).nodes[t]!.link, isNull);
    final both = read(BatchSet(w, {doc, p}).subset());
    final merged = read(MergePlan(w, both).draft.raw);
    final copied = merged.nodes.values.last;
    expect(copied.link, isNot(doc));
    expect(merged.nodes[copied.link]!.doc, true);
    expect(copied.status(-1), 'done');
    final kept = read(BatchSet(w, {1}).delete());
    expect(kept.nodes[t]!.link, isNull);
    expect(kept.nodes[p]!.link, isNull);
    expect(read(BatchSet(w, {p}).delete()).nodes[doc]!.body, '个人正文');
    final proposed = propose(
      w,
      w.nodes.keys.toSet(),
      DateTime(2026, 12, 14, 6),
      2,
    );
    expect(proposed.length, 7);
    expect(proposed.every((a) => a.task.id == t), isTrue);
  });
  test('每次重复独立，工作日、间隔、指定星期、月末及截止边界', () {
    TaskNode node(String r, {int start = 0, int? due}) => TaskNode({
      ...item(0, '运动'),
      'id': 1,
      'rule': r,
      'interval': 3,
      'days': [0, 4],
      'begin': start,
      'due': due,
    });
    final t = node('每天');
    record(t.fields, 0, 'done');
    record(t.fields, 1, 'skip');
    expect(t.checked(0), true);
    expect(t.checked(1), false);
    expect(t.actionable(1), false);
    expect(t.actionable(2), true);
    expect(node('工作日').upcoming(5), 7);
    expect(node('每周').upcoming(1), 4);
    expect(node('间隔', due: 4).upcoming(4), isNull);
    final monthly = node('每月', start: dayOf(DateTime(2028, 1, 31)));
    expect(monthly.occurs(dayOf(DateTime(2028, 2, 29))), true);
    expect(monthly.occurs(dayOf(DateTime(2028, 3, 30))), false);
    t.fields['paused'] = true;
    expect(t.upcoming(10), isNull);
  });
  test('替换备份后隔离本机草稿标识', () {
    final store = LocalStore.memory();
    addTearDown(store.close);
    store.commit(blank().raw);
    store.write('draft-0-1', 'draft');
    store.commit(blank().raw, newSpace: true, checkpoint: '恢复');
    expect(store.read('space'), '2');
  });
  testWidgets('长文阅读自动收起，重开恢复滚动位置', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    final store = LocalStore.memory();
    addTearDown(store.close);
    final d = Draft(blank());
    final id = importNotes(
      d,
      [
        (
          parts: ['长文.md'],
          body: List.generate(80, (i) => '第 $i 段 很长很长的正文').join('\n\n'),
        ),
      ],
      0,
      false,
    );
    final n = store.commit(d.raw).nodes[id]!;
    Widget app() => MaterialApp(
      home: Scaffold(body: Reader(n, store, null, null, standalone: true)),
    );
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    await t.drag(
      find.byType(SingleChildScrollView).first,
      const Offset(0, -480),
    );
    await t.pumpAndSettle();
    expect(find.byTooltip('查看原文'), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    final y = double.parse(store.read('read-0-$id')!);
    expect(y, greaterThan(150));
    await t.pumpWidget(app());
    await t.pumpAndSettle();
    expect(
      t
          .widget<SingleChildScrollView>(
            find.byType(SingleChildScrollView).first,
          )
          .controller!
          .offset,
      closeTo(y, 1),
    );
    expect(t.takeException(), isNull);
  });
  testWidgets('任务首页独立选择目录和记忆模式', (t) async {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final d = Draft(blank());
    d.raw['home'] = 2;
    d.put(item(0, '日常待办'));
    importNotes(
      d,
      [
        (parts: ['原始笔记.md'], body: '资料'),
      ],
      0,
      false,
    );
    await t.pumpWidget(XuApp(store.commit(d.raw), store));
    await t.pumpAndSettle();
    expect(find.text('日常待办'), findsWidgets);
    await t.tap(find.text('目录'));
    await t.pumpAndSettle();
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    await t.pumpWidget(XuApp(store.load(), store));
    await t.pumpAndSettle();
    expect(find.text('原始笔记'), findsWidgets);
    expect(find.text('日常待办'), findsNothing);
  });
  for (final w in [340.0, 1280.0]) {
    testWidgets('全屏编辑、草稿恢复、阅读与文档关联 $w', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(w, 760);
      addTearDown(t.view.reset);
      final store = LocalStore.memory();
      addTearDown(store.close);
      await t.pumpWidget(XuApp(store.load(), store));
      await t.pumpAndSettle();
      Future<void> tap(String s) async {
        final x = find.text(s).last;
        await t.ensureVisible(x);
        await t.pumpAndSettle();
        await t.tap(x);
        await t.pumpAndSettle();
      }

      await tap('目录');
      await tap('新建或导入');
      await tap('新建文档');
      await t.enterText(find.byKey(const Key('title')), '身体素质');
      await t.enterText(find.byKey(const Key('body')), '## 训练\n- [ ] 慢跑');
      await t.pump(const Duration(milliseconds: 700));
      await t.pumpAndSettle();
      expect(find.text('草稿已存本机'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap('保留草稿');
      await tap('新建或导入');
      await tap('新建文档');
      expect(find.text('已恢复草稿'), findsOneWidget);
      await tap('预览');
      await tap('保存');
      expect(store.load().tasks, 0);
      await tap('阅读');
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
      await tap('关联待办');
      await t.enterText(find.byKey(const Key('name')), '户外运动');
      await tap('仅一次');
      await tap('每天');
      await tap('保存');
      expect(store.load().nodes[2]!.link, 1);
      expect(store.load().nodes[2]!.recurring, true);
      await tap('标为完成');
      expect(store.load().nodes[2]!.checked(today), true);
      await tap('回顾');
      expect(find.textContaining('完成 1 次'), findsOneWidget);
      expect(t.takeException(), isNull);
    });
  }
}
