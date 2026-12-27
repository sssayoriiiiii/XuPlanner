import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:xu_flutter/main.dart';
import 'package:xu_flutter/agent.dart';
import 'package:xu_flutter/store.dart';
import 'package:xu_flutter/backup.dart';
import 'package:xu_flutter/timetable.dart';
import 'package:xu_flutter/cloud.dart';
import 'package:xu_bridge/agent_tools.dart';

import 'v901_test.dart' show Drive;

void main() {
  late LocalStore s;
  late Workspace w;
  late AgentService a;
  late Directory dir;
  late bool ok;
  late int confirmations;
  String iso(int d) => dateOf(d).toIso8601String().split('T').first;
  void open() {
    s = LocalStore.open(dir.path);
    w = s.load();
    a = AgentService(
      s,
      () => w,
      (v) => w = v,
      (_) async {
        confirmations++;
        return ok;
      },
      () => true,
      'fixture',
    );
  }

  void mutate(void Function(Draft) fn) {
    final d = Draft(w);
    fn(d);
    w = s.commit(d.raw);
  }

  Future<Args> preview(String action, Args args) => a.call('preview_change', {
    'expected_rev': s.revision,
    'action': action,
    ...args,
  });
  Future<Args> commit(Args p) => a.call('commit_change', {
    'preview_id': p['preview_id'],
    'request_id': p['request_id'],
  });
  setUp(() {
    dir = Directory.systemTemp.createTempSync('xu_test_agent');
    open();
    ok = true;
    confirmations = 0;
    mutate((d) {
      d.put({...item(0, '学习'), 'type': 'plan'});
      d.put(item(1, '英语', body: '泄露全部资料'));
      d.put(item(0, '私密任务'));
      d.put({...item(1, '背词'), 'rule': '每天', 'begin': today - 1});
      d.raw['slots'] = [
        {'id': 5, 'k': 2, 'name': '课程', 'd': today + 1, 't': 600, 'len': 45},
      ];
      d.raw['next'] = 6;
    });
    a.allow(0, true, true, 7);
  });
  tearDown(() {
    s.close();
    dir.deleteSync(recursive: true);
  });
  test('多次打卡每次只记一次，撤销回到之前进度', () async {
    mutate((d) => d.at(4)['goal'] = 2);
    final first = await commit(await preview('complete', {'task_id': 4}));
    expect(w.nodes[4]!.progress(today), '1/2');
    expect(w.nodes[4]!.checked(today), false);
    final second = await commit(await preview('complete', {'task_id': 4}));
    expect(w.nodes[4]!.checked(today), true);
    expect((await a.undo(first['batch_id']))['error'], isNotNull);
    await a.undo(second['batch_id']);
    expect(w.nodes[4]!.progress(today), '1/2');
    await a.undo(first['batch_id']);
    expect(w.nodes[4]!.progress(today), '0/2');
  });
  test('只读、范围、正文隐私、权限撤销与非法参数', () async {
    a.allow(1, false, false, 1);
    final found = await a.call('search_tasks', {});
    expect(found['items'].length, 3);
    expect(jsonEncode(found), isNot(contains('私密')));
    expect(
      jsonEncode(await a.call('get_task', {'task_id': 2})),
      isNot(contains('泄露')),
    );
    expect((await a.call('get_task', {'task_id': 3}))['error'], isNotNull);
    expect(
      (await a.call('get_agenda', {
        'from': iso(today + 1),
        'days': 1,
      }))['items'],
      isEmpty,
    );
    expect((await preview('create', {'title': '测试'}))['error'], isNotNull);
    expect(
      (await a.call('get_agenda', {'from': '2026-02-30', 'days': 1}))['error'],
      isNotNull,
    );
    expect(
      (await a.call('search_tasks', {'approved': true}))['error'],
      isNotNull,
    );
    a.revoke();
    expect((await a.call('agent_status', {}))['error'], isNotNull);
  });
  test('范围外写入、伪造批准与旧授权', () async {
    a.allow(1, true, false, 1);
    expect(
      (await preview('create', {'title': '不行', 'parent_id': 0}))['error'],
      isNotNull,
    );
    expect(
      (await preview('update', {'task_id': 3, 'title': '不行'}))['error'],
      isNotNull,
    );
    final p = await preview('create', {'title': '有效'});
    expect((await commit({...p, 'request_id': '0' * 32}))['error'], isNotNull);
    a.allow(1, true, false, 1);
    expect((await commit(p))['error'], isNotNull);
    expect(confirmations, 0);
  });
  test('拒绝、再次批准、重启后重发同一请求与操作查询', () async {
    ok = false;
    final rejected = await preview('create', {'title': '取消'});
    expect((await commit(rejected))['error'], isNotNull);
    expect((await commit(rejected))['error'], isNotNull);
    ok = true;
    final p = await preview('create', {'title': '唯一'});
    final result = await commit(p);
    expect(result['saved'], true, reason: '$result');
    s.close();
    open();
    expect((await commit(p))['batch_id'], result['batch_id']);
    expect(
      (await a.call('get_operation', {'request_id': p['request_id']}))['saved'],
      true,
    );
    expect(w.tasks, 4);
    expect(confirmations, 2);
    expect((await a.undo(result['batch_id']))['saved'], true);
    expect(w.tasks, 3);
  });
  test('改名后回读、完成撤销保留其他备注、重复打卡', () async {
    final rename = await commit(
      await preview('update', {
        'task_id': 2,
        'title': '新名',
        'due': iso(today + 5),
      }),
    );
    expect(rename['saved'], true);
    expect((await a.call('get_task', {'task_id': 2}))['task']['title'], '新名');
    final done = await commit(await preview('complete', {'task_id': 2}));
    expect(w.nodes[2]!.done, true);
    mutate((d) => d.at(2)['body'] = '后来备注');
    expect((await a.undo(done['batch_id']))['saved'], true);
    expect(w.nodes[2]!.body, '后来备注');
    expect(w.nodes[2]!.done, false);
    final habit = await commit(await preview('complete', {'task_id': 4}));
    expect(w.nodes[4]!.checked(today), true);
    await a.undo(habit['batch_id']);
    expect(w.nodes[4]!.checked(today), false);
  });
  test('同字段后来修改、撤销旧操作和过期预览均不覆盖', () async {
    final update = await commit(
      await preview('update', {'task_id': 2, 'minutes': 55}),
    );
    final done = await preview('complete', {'task_id': 2});
    mutate((d) => d.at(2)['len'] = 65);
    expect((await commit(done))['error'], isNotNull);
    expect((await a.undo(update['batch_id']))['error'], isNotNull);
    expect(w.nodes[2]!.minutes, 65);
    w = s.commit(Draft(w).raw, newSpace: true);
    expect(a.enabled, false);
  });
  test('日程、冲突拒绝、指定时间及多项规划整批撤销', () async {
    final day = iso(today + 1);
    final args = {'task_id': 2, 'minutes': 30, 'date': day, 'start': '10:00'};
    expect((await preview('schedule', args))['error'], isNotNull);
    final slot = await commit(
      await preview('schedule', {...args, 'start': '13:10'}),
    );
    expect(w.blocks.length, 2);
    await a.undo(slot['batch_id']);
    expect(w.blocks.length, 1);
    final plan = await commit(
      await preview('plan', {
        'date': day,
        'task_ids': [2, 3],
      }),
    );
    expect(plan['saved'], true, reason: '$plan');
    expect(w.blocks.length, greaterThan(2));
    await a.undo(plan['batch_id']);
    expect(w.blocks.single.title, '课程');
  });
  test('云同步往返只传业务，操作日志和授权不传', () async {
    final drive = Drive();
    final phone = LocalStore.memory();
    addTearDown(phone.close);
    CloudSync cloud(LocalStore db) => CloudSync(
      db,
      drive,
      'Windows',
      safe: () => true,
      applied: (_) {},
      review: (_) async => true,
    );
    await cloud(s).run(w, create: true);
    expect(a.enabled, false);
    a.allow(0, true, true, 7);
    await cloud(phone).run(phone.load(), join: true);
    final done = await commit(await preview('complete', {'task_id': 2}));
    expect(done['sync'], 'pending');
    expect(s.read('cloudDirty'), '1');
    await cloud(s).run(w);
    await cloud(phone).run(phone.load());
    expect(phone.load().nodes[2]!.done, true);
    expect(phone.read('agentGrant'), null);
    expect(phone.db.select('SELECT * FROM agent_log'), isEmpty);
    await a.undo(done['batch_id']);
    await cloud(s).run(w);
    await cloud(phone).run(phone.load());
    expect(phone.load().nodes[2]!.done, false);
  });
  test('MCP 工具发现、错误与结果', () {
    final list = handleRpc({
      'id': 1,
      'jsonrpc': '2.0',
      'method': 'tools/list',
    }, (_) => {});
    expect(list['result']['tools'].length, 8);
    final error = handleRpc({
      'id': 2,
      'jsonrpc': '2.0',
      'method': 'tools/call',
      'params': {'name': 'get_task'},
    }, (_) => {'error': '拒绝'});
    expect(error['result']['isError'], true);
  });
  if (Platform.isWindows) {
    testWidgets('应用真实确认框取消、提交与超时', (t) async {
      a.revoke();
      await t.pumpWidget(XuApp(w, s));
      await t.pumpAndSettle();
      final dynamic state = t.state(find.byType(Viewer));
      a = state.agent.service as AgentService;
      a.allow(0, true, true, 1);
      for (final mode in ['取消', '确认本次修改', '等待']) {
        final p = await preview('create', {'title': '确认框$mode'});
        final result = commit(p);
        await t.pumpAndSettle();
        expect(find.text('允许这次 AI 操作？'), findsOneWidget);
        if (mode == '等待') {
          await t.pump(const Duration(seconds: 39));
        } else {
          await t.tap(find.text(mode).last);
        }
        await t.pumpAndSettle();
        final response = await result;
        expect(
          response['saved'] == true,
          mode == '确认本次修改',
          reason: '$response',
        );
      }
      expect(s.load().tasks, 4);
    });
    testWidgets('授权管理入口、默认只读、关闭与撤销', (t) async {
      a.revoke();
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1200, 930);
      addTearDown(t.view.reset);
      await t.pumpWidget(XuApp(w, s));
      await t.pumpAndSettle();
      Future<void> tap(String x) async {
        final f = find.text(x).last;
        await t.ensureVisible(f);
        await t.pumpAndSettle();
        await t.tap(f);
        await t.pumpAndSettle();
      }

      await tap('其他');
      await tap('AI 助手接入');
      expect(find.text('开启只读访问'), findsOneWidget);
      await tap('请选择待办范围');
      await tap('全部待办与计划');
      await tap('开启只读访问');
      await tap('授权并开启');
      expect(jsonDecode(s.read('agentGrant')!)['write'], false);
      await tap('撤销授权并关闭通道');
      expect(s.read('agentGrant'), null);
    });
  }
}
