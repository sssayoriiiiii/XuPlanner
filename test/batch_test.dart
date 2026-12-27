import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' show ValueKey, TextField;
import 'package:flutter/services.dart';
import 'package:xu_flutter/actions.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/files.dart';
import 'package:xu_flutter/backup.dart';

void main() {
  final sample = Workspace.decode(File('assets/demo.json').readAsBytesSync());
  test('父子去重、隔离导出、任务包合并重新编号并避开冲突', () {
    final pick = BatchSet(sample, {2, 3, 5});
    expect(pick.roots, {2});
    expect(pick.all, {2, 3, 4, 5});
    expect(pick.slots, 2);
    final part = Workspace.decode(Uint8List.fromList(pick.bytes(false)));
    expect(part.nodes[2]?.parent, 0);
    expect(part.tasks, 4);
    expect(part.blocks.length, 2);
    expect(pick.markdown(), contains('保温杯'));
    expect(pick.markdown(), isNot(contains('老友聚餐')));
    final joined = MergePlan(sample, part);
    expect(joined.skipped, 2);
    final decoded = Workspace.decode(utf8.encode(jsonEncode(joined.draft.raw)));
    expect(decoded.tasks, sample.tasks + 4);
    expect(decoded.blocks.length, sample.blocks.length);
    final again = MergePlan(decoded, part);
    expect(again.renamed, 1);
    final fresh = MergePlan(blank(), part);
    expect(fresh.skipped, 0);
    final next = Workspace.decode(utf8.encode(jsonEncode(fresh.draft.raw)));
    expect(next.timings[1]?.length, 2);
  });
  test('移动后保留关联，禁止循环和目标重名', () {
    final pick = BatchSet(sample, {2, 6});
    expect(() => pick.move(5), throwsFormatException);
    expect(BatchSet(sample, {1}).allows(8), false);
    final store = LocalStore.memory();
    addTearDown(store.close);
    final moved = store.commit(pick.move(7));
    expect(moved.timings[2]?.length, 2);
    expect(moved.trail(5).first.id, 7);
    final draft = Draft(sample);
    draft.put(item(7, sample.nodes[2]!.title));
    expect(
      () => BatchSet(store.commit(draft.raw), {2}).move(7),
      throwsFormatException,
    );
  });
  test('批量删除、重启恢复点和恢复前副本', () {
    final dir = Directory.systemTemp.createTempSync('xu04');
    addTearDown(() => dir.deleteSync(recursive: true));
    final s = LocalStore.open(dir.path);
    s.commit(sample.raw);
    final out = s.commit(BatchSet(sample, {1, 2}).delete(), checkpoint: '批量删除');
    expect(out.blocks.map((b) => b.kind), [2, 0]);
    expect(out.nodes.length, 3);
    s.close();
    final r = LocalStore.open(dir.path);
    addTearDown(r.close);
    expect(r.load().nodes.length, 3);
    expect(r.checkpointLabel, '批量删除');
    expect(r.restoreCheckpoint().raw, sample.raw);
    expect(r.restoreCheckpoint().raw, out.raw);
  });
  test('排程建议避开已排任务和已有时段，保留十分钟间隔', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final d = Draft(blank());
    d.put(item(0, 'A'));
    d.put(item(0, 'B'));
    d.put(item(0, 'C'));
    d.raw['slots'] = <ObjectMap>[
      {'id': 4, 'k': 1, 'tid': 1, 'd': 0, 't': 480, 'len': 45},
    ];
    d.raw['next'] = 5;
    final w = s.commit(d.raw);
    final list = propose(w, {1, 2, 3}, DateTime(2026, 12, 14, 7), 1);
    expect(list.length, 2);
    expect(list.first.start, 535);
    expect(
      list.first.start! - (w.blocks.single.start + w.blocks.single.minutes),
      10,
    );
    expect(list.last.day, 1);
    expect(w.blocks.length, 1);
  });
  for (final width in [340.0, 1200.0]) {
    testWidgets('多选删除确认与撤销 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 760);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      await t.pumpWidget(XuApp(s.commit(sample.raw), s));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        await t.tap(find.text(label).last);
        await t.pumpAndSettle();
      }

      await tap('多选');
      await t.tap(find.byKey(const ValueKey('pick-1')));
      await t.pumpAndSettle();
      expect(find.text('多选  ·  6 个条目'), findsOneWidget);
      await tap('删除');
      await tap('取消');
      expect(s.load().tasks, sample.tasks);
      await tap('删除');
      await tap('确认删除');
      expect(s.load().tasks, 2);
      await tap('撤销');
      expect(s.load().tasks, sample.tasks);
    });
  }
  testWidgets('批量移动、导出选择文件和设置', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1280, 820);
    addTearDown(t.view.reset);
    final s = LocalStore.memory();
    addTearDown(s.close);
    final messenger = t.binding.defaultBinaryMessenger;
    String called = '';
    messenger.setMockMethodCallHandler(bridge, (call) async {
      called = call.method;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    await t.pumpWidget(XuApp(s.commit(sample.raw), s));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await tap('多选');
    await t.tap(find.byKey(const ValueKey('pick-2')));
    await t.pumpAndSettle();
    await tap('导出');
    await tap('JSON 任务包');
    expect(called, 'selection');
    await tap('导出');
    await tap('Markdown 文档');
    expect(called, 'saveMd');
    await tap('移动');
    await tap('生活');
    await tap('确认移动');
    expect(s.load().nodes[2]?.parent, 7);
    await tap('其他');
    await tap('设置');
    await tap('保存设置');
    expect(s.load().active, 0);
  });
  testWidgets('专注暂停、未完成累计、排程确认前不写入', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 740);
    addTearDown(t.view.reset);
    final s = LocalStore.memory();
    addTearDown(s.close);
    final d = Draft(blank());
    d.put(item(0, '读课文'));
    await t.pumpWidget(XuApp(s.commit(d.raw), s));
    await t.pumpAndSettle();
    Future<void> tap(String label) async {
      await t.tap(find.text(label).last);
      await t.pumpAndSettle();
    }

    await tap('读课文');
    await tap('专注');
    await tap('暂停');
    await tap('继续');
    await tap('结束并记录');
    await t.enterText(find.byType(TextField).last, '23');
    await tap('保存记录');
    expect(s.load().nodes[1]?.actual, 23);
    expect(s.load().completed, 0);
    await tap('任务');
    await t.tap(find.byTooltip('自动排程'));
    await t.pumpAndSettle();
    await tap('读课文');
    await tap('预览建议');
    expect(s.load().blocks, isEmpty);
    await tap('确认安排');
    expect(s.load().blocks.single.taskId, 1);
  });
}
