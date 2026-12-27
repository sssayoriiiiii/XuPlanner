part of 'main.dart';

Future<SchedulePrefs?> showPolicy(BuildContext context, SchedulePrefs cfg) =>
    showDialog<SchedulePrefs>(
      context: context,
      builder: (_) => PolicyDialog(cfg),
    );

class PolicyDialog extends StatefulWidget {
  final SchedulePrefs cfg;
  const PolicyDialog(this.cfg, {super.key});
  @override
  State<PolicyDialog> createState() => _PolicyState();
}

class _PolicyState extends State<PolicyDialog> {
  late final cfg = widget.cfg;
  late bool academic = cfg.academic;
  late final fields = [
    for (final time in [cfg.viewFrom, cfg.viewTo, cfg.from, cfg.to])
      TextEditingController(text: clock(time)),
    for (final value in [cfg.piece, cfg.gap, cfg.horizon, cfg.cap])
      TextEditingController(text: '$value'),
    TextEditingController(
      text: cfg.breaks.map((p) => '${clock(p.$1)}-${clock(p.$2)}').join('\n'),
    ),
  ];
  String? error;
  @override
  void dispose() {
    for (final c in fields) {
      c.dispose();
    }
    super.dispose();
  }

  Widget input(int i, String label) => TextField(
    key: ValueKey('policy-$i'),
    controller: fields[i],
    keyboardType: i < 4
        ? TextInputType.datetime
        : i < 8
        ? TextInputType.number
        : TextInputType.multiline,
    decoration: field(label),
    minLines: i == 8 ? 2 : 1,
    maxLines: i == 8 ? 5 : 1,
  );
  Widget pair(int i, String a, String b) => Row(
    children: [
      Expanded(child: input(i, a)),
      const SizedBox(width: 10),
      Expanded(child: input(i + 1, b)),
    ],
  );
  void save() {
    try {
      int time(String v) =>
          parseClock(v) ?? (throw const FormatException('请按 07:00 的格式填写时间。'));
      final pauses = <List<int>>[];
      for (final row in fields[8].text.split(RegExp('[\\n,，]+'))) {
        if (row.trim().isEmpty) continue;
        final pair = row.split(RegExp('[-–—至]'));
        if (pair.length != 2) {
          throw const FormatException('每行填写一段休息时间，例如 12:00-13:30。');
        }
        pauses.add(pair.map(time).toList());
      }
      final m = <String, dynamic>{'academic': academic, 'breaks': pauses};
      for (final (i, k) in [
        'viewFrom',
        'viewTo',
        'from',
        'to',
        'piece',
        'gap',
        'horizon',
        'cap',
      ].indexed) {
        m[k] = i < 4
            ? time(fields[i].text)
            : int.tryParse(fields[i].text) ?? -1;
      }
      final result = SchedulePrefs(m);
      Navigator.pop(context, result);
    } catch (e) {
      setState(() => error = failure(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
    title: const Text('时间轴与排程'),
    content: SizedBox(
      width: 500,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          const Text('周表初始范围', style: bold),
          pair(0, '从', '到'),
          const Text('尽量在一屏显示这段时间，最少 3 小时。仍可滚动查看全天。', style: small),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('学期内显示教学周'),
            subtitle: const Text('关闭后显示自然周', style: small),
            value: academic,
            onChanged: (v) => setState(() => academic = v),
          ),
          const Text('自动排程', style: bold),
          pair(2, '最早开始', '最晚结束'),
          pair(4, '单段上限（分）', '间隔（分）'),
          pair(6, '排程天数', '每日新增段数'),
          const Text(
            '单段 15–240 分钟，间隔 0–120 分钟。可预排 1–90 天，每天最多新增 12 段。',
            style: small,
          ),
          input(8, '休息时间（可留空）'),
          const Text('每行一段，如 12:15-14:00。只影响后续建议，手动安排不受限。', style: small),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(onPressed: save, child: const Text('应用')),
    ],
  );
}

class RangeDialog extends StatefulWidget {
  final Window range;
  final ObjectMap? old;
  const RangeDialog(this.range, this.old, {super.key});
  @override
  State<RangeDialog> createState() => _RangeState();
}

class _RangeState extends State<RangeDialog> {
  late int from = widget.old?['from'] ?? widget.range.from,
      to = widget.old?['to'] ?? widget.range.to;
  late final name = TextEditingController(text: widget.old?['name']);
  String? error;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> pick(bool first) async {
    final v = await selectDate(context, first ? from : to);
    if (mounted && v != null) {
      setState(() {
        if (first) {
          from = v;
        } else {
          to = v;
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(widget.old == null ? '跨期安排' : '修改跨期安排'),
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          TextField(
            key: const Key('span-name'),
            autofocus: widget.old == null,
            controller: name,
            decoration: field('名称', hint: '如 寒假、实习、考试周'),
          ),
          OutlinedButton(
            onPressed: () => pick(true),
            child: Text('起  ${calendarDate(from)}'),
          ),
          OutlinedButton(
            onPressed: () => pick(false),
            child: Text('止  ${calendarDate(to)}'),
          ),
          const Text('包含首尾日期，作为全天标记显示。不会占用具体小时，也不计入待办完成率。', style: small),
          if (error != null)
            Text(error!, style: const TextStyle(color: Colors.red)),
        ],
      ),
    ),
    actions: [
      if (widget.old != null)
        TextButton(
          onPressed: () async {
            if (await confirm(context, '删除这条跨期安排？', '已有的课程和具体时段会保留。', '确认删除') &&
                context.mounted) {
              Navigator.pop(context, <String, dynamic>{});
            }
          },
          child: const Text('删除'),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          if (name.text.trim().isEmpty || to < from) {
            setState(() => error = '请填写名称并核对起止日期。');
            return;
          }
          Navigator.pop(context, <String, dynamic>{
            'name': name.text.trim(),
            'from': from,
            'to': to,
          });
        },
        child: const Text('保存安排'),
      ),
    ],
  );
}

extension _RangeUI on _ViewerState {
  Window get window => periodWindow(day, scale);
  String get periodName => ['年度', '月度', '本周', '当天'][scale.clamp(0, 3)];
  Future<void> policy() async {
    if (locked) return;
    final p = await showPolicy(context, data.prefs);
    if (p == null || !mounted) return;
    final error = change((d) {
      d.raw['prefs'] = p.json();
      return selected ?? 0;
    }, focus: false);
    if (error == null) {
      refresh(() {
        weekAnchor = null;
        fitWeek = true;
      });
    }
    notify(error ?? '已更新规则，已有安排保持不变');
  }

  Future<void> span([ObjectMap? old]) async {
    if (locked) return;
    final result = await showDialog<ObjectMap>(
      context: context,
      builder: (_) => RangeDialog(window, old),
    );
    if (result == null || !mounted) return;
    final i = old == null ? -1 : data.spans.indexOf(old);
    final err = change((d) {
      final list = d.raw['spans'] ??= <ObjectMap>[];
      if (i < 0) {
        list.add(result);
      } else if (result.isEmpty) {
        list.removeAt(i);
      } else {
        list[i] = result;
      }
      return selected ?? 0;
    }, focus: false);
    if (err == null && result.isNotEmpty) gotoDay(result['from'], scale);
    notify(err ?? (result.isEmpty ? '已删除跨期安排' : '已保存跨期安排'));
  }

  Future<void> periodPlan([TaskNode? n]) async {
    if (locked) return;
    final w = window;
    final saved = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => Editor(
        data,
        0,
        false,
        n,
        (entry) {
          final result = change((d) => d.put(entry), focus: false);
          return result;
        },
        plan: true,
        window: w,
      ),
    );
    if (!mounted) return;
    if (saved != null) gotoDay(saved, scale);
  }

  List<TaskNode> repeatsAt(int d) => courseOnly
      ? []
      : data.nodes.values
            .where(
              (x) =>
                  x.recurring &&
                  data.activeOn(x, d) &&
                  x.status(d) != 'skip' &&
                  !(data.timings[x.id]?.any((b) => b.day == d) ?? false),
            )
            .toList();
  List<TaskNode> plansIn(Window w) => data.nodes.values
      .where(
        (n) =>
            n.plan &&
            (n.begin ?? w.from) <= w.to &&
            (n.due ?? w.to) >= w.from &&
            !n.done,
      )
      .toList();
  List<ObjectMap> spansIn(Window w) =>
      data.spans.where((n) => n['from'] <= w.to && n['to'] >= w.from).toList();
  Widget agendaStrip() {
    final plans = plansIn(window), ranges = spansIn(window);
    final repeats = scale == 2
        ? [for (int d = window.from; d <= window.to; d++) ...repeatsAt(d)]
        : <TaskNode>[];
    return Material(
      color: const Color(0xfff6f8fe),
      child: InkWell(
        onTap: periodSheet,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: wide ? 24 : 12,
            vertical: 9,
          ),
          child: Row(
            children: [
              const Icon(Icons.flag_outlined, size: 18, color: blue),
              const SizedBox(width: 6),
              Text(
                '$periodName计划',
                style: bold.copyWith(fontSize: 14, color: blue),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  [
                    if (plans.isNotEmpty) '${plans.length} 项',
                    if (ranges.isNotEmpty)
                      '${ranges.first["name"]}${ranges.length == 1 ? "" : " 等 ${ranges.length} 项"}',
                    if (repeats.isNotEmpty) '${repeats.length} 次重复待办',
                    if (plans.isEmpty && ranges.isEmpty && repeats.isEmpty)
                      '计划与跨期安排',
                  ].join(' · '),
                  style: small,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const Icon(Icons.chevron_right, size: 18, color: grey),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> periodSheet() async {
    final plans = plansIn(window), ranges = spansIn(window);
    final result = await showModalBottomSheet<VoidCallback>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        void open(VoidCallback fn) => Navigator.pop(ctx, fn);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * .72,
            ),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 20),
              children: [
                Text('$periodName计划  ·  $caption', style: bold),
                const SizedBox(height: 10),
                if (!locked)
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      FilledButton.icon(
                        onPressed: () => open(() => periodPlan()),
                        icon: const Icon(Icons.add, size: 17),
                        label: const Text('新建计划'),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => open(() => span()),
                        icon: const Icon(Icons.date_range, size: 17),
                        label: const Text('跨期安排'),
                      ),
                    ],
                  ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('计划可逐步细化到日期和时段。跨期安排用于标出整段日期。', style: small),
                ),
                for (final n in plans)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.flag_outlined, color: blue),
                    title: Text(n.title),
                    subtitle: Text(
                      '${n.begin == null ? "不限" : monthDay(n.begin!)} – ${n.due == null ? "不限" : monthDay(n.due!)}  ·  ${data.children(n.id).length} 项下级',
                      style: small,
                    ),
                    onTap: () => open(() => jump(n.id)),
                    trailing: locked
                        ? null
                        : TextButton(
                            onPressed: () => open(() => periodPlan(n)),
                            child: const Text('调整范围'),
                          ),
                  ),
                for (final r in ranges)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.date_range, color: green),
                    title: Text(r['name']),
                    subtitle: Text(
                      '${calendarDate(r["from"])} 至 ${calendarDate(r["to"])}',
                      style: small,
                    ),
                    onTap: locked ? null : () => open(() => span(r)),
                  ),
                if (scale == 2)
                  for (int d = window.from; d <= window.to; d++)
                    for (final n in repeatsAt(d))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.repeat, color: grey),
                        title: Text(n.title),
                        subtitle: Text(
                          '${calendarDate(d)} · ${n.checked(d)
                              ? "已完成"
                              : n.goal > 1
                              ? n.progress(d)
                              : "未定时"}',
                        ),
                        onTap: () => open(() => gotoDay(d, 3)),
                      ),
              ],
            ),
          ),
        );
      },
    );
    if (mounted && result != null) result();
  }

  Widget repeatRow(TaskNode n, int d) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: IconButton(
      onPressed: locked || d > today
          ? null
          : () => occurrence(n, d, n.checked(d) ? null : 'done'),
      icon: Icon(
        n.checked(d) ? Icons.check_circle : Icons.circle_outlined,
        color: n.checked(d) ? green : blue,
      ),
    ),
    title: Text(n.title),
    subtitle: Text(
      '${n.frequency} · ${n.checked(d)
          ? "已完成"
          : n.goal > 1
          ? n.progress(d)
          : "未定时"}',
      style: small,
    ),
    onTap: () => jump(n.id),
    trailing: locked
        ? null
        : PopupMenuButton<String>(
            tooltip: '重复待办操作',
            onSelected: (v) {
              if (v == 'slot') {
                editSlot(d, task: n);
              } else if (v == 'focus') {
                focusOn(n);
              } else {
                occurrence(n, d, 'skip');
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(value: 'slot', child: Text('安排时间')),
              if (d == today && n.actionable(d))
                const PopupMenuItem(value: 'focus', child: Text('开始专注')),
              if (!n.checked(d) && n.tally(d) == 0)
                const PopupMenuItem(value: 'skip', child: Text('跳过这次')),
            ],
          ),
  );
}
