import 'dart:convert';

import 'package:xu_bridge/agent_tools.dart';
import 'package:flutter/foundation.dart' show mapEquals;

import 'actions.dart';
import 'backup.dart';
import 'store.dart';
import 'timetable.dart';
import 'exchange.dart';

Never _fail(String text) => throw FormatException(text);
const _missing = '该记录不存在或不在授权范围内。';
String _iso(int d) => dateOf(d).toIso8601String().split('T').first;
int _day(dynamic input) {
  if (input == null) return today;
  if (input is! String || !RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(input)) {
    _fail('请传入有效的本地日期。');
  }
  final t = DateTime.tryParse('${input}T00:00:00Z');
  if (t == null || t.year < 1900 || t.year > 2200 || _iso(dayOf(t)) != input) {
    _fail('日期无效。');
  }
  return dayOf(t);
}

void _validate(String name, Args args) {
  final tool = agentTools.where((e) => e['name'] == name).firstOrNull;
  if (tool == null) _fail('工具不可用。');
  final schema = tool['inputSchema'];
  for (final k in schema['required']) {
    if (!args.containsKey(k)) _fail('缺少参数 $k');
  }
  void field(Args? spec, dynamic v) {
    if (spec == null) _fail('不支持的参数。');
    final ok = switch (spec['type']) {
      'integer' =>
        v is int &&
            v >= (spec['minimum'] ?? 0) &&
            v <= (spec['maximum'] ?? 0x7fffffff),
      'boolean' => v is bool,
      'array' =>
        v is List &&
            v.isNotEmpty &&
            v.length <= 12 &&
            v.toSet().length == v.length,
      _ =>
        v is String &&
            v.trim().isNotEmpty &&
            v.length <= 160 &&
            !RegExp(r'[\x00-\x1f\u202a-\u202e\u2066-\u2069]').hasMatch(v) &&
            (spec['pattern'] == null || RegExp(spec['pattern']).hasMatch(v)) &&
            (spec['enum'] == null || spec['enum'].contains(v)),
    };
    if (!ok) _fail('参数格式或范围错误。');
    if (spec['format'] == 'date') _day(v);
    if (v is List) {
      for (final x in v) {
        field(spec['items'], x);
      }
    }
  }

  args.forEach((k, v) => field(schema['properties'][k], v));
}

class _Preview {
  final String grant, summary, id = cloudToken(), request = cloudToken();
  final int rev;
  final Args next, inverse;
  final List<int> targets;
  final String? undo;
  final DateTime expiry = DateTime.now().add(const Duration(minutes: 5));
  _Preview(
    this.grant,
    this.rev,
    this.summary,
    this.next,
    this.inverse,
    this.targets,
    this.undo,
  );
}

class AgentService {
  final LocalStore s;
  final Workspace Function() data;
  final void Function(Workspace) applied;
  final Future<bool> Function(String) approve;
  final bool Function() available;
  final previews = <String, _Preview>{};
  final String installation;
  bool waiting = false;
  AgentService(
    this.s,
    this.data,
    this.applied,
    this.approve,
    this.available,
    this.installation,
  );
  bool get enabled => grant != null;
  Args? get grant {
    final raw = s.read('agentGrant');
    if (raw == null) return null;
    final g = jsonDecode(raw) as Args;
    if (g['app'] != installation ||
        g['space'] != s.read('space') ||
        g['cloud'] != s.read('cloudId') ||
        DateTime.now().millisecondsSinceEpoch >= g['expires']) {
      return null;
    }
    final id = g['scope'];
    if (id != 0 && data().nodes[id]?.plan != true) return null;
    return g;
  }

  void allow(int scope, bool write, bool calendar, int days) {
    if (scope != 0 && data().nodes[scope]?.plan != true) _fail('请选择有效计划。');
    if (![1, 7, 30].contains(days)) _fail('有效期无效。');
    previews.clear();
    s.write(
      'agentGrant',
      jsonEncode({
        'app': installation,
        'space': s.read('space'),
        'cloud': s.read('cloudId'),
        'id': cloudToken(),
        'scope': scope,
        'write': write,
        'calendar': calendar,
        'expires': DateTime.now()
            .add(Duration(days: days))
            .millisecondsSinceEpoch,
      }),
    );
    s.write('agentLast', null);
  }

  void revoke() {
    s.write('agentGrant', null);
    s.write('agentLast', null);
    previews.clear();
  }

  bool _visible(Workspace w, Args g, int id) {
    final n = w.nodes[id];
    return n != null &&
        !n.inLibrary &&
        (g['scope'] == 0 || w.trail(id).any((a) => a.id == g['scope']));
  }

  String get sync => s.read('cloudId') == null
      ? 'local_only'
      : s.read('cloudPause') != null
      ? 'paused'
      : s.read('cloudIssue') != null
      ? 'needs_attention'
      : s.read('cloudDirty') != null
      ? 'pending'
      : 'cloud_confirmed';
  Args _meta(Args g) => {
    'rev': s.revision,
    'today': _iso(today),
    'utc_offset_minutes': DateTime.now().timeZoneOffset.inMinutes,
    'scope': g['scope'] == 0 ? 'all_tasks' : g['scope'],
    'calendar': g['calendar'],
    'full_calendar': g['calendar'] && g['scope'] == 0,
    'write': g['write'],
    'sync': sync,
    'last_cloud_check': s.read('cloudLast'),
    'read_at': stampNow(),
  };
  List<Args> get history {
    final g = grant;
    if (g == null) return [];
    return [
      for (final row in s.db.select(
        'SELECT result,undone FROM agent_log WHERE grant_id=? ORDER BY rowid DESC LIMIT 15',
        [g['id']],
      ))
        if (_canSee(g, jsonDecode(row['result'])))
          {...jsonDecode(row['result']) as Args, 'undone': row['undone'] == 1},
    ];
  }

  bool _canSee(Args g, Args result) => (result['task_ids'] as List).every(
    (id) =>
        _visible(data(), g, id) ||
        (g['scope'] == 0 && !data().nodes.containsKey(id)),
  );
  Args? _operation(Args g, String request, [String? preview]) {
    final rows = s.db.select(
      'SELECT preview,result,undone FROM agent_log WHERE grant_id=? AND request=?',
      [g['id'], request],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    if (preview != null && row['preview'] != preview) _fail('请求编号已被用于另一份预览。');
    final result = jsonDecode(row['result']) as Args;
    if (!_canSee(g, result)) _fail(_missing);
    return {...result, 'undone': row['undone'] == 1};
  }

  void _check(Args g, {bool writing = false}) {
    if (grant?['id'] != g['id']) _fail('授权已过期、已撤销或已切换空间。');
    if (!available()) _fail('请返回《序》个人空间主页，关闭编辑和同步弹窗后重试。');
    if (writing && (g['write'] != true || s.activeRun != null)) {
      _fail('当前只读或正在专注，不可修改。');
    }
    if (s.db
            .select('SELECT COALESCE(MAX(rev),0) AS v FROM history')
            .first['v'] !=
        s.revision) {
      _fail('另一窗口已保存修改，请重新打开《序》。');
    }
  }

  Future<Args> call(String name, Args a) async {
    try {
      final g = grant;
      if (g == null) _fail('请在《序》里启用 AI 助手接入。');
      _check(g, writing: name == 'preview_change' || name == 'commit_change');
      _validate(name, a);
      s.write('agentLast', '${stampNow()}  $name');
      final w = data();
      Args result;
      if (name == 'preview_change') {
        final p = _prepare(g, a);
        previews.removeWhere((k, v) => DateTime.now().isAfter(v.expiry));
        if (previews.length >= 16) previews.remove(previews.keys.first);
        previews[p.id] = p;
        result = {
          'preview_id': p.id,
          'request_id': p.request,
          'summary': p.summary,
          'expires': p.expiry.toIso8601String(),
          'saved': false,
          'approval': '调用 commit_change 后等待用户在《序》确认',
        };
      } else if (name == 'commit_change') {
        final id = a['preview_id'], request = a['request_id'];
        result = _operation(g, request, id) ?? await _commit(g, id, request);
      } else if (name == 'get_operation') {
        result =
            _operation(g, a['request_id']) ??
            {
              'saved': false,
              'status': previews.values.any((p) => p.request == a['request_id'])
                  ? 'pending'
                  : 'not_found',
            };
      } else {
        result = _read(w, g, name, a);
      }
      return {..._meta(g), ...result};
    } on FormatException catch (e) {
      return {'error': e.message};
    } catch (_) {
      return {'error': '操作未获确认，请核对操作记录。'};
    }
  }

  Args _read(Workspace w, Args g, String name, Args a) {
    final day = _day(a['date'] ?? a['from']);
    String short(String v) => v.length <= 200 ? v : '${v.substring(0, 199)}…';
    Args task(TaskNode n) => {
      'id': n.id,
      'title': short(n.title),
      'kind': n.kind,
      'minutes': n.minutes,
      'done': n.checked(day),
      if (n.recurring) 'checkins': n.progress(day),
      'due': n.due == null ? null : _iso(n.due!),
      'recurring': n.recurring,
      'available':
          n.actionable(day) &&
          !n.checked(day) &&
          w
              .trail(n.id)
              .where((p) => p.plan)
              .every(
                (p) =>
                    !p.done &&
                    (p.begin == null || p.begin! <= day) &&
                    (p.due == null || p.due! >= day),
              ) &&
          (n.begin == null || n.begin! <= day),
      if (_visible(w, g, n.parent)) 'parent_id': n.parent,
    };
    if (name == 'agent_status') return {};
    if (name == 'get_task') {
      if (!_visible(w, g, a['task_id'])) _fail(_missing);
      final n = w.nodes[a['task_id']]!;
      return {
        'task': {
          ...task(n),
          'spent_minutes': n.actual,
          'frequency': n.frequency,
          'allocated_minutes': w.allocated(n.id),
        },
      };
    }
    List<Args> rows;
    if (name == 'get_agenda') {
      rows = [
        for (final b in w.blocks)
          if (b.day >= day &&
              b.day < day + a['days'] &&
              (b.kind == 1 ? _visible(w, g, b.taskId!) : g['calendar'] == true))
            {
              'id': b.id,
              'date': _iso(b.day),
              'start': clock(b.start),
              'end': clock(b.start + b.minutes),
              'title': short(b.title),
              'type': b.type,
              'location': short(b.location),
              if (b.taskId != null) 'task_id': b.taskId,
            },
      ];
    } else {
      final q = (a['query'] ?? '').toString().toLowerCase();
      rows = [
        for (final n in w.nodes.values)
          if (_visible(w, g, n.id) && n.title.toLowerCase().contains(q))
            task(n),
      ];
      if (name == 'list_next') {
        rows.removeWhere((e) => e['available'] != true);
        rows.sort(
          (x, y) => (x['due'] ?? 'z').toString().compareTo(y['due'] ?? 'z'),
        );
      }
    }
    final offset = a['offset'] as int? ?? 0;
    final part = rows.skip(offset).take(a['limit'] ?? 25).toList();
    final end = offset + part.length;
    return {
      'items': part,
      'complete': end >= rows.length,
      if (end < rows.length) 'next_offset': end,
    };
  }

  _Preview _prepare(Args g, Args a) {
    if (a['expected_rev'] != s.revision) _fail('版本已变化，请重新查询并预览。');
    final w = data(), d = Draft(w);
    final action = a['action'];
    final keys = <String, List<String>>{
      'create': ['title', 'parent_id', 'minutes', 'due'],
      'update': ['task_id', 'title', 'due', 'clear_due', 'minutes'],
      'complete': ['task_id', 'date'],
      'schedule': ['task_id', 'start', 'date', 'minutes'],
      'plan': ['task_ids', 'date'],
      'undo': ['batch_id'],
    }[action]!;
    if (a.keys.any((k) => !['action', 'expected_rev', ...keys].contains(k))) {
      _fail('请求含有与本次操作无关的参数。');
    }
    final targets = <int>[];
    final inverse = <String, dynamic>{};
    var next = d.raw;
    final notes = <String>[];
    TaskNode target(dynamic id) {
      if (id is! int || !_visible(w, g, id) || w.nodes[id]?.todo != true) {
        _fail(_missing);
      }
      targets.add(id);
      return w.nodes[id]!;
    }

    String title() {
      if (a['title'] == null) _fail('请提供标题。');
      return (a['title'] as String).trim();
    }

    void checkName(int parent, String name, int? ignore) {
      if (w
          .children(parent)
          .any((n) => !n.inLibrary && n.id != ignore && n.title == name)) {
        _fail('同一位置已有同名条目，请确认名称。');
      }
    }

    if (action == 'create') {
      final parent = a['parent_id'] ?? g['scope'];
      if (parent == 0 ? g['scope'] != 0 : !_visible(w, g, parent)) {
        _fail(_missing);
      }
      final name = title();
      checkName(parent, name, null);
      final id = d.put({
        ...item(parent, name),
        'len': a['minutes'] ?? 45,
        'due': a['due'] == null ? null : _day(a['due']),
      });
      targets.add(id);
      inverse['created'] = d.at(id);
      notes.add(
        '新增待办「$name」\n位置  ${parent == 0 ? "待办首页" : w.nodes[parent]!.title} · ${d.at(id)["len"]} 分钟 · 截止 ${a["due"] ?? "未设置"}',
      );
    } else if (action == 'update' || action == 'complete') {
      final n = target(a['task_id']);
      final row = d.at(n.id);
      final old = <String, dynamic>{}, after = <String, dynamic>{};
      notes.add('「${n.title}」 #${n.id}');
      void field(String k, dynamic value, String label) {
        if (row[k] == value) return;
        String show(dynamic v) => v == null
            ? '无'
            : k == 'due'
            ? _iso(v)
            : v.toString();
        notes.add('$label  ${show(row[k])} → ${show(value)}');
        old[k] = row[k];
        after[k] = value;
        row[k] = value;
      }

      if (action == 'update') {
        if (a['title'] != null) {
          checkName(n.parent, title(), n.id);
          field('name', title(), '名称');
        }
        if (a['minutes'] != null) field('len', a['minutes'], '预计分钟');
        if (a['due'] != null && a['clear_due'] == true) {
          _fail('请指定或清除截止日期，不能同时操作。');
        }
        if (a['due'] != null || a['clear_due'] == true) {
          final day = a['due'] == null ? null : _day(a['due']);
          if (day != null && n.begin != null && day < n.begin!) {
            _fail('截止早于开始日期。');
          }
          field('due', day, '截止');
        }
      } else {
        final day = _day(a['date']);
        if (day > today || n.checked(day) || !n.actionable(day) || n.paused) {
          _fail('该日期无法完成此待办。');
        }
        notes.add(
          n.recurring && n.goal > 1
              ? '打卡一次 · ${_iso(day)} · ${n.tally(day) + 1}/${n.goal}'
              : '标记完成 · ${_iso(day)}',
        );
        if (n.recurring) {
          final total = n.tally(day) + 1;
          record(row, day, total >= n.goal ? 'done' : null, count: total);
          inverse.addAll({
            'beforeCount': n.tally(day),
            'afterCount': total,
            'goal': n.goal,
          });
          inverse['day'] = day;
        } else {
          old.addAll({'done': n.done, 'finishedDay': n.finishedDay});
          finishOnce(row, true, day);
          after.addAll({'done': true, 'finishedDay': day});
        }
      }
      if (old.isNotEmpty) {
        inverse.addAll({'old': old, 'after': after});
      }
    } else if (action == 'schedule' || action == 'plan') {
      final first = _day(a['date']);
      if (first < today) _fail('请选择今天或未来日期。');
      final chosen = <Suggestion>[];
      if (g['scope'] != 0 || g['calendar'] != true) {
        _fail('规划时段需授权全部待办及日历，避免泄露其他安排。');
      }
      if (action == 'schedule') {
        final n = target(a['task_id']);
        if (a['start'] == null || a['date'] == null || a['minutes'] == null) {
          _fail('请指定日期、开始时间与时长。');
        }
        final parts = a['start'].split(':');
        final start = int.parse(parts[0]) * 60 + int.parse(parts[1]);
        final len = a['minutes'] as int;
        final now = DateTime.now();
        if (start + len > 1440 ||
            first == today && start <= now.hour * 60 + now.minute ||
            !n.actionable(first) ||
            n.checked(first) ||
            w
                .trail(n.id)
                .any(
                  (t) =>
                      t.done ||
                      t.paused ||
                      t.begin != null && first < t.begin! ||
                      t.due != null && first > t.due!,
                )) {
          _fail('不在任务可安排日期或时间内。');
        }
        chosen.add((task: n, day: first, start: start, minutes: len, note: ''));
      } else {
        if (a['task_ids'] == null) _fail('请指定待办编号。');
        for (final id in a['task_ids']) {
          target(id);
        }
        final proposed = propose(
          w,
          targets.toSet(),
          DateTime.now(),
          w.prefs.cap,
          since: first,
        );
        chosen.addAll(proposed.where((e) => e.day != null));
        if (chosen.length > 30) _fail('一次最多安排 30 个时段，请减少任务数量。');
        if (proposed.any((e) => e.day == null)) {
          notes.add('部分需求没有空档，以下仅为可安排部分。');
        }
        for (final id in targets) {
          if (!chosen.any((e) => e.task.id == id)) notes.add('#$id 未安排');
        }
      }
      if (chosen.isEmpty) _fail('没有可加入的时段，请检查截止日期和空档。');
      next = applySchedule(w, chosen);
      inverse['slots'] = (next['slots'] as List).skip(w.blocks.length).toList();
      for (final r in chosen) {
        notes.add(
          '新增 ${_iso(r.day!)}  ${clock(r.start!)}–${clock(r.start! + r.minutes)}  ${r.task.title} #${r.task.id}',
        );
      }
    } else {
      final rows = s.db.select(
        'SELECT * FROM agent_log WHERE grant_id=? AND batch=? AND undone=0',
        [g['id'], a['batch_id']],
      );
      if (rows.isEmpty) _fail(_missing);
      final row = rows.single;
      final undo = jsonDecode(row['inverse']) as Args;
      final ids = (jsonDecode(row['result'])['task_ids'] as List).cast<int>();
      for (final id in ids) {
        target(id);
      }
      if (undo.isEmpty) _fail('这条记录不支持重复撤销。');
      notes.add('撤销以下操作\n${row["summary"]}');
      _restore(d, w, undo, targets.first);
    }
    if (action != 'undo' && inverse.isEmpty) _fail('没有实际更改。');
    Workspace.decode(utf8.encode(jsonEncode(next)));
    final summary = notes.join('\n');
    if (summary.length > 8000) _fail('预览过长，请分批安排。');
    return _Preview(
      g['id'],
      s.revision,
      summary,
      next,
      inverse,
      targets,
      a['batch_id'],
    );
  }

  void _restore(Draft d, Workspace w, Args undo, int id) {
    Never conflict() => _fail('这些内容后来被修改或已有关联，无法安全撤销。请核对记录。');
    Args comparable(Args row) => Args.from(row)..remove('xid');
    final current = d.at(id);
    if (undo['created'] != null) {
      if (!mapEquals(comparable(current), comparable(undo['created'])) ||
          w.children(id).isNotEmpty ||
          w.timings[id]?.isNotEmpty == true) {
        conflict();
      }
      d.remove({id});
      if (d.raw['lastTask'] == id) d.raw['lastTask'] = 0;
    } else if (undo['slots'] != null) {
      final slots = d.raw['slots'] as List;
      for (final slot in undo['slots']) {
        final index = slots.indexWhere((e) => e['id'] == slot['id']);
        if (index < 0 ||
            !mapEquals(comparable(slots[index]), comparable(slot))) {
          conflict();
        }
        slots.removeAt(index);
      }
    } else if (undo['day'] != null) {
      if (!w.nodes[id]!.recurring ||
          w.nodes[id]!.tally(undo['day']) != (undo['afterCount'] ?? 1) ||
          w.nodes[id]!.goal != (undo['goal'] ?? 1)) {
        conflict();
      }
      record(current, undo['day'], null, count: undo['beforeCount'] ?? 0);
    } else {
      final after = undo['after'] as Args;
      if (after.entries.any((e) => current[e.key] != e.value)) conflict();
      if (after.containsKey('done') && w.nodes[id]!.recurring) conflict();
      final old = undo['old'] as Args;
      if (old.containsKey('name') &&
          w
              .children(current['parent'])
              .any((t) => t.id != id && t.title == old['name'])) {
        conflict();
      }
      current.addAll(old);
    }
  }

  Future<Args> _commit(Args g, String id, String request) async {
    final p = previews[id];
    if (p == null || p.request != request || p.grant != g['id']) {
      _fail('编号无效，请重新预览。');
    }
    if (waiting) _fail('有一项操作正在等待确认。');
    void validate() {
      _check(g, writing: true);
      if (p.rev != s.revision || DateTime.now().isAfter(p.expiry)) {
        _fail('内容已变化或预览过期，请重新预览。');
      }
      if (p.inverse['slots'] != null) {
        final now = DateTime.now();
        for (final row in p.inverse['slots']) {
          if (row['d'] < today ||
              row['d'] == today && row['t'] <= now.hour * 60 + now.minute) {
            _fail('开始时间已过，请重新预览。');
          }
        }
      }
    }

    validate();
    waiting = true;
    try {
      if (!await approve(p.summary)) _fail('未批准或已超时，无改动。');
      validate();
      final batch = cloudToken();
      final result = <String, dynamic>{
        'request_id': request,
        'batch_id': batch,
        'task_ids': p.targets,
        'saved': true,
        'saved_rev': p.rev + 1,
        'summary': p.summary,
        'time': stampNow(),
        'can_undo': p.undo == null,
      };
      final next = s.commit(
        p.next,
        checkpoint: 'AI 操作前',
        receive: () {
          if (grant?['id'] != p.grant) _fail('授权失效。');
          if (p.undo != null) {
            s.db.execute(
              'UPDATE agent_log SET undone=1 WHERE batch=? AND grant_id=? AND undone=0',
              [p.undo, g['id']],
            );
            if (s.db.updatedRows != 1) _fail('操作已撤销。');
          }
          s.db.execute(
            'INSERT INTO agent_log(batch,grant_id,request,preview,summary,inverse,result) VALUES(?,?,?,?,?,?,?)',
            [
              batch,
              p.grant,
              request,
              p.id,
              p.summary,
              jsonEncode(p.inverse),
              jsonEncode(result),
            ],
          );
        },
      );
      applied(next);
      return result;
    } finally {
      waiting = false;
      previews.remove(id);
    }
  }

  Future<Args> undo(String batch) async {
    final p = await call('preview_change', {
      'action': 'undo',
      'batch_id': batch,
      'expected_rev': s.revision,
    });
    if (p['error'] != null) return p;
    return call('commit_change', {
      'preview_id': p['preview_id'],
      'request_id': p['request_id'],
    });
  }
}
