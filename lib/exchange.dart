import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'backup.dart';
import 'store.dart';

String _uid() {
  final rng = Random.secure();
  return List.generate(
    16,
    (_) => rng.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

final _keyPattern = RegExp(r'^[a-f0-9]{32}$');
String stampNow() => DateTime.now().toString().substring(0, 19);
Workspace _read(ObjectMap m) => Workspace.decode(utf8.encode(jsonEncode(m)));

/// Local integer IDs are unrelated on two installations. Assign a stable key
/// during export, then translate all references to this receiver's ID space.
Workspace _tag(Workspace w, String device) {
  final map = Draft(w).raw;
  final ids = <String>{};
  for (final row in [...map['nodes'], ...map['slots']]) {
    row['xid'] ??= '$device-${row["id"]}';
    if (!ids.add(row['xid'])) throw const FormatException('存在重复交换编号，请先核对备份。');
  }
  return _read(map);
}

class Parcel {
  final String token, owner, platform, created;
  final int serial;
  final List<String> parents;
  final Workspace data;
  Parcel(
    this.token,
    this.owner,
    this.platform,
    this.created,
    this.serial,
    this.parents,
    this.data,
  );
  Uint8List bytes() {
    final bytes = utf8.encode(
      jsonEncode({
        'format': 'xu-exchange-1',
        'token': token,
        'owner': owner,
        'platform': platform,
        'time': created,
        'seq': serial,
        'parents': parents,
        'space': data.raw,
      }),
    );
    if (bytes.length > 96000000) {
      throw const FormatException('交换包超过 96 MB，请先精简文档。');
    }
    return bytes;
  }

  static Parcel parse(Uint8List bytes) {
    if (bytes.length > 96000000) throw const FormatException('文件超过 96 MB。');
    final m = jsonDecode(utf8.decode(bytes));
    if (m is! ObjectMap || m['format'] != 'xu-exchange-1') {
      throw const FormatException(
        '请选择从「双端交换」导出的 JSON 文件。普通备份请用「打开 JSON 备份或任务包」。',
      );
    }
    try {
      final refs = List<String>.from(m['parents']);
      if (refs.length > 10 ||
          !refs.every(_keyPattern.hasMatch) ||
          !_keyPattern.hasMatch(m['token']) ||
          !_keyPattern.hasMatch(m['owner']) ||
          !['Windows', 'Android'].contains(m['platform']) ||
          m['seq'] is! int ||
          m['seq'] <= 0 ||
          DateTime.tryParse(m['time']) == null ||
          m['space']['format'] != 'xu-0.4' ||
          m['space']['selection'] == true) {
        throw const FormatException();
      }
      final w = _read(m['space']);
      final unique = <String>{};
      final valid = RegExp(r'^[a-f0-9]{32}-[0-9]{1,19}$');
      for (final row in [...w.raw['nodes'], ...w.raw['slots']]) {
        if (!valid.hasMatch(row['xid']) || !unique.add(row['xid'])) {
          throw const FormatException();
        }
      }
      return Parcel(
        m['token'],
        m['owner'],
        m['platform'],
        m['time'],
        m['seq'],
        refs,
        w,
      );
    } catch (_) {
      throw const FormatException('交换包数据不完整，请在发送端重新导出。');
    }
  }
}

extension ExchangeStore on LocalStore {
  String get deviceId {
    final previous = read('exchangeDevice');
    if (previous != null) return previous;
    db.execute('INSERT OR IGNORE INTO preferences(k,v) VALUES(?,?)', [
      'exchangeDevice',
      _uid(),
    ]);
    return read('exchangeDevice')!;
  }

  List<({String token, String stamp, bool sending})> get exchanges => [
    for (final r in db.select(
      'SELECT token,stamp,sending FROM transfers ORDER BY n DESC',
    ))
      (
        token: r['token'] as String,
        stamp: r['stamp'] as String,
        sending: r['sending'] == 1,
      ),
  ];
  Parcel prepare(Workspace w, String platform) {
    if (activeRun != null) throw const FormatException('请先保存或放弃未结束的专注，避免遗漏用时。');
    if (!w.hasContent && exchanges.isEmpty) {
      throw const FormatException('这里还没有内容，可以先从另一台设备接收。');
    }
    final seq = int.parse(read('exchangeSeq') ?? '0') + 1;
    return Parcel(_uid(), deviceId, platform, stampNow(), seq, [
      for (final e in exchanges) e.token,
    ], _tag(w, deviceId));
  }

  void _rememberParcel(Parcel p, bool sending) {
    db.execute(
      'INSERT INTO transfers(token,stamp,sending,data) VALUES(?,?,?,?)',
      [
        p.token,
        stampNow(),
        sending ? 1 : 0,
        utf8.encode(jsonEncode(p.data.raw)),
      ],
    );
    db.execute(
      'DELETE FROM transfers WHERE n NOT IN (SELECT n FROM transfers ORDER BY n DESC LIMIT 10)',
    );
    write(sending ? 'exchangeSeq' : 'received-${p.owner}', p.serial.toString());
  }

  void sent(Parcel p) {
    db.execute('BEGIN IMMEDIATE');
    try {
      if (p.owner != deviceId ||
          p.serial <= int.parse(read('exchangeSeq') ?? '0') ||
          db
                  .select('SELECT COALESCE(MAX(rev),0) AS r FROM history')
                  .first['r'] !=
              revision) {
        throw const FormatException('文件已写出，但空间已变更。请重新打开并再次导出。');
      }
      _rememberParcel(p, true);
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void _checkParcel(Parcel p) {
    if (p.owner == deviceId) {
      throw const FormatException('这是本机导出的交换包，请在另一台设备上接收。');
    }
    if (exchanges.any((e) => e.token == p.token) ||
        p.serial <= int.parse(read('received-${p.owner}') ?? '0')) {
      throw const FormatException('这份交换包已经接收过，或已有更新版本。不会重复写入。');
    }
    if (activeRun != null) throw const FormatException('有未结束的专注，请先保存或放弃。');
  }

  ExchangePlan compare(Workspace local, Parcel p) {
    _checkParcel(p);
    Workspace? base;
    for (final key in p.parents) {
      final rows = db.select('SELECT data FROM transfers WHERE token=?', [key]);
      if (rows.isNotEmpty) {
        base = Workspace.decode(rows.first['data'] as Uint8List);
        break;
      }
    }
    return ExchangePlan(_tag(local, deviceId), p, base, revision);
  }

  Workspace accept(ExchangePlan plan) {
    if (plan.revision != revision) {
      throw const FormatException('核对期间本机内容有变化，请重新选择文件。');
    }
    final next = plan.result();
    return commit(
      next.raw,
      checkpoint: '接收交换包前',
      receive: () {
        _checkParcel(plan.parcel);
        _rememberParcel(plan.parcel, false);
        if (plan.replace) {
          write('space', '${revision + 1}');
          if (read('cloudId') != null) {
            write('cloudPause', 'restore');
            write('cloudReview', '1');
          }
        }
      },
    );
  }
}

bool _same(dynamic a, dynamic b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    return a.length == b.length &&
        a.keys.every((k) => b.containsKey(k) && _same(a[k], b[k]));
  }
  if (a is List && b is List) {
    return a.length == b.length && a.indexed.every((e) => _same(e.$2, b[e.$1]));
  }
  return a == b;
}

Workspace cloudSpace(Workspace w, String device, {bool local = false}) {
  final tagged = _tag(w, device);
  if (local) return tagged;
  final m = tagged.raw;
  for (final k in ['start', 'home', 'style', 'zoom', 'last', 'lastTask']) {
    m.remove(k);
  }
  for (final n in m['nodes']) {
    if (n['finishedDay'] == null) n.remove('finishedDay');
    for (final k in ['log', 'dailyMinutes', 'counts']) {
      if (n[k] is Map && n[k].isEmpty) n.remove(k);
    }
  }
  return _read(m);
}

String cloudToken() => _uid();

class _Ids {
  int next;
  final ids = <String, int>{};
  _Ids(Workspace local) : next = Draft(local).raw['next'] {
    for (final row in [...local.raw['nodes'], ...local.raw['slots']]) {
      ids[row['xid']] = row['id'];
    }
  }
  ObjectMap align(Workspace w) {
    final raw = Draft(w).raw;
    final remap = <int, int>{0: 0};
    for (final row in [...raw['nodes'], ...raw['slots']]) {
      final key = row['xid'] as String;
      remap[row['id']] = ids.putIfAbsent(key, () => next++);
    }
    for (final n in raw['nodes']) {
      for (final k in ['id', 'parent', 'link']) {
        if (n[k] != null) n[k] = remap[n[k]]!;
      }
    }
    for (final b in raw['slots']) {
      b['id'] = remap[b['id']]!;
      if (b['k'] == 1) b['tid'] = remap[b['tid']]!;
    }
    return raw;
  }
}

class Difference {
  final String label, left, right;
  final bool conflict;
  bool? takeOther;
  Difference(this.label, this.left, this.right, this.conflict)
    : takeOther = conflict ? null : true;
}

// Split task descriptions, completion, and each dated entry to merge independent
// work. A day's timetable is one unit to avoid introducing overlapping events.
class ExchangePlan {
  final Workspace local;
  final Parcel parcel;
  final int revision;
  final bool related;
  final List<Difference> changes = [];
  final _Ids _ids;
  late final ObjectMap here, there, base;
  late final bool sameContents;
  bool replace = false, approvedUnion = false;
  int additions = 0, edits = 0, removals = 0, kept = 0;
  int cursor = 0;
  bool reviewing = true;

  ExchangePlan(this.local, this.parcel, Workspace? ancestor, this.revision)
    : _ids = _Ids(local),
      related = ancestor != null {
    here = _ids.align(local);
    there = _ids.align(parcel.data);
    base = ancestor == null ? blank().raw : _ids.align(ancestor);
    ObjectMap comparable(Workspace w) {
      final raw = Draft(w).raw;
      for (final row in [...raw['nodes'], ...raw['slots']]) {
        row.remove('xid');
      }
      for (final k in [
        'next',
        'lastTask',
        'last',
        'start',
        'home',
        'style',
        'zoom',
      ]) {
        raw.remove(k);
      }
      return raw;
    }

    sameContents = _same(comparable(local), comparable(parcel.data));
    replace = !related && (!local.hasContent || sameContents);
    _build();
    reviewing = false;
  }
  bool get firstPair => !related && local.hasContent && !sameContents;
  int get unanswered => replace
      ? 0
      : changes.where((e) => e.conflict && e.takeOther == null).length;
  int get conflicts => changes.where((e) => e.conflict).length;
  bool get ready => (!firstPair || approvedUnion || replace) && unanswered == 0;

  dynamic _pick(
    String name,
    dynamic old,
    dynamic a,
    dynamic b,
    String Function(dynamic) text,
  ) {
    if (_same(a, b)) return a;
    if (_same(old, b)) {
      if (reviewing) kept++;
      return a;
    }
    final conflict = !_same(old, a);
    if (reviewing) {
      if (a == null) {
        additions++;
      } else if (b == null) {
        removals++;
      } else {
        edits++;
      }
      String display(dynamic v) => v == null ? '无此记录' : text(v);
      changes.add(Difference(name, display(a), display(b), conflict));
      return b;
    }
    final row = changes[cursor++];
    return row.takeOther == true ? b : a;
  }

  String _node(dynamic v) {
    final n = TaskNode(v);
    final parent = names[n.parent];
    return [
      if (parent != null) '上级 · $parent',
      n.title,
      if (n.body.isNotEmpty) n.body,
      if (n.files.isNotEmpty) '附件 · ${n.files.map((f) => f["name"]).join("、")}',
      if (n.goal > 1) '打卡目标 ${n.goal} 次',
      if (n.lead != null) n.lead == -1 ? '时段不提醒' : '时段提前 ${n.lead} 分钟',
      if (!n.inLibrary) ...[
        if (n.recurring) n.frequency,
        if (n.paused) '已暂停',
        if (n.begin != null) '开始 ${calendarDate(n.begin!)}',
        if (n.link != null) '关联 · ${names[n.link] ?? "文档"}',
        if (n.due != null) '截止 ${calendarDate(n.due!)}',
        '预计 ${n.minutes} 分钟 · ${["宽松", "引导", "严格"][n.mode]}',
        if (n.done) '已完成',
        if (n.actual != null) '累计 ${n.actual} 分钟',
      ],
    ].join('\n');
  }

  final names = <int, String>{};
  String _slots(dynamic v) => (v as List)
      .map(
        (s) =>
            '${clock(s["t"])}–${clock(s["t"] + s["len"])}  ${s["name"] ?? names[s["tid"]]} ${s["loc"] ?? ""}',
      )
      .join('\n');
  String _value(dynamic v) => v is String ? v : jsonEncode(v);
  String _settings(dynamic value) {
    final m = value as ObjectMap;
    if (m.isEmpty) return '使用默认值';
    if (m.containsKey('spans')) {
      final spans = m['spans'] as List;
      return spans.isEmpty
          ? '无跨期安排'
          : spans
                .map(
                  (s) =>
                      '${s["name"]}  ${calendarDate(s["from"])} 至 ${calendarDate(s["to"])}',
                )
                .join('\n');
    }
    if (m.containsKey('prefs')) {
      final p = SchedulePrefs(m['prefs']);
      return [
        '显示 ${clock(p.viewFrom)}–${clock(p.viewTo)} · ${p.academic ? "教学周" : "自然周"}',
        '排程 ${clock(p.from)}–${clock(p.to)} · ${p.horizon} 天 · 每天 ${p.cap} 段',
        '单段 ${p.piece} 分钟 · 间隔 ${p.gap} 分钟',
        for (final b in p.breaks) '休息 ${clock(b.$1)}–${clock(b.$2)}',
      ].join('\n');
    }
    return [
      if (m['term'] != null) '开学 ${calendarDate(m["term"])}',
      if (m['weeks'] != null) '${m["weeks"]} 周',
      for (final (i, t) in (m['templates'] as List).indexed)
        '${i == m["active"] ? "当前 · " : ""}${t["name"]}\n${(t["rows"] as List).join("、")}',
      for (final note in m['courseNotes'] ?? []) '$note',
    ].join('\n');
  }

  ObjectMap _dates(
    String label,
    Map? old,
    Map? a,
    Map? b,
    String Function(dynamic) fmt,
  ) {
    final values = <String, dynamic>{};
    for (final day in {...?a?.keys, ...?b?.keys, ...?old?.keys}) {
      final value = _pick(
        '$label · ${calendarDate(int.parse(day))}',
        old?[day],
        a?[day],
        b?[day],
        fmt,
      );
      if (value != null) values[day] = value;
    }
    return values;
  }

  ObjectMap _mergeNode(String label, ObjectMap old, ObjectMap a, ObjectMap b) {
    ObjectMap core(ObjectMap n) {
      final copy = ObjectMap.from(n);
      for (final k in [
        'dailyMinutes',
        'actual',
        'log',
        'counts',
        'done',
        'finishedDay',
      ]) {
        copy.remove(k);
      }
      return copy;
    }

    ObjectMap done(ObjectMap n) => {
      'done': n['done'] ?? false,
      'finishedDay': n['finishedDay'],
    };
    int other(ObjectMap n) => (n['actual'] ?? 0) - TaskNode(n).dated;
    final result = ObjectMap.from(
      _pick(label, core(old), core(a), core(b), _node),
    );
    final complete = _pick(
      '$label · 完成状态',
      done(old),
      done(a),
      done(b),
      (v) => v['done'] == true
          ? '完成 ${v["finishedDay"] == null ? "" : calendarDate(v["finishedDay"])}'
          : '待完成',
    );
    result['done'] = complete['done'];
    if (complete['finishedDay'] != null) {
      result['finishedDay'] = complete['finishedDay'];
    }
    final daily = _dates(
      '$label · 用时',
      old['dailyMinutes'],
      a['dailyMinutes'],
      b['dailyMinutes'],
      (v) => '$v 分钟',
    );
    Map checkins(ObjectMap row) {
      final n = TaskNode(row);
      return {
        for (final key in {...n.log.keys, ...n.counts.keys})
          key: {'status': n.log[key], 'count': n.counts[key]},
      };
    }

    final marks = _dates(
      '$label · 打卡',
      checkins(old),
      checkins(a),
      checkins(b),
      (v) => v == null
          ? '未打卡'
          : v['status'] == 'skip'
          ? '已跳过'
          : '打卡 ${v["count"] ?? 1} 次',
    );
    final log = <String, dynamic>{};
    final counts = <String, dynamic>{};
    for (final e in marks.entries) {
      if (e.value['status'] != null) log[e.key] = e.value['status'];
      if (e.value['count'] != null) counts[e.key] = e.value['count'];
    }
    if (counts.isNotEmpty) result['counts'] = counts;
    if (daily.isNotEmpty) result['dailyMinutes'] = daily;
    if (log.isNotEmpty) result['log'] = log;
    result['actual'] =
        _pick(
          '$label · 未注明日期的用时',
          other(old),
          other(a),
          other(b),
          (v) => '$v 分钟',
        ) +
        daily.values.cast<int>().fold(0, (a, b) => a + b);
    return result;
  }

  ObjectMap _build() {
    cursor = 0;
    final raw = ObjectMap.from(here);
    Map<int, ObjectMap> nodes(ObjectMap w) => {
      for (final n in w['nodes']) n['id'] as int: n as ObjectMap,
    };
    final a = nodes(here), b = nodes(there), o = nodes(base);
    for (final n in [...o.values, ...b.values, ...a.values]) {
      names[n['id']] = n['name'];
    }
    final output = <ObjectMap>[];
    for (final id in {...a.keys, ...b.keys, ...o.keys}) {
      final l = a[id], r = b[id], old = o[id];
      final n = TaskNode((l ?? r ?? old)!);
      final label =
          '${n.folder
              ? "文件夹"
              : n.doc
              ? "文档"
              : n.plan
              ? "计划"
              : "待办"} · ${n.title}';
      if (l != null &&
          r != null &&
          old != null &&
          n.todo &&
          TaskNode(r).todo &&
          TaskNode(old).todo) {
        output.add(_mergeNode(label, old, l, r));
      } else {
        final item = _pick(label, old, l, r, _node);
        if (item != null) output.add(item);
      }
    }
    raw['nodes'] = output;
    Map<String, List<ObjectMap>> days(ObjectMap w) {
      final map = <String, List<ObjectMap>>{};
      for (final s in w['slots']) {
        (map['${s["d"]}'] ??= []).add(s);
      }
      for (final items in map.values) {
        items.sort((x, y) => (x['t'] as int).compareTo(y['t']));
      }
      return map;
    }

    final calendar = _dates('日程', days(base), days(here), days(there), _slots);
    raw['slots'] = [for (final v in calendar.values) ...v as List];
    raw['reflections'] = _dates(
      '小记',
      base['reflections'],
      here['reflections'],
      there['reflections'],
      _value,
    );
    for (final (name, keys) in [
      ('跨期安排', ['spans']),
      ('教学周、作息和课程说明', ['templates', 'active', 'term', 'weeks', 'courseNotes']),
      ('时间轴与排程规则', ['prefs']),
    ]) {
      ObjectMap group(ObjectMap m) => {
        for (final k in keys)
          if (m[k] != null) k: m[k],
      };
      final result = _pick(
        name,
        group(base),
        group(here),
        group(there),
        _settings,
      );
      for (final k in keys) {
        raw.remove(k);
      }
      raw.addAll(result);
    }
    return raw;
  }

  Workspace result() {
    if (!ready) throw const FormatException('请先选好接收方式并处理冲突。');
    final raw = replace ? ObjectMap.from(there) : _build();
    raw['next'] = _ids.next;
    raw['lastTask'] = 0;
    for (final k in ['start', 'home', 'style', 'zoom', 'last']) {
      if (here.containsKey(k)) {
        raw[k] = here[k];
      } else {
        raw.remove(k);
      }
    }
    final seenSlots = <int>{};
    for (final s in raw['slots']) {
      if (!seenSlots.add(s['id'])) {
        throw const FormatException('同一时段移动到了不同日期，请统一相关日期的选择。');
      }
    }
    try {
      return _read(raw);
    } catch (_) {
      throw const FormatException(
        '所选内容有缺失的上级、关联文档或时段，不能安全合并。请调整选择或在原设备整理后重新导出。',
      );
    }
  }
}
