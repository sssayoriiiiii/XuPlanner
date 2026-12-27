part of 'main.dart';

extension _PlanActions on _ViewerState {
  Future<void> readSheet() async {
    if (locked || busy) return;
    refresh(() => busy = true);
    try {
      Uint8List? bytes;
      if (Platform.isWindows) {
        final path = await bridge.invokeMethod<String>('pdf');
        if (path == null) return;
        final file = File(path);
        if (await file.length() > 2097152) {
          throw const FormatException('请选用 2 MB 内的课表 PDF。');
        }
        bytes = await file.readAsBytes();
      } else {
        bytes = await bridge.invokeMethod<Uint8List>('pdf');
      }
      if (bytes == null) return;
      final sheet = await compute(parsePdf, bytes);
      if (mounted) await preferences(sheet);
    } catch (e) {
      notify(e is FormatException ? failure(e) : '无法解析这份课表，请选择教务系统导出的文字 PDF。');
    } finally {
      if (mounted) refresh(() => busy = false);
    }
  }

  Future<void> preferences([Sheet? sheet]) async {
    final result = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SemesterDialog(data, locked, sheet, updatePlan),
    );
    if (result == null || !mounted) return;
    if (sheet == null) {
      notify('已保存学期与作息');
      return;
    }
    final term = termOf(data)!;
    final d =
        today >= term &&
            today < term + 7 * (data.raw['weeks'] as int) &&
            data.blocks.any((b) => monday(b.day) == monday(today))
        ? today
        : data.blocks
                  .where((b) => b.kind == 2 && b.day >= term)
                  .firstOrNull
                  ?.day ??
              term;
    enterPlanner(d);
    notify('课表已保存，新增 $result 个时段');
  }

  Future<void> editSlot(
    int d, {
    TimeBlock? old,
    TaskNode? task,
    int? start,
  }) async {
    if (locked) return;
    final oldIds = data.blocks.map((b) => b.id).toSet();
    final date = await showDialog<int>(
      context: context,
      barrierDismissible: false,
      builder: (_) => SlotDialog(data, d, old, task, start, updatePlan),
    );
    if (!mounted || date == null) return;
    if (tab != 1) {
      enterPlanner(date);
    } else {
      refresh(() {
        day = date;
        courseOnly = false;
        search.clear();
        if (scale == 0 || scale == 1) scale = 3;
      });
    }
    final saved = data.blocks
        .where((b) => b.id == old?.id || !oldIds.contains(b.id))
        .firstOrNull;
    if (scale == 2 && saved != null) {
      weekAnchor = null;
      targetMinute = (saved.start - 60).clamp(0, 1440);
    }
    notify('已保存 ${calendarDate(date)} 的安排');
  }

  Future<void> inspect(TimeBlock b) async {
    final op = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: Text(b.title),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${b.type}   ·   ${calendarDate(b.day)}', style: small),
            const SizedBox(height: 10),
            Text(b.time, style: bold.copyWith(fontSize: 23)),
            if (b.section.isNotEmpty) Text(b.section),
            if (b.location.isNotEmpty) Text('地点  ${b.location}'),
            if (b.teacher.isNotEmpty) Text('教师  ${b.teacher}'),
            if (b.kind == 1 &&
                !locked &&
                (!data.nodes[b.taskId]!.recurring ||
                    b.day <= today && data.nodes[b.taskId]!.occurs(b.day)))
              TextButton.icon(
                onPressed: () => Navigator.pop(ctx, 'done'),
                icon: const Icon(Icons.task_alt),
                label: Text(
                  data.nodes[b.taskId]!.checked(b.day)
                      ? '撤销完成'
                      : data.nodes[b.taskId]!.goal > 1
                      ? '打卡一次 · ${data.nodes[b.taskId]!.progress(b.day)}'
                      : '标为完成',
                ),
              ),
            if (!locked &&
                b.kind == 1 &&
                b.day == today &&
                data.nodes[b.taskId]!.actionable(today))
              TextButton.icon(
                onPressed: () => Navigator.pop(ctx, 'focus'),
                icon: const Icon(Icons.play_circle_outline),
                label: Text('专注 ${b.minutes} 分钟'),
              ),
            if (b.kind == 1) Text('任务  ${data.path(b.taskId!)}', style: small),
            const SizedBox(height: 14),
            if (b.kind == 1)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'task'),
                child: const Text('查看任务'),
              ),
            if (tab != 1 || scale != 2)
              TextButton(
                onPressed: () => Navigator.pop(ctx, 'week'),
                child: const Text('在周视图中查看'),
              ),
          ],
        ),
        actions: [
          if (!locked) ...[
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'remove'),
              child: const Text('移除此时段', style: TextStyle(color: Colors.red)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'edit'),
              child: const Text('编辑'),
            ),
          ],
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    if (!mounted || op == null) return;
    if (op == 'focus') {
      await focusOn(data.nodes[b.taskId]!, duration: b.minutes);
      return;
    }
    if (op == 'done') {
      final n = data.nodes[b.taskId]!;
      if (n.recurring) {
        occurrence(n, b.day, n.checked(b.day) ? null : 'done');
      } else {
        toggle(n);
      }
      return;
    }
    if (op == 'task') {
      jump(b.taskId!);
      return;
    }
    if (op == 'week') {
      enterPlanner(b.day);
      targetMinute = (b.start - 60).clamp(0, 1440);
      return;
    }
    if (op == 'edit') {
      await editSlot(b.day, old: b);
      return;
    }
    if (await confirm(
          context,
          '移除「${b.title}」？',
          '只移除本次安排。任务本身和其他日期的安排都会保留。',
          '移除',
        ) &&
        mounted) {
      final error = change(
        (d) {
          (d.raw['slots'] as List).removeWhere((s) => s['id'] == b.id);
          return selected ?? 0;
        },
        focus: false,
        reason: '移除「${b.title}」前',
      );
      notify(error ?? '已移除本次安排');
    }
  }
}

class SlotDialog extends StatefulWidget {
  final Workspace data;
  final int day;
  final TimeBlock? old;
  final TaskNode? task;
  final int? start;
  final ValueChanged<ObjectMap> save;
  const SlotDialog(
    this.data,
    this.day,
    this.old,
    this.task,
    this.start,
    this.save, {
    super.key,
  });
  @override
  State<SlotDialog> createState() => _SlotDialogState();
}

class _SlotDialogState extends State<SlotDialog> {
  late final old = widget.old;
  late int d = widget.day, kind = old?.kind ?? (widget.task == null ? 0 : 1);
  late int? task = widget.task?.id ?? old?.taskId;
  late final name = TextEditingController(text: old?.title),
      room = TextEditingController(text: old?.location);
  late final begin = widget.start ?? old?.start ?? 840;
  late final start = TextEditingController(text: clock(begin)),
      end = TextEditingController(
        text: clock(
          (begin +
                  (old?.minutes ??
                      (widget.task?.minutes == null || widget.task!.minutes == 0
                          ? 60
                          : widget.task!.minutes.clamp(15, 1440))))
              .clamp(15, 1440),
        ),
      );
  String? error;
  @override
  void dispose() {
    for (final c in [name, room, start, end]) {
      c.dispose();
    }
    super.dispose();
  }

  void warn(String message) => setState(() => error = message);
  void save() {
    final s = parseClock(start.text), e = parseClock(end.text);
    if (kind == 1 && task == null) return warn('请先选择一个任务。');
    if (kind != 1 && name.text.trim().isEmpty) return warn('请填写名称。');
    if (s == null || e == null || e - s < 15) {
      return warn('请使用 24 小时制，时段至少 15 分钟且不跨天。');
    }
    final hit = widget.data.blocks.where(
      (b) =>
          b.day == d &&
          b.id != old?.id &&
          overlap(b.start, b.minutes, s, e - s),
    );
    if (hit.isNotEmpty) {
      return warn('与「${hit.first.title}」${hit.first.time} 重叠，请换一个时段。');
    }
    try {
      final draft = Draft(widget.data);
      final slots = draft.raw['slots'] as List;
      ObjectMap? previous;
      if (old != null) {
        previous = slots.firstWhere((r) => r['id'] == old!.id) as ObjectMap;
        slots.remove(previous);
      }
      slots.add({
        'id': old?.id ?? draft.raw['next']++,
        if (previous?['xid'] != null) 'xid': previous!['xid'],
        'k': kind,
        'd': d,
        't': s,
        'len': e - s,
        if (kind == 1) 'tid': task,
        if (kind != 1) 'name': name.text.trim(),
        'loc': room.text.trim(),
        'color': old?.color ?? (kind == 0 ? 3 : 1),
        if (kind == 2 && old != null) ...{
          'teacher': old!.teacher,
          if (previous?['batch'] != null) 'batch': previous!['batch'],
          if (s == old!.start && e - s == old!.minutes) 'section': old!.section,
        },
      });
      widget.save(draft.raw);
      Navigator.pop(context, d);
    } catch (e) {
      warn(failure(e));
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
    title: Text(
      old != null
          ? '编辑时段'
          : widget.task != null
          ? '安排时间'
          : '新建安排',
    ),
    content: SizedBox(
      width: 460,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (old == null && widget.task == null)
            DropdownButtonFormField<int>(
              initialValue: kind,
              decoration: field('类别'),
              isExpanded: true,
              items: [
                for (final (i, v) in ['独立事件', '关联任务', '课程'].indexed)
                  DropdownMenuItem(value: i, child: Text(v)),
              ],
              onChanged: (v) => setState(() => kind = v!),
            )
          else
            Text(['独立事件', '关联任务', '课程'][kind], style: small),
          const SizedBox(height: 14),
          if (kind == 1)
            DropdownButtonFormField<int>(
              isExpanded: true,
              initialValue: task,
              decoration: field(widget.data.tasks == 0 ? '请先创建任务' : '选择任务'),
              items: [
                for (final t in widget.data.nodes.values)
                  if (t.todo)
                    DropdownMenuItem(
                      value: t.id,
                      child: Text(
                        widget.data.path(t.id),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
              ],
              onChanged: (v) => setState(() {
                task = v;
                if (old == null && v != null) {
                  final a = parseClock(start.text) ?? 840;
                  end.text = clock(
                    (a +
                            (widget.data.nodes[v]!.minutes == 0
                                ? 60
                                : widget.data.nodes[v]!.minutes.clamp(
                                    15,
                                    1440,
                                  )))
                        .clamp(15, 1440),
                  );
                }
              }),
            )
          else
            TextField(
              key: const Key('event'),
              controller: name,
              decoration: field(
                kind == 2 ? '课程名称' : '事件名称',
                hint: kind == 0 ? '例如 老友聚餐' : null,
              ),
            ),
          TextButton.icon(
            onPressed: () async {
              final choice = await selectDate(context, d);
              if (choice != null && mounted) setState(() => d = choice);
            },
            icon: const Icon(Icons.today_outlined),
            label: Text(calendarDate(d)),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const Key('start'),
                  controller: start,
                  keyboardType: TextInputType.datetime,
                  decoration: field('开始'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const Key('end'),
                  controller: end,
                  keyboardType: TextInputType.datetime,
                  decoration: field('结束'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          TextField(controller: room, decoration: field('地点（可选）')),
          const SizedBox(height: 12),
          Text(
            kind == 1 ? '同一任务可以分多次安排，移除时段不会删除任务。' : '独立事件与课程只占用时间，不计入任务完成率。',
            style: small,
          ),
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
      FilledButton(onPressed: save, child: const Text('保存安排')),
    ],
  );
}

class SemesterDialog extends StatefulWidget {
  final Workspace data;
  final bool locked;
  final Sheet? sheet;
  final ValueChanged<ObjectMap> save;
  const SemesterDialog(
    this.data,
    this.locked,
    this.sheet,
    this.save, {
    super.key,
  });
  @override
  State<SemesterDialog> createState() => _SemesterState();
}

class _SemesterState extends State<SemesterDialog> {
  late final data = widget.data, sheet = widget.sheet;
  late final selected = sheet?.lessons.toSet() ?? <Lesson>{};
  late final date = DateTime.utc(sheet?.year ?? 2026, 9, 1);
  late int term = termOf(data) ?? (dayOf(date) + (-dayOf(date)) % 7);
  late final times = TextEditingController(text: defaultTimes(data));
  late final duration = TextEditingController(
    text: '${data.raw['weeks'] ?? 20}',
  );
  late final notes =
      sheet?.notes ?? List<String>.from(data.raw['courseNotes'] ?? []);
  bool withNotes = true;
  String? error;
  @override
  void dispose() {
    times.dispose();
    duration.dispose();
    super.dispose();
  }

  Future<void> save() async {
    try {
      final rows = periods(times.text);
      final weeks = int.tryParse(duration.text);
      if (weeks == null || weeks < 1 || weeks > 60) {
        throw const FormatException('学期长度请填 1 到 60 周。');
      }
      final draft = Draft(data);
      draft.raw['weeks'] = weeks;
      draft.raw['term'] = term;
      int added = 0;
      if (sheet == null) {
        saveTimes(draft.raw, rows);
      } else {
        if (selected.isEmpty) throw const FormatException('请至少选一门课。');
        if (selected.any((l) => l.weeks.last > weeks)) {
          throw const FormatException('课程周次超出学期长度，请增加周数。');
        }
        final plan = ImportPlan(data, selected, term, rows);
        final extra = withNotes ? notes : <String>[];
        added = plan.additions.length;
        if (!await confirm(
              context,
              '确认导入课表？',
              [
                '第一周从 ${calendarDate(term)} 开始。',
                '新增 $added 个上课时段，跳过 ${plan.duplicates} 个重复时段和 ${plan.conflicts.length} 个冲突。',
                if (plan.conflicts.isNotEmpty) '以下冲突保留已有安排',
                ...plan.conflicts.take(8),
                if (plan.conflicts.length > 8)
                  '另有 ${plan.conflicts.length - 8} 个冲突',
                if (extra.isNotEmpty) '没有具体上课时间的课程仅保留为周提醒。',
                '确认后使用本次学期和作息设置，原有时段不变。',
              ].join('\n'),
              '确认导入',
            ) ||
            !mounted) {
          return;
        }
        plan.apply(draft, extra);
      }
      widget.save(draft.raw);
      Navigator.pop(context, added);
    } catch (e) {
      if (mounted) setState(() => error = failure(e));
    }
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 720),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 8, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    sheet == null ? '学期与作息' : '核对 PDF 课表',
                    style: bold.copyWith(fontSize: 20),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 8),
              children: [
                if (sheet != null)
                  Text(
                    '识别 ${sheet!.lessons.length} 条上课规则，已选 ${selected.fold(0, (n, l) => n + l.weeks.length)} 个时段。核对后再写入个人空间。',
                    style: small,
                  ),
                const SizedBox(height: 14),
                Text('第一周周一    ${calendarDate(term)}', style: bold),
                if (!widget.locked)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () async {
                        final d = await selectDate(context, term);
                        if (d != null && mounted) {
                          setState(() => term = monday(d));
                        }
                      },
                      icon: const Icon(Icons.event_outlined),
                      label: const Text('修改开学日期 · 自动取所在周周一'),
                    ),
                  ),
                const SizedBox(height: 10),
                TextField(
                  controller: duration,
                  readOnly: widget.locked,
                  keyboardType: TextInputType.number,
                  decoration: field('学期周数'),
                ),
                ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  title: Text(
                    '节次作息  ·  ${times.text.trim().split('\n').length} 节',
                  ),
                  subtitle: Text(
                    '${times.text.split('\n').first}  …  ${times.text.trim().split('\n').last}',
                    style: small,
                  ),
                  children: [
                    const Text('每行一节，按顺序填写起止时间。更改仅影响后续导入。', style: small),
                    const SizedBox(height: 12),
                    TextField(
                      controller: times,
                      readOnly: widget.locked,
                      maxLines: null,
                      decoration: field('每行 HH:mm-HH:mm'),
                    ),
                    for (final (i, t) in data.templates.indexed)
                      ListTile(
                        title: Text('$t${i == data.active ? " · 当前" : ""}'),
                        subtitle: Text(data.rows[i].join('  '), style: small),
                        onTap: widget.locked
                            ? null
                            : () => setState(
                                () => times.text = data.rows[i].join('\n'),
                              ),
                      ),
                  ],
                ),
                if (notes.isNotEmpty) ...[
                  if (sheet != null)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: withNotes,
                      title: const Text('无固定时段的课程保留为周提醒'),
                      onChanged: (v) => setState(() => withNotes = v!),
                    )
                  else
                    const Text('学期提醒', style: bold),
                  for (final n in notes) Text(n, style: small),
                ],
                if (sheet != null) ...[
                  Row(
                    children: [
                      const Expanded(child: Text('每周课程', style: bold)),
                      TextButton(
                        onPressed: () => setState(() {
                          if (selected.length == sheet!.lessons.length) {
                            selected.clear();
                          } else {
                            selected.addAll(sheet!.lessons);
                          }
                        }),
                        child: const Text('全选 / 取消'),
                      ),
                    ],
                  ),
                  for (final l in sheet!.lessons)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: selected.contains(l),
                      title: Text(
                        '${weekday(l.dow)}   ${l.title}',
                        style: bold.copyWith(fontSize: 15),
                      ),
                      subtitle: Text(
                        '${l.section}  ·  ${l.span}\n${l.room}    ${l.teacher}',
                        style: small,
                      ),
                      onChanged: (v) => setState(() {
                        if (v!) {
                          selected.add(l);
                        } else {
                          selected.remove(l);
                        }
                      }),
                    ),
                ],
                if (sheet == null && !widget.locked) ...[
                  const SizedBox(height: 10),
                  const Text('修改开学日期仅更新周次标签，已经保存的安排仍在原来的日期。', style: small),
                  for (final batch
                      in (data.raw['slots'] as List)
                          .map((s) => s['batch'])
                          .whereType<String>()
                          .toSet())
                    TextButton(
                      onPressed: () async {
                        final slots = data.raw['slots'] as List;
                        final count = slots
                            .where((s) => s['batch'] == batch)
                            .length;
                        if (await confirm(
                              context,
                              '移除此批课表？',
                              '将移除该批 $count 个课程时段，保留个人任务、独立事件和作息。',
                              '移除',
                            ) &&
                            mounted) {
                          final d = Draft(data);
                          (d.raw['slots'] as List).removeWhere(
                            (s) => s['batch'] == batch,
                          );
                          if (!(d.raw['slots'] as List).any(
                            (s) => s['batch'] != null,
                          )) {
                            d.raw.remove('courseNotes');
                          }
                          try {
                            widget.save(d.raw);
                            if (context.mounted) Navigator.pop(context, 0);
                          } catch (e) {
                            setState(() => error = failure(e));
                          }
                        }
                      },
                      child: Text(
                        '移除导入批次 $batch（${(data.raw['slots'] as List).where((s) => s['batch'] == batch).length} 个时段）',
                      ),
                    ),
                ],
              ],
            ),
          ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Text(error!, style: const TextStyle(color: Colors.red)),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 16, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(widget.locked ? '关闭' : '取消'),
                ),
                if (!widget.locked)
                  FilledButton(
                    onPressed: save,
                    child: Text(sheet == null ? '保存设置' : '检查重复与冲突'),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
