import 'backup.dart';
import 'timetable.dart';

class DayReport {
  final int day;
  final String note;
  final Map<TaskNode, int> booked = {}, used = {};
  final List<TaskNode> finished = [],
      checked = [],
      skipped = [],
      pending = [],
      due = [];
  DayReport(this.day, this.note);
  int get planned => booked.values.fold(0, (s, m) => s + m);
  int get spent => used.values.fold(0, (s, m) => s + m);
  int get hits =>
      {...checked, ...pending}.fold<int>(0, (s, n) => s + n.tally(day));
  int get count => finished.length + hits;
  Set<TaskNode> get tasks => {
    ...finished,
    ...checked,
    ...pending,
    ...skipped,
    ...due,
    ...used.keys,
    ...booked.keys,
  };
  String detail(TaskNode t) => [
    if (finished.contains(t) || checked.contains(t)) '已完成',
    if ((pending.contains(t) || checked.contains(t)) && t.target(day) > 1)
      '打卡 ${t.progress(day)}',
    if (pending.contains(t) && t.tally(day) == 0) '未打卡',
    if (skipped.contains(t)) '跳过',
    if (due.contains(t)) '当日截止 · 尚未完成',
    if (booked.containsKey(t)) '安排 ${booked[t]} 分钟',
    if (used.containsKey(t)) '投入 ${used[t]} 分钟',
  ].join(' · ');
}

class PeriodReport {
  final int first, last;
  final List<DayReport> days;
  int undated = 0;
  int get spent => days.fold(0, (s, d) => s + d.spent);
  int get planned => days.fold(0, (s, d) => s + d.planned);
  int get count => days.fold(0, (s, d) => s + d.count);
  int get active => days.where((d) => d.spent > 0 || d.count > 0).length;
  int get repeats => days.fold(0, (s, d) => s + d.hits);
  int get skips => days.fold(0, (s, d) => s + d.skipped.length);
  int get pending => days.fold(0, (s, d) => s + d.pending.length);
  Map<TaskNode, int> get totals {
    final out = <TaskNode, int>{};
    for (final d in days) {
      for (final e in d.used.entries) {
        out[e.key] = (out[e.key] ?? 0) + e.value;
      }
    }
    return out;
  }

  factory PeriodReport(Workspace data, int anchor, int scale, int now) {
    final t = dateOf(anchor);
    final first = scale == 1
        ? anchor
        : scale == 2
        ? monday(anchor)
        : dayOf(DateTime.utc(t.year, t.month));
    final last = scale == 1
        ? anchor
        : scale == 2
        ? first + 6
        : dayOf(DateTime.utc(t.year, t.month + 1)) - 1;
    return PeriodReport._(data, first, last, now);
  }
  PeriodReport._(Workspace w, this.first, this.last, int now)
    : days = [
        for (int d = first; d <= last; d++)
          DayReport(d, w.reflections['$d'] ?? ''),
      ] {
    for (final b in w.blocks) {
      if (b.kind != 1 || b.day < first || b.day > last) continue;
      final n = w.nodes[b.taskId]!;
      if (!n.todo) continue;
      final map = days[b.day - first].booked;
      map[n] = (map[n] ?? 0) + b.minutes;
    }
    for (final n in w.nodes.values.where((n) => n.todo)) {
      undated += (n.actual ?? 0) - n.dated;
      for (final day in days) {
        final d = day.day;
        if (n.spentOn(d) > 0) day.used[n] = n.spentOn(d);
        if (n.done && !n.recurring && n.finishedDay == d) day.finished.add(n);
        if (!n.done && !n.recurring && n.due == d) day.due.add(n);
        // Explicit history survives a later change of repetition rule.
        if (n.status(d) == 'done') {
          day.checked.add(n);
        } else if (n.status(d) == 'skip') {
          day.skipped.add(n);
        } else if (n.tally(d) > 0 || d <= now && !n.paused && n.occurs(d)) {
          day.pending.add(n);
        }
      }
    }
  }

  String get title {
    if (first == last) return calendarDate(first);
    final a = dateOf(first), b = dateOf(last);
    if (days.length > 7) return '${a.year}年${a.month}月';
    return '${a.year}年${a.month}/${a.day} – ${a.year == b.year ? "" : "${b.year}年"}${b.month}/${b.day}';
  }

  String markdown() {
    final buf = StringBuffer('# 序 · $title 回顾\n\n');
    buf.writeln(
      '待办安排 $planned 分钟，记录投入 $spent 分钟。完成单次待办 ${count - repeats} 项，重复打卡 $repeats 次，跳过 $skips 次。',
    );
    buf.writeln('仅统计有日期的记录。未打卡按当前重复规则推算至今天。');
    for (final d in days) {
      if (d.tasks.isEmpty && d.note.isEmpty) continue;
      buf.writeln('\n## ${calendarDate(d.day)}\n');
      for (final n in d.tasks) {
        final title = n.title.replaceAll(RegExp(r'[\r\n]+'), ' ');
        buf.writeln('- $title · ${d.detail(n)}');
      }
      if (d.note.isNotEmpty) buf.writeln('\n${d.note}');
    }
    return buf.toString();
  }
}
