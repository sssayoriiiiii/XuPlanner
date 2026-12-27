import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Size;

import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/files.dart';
import 'package:xu_flutter/store.dart';
import 'package:material_ui/material_ui.dart'
    show
        TextField,
        Key,
        MaterialApp,
        Builder,
        Scaffold,
        TextButton,
        Text,
        showDialog;

void main() {
  final original = File('test/fixtures/v03.json').readAsBytesSync();
  final demo = File('assets/demo.json').readAsBytesSync();
  testWidgets('模拟文件选择器读取旧备份，再取消选择，不改动原文件', (t) async {
    final messenger = t.binding.defaultBinaryMessenger;
    final file = File('test/fixtures/v03.json');
    messenger.setMockMethodCallHandler(bridge, (call) async {
      expect(call.method, 'open');
      return Platform.isWindows ? file.absolute.path : original;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    final restored = await t.runAsync(pick);
    expect(restored?.nodes[5]?.title, '复习词汇');
    expect(file.readAsBytesSync(), original);
    messenger.setMockMethodCallHandler(bridge, (_) async => null);
    expect(await pick(), isNull);
  });
  test('旧版导出保留目录、四级关系、原文与作息', () {
    final d = Workspace.decode(original);
    expect(d.tasks, 4);
    expect(d.completed, 1);
    expect(d.trail(5).map((x) => x.title), ['教材', '学习', '复习', '复习词汇']);
    expect(
      d.nodes[2]!.body,
      '## 语法\n- [x] 预习\n- [ ] 复习\n    - [ ] 复习词汇\n~~~\n- [ ] 代码跳过\n~~~',
    );
    expect(d.nodes[3]!.done, true);
    expect(d.templates[d.active], '冬季');
    expect(d.rows[d.active].last, '16:40-17:25');
    expect(d.blocks.single.title, '老友聚餐');
    expect(d.blocks.single.taskId, isNull);
    expect(calendarDate(d.blocks.single.day), '2026年12月18日  周五');
  });
  test('任务分时段，独立事件和课程不进入任务树', () {
    final d = Workspace.decode(demo);
    expect(d.timings[2]!.map((x) => x.minutes), [45, 30]);
    expect(d.blocks.first.type, '课程');
    expect(d.blocks.last.time, '10:00 – 10:30');
    expect(d.nodes.values.any((e) => e.title == '老友聚餐'), false);
    expect(d.timings.length, 1);
    expect(calendarDate(18), '2027年1月1日  周五');
  });
  test('拒绝循环、无效关联、错误格式与重复编号', () {
    for (final change in <void Function(ObjectMap)>[
      (d) => d['nodes'][1]['parent'] = 5,
      (d) => d['slots'][0]['tid'] = 99,
      (d) => d['format'] = 'other',
      (d) => d['slots'][0]['id'] = 1,
    ]) {
      final d = jsonDecode(utf8.decode(demo)) as ObjectMap;
      change(d);
      expect(
        () => Workspace.decode(utf8.encode(jsonEncode(d))),
        throwsFormatException,
      );
    }
  });
  testWidgets('桌面双栏、原文切换、任务与排布互查', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1250, 900);
    addTearDown(t.view.reset);
    final store = LocalStore.memory();
    addTearDown(store.close);
    await t.pumpWidget(XuApp(Workspace.decode(demo), store));
    await t.pumpAndSettle();
    expect(find.text('关联时段  ·  2'), findsOneWidget);
    await t.tap(find.text('查看原文'));
    await t.pumpAndSettle();
    expect(find.text('查看预览'), findsOneWidget);
    await t.tap(find.text('排布'));
    await t.pumpAndSettle();
    expect(find.text('◆ 老友聚餐'), findsOneWidget);
    await t.ensureVisible(find.text('◆ 老友聚餐'));
    await t.pumpAndSettle();
    await t.tap(find.text('◆ 老友聚餐'));
    await t.pumpAndSettle();
    expect(find.text('老友聚餐'), findsOneWidget);
    await t.tap(find.text('关闭'));
    await t.pumpAndSettle();
    await t.tap(find.text('列表'));
    await t.pumpAndSettle();
    await t.tap(find.text('任务 ›').first);
    await t.pumpAndSettle();
    await t.tap(find.text('查看任务'));
    await t.pumpAndSettle();
    expect(find.text('查看原文'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
  testWidgets('窄屏导航、Markdown、返回与作息', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 720);
    addTearDown(t.view.reset);
    final store = LocalStore.memory();
    addTearDown(store.close);
    await t.pumpWidget(XuApp(Workspace.decode(original), store));
    await t.pumpAndSettle();
    await t.tap(find.text('学习').first);
    await t.pumpAndSettle();
    expect(find.text('查看原文'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    await t.tap(find.text('目录'));
    await t.pumpAndSettle();
    expect(find.text('教材'), findsOneWidget);
    await t.tap(find.text('排布'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('学期与作息'));
    await t.pumpAndSettle();
    await t.tap(find.textContaining('节次作息'));
    await t.pumpAndSettle();
    expect(find.text('冬季 · 当前'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  test('真实 SQLite 重开、过期写入保护、删除关联与事务校验', () {
    final dir = Directory.systemTemp.createTempSync('xu02');
    addTearDown(() => dir.deleteSync(recursive: true));
    final a = LocalStore.open(dir.path), b = LocalStore.open(dir.path);
    b.load();
    final data = a.commit(Workspace.decode(demo).raw);
    expect(() => b.commit(blank().raw), throwsFormatException);
    b.close();
    final d = Draft(data);
    d.at(2)['name'] = '中文 🌱';
    d.at(4)['done'] = true;
    a.commit(d.raw);
    d.at(2)['parent'] = 4;
    expect(() => a.commit(d.raw), throwsFormatException);
    a.close();
    final fresh = LocalStore.open(dir.path);
    final loaded = fresh.load();
    expect(loaded.nodes[2]?.title, '中文 🌱');
    expect(loaded.nodes[4]?.done, true);
    expect(loaded.timings[2]?.first.title, '中文 🌱');
    final clean = Draft(loaded)..remove(loaded.subtree(2));
    final out = fresh.commit(clean.raw);
    expect(out.nodes.containsKey(3), false);
    expect(out.blocks.map((b) => b.type), ['课程', '事件']);
    fresh.close();
  });
  test('文件夹导入保留原文、跳过隐藏目录、提取嵌套任务、处理重名', () async {
    final dir = Directory.systemTemp.createTempSync('xu02md');
    addTearDown(() => dir.deleteSync(recursive: true));
    final sub = Directory('${dir.path}/课程')..createSync();
    final hidden = Directory('${dir.path}/.obsidian')..createSync();
    File('${hidden.path}/skip.md').writeAsStringSync('skip');
    File('${dir.path}/pic.png').writeAsStringSync('skip');
    const text = '---\n- [ ] 忽略\n---\n- [x] 一\n  - [ ] 二\n~~~\n- [ ] 代码\n~~~';
    final file = File('${sub.path}/英语.markdown')..writeAsStringSync(text);
    final notes = await readNotes([dir.path], true);
    expect(notes.length, 1);
    final draft = Draft(blank());
    final id = importNotes(draft, notes, 0, true);
    importNotes(draft, notes, 0, false);
    final store = LocalStore.memory();
    addTearDown(store.close);
    final data = store.commit(draft.raw);
    expect(data.nodes[id]?.body, text);
    expect(data.completed, 1);
    expect(data.tasks, 2);
    final first = data.nodes.values.firstWhere((x) => x.link == id);
    expect(data.children(first.id).single.title, '二');
    expect(data.children(0).last.title.endsWith('(2)'), true);
    expect(data.blocks, isEmpty);
    expect(file.readAsStringSync(), text);
  });
  for (final width in [360.0, 1280.0]) {
    testWidgets('创建、编辑、添加子待办、打勾和重开 $width', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(width, 800);
      addTearDown(t.view.reset);
      final store = LocalStore.memory();
      addTearDown(store.close);
      await t.pumpWidget(XuApp(store.load(), store));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        await t.tap(find.text(label).last);
        await t.pumpAndSettle();
      }

      Future<void> fill(String title, [String? text]) async {
        await t.enterText(find.byKey(const Key('name')), title);
        if (text != null) {
          await t.enterText(find.byKey(const Key('body')), text);
        }
        await tap('保存');
      }

      await tap('添加待办或计划');
      await tap('新建长期计划');
      await fill('本周');
      await tap('添加待办');
      await fill('读书', '## 故事');
      await tap('编辑');
      await fill('阅读', '## 章节');
      await tap('添加子待办');
      await fill('第一页');
      await tap('标为完成');
      final data = store.load();
      expect(data.completed, 1);
      expect(data.nodes[2]?.body, '## 章节');
      expect(data.path(3), '本周 / 阅读 / 第一页');
      expect(data.blocks, isEmpty);
      await t.tap(find.byTooltip('删除'));
      await t.pumpAndSettle();
      await tap('确认删除');
      expect(store.load().tasks, 1);
      await tap('撤销');
      expect(store.load().tasks, 2);
      await tap('回顾');
      expect(find.text('单次待办  ·  已完成 1 / 2'), findsOneWidget);
      await tap('其他');
      expect(find.text('学习方法'), findsOneWidget);
      await tap('任务');
      await t.enterText(find.byType(TextField).first, '章节');
      await t.pumpAndSettle();
      expect(find.text('阅读'), findsWidgets);
    });
  }
  test('移动整棵子树保留正文与安排，拒绝循环', () {
    final store = LocalStore.memory();
    addTearDown(store.close);
    final d = Draft(Workspace.decode(demo));
    d.at(2)['parent'] = 7;
    final m = store.commit(d.raw);
    expect(m.trail(5).first.title, '生活');
    expect(m.timings[2]?.length, 2);
    d.at(2)['parent'] = 5;
    expect(() => store.commit(d.raw), throwsFormatException);
    expect(store.load().path(2), '生活 / 准备英文产品介绍');
  });
  testWidgets('从个人空间切换示例再返回，打开日期选择器、取消编辑', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(360, 760);
    addTearDown(t.view.reset);
    final store = LocalStore.memory();
    addTearDown(store.close);
    await t.pumpWidget(XuApp(store.load(), store));
    await t.pumpAndSettle();
    Future<void> tap(String text) async {
      await t.ensureVisible(find.text(text).last);
      await t.pumpAndSettle();
      await t.tap(find.text(text).last);
      await t.pumpAndSettle();
    }

    await tap('先看看示例');
    expect(find.text('新建任务'), findsNothing);
    await tap('返回个人空间');
    await tap('添加待办或计划');
    await tap('新建待办');
    await t.enterText(find.byKey(const Key('name')), '未保存');
    await tap('添加截止日期');
    await tap('取消');
    await tap('取消');
    await tap('放弃编辑');
    expect(store.load().tasks, 0);
  });
  testWidgets('导入确认框保持用户选择', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(340, 720);
    addTearDown(t.view.reset);
    final store = LocalStore.memory();
    addTearDown(store.close);
    final notes = [
      (parts: ['目录', '清单.md'], body: '- [x] A'),
      (parts: ['跳过.md'], body: ''),
    ];
    var copied = 0;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () {
                showDialog<void>(
                  context: c,
                  builder: (_) =>
                      ImportDialog(blank(), notes, 0, (files, parent, extract) {
                        expect(extract, true);
                        copied = files.length;
                        return null;
                      }),
                );
              },
              child: const Text('导入'),
            ),
          ),
        ),
      ),
    );
    for (final label in ['导入', '跳过.md', '将复选框提取为关联待办', '复制并导入']) {
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(label));
      await t.pumpAndSettle();
      await t.tap(find.text(label));
    }
    await t.pumpAndSettle();
    expect(copied, 1);
  });
  testWidgets('JSON 导出后重新读入，任务和时段保持一致', (t) async {
    final dir = Directory.systemTemp.createTempSync('xu02out');
    addTearDown(() => dir.deleteSync(recursive: true));
    final out = File('${dir.path}/备份.json');
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(bridge, (call) async => out.path);
    addTearDown(() => messenger.setMockMethodCallHandler(bridge, null));
    final src = Workspace.decode(demo);
    expect(await t.runAsync(() => exportFile(src)), true);
    final restored = await t.runAsync(pick);
    expect(restored?.raw, src.raw);
  });
}
