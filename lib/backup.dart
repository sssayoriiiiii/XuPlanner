import 'dart:convert';
import 'dart:typed_data';

typedef ObjectMap = Map<String, dynamic>;

bool validFileName(dynamic name) =>
    name is String &&
    name.length <= 150 &&
    !RegExp(r'[\\/:*?"<>|\x00-\x1f]').hasMatch(name) &&
    RegExp(r'^.+\.(jpg|jpeg|png|pdf)$', caseSensitive: false).hasMatch(name);
bool validPayload(String name, Uint8List raw) {
  if (raw.length > 2097152 || raw.length < 8) return false;
  final header = switch (name.split('.').last.toLowerCase()) {
    'pdf' => [37, 80, 68, 70, 45],
    'png' => [137, 80, 78, 71, 13, 10, 26, 10],
    'jpg' || 'jpeg' => [255, 216, 255],
    _ => <int>[],
  };
  return header.isNotEmpty && header.indexed.every((e) => raw[e.$1] == e.$2);
}

class TaskNode {
  final int id, parent, minutes, mode;
  final String title, body;
  final bool folder, done;
  final int? due, actual;
  int? get finishedDay => fields['finishedDay'];
  Map get daily => fields['dailyMinutes'] ?? const {};
  int spentOn(int d) => daily['$d'] ?? 0;
  int get dated => daily.values.cast<int>().fold(0, (a, b) => a + b);

  final ObjectMap fields;
  String get kind => folder ? 'folder' : fields['type'] ?? 'todo';
  bool get doc => kind == 'doc';
  bool get plan => kind == 'plan';
  bool get todo => kind == 'todo';
  bool get inLibrary => folder || doc;
  int? get link => fields['link'];
  int? get begin => fields['begin'];
  String get rule => fields['rule'] ?? '';
  bool get recurring => rule.isNotEmpty;
  bool get paused => fields['paused'] == true;
  int get interval => fields['interval'] ?? 1;
  List get weekdays => fields['days'] ?? const [];
  int get goal => fields['goal'] ?? 1;
  int? get lead => fields['lead'];
  List get files => fields['attachments'] ?? const [];
  Map get counts => fields['counts'] ?? const {};
  int tally(int d) => counts['$d'] ?? (status(d) == 'done' ? 1 : 0);
  int target(int d) => status(d) == 'done' ? tally(d) : goal;
  String progress(int d) => '${tally(d)}/${target(d)}';
  int get allChecks => {
    ...counts.keys,
    ...log.keys,
  }.fold<int>(0, (s, k) => s + tally(int.parse(k)));
  Map get log => fields['log'] ?? const {};
  String? status(int day) => log['$day'];
  bool occurs(int d) {
    if (!recurring || d < begin! || (due != null && d > due!)) return false;
    switch (rule) {
      case '每周':
        return weekdays.contains(d % 7);
      case '工作日':
        return d % 7 < 5;
      case '每月':
        final date = DateTime.utc(2026, 12, 14 + d);
        final first = DateTime.utc(2026, 12, 14 + begin!);
        final last = DateTime.utc(date.year, date.month + 1, 0).day;
        return date.day == first.day.clamp(1, last);
      case '间隔':
        return (d - begin!) % interval == 0;
      default:
        return true;
    }
  }

  int? upcoming(int day) {
    if (paused) return null;
    final from = day < begin! ? begin! : day;
    for (int d = from; d <= from + 370; d++) {
      if (due != null && d > due!) break;
      if (occurs(d)) return d;
    }
    return null;
  }

  String get frequency => rule == '每周'
      ? '每周${weekdays.map((d) => "一二三四五六日"[d]).join("、")}'
      : rule == '间隔'
      ? '每 $interval 天'
      : rule;
  bool checked(int day) => recurring ? status(day) == 'done' : done;
  bool actionable(int day) =>
      todo && (!recurring || (!paused && occurs(day) && status(day) != 'skip'));
  TaskNode(ObjectMap n)
    : fields = n,
      id = n['id'] as int,
      parent = n['parent'] as int,
      title = n['name'] as String,
      folder = n['folder'] as bool,
      body = n['body'] as String? ?? '',
      minutes = n['len'] as int? ?? 0,
      mode = n['mode'] as int? ?? 1,
      done = n['done'] as bool? ?? false,
      actual = n['actual'] as int?,
      due = n['due'] as int?;
}

class TimeBlock {
  final int id, color;
  final String teacher, section;
  final int day, start, minutes, kind;
  final int? taskId;
  final String title, location;
  TimeBlock(ObjectMap n, Map<int, TaskNode> nodes)
    : id = n['id'] as int,
      color = n['color'] as int? ?? 0,
      teacher = n['teacher'] as String? ?? '',
      section = n['section'] as String? ?? '',
      day = n['d'] as int,
      start = n['t'] as int,
      minutes = n['len'] as int,
      kind = n['k'] as int,
      taskId = n['k'] == 1 ? n['tid'] as int : null,
      title = n['k'] == 1 ? nodes[n['tid']]!.title : n['name'] as String,
      location = n['loc'] as String? ?? '';
  String get type => const ['事件', '任务', '课程'][kind];
  String get time => '${clock(start)} – ${clock(start + minutes)}';
}

String clock(int m) =>
    '${(m ~/ 60).toString().padLeft(2, '0')}:${(m % 60).toString().padLeft(2, '0')}';
String calendarDate(int d) {
  final t = DateTime.utc(2026, 12, 14 + d);
  return '${t.year}年${t.month}月${t.day}日  周${"一二三四五六日"[t.weekday - 1]}';
}

class SchedulePrefs {
  final int viewFrom, viewTo, from, to, gap, piece, horizon, cap;
  final bool academic;
  final List<(int, int)> breaks;
  SchedulePrefs([Map m = const {}])
    : viewFrom = m['viewFrom'] ?? 360,
      viewTo = m['viewTo'] ?? 1380,
      from = m['from'] ?? 480,
      to = m['to'] ?? 1260,
      gap = m['gap'] ?? 10,
      piece = m['piece'] ?? 45,
      horizon = m['horizon'] ?? 7,
      cap = m['cap'] ?? 3,
      academic = m['academic'] ?? true,
      breaks = [
        for (final pair
            in m['breaks'] ??
                [
                  [735, 840],
                  [1050, 1110],
                ])
          (pair[0] as int, pair[1] as int),
      ] {
    if (viewFrom < 0 ||
        viewTo > 1440 ||
        viewTo - viewFrom < 180 ||
        from < 0 ||
        to > 1440 ||
        to - from < 15 ||
        gap < 0 ||
        gap > 120 ||
        piece < 15 ||
        piece > 240 ||
        horizon < 1 ||
        horizon > 90 ||
        cap < 1 ||
        cap > 12 ||
        breaks.length > 12 ||
        breaks.any((p) => p.$1 < 0 || p.$2 > 1440 || p.$1 >= p.$2)) {
      throw const FormatException('请检查时间窗口、休息时段和排程上限。');
    }
  }
  ObjectMap json() => {
    'viewFrom': viewFrom,
    'viewTo': viewTo,
    'from': from,
    'to': to,
    'gap': gap,
    'piece': piece,
    'horizon': horizon,
    'cap': cap,
    'academic': academic,
    'breaks': [
      for (final b in breaks) [b.$1, b.$2],
    ],
  };
}

class Workspace {
  Map get reflections => raw['reflections'] ?? const {};
  late final SchedulePrefs prefs;
  List<ObjectMap> get spans =>
      (raw['spans'] as List? ?? const []).cast<ObjectMap>();
  bool get hasContent =>
      reflections.isNotEmpty ||
      nodes.isNotEmpty ||
      blocks.isNotEmpty ||
      spans.isNotEmpty ||
      (raw['courseNotes'] as List? ?? []).isNotEmpty;

  late final ObjectMap raw;
  final Map<int, TaskNode> nodes = {};
  final Map<int, List<TaskNode>> branches = {};
  final List<TimeBlock> blocks = [];
  final Map<int, List<TimeBlock>> timings = {};
  final List<String> templates = [];
  final List<List<String>> rows = [];
  late int active;
  int? firstId;
  int tasks = 0, completed = 0;
  Workspace._();
  List<TaskNode> children(int id) => branches[id] ?? const [];
  List<TaskNode> trail(int id) {
    final p = <TaskNode>[];
    while (id != 0) {
      final node = nodes[id]!;
      p.add(node);
      id = node.parent;
    }
    return p.reversed.toList();
  }

  static Workspace decode(Uint8List bytes) {
    if (bytes.length > 96000000) {
      throw const FormatException('备份超过 96 MB，请选择较小的备份。');
    }
    final raw = utf8.decode(bytes);
    final data = jsonDecode(raw);
    if (data is ObjectMap && data['format'] == 'xu-exchange-1') {
      throw const FormatException('这是双端交换包，请从「其他 → 双端交换」接收。');
    }
    if (data is! ObjectMap || !['xu-0.3', 'xu-0.4'].contains(data['format'])) {
      throw const FormatException('请选择「序」从「导入与备份」导出的 JSON 文件。');
    }
    return Workspace._().._read(data);
  }

  void _read(ObjectMap data) {
    raw = data;
    void check(bool ok, String message) {
      if (!ok) throw FormatException(message);
    }

    bool date(dynamic d) => d is int && d >= -720000 && d <= 2900000;
    check(
      (data['start'] == null || const [0, 1, 2, 3].contains(data['start'])) &&
          (data['style'] == null || const [0, 1].contains(data['style'])) &&
          (data['term'] == null || date(data['term'])) &&
          (data['weeks'] == null || data['weeks'] is int) &&
          (data['next'] == null || data['next'] is int) &&
          (data['courseNotes'] == null || data['courseNotes'] is List),
      '备份设置格式不正确。',
    );
    check([null, 0, 1, 2].contains(data['home']), '任务首页无效。');
    prefs = SchedulePrefs(data['prefs'] ?? const {});
    bool validDayKey(String k) {
      final v = int.tryParse(k);
      return date(v) && '$v' == k;
    }

    check(
      reflections.entries.every((e) => validDayKey(e.key) && e.value is String),
      '日记日期或内容无效',
    );
    for (final span in spans) {
      check(
        span['name'] is String &&
            date(span['from']) &&
            date(span['to']) &&
            span['from'] <= span['to'],
        '跨期安排格式无效。',
      );
    }
    final ids = <int>{};
    final nodesList = data['nodes'], slots = data['slots'];
    check(nodesList is List && slots is List, '缺少任务或排布清单。');
    for (final n in nodesList as List) {
      final item = TaskNode(n as ObjectMap);
      check(
        item.goal >= 1 &&
            item.goal <= 12 &&
            (item.lead == null || item.lead! >= -1 && item.lead! <= 1440),
        '打卡次数或提醒时间无效',
      );
      check(
        item.counts.entries.every(
          (e) =>
              validDayKey(e.key) &&
              e.value is int &&
              e.value >= 1 &&
              e.value <= 12,
        ),
        '打卡次数无效',
      );
      for (final f in item.files) {
        check(
          f is Map &&
              validFileName(f['name']) &&
              f['bytes'] is String &&
              f['bytes'].length <= 2796204 &&
              validPayload(f['name'], base64Decode(f['bytes'])),
          '附件无效，请核对文件。',
        );
      }
      check(item.id > 0 && ids.add(item.id), '发现重复或无效的任务编号。');
      check(
        item.folder ||
            (n['body'] is String &&
                item.minutes >= 0 &&
                item.minutes <= 6000000 &&
                item.mode >= 0 &&
                item.mode <= 2 &&
                (item.due == null || date(item.due))),
        '任务属性不完整。',
      );
      check(item.todo || item.inLibrary || item.plan, '未知条目类型');
      check(item.finishedDay == null || date(item.finishedDay), '完成日期无效');
      check(
        item.daily.entries.every(
              (e) =>
                  validDayKey(e.key) &&
                  e.value is int &&
                  e.value > 0 &&
                  e.value <= 6000000,
            ) &&
            (item.daily.isEmpty || item.dated <= (item.actual ?? 0)),
        '每日用时无效或超过累计用时',
      );
      if (item.begin != null) check(date(item.begin), '开始日期无效');
      if (item.recurring) {
        check(
          item.todo &&
              item.begin != null &&
              (item.due == null || item.due! >= item.begin!) &&
              ['每天', '工作日', '每周', '每月', '间隔'].contains(item.rule) &&
              item.interval >= 1 &&
              item.interval <= 365,
          '重复规则无效',
        );
        if (item.rule == '每周') {
          check(
            item.weekdays.isNotEmpty &&
                item.weekdays.every((x) => x is int && x >= 0 && x < 7),
            '星期无效',
          );
        }
      }
      check(
        item.log.entries.every(
          (e) =>
              int.tryParse(e.key) != null && ['done', 'skip'].contains(e.value),
        ),
        '重复记录无效',
      );
      nodes[item.id] = item;
      (branches[item.parent] ??= []).add(item);
      if (item.todo) {
        tasks++;
        if (item.done) completed++;
        firstId ??= item.id;
      }
    }
    for (final n in nodes.values) {
      if (n.link != null) {
        check(!n.inLibrary && nodes[n.link]?.doc == true, '关联文档不存在。');
      }
      if (n.parent != 0 && data['format'] == 'xu-0.4') {
        final p = nodes[n.parent];
        check(
          p != null && (n.inLibrary ? p.folder : n.todo && !p.inLibrary),
          '请将文档放在目录，待办放在计划或其他待办下。',
        );
      }
      var item = n, depth = 0;
      while (item.parent != 0) {
        final p = nodes[item.parent];
        if (p == null || ++depth >= 64 || (n.folder && !p.folder)) {
          throw const FormatException('目录指向丢失、存在循环或层级过深。');
        }
        item = p;
      }
    }
    if (nodes.containsKey(data['lastTask'])) firstId = data['lastTask'] as int;
    if (nodes.isNotEmpty) firstId ??= nodes.keys.first;
    for (final n in slots as List) {
      final s = n as ObjectMap;
      check(
        s['id'] is int && ids.add(s['id'] as int) && date(s['d']),
        '时间记录无效或重复。',
      );
      check(s['k'] != 1 || nodes[s['tid']]?.todo == true, '有时段指向不存在的任务。');
      final b = TimeBlock(s, nodes);
      check(
        b.start >= 0 &&
            b.minutes >= 15 &&
            b.start + b.minutes <= 1440 &&
            b.kind >= 0 &&
            b.kind <= 2,
        '时间或类别无效。',
      );
      blocks.add(b);
    }
    blocks.sort(
      (a, b) =>
          a.day == b.day ? a.start.compareTo(b.start) : a.day.compareTo(b.day),
    );
    for (final b in blocks) {
      if (b.taskId != null) (timings[b.taskId!] ??= []).add(b);
    }
    for (final t in data['templates'] as List) {
      templates.add(t['name'] as String);
      rows.add(List<String>.from(t['rows'] as List));
    }
    active = data['active'] as int;
    check(active >= 0 && active < templates.length, '找不到当前作息模板。');
  }
}
