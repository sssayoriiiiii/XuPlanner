import 'dart:convert';

import 'backup.dart';
import 'store.dart';
import 'timetable.dart';

class BatchSet {
  final Workspace source;
  final Set<int> roots = {}, all = {};
  BatchSet(this.source, Set<int> chosen) {
    for (final id in chosen) {
      if (!source.nodes.containsKey(id)) throw const FormatException('所选条目已失效');
      if (source.trail(id).any((n) => n.id != id && chosen.contains(n.id))) {
        continue;
      }
      roots.add(id);
      all.addAll(source.subtree(id));
    }
  }
  int get tasks => all.where((id) => source.nodes[id]!.todo).length;
  int get slots => source.blocks.where((b) => all.contains(b.taskId)).length;
  String get stats => '${all.length} 个条目（含 $tasks 项待办）、$slots 个关联时段';
  bool allows(int id) =>
      id == 0 ||
      (!all.contains(id) &&
          source.nodes.containsKey(id) &&
          roots.every((r) {
            final n = source.nodes[r]!, target = source.nodes[id]!;
            if (source.raw['format'] == 'xu-0.3') {
              return target.folder || !n.folder;
            }
            return n.inLibrary ? target.folder : n.todo && !target.inLibrary;
          }));
  ObjectMap move(int to) {
    if (roots.isEmpty || !allows(to)) {
      throw const FormatException('不能移入自身、下级或无效位置。');
    }
    final d = Draft(source);
    final used = source
        .children(to)
        .where((n) => !roots.contains(n.id))
        .map((n) => n.title)
        .toSet();
    var modified = false;
    for (final n in d.nodes) {
      if (!roots.contains(n['id'])) continue;
      if (!used.add(n['name'])) {
        throw FormatException('目标下存在重名「${n['name']}」，请先重命名。');
      }
      if (n['parent'] != to) modified = true;
      n['parent'] = to;
    }
    if (!modified) throw const FormatException('所选条目均已在这里。');
    d.raw['lastTask'] = roots.first;
    return d.raw;
  }

  ObjectMap delete() {
    if (roots.isEmpty) throw const FormatException('请先选择条目');
    final d = Draft(source)..remove(all);
    if (all.contains(d.raw['lastTask'])) d.raw['lastTask'] = 0;
    return d.raw;
  }

  ObjectMap subset() {
    final out = blank().raw;
    out['format'] = source.raw['format'];
    out['selection'] = true;
    out['nodes'] = [
      for (final n in source.raw['nodes'])
        if (all.contains(n['id']))
          <String, dynamic>{
            ...n as ObjectMap,
            if (roots.contains(n['id'])) 'parent': 0,
            if (n['link'] != null && !all.contains(n['link'])) 'link': null,
          },
    ];
    out['slots'] = [
      for (final s in source.raw['slots'])
        if (s['k'] == 1 && all.contains(s['tid'])) s,
    ];
    out['next'] = source.raw['next'];
    out['lastTask'] = roots.first;
    return out;
  }

  String markdown() {
    final buf = StringBuffer();
    void visit(TaskNode n, int level) {
      final heading = '#' * level.clamp(1, 6);
      buf.writeln(
        '$heading ${!n.todo ? "" : "[${n.done ? "x" : " "}] "}${n.title.replaceAll(RegExp(r"[\r\n]"), " ")}\n',
      );
      if (n.doc || n.plan) buf.writeln('${n.body}\n');
      if (n.todo) {
        if (n.recurring) buf.writeln(n.frequency);
        buf.writeln(
          '预计 ${n.minutes} 分钟 · 实际 ${n.actual ?? 0} 分钟${n.due == null ? "" : " · 截止 ${calendarDate(n.due!)}"}\n',
        );
        for (final b in source.timings[n.id] ?? <TimeBlock>[]) {
          buf.writeln('- ${calendarDate(b.day)}  ${b.time}  ${b.location}');
        }
        buf.writeln('\n${n.body}\n');
      }
      for (final child in source.children(n.id)) {
        visit(child, level + 1);
      }
    }

    for (final id in roots) {
      visit(source.nodes[id]!, 1);
    }
    return buf.toString();
  }

  List<int> bytes(bool md) =>
      utf8.encode(md ? markdown() : jsonEncode(subset()));
}

class MergePlan {
  final Draft draft;
  int skipped = 0, renamed = 0;
  MergePlan(Workspace local, Workspace part) : draft = Draft(local) {
    if (part.raw['selection'] != true || part.nodes.isEmpty) {
      throw const FormatException('请打开多选导出的 JSON。');
    }
    final remap = <int, int>{},
        used = <int, Set<String>>{
          0: local.children(0).map((n) => n.title).toSet(),
        };
    final byId = {for (final row in part.raw['nodes']) row['id']: row};
    void add(TaskNode n, int parent) {
      final names = used[parent] ??= {};
      var name = n.title, i = 2;
      while (!names.add(name)) {
        name = '${n.title} (${i++})';
      }
      if (name != n.title) renamed++;
      final copy = Map<String, dynamic>.from(byId[n.id] as Map)
        ..remove('id')
        ..remove('xid');
      copy['parent'] = parent;
      copy['name'] = name;
      final id = draft.put(copy);
      remap[n.id] = id;
      for (final c in part.children(n.id)) {
        add(c, id);
      }
    }

    for (final n in part.children(0)) {
      add(n, 0);
    }
    for (final n in part.nodes.values) {
      if (n.link != null) draft.at(remap[n.id]!)['link'] = remap[n.link];
    }
    final slots = draft.raw['slots'] as List;
    for (final b in part.blocks) {
      if (b.kind != 1 ||
          slots.any(
            (s) =>
                s['d'] == b.day &&
                overlap(b.start, b.minutes, s['t'], s['len']),
          )) {
        skipped++;
        continue;
      }
      slots.add({
        'id': draft.raw['next']++,
        'k': 1,
        'tid': remap[b.taskId],
        'd': b.day,
        't': b.start,
        'len': b.minutes,
        'loc': b.location,
        'color': b.color,
      });
    }
    draft.raw['lastTask'] = remap.values.first;
  }
}

typedef Suggestion = ({
  TaskNode task,
  int? day,
  int? start,
  int minutes,
  String note,
});
typedef Window = ({int from, int to});
Window periodWindow(int day, int level) {
  final t = dateOf(day);
  return switch (level) {
    0 => (
      from: dayOf(DateTime.utc(t.year)),
      to: dayOf(DateTime.utc(t.year + 1)) - 1,
    ),
    1 => (
      from: dayOf(DateTime.utc(t.year, t.month)),
      to: dayOf(DateTime.utc(t.year, t.month + 1)) - 1,
    ),
    2 => (from: monday(day), to: monday(day) + 6),
    _ => (from: day, to: day),
  };
}

int naturalWeek(int d) {
  final thursday = dateOf(monday(d) + 3);
  return (monday(d) - monday(dayOf(DateTime.utc(thursday.year, 1, 4)))) ~/ 7 +
      1;
}

extension Availability on Workspace {
  bool activeOn(TaskNode n, int day) {
    if (!n.occurs(day) || n.paused) return false;
    for (final a in trail(n.id).where((x) => x.plan)) {
      if (a.done ||
          (a.begin != null && day < a.begin!) ||
          (a.due != null && day > a.due!)) {
        return false;
      }
    }
    return true;
  }

  int allocated(int id) =>
      timings[id]?.fold<int>(0, (s, b) => s + b.minutes) ?? 0;
  int remaining(TaskNode n) {
    final booked = allocated(n.id), used = n.actual ?? 0;
    return n.minutes - (booked > used ? booked : used);
  }

  bool eligible(TaskNode t) {
    if (t.inLibrary || t.done || t.paused || t.minutes < 15) return false;
    if (t.plan && children(t.id).isNotEmpty) return false;
    if (trail(t.id).any((x) => x.plan && x.done)) return false;
    return t.recurring || remaining(t) >= 15;
  }
}

// Tentative slots live in a separate occupancy map until individually accepted.
List<Suggestion> propose(
  Workspace data,
  Set<int> ids,
  DateTime now,
  int cap, {
  SchedulePrefs? config,
  int? since,
}) {
  final cfg = config ?? data.prefs;
  final today = dayOf(now);
  final first = since != null && since > today ? since : today;
  final end = first + cfg.horizon - 1;
  final tasks = data.nodes.values
      .where((n) => ids.contains(n.id) && data.eligible(n))
      .toList();
  final windows = <int, Window>{};
  for (final t in tasks) {
    var a = first, b = end;
    for (final n in data.trail(t.id).where((x) => x.id == t.id || x.plan)) {
      if (n.begin != null && n.begin! > a) a = n.begin!;
      if (n.due != null && n.due! < b) b = n.due!;
    }
    windows[t.id] = (from: a, to: b);
  }
  tasks.sort((a, b) {
    final byDate = windows[a.id]!.to.compareTo(windows[b.id]!.to);
    if (byDate != 0) return byDate;
    if (a.recurring != b.recurring) return a.recurring ? -1 : 1;
    if (a.mode != b.mode) return b.mode - a.mode;
    return a.id.compareTo(b.id);
  });
  final busy = <int, List<(int, int)>>{}, counts = <int, int>{};
  for (final b in data.blocks) {
    (busy[b.day] ??= []).add((b.start, b.minutes));
  }
  final left = {for (final n in tasks) n.id: data.remaining(n)};
  final out = <Suggestion>[];
  final hadDay = <int>{};
  // Rotate between selected tasks before giving one item another session.
  for (int day = first; day <= end; day++) {
    final times = busy[day] ??= [];
    final repeats = <int, int>{};
    for (final n in tasks.where((x) => x.recurring)) {
      if (data.activeOn(n, day) && n.status(day) == null) {
        final old = (data.timings[n.id] ?? <TimeBlock>[])
            .where((x) => x.day == day)
            .fold(0, (m, b) => m + b.minutes);
        if (old < n.minutes) repeats[n.id] = n.minutes - old;
      }
    }
    var changed = true;
    while (changed && (counts[day] ?? 0) < cap) {
      changed = false;
      for (final n in tasks) {
        if ((counts[day] ?? 0) >= cap) break;
        final w = windows[n.id]!;
        if (day < w.from || day > w.to) continue;
        final pool = n.recurring ? repeats : left;
        final need = pool[n.id] ?? 0;
        if (need < 15) continue;
        int wanted = need.clamp(15, cfg.piece);
        if (need > wanted && need - wanted < 15 && need >= 30) {
          wanted = need - 15;
        }
        var best = 0, at = 0;
        for (int t = cfg.from; t + 15 <= cfg.to; t += 5) {
          if (day == today && t <= now.hour * 60 + now.minute) continue;
          int available = cfg.to - t;
          void trim(int start, int stop) {
            if (t >= stop) return;
            if (start - t < available) available = start - t;
          }

          for (final p in cfg.breaks) {
            trim(p.$1, p.$2);
          }
          for (final p in times) {
            trim(p.$1 - cfg.gap, p.$1 + p.$2 + cfg.gap);
          }
          if (available < 15) continue;
          var len = available < wanted ? available : wanted;
          if (need > len && need - len < 15) {
            len = need - 15;
          }
          if (len >= 15 && len > best) {
            best = len;
            at = t;
          }
          if (best == wanted) break;
        }
        if (best == 0) continue;
        times.add((at, best));
        pool[n.id] = need - best;
        counts[day] = (counts[day] ?? 0) + 1;
        hadDay.add(n.id);
        changed = true;
        out.add((task: n, day: day, start: at, minutes: best, note: ''));
      }
    }
    for (final n in tasks.where((n) => repeats.containsKey(n.id))) {
      hadDay.add(n.id);
      if (repeats[n.id]! > 0) {
        out.add((
          task: n,
          day: null,
          start: null,
          minutes: repeats[n.id]!,
          note: '${calendarDate(day)} 未排完',
        ));
      }
    }
  }
  for (final n in tasks) {
    if (!n.recurring && left[n.id]! > 0) {
      out.add((
        task: n,
        day: null,
        start: null,
        minutes: left[n.id]!,
        note: '计划范围或每日上限内没有更多空档',
      ));
    } else if (n.recurring && !hadDay.contains(n.id)) {
      out.add((
        task: n,
        day: null,
        start: null,
        minutes: 0,
        note: '所选时间内没有待安排的重复日期',
      ));
    }
  }
  return out;
}

ObjectMap applySchedule(Workspace w, List<Suggestion> chosen) {
  final d = Draft(w);
  final slots = d.raw['slots'] as List;
  final planTasks = <int, int>{};
  for (final row in chosen) {
    final day = row.day, start = row.start, n = row.task;
    if (day == null ||
        start == null ||
        row.minutes < 15 ||
        !w.eligible(n) ||
        slots.any(
          (s) => s['d'] == day && overlap(start, row.minutes, s['t'], s['len']),
        )) {
      throw const FormatException('建议已失效或时段发生冲突，请重新预览。');
    }
    final tid = n.plan
        ? planTasks.putIfAbsent(
            n.id,
            () => d.put({
              ...item(n.id, '${n.title} · 分次执行'),
              'len': n.minutes,
              'due': n.due,
              'link': n.link,
            }),
          )
        : n.id;
    slots.add({
      'id': d.raw['next']++,
      'k': 1,
      'tid': tid,
      'd': day,
      't': start,
      'len': row.minutes,
      'loc': '',
      'auto': true,
    });
  }
  return d.raw;
}
