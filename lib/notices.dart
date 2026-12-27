import 'dart:convert';

import 'backup.dart';
import 'store.dart';
import 'timetable.dart';

const alertKinds = ['事件', '待办', '课程', '到期', '重复', '专注'];
const leadChoices = [0, 5, 10, 15, 30, 60];

String dayCards(Workspace w, int first, bool hide) {
  final days = <String, dynamic>{};
  for (var d = first; d < first + 7; d++) {
    final slots =
        w.blocks
            .where(
              (b) =>
                  b.day == d &&
                  (b.taskId == null ||
                      w.nodes[b.taskId]!.actionable(d) &&
                          !w.nodes[b.taskId]!.checked(d)),
            )
            .toList()
          ..sort((a, b) => a.start.compareTo(b.start));
    final ids = slots.map((b) => b.taskId).toSet();
    final tasks = w.nodes.values
        .where(
          (n) =>
              n.actionable(d) &&
              !n.checked(d) &&
              (n.recurring || n.due == d || ids.contains(n.id)),
        )
        .toList();
    String title(String s) => String.fromCharCodes(s.runes.take(54));
    days[dateOf(d).toIso8601String().substring(0, 10)] = {
      'tasks': tasks.isEmpty
          ? '今日待办已清空'
          : '${tasks.length} 项待办${hide ? '' : '  ·  ${title(tasks.first.title)}'}',
      'slots': [
        for (final b in slots)
          [
            b.start + b.minutes,
            '${clock(b.start)}   ${hide ? b.type : title(b.title)}',
          ],
      ],
    };
  }
  return jsonEncode(days);
}

class AlertPrefs {
  bool enabled, private;
  int minutes, at;
  final List<bool> kinds;
  AlertPrefs({
    this.enabled = false,
    this.private = false,
    this.minutes = 10,
    this.at = 540,
    List<bool>? values,
  }) : kinds = values ?? List.filled(6, true);
  String encode() => jsonEncode({
    'on': enabled,
    'private': private,
    'lead': minutes,
    'at': at,
    'k': kinds,
  });
  static AlertPrefs parse(String? raw) {
    if (raw != null) {
      try {
        final m = jsonDecode(raw);
        final v = List<bool>.from(m['k']);
        if (v.length == 6 &&
            leadChoices.contains(m['lead']) &&
            m['at'] >= 0 &&
            m['at'] < 1440) {
          return AlertPrefs(
            enabled: m['on'],
            private: m['private'],
            minutes: m['lead'],
            at: m['at'],
            values: v,
          );
        }
      } catch (_) {
        /* Unknown device settings default to disabled. */
      }
    }
    return AlertPrefs();
  }
}

class Notice {
  final int due, kind;
  final String body;
  const Notice(this.due, this.kind, this.body);
  DateTime get time => DateTime.fromMillisecondsSinceEpoch(due);
}

DateTime localTime(int day, int minute) {
  final d = dateOf(day);
  return DateTime(d.year, d.month, d.day, 0, minute);
}

List<Notice> buildNotices(
  Workspace w,
  AlertPrefs p,
  FocusRun? run,
  DateTime now,
) {
  if (!p.enabled) return [];
  final start = dayOf(now), end = start + 30;
  final current = now.millisecondsSinceEpoch;
  final rows = <Notice>[];
  void add(int due, int kind, String body) {
    if (due > current && p.kinds[kind]) {
      rows.add(
        Notice(
          due,
          kind,
          String.fromCharCodes(
            body.replaceAll(RegExp(r'[\r\n\t]+'), ' ').runes.take(160),
          ),
        ),
      );
    }
  }

  final assigned = <(int, int)>{};
  for (final b in w.blocks) {
    if (b.day < start || b.day > end || !p.kinds[b.kind]) continue;
    final n = w.nodes[b.taskId];
    if (n != null) {
      if (n.checked(b.day) || n.paused || n.status(b.day) == 'skip') continue;
      assigned.add((n.id, b.day));
    }
    if (n?.lead == -1) continue;
    final due = localTime(
      b.day,
      b.start - (n?.lead ?? p.minutes),
    ).millisecondsSinceEpoch;
    final where = b.location.isEmpty ? '' : ' · ${b.location}';
    add(due, b.kind, '${clock(b.start)}  ${b.title}$where');
  }
  if (p.kinds[3] || p.kinds[4]) {
    for (final n in w.nodes.values) {
      if (!n.todo || n.paused) continue;
      if (!n.recurring) {
        final d = n.due;
        if (p.kinds[3] &&
            !n.done &&
            d != null &&
            d >= start &&
            d <= end &&
            !assigned.contains((n.id, d))) {
          add(
            localTime(d, p.at).millisecondsSinceEpoch,
            3,
            '今天截止 · ${n.title}',
          );
        }
      } else if (p.kinds[4]) {
        for (int d = start; d <= end; d++) {
          if (n.occurs(d) &&
              n.status(d) == null &&
              !assigned.contains((n.id, d))) {
            add(
              localTime(d, p.at).millisecondsSinceEpoch,
              4,
              '今天待办 · ${n.title}',
            );
          }
        }
      }
    }
  }
  if (run != null &&
      run.running &&
      run.mode != 0 &&
      run.target > 0 &&
      w.nodes.containsKey(run.id)) {
    add(
      current + run.target * 60000 - run.elapsed(current),
      5,
      '专注目标已到 · ${w.nodes[run.id]!.title}',
    );
  }
  rows.sort(
    (a, b) =>
        a.due != b.due ? a.due.compareTo(b.due) : b.kind.compareTo(a.kind),
  );
  return rows;
}

// Keep simultaneous reminders together so they cannot replace one another.
List<Object> platformQueue(List<Notice> rows, AlertPrefs p) {
  final queue = <Object>[p.enabled];
  if (!p.enabled) return queue;
  for (int i = 0; i < rows.length && queue.length <= 256;) {
    final first = rows[i];
    int j = i + 1;
    while (j < rows.length && rows[j].due == first.due) {
      j++;
    }
    final count = j - i;
    final label = count > 1 ? '$count 项提醒' : alertKinds[first.kind];
    final text = p.private
        ? '请打开「序」查看安排'
        : [
            for (int k = i; k < j && k < i + 3; k++) rows[k].body,
            if (count > 3) '另有 ${count - 3} 项',
          ].join('  /  ');
    queue.add(<Object>[first.due, '序 · $label', text]);
    i = j;
  }
  return queue;
}
