import 'dart:io';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/actions.dart';
import 'package:xu_flutter/timetable.dart';

Workspace initial(LocalStore s) {
  final d = Draft(blank());
  d.put(item(0, '早读'));
  d.put(item(1, '词汇'));
  d.raw['slots'] = [
    {'id': 3, 'k': 1, 'tid': 1, 'd': today, 't': 720, 'len': 30},
  ];
  d.raw['next'] = 4;
  return s.commit(d.raw);
}

void main() {
  test('暂停、后台运行、待核对草稿重开及不重复保存', () {
    final dir = Directory.systemTemp.createTempSync('xu70_test');
    final first = LocalStore.open(dir.path);
    final data = initial(first);
    final run = FocusRun.start(data.nodes[1]!, today - 1, 30, 1000);
    first.updateRun(null, run);
    first.close();
    final s = LocalStore.open(dir.path);
    addTearDown(() {
      s.close();
      dir.deleteSync(recursive: true);
    });
    s.load();
    final paused = s.activeRun!.pause(31000);
    expect(paused.elapsed(90000), 30000);
    expect(paused.display(90000), '29:30');
    final draft = paused.resume(90000).pause(120000).edit('12', true);
    expect(draft.elapsed(130000), 60000);
    s.updateRun(run.encoded, draft);
    expect(s.activeRun!.draft, '12');
    expect(() => s.updateRun(run.encoded, null), throwsFormatException);
    expect(() => s.commit(blank().raw, newSpace: true), throwsFormatException);
    expect(() => s.commit(BatchSet(data, {1}).delete()), throwsFormatException);
    final d = Draft(data);
    setDayMinutes(d.at(1), draft.day, 12);
    s.commit(d.raw, finishSession: draft.encoded);
    expect(s.activeRun, isNull);
    expect(
      () => s.commit(d.raw, finishSession: draft.encoded),
      throwsFormatException,
    );
    expect(s.load().nodes[1]!.spentOn(today - 1), 12);
    expect(s.points.length, 1);
  });

  test('历史版本按编辑日和次数保留，手动副本独立，恢复后可撤销', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    var w = initial(s);
    for (int i = 0; i < 32; i++) {
      final d = Draft(w);
      d.at(1)['name'] = '第$i次';
      w = s.commit(d.raw);
      if (i < 12) {
        s.db.execute("UPDATE restore_points SET stamp=? WHERE id=?", [
          '2025-10-${i + 10} 12:00:00',
          s.points.first.id,
        ]);
      }
      if (i < 4) s.manualPoint();
    }
    final autos = s.points.where((p) => !p.manual);
    expect(autos.length, 17);
    expect(autos.last.stamp, startsWith('2025-10-16'));
    final manual = s.points.where((p) => p.manual);
    expect(manual.length, 3);
    final old = s.snapshot(manual.last.id);
    expect(old.nodes[1]!.title, '第1次');
    s.commit(old.raw, newSpace: true, checkpoint: '恢复历史版本前');
    expect(s.restoreCheckpoint().nodes[1]!.title, '第31次');
    final id = manual.first.id;
    s.forgetPoint(id);
    expect(() => s.snapshot(id), throwsFormatException);
  });

  test('找回历史条目重命名、保留下级、跳过冲突、撤销找回', () {
    final s = LocalStore.memory();
    addTearDown(s.close);
    final base = initial(s);
    final d = Draft(base);
    d.put(item(0, '新条目'));
    final local = s.commit(d.raw);
    final old = s.snapshot(s.points.first.id);
    final part = Workspace.decode(
      utf8.encode(jsonEncode(BatchSet(old, {1}).subset())),
    );
    final merge = MergePlan(local, part);
    expect([merge.renamed, merge.skipped], [1, 1]);
    final result = s.commit(merge.draft.raw, checkpoint: '找回历史条目前');
    expect(result.blocks.length, 1);
    expect(result.nodes.values.where((n) => n.title == '词汇').length, 2);
    expect(result.nodes.values.any((n) => n.title == '早读 (2)'), isTrue);
    expect(s.restoreCheckpoint().nodes.length, 3);
  });

  for (final width in [320.0, 1250.0]) {
    testWidgets('收起、暂停、重开待核对记录和保存 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 800);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      final w = initial(s);
      await t.pumpWidget(XuApp(w, s));
      await t.pumpAndSettle();
      Future<void> tap(Finder finder) async {
        final f = finder.last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      if (width < 900) await tap(find.text('早读').first);
      await tap(find.text('专注'));
      expect(s.activeRun!.id, 1);
      await tap(find.byTooltip('收起专注'));
      await tap(find.byTooltip('暂停专注'));
      expect(s.activeRun!.running, false);
      await tap(find.text('回顾'));
      await tap(find.byKey(const Key('focus-strip')));
      await tap(find.text('结束并记录'));
      await t.enterText(find.byType(TextField).last, '27');
      await tap(find.byTooltip('收起专注'));
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(XuApp(s.load(), s));
      await t.pumpAndSettle();
      await tap(find.byKey(const Key('focus-strip')));
      expect(find.text('27'), findsOneWidget);
      await tap(find.text('保存记录'));
      expect(s.activeRun, isNull);
      expect(s.load().nodes[1]!.spentOn(today), 27);
      expect(t.takeException(), isNull);
    });

    testWidgets('打开历史预览、单项找回不影响新内容 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 800);
      addTearDown(t.view.reset);
      final s = LocalStore.memory();
      addTearDown(s.close);
      final d = Draft(initial(s))..remove({1, 2});
      d.put(item(0, '新内容'));
      await t.pumpWidget(XuApp(s.commit(d.raw), s));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final f = find.text(label).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('其他');
      await tap('历史版本');
      await tap('保存当前版本');
      await t.tap(find.byKey(ValueKey('point-${s.points.last.id}')));
      await t.pumpAndSettle();
      expect(s.load().tasks, 1);
      if (width < 900) {
        await t.tap(find.text('早读').first);
        await t.pumpAndSettle();
      }
      await tap('找回此项');
      await tap('复制到个人空间');
      expect(s.load().tasks, 3);
      expect(s.load().blocks.length, 1);
      expect(s.load().nodes.values.any((n) => n.title == '新内容'), isTrue);
      expect(t.takeException(), isNull);
    });
  }
}
