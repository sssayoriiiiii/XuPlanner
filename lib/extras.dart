part of 'main.dart';

extension _Actions on _ViewerState {
  void startup() {
    final start = data.raw['start'];
    if (start == 1 || start == 2) {
      tab = 1;
      scale = start == 1 ? 2 : 3;
      day = today;
    }
    if (start == 3) {
      final pos = widget.store.position;
      if (pos.length == 4) {
        tab = pos[0] ?? 0;
        scale = pos[1] ?? 2;
        day = pos[2] ?? today;
        if (data.nodes.containsKey(pos[3])) {
          selected = pos[3];
          library = data.nodes[selected]!.inLibrary;
          reveal(selected!);
        }
      }
    }
  }

  void remember() {
    if (!locked) {
      try {
        widget.store.write('library', library ? '1' : '0');
      } catch (_) {
        notify('未能保存任务首页');
      }
    }
    if (!locked && data.raw['start'] == 3) {
      try {
        widget.store.remember(tab, scale, day, selected);
      } catch (_) {
        notify('未能保存浏览位置');
      }
    }
  }

  void replace(ObjectMap map, String label) {
    final next = widget.store.commit(
      map,
      newSpace: label == '恢复备份',
      checkpoint: '$label 前  ·  ${DateTime.now().toString().substring(0, 16)}',
    );
    refresh(() => reset(local = next));
    remember();
  }

  Future<void> batch([int? seed]) async {
    if (locked) return;
    final before = data;
    final op = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => BatchDialog(data, replace, seed: seed, library: library),
    );
    if (op == null || !mounted) return;
    final after = data;
    notify(
      '$op 已完成',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          if (!identical(after, data) || locked) {
            notify('工作区已有更改，可在「其他」查看恢复点。');
            return;
          }
          try {
            replace(before.raw, '撤销');
          } catch (e) {
            notify(failure(e));
          }
        },
      ),
    );
  }

  Future<void> recover() async {
    if (locked || widget.store.checkpointLabel == null) return;
    if (!await confirm(
          context,
          '恢复之前的整个空间？',
          '将回到「${widget.store.checkpointLabel}」的状态，包含此后的新增内容在内，当前所有内容都会被替换。恢复前会保留当前副本。',
          '恢复整个空间',
        ) ||
        !mounted) {
      return;
    }
    try {
      final next = widget.store.restoreCheckpoint();
      refresh(() => reset(local = next));
      remember();
      notify('已恢复。刚才的空间也已保留在恢复点。');
    } catch (e) {
      notify(failure(e));
    }
  }

  Future<void> restoreFile(bool merge) async {
    if (view != (merge ? '任务包' : '备份')) return;
    try {
      final plan = merge ? MergePlan(local, data) : null;
      final message = plan == null
          ? '将用备份中的 ${data.tasks} 项任务和 ${data.blocks.length} 个时段替换本机全部内容。请先确认已经导出重要数据。'
          : '将 ${data.nodes.length} 个条目复制到根目录。重名自动编号 ${plan.renamed} 项，跳过冲突时段 ${plan.skipped} 个。原任务与课表保留。';
      if (!await confirm(
            context,
            merge ? '合并任务包？' : '恢复完整备份？',
            '$message\n\n写入前会保留当前空间，替换上一个恢复点。',
            merge ? '确认合并' : '确认替换',
          ) ||
          !mounted) {
        return;
      }
      replace(plan?.draft.raw ?? data.raw, merge ? '合并任务包' : '恢复备份');
      notify(merge ? '已合并到本机' : '备份已恢复');
    } catch (e) {
      notify(failure(e));
    }
  }

  Future<void> settings() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => SettingsDialog(data, updatePlan),
    );
    if (saved == true && mounted) {
      remember();
      notify('设置已保存');
    }
  }

  Future<void> focusOn(TaskNode n, {int? duration}) async {
    if (locked) return;
    try {
      final current = widget.store.activeRun;
      if (current != null && current.id != n.id) {
        notify('已有专注在进行，请先点击顶部计时条处理。');
        return;
      }
      final run =
          current ?? FocusRun.start(n, today, duration ?? n.minutes, nowMs());
      if (current == null) widget.store.updateRun(null, run);
      refresh(() {});
      final saved = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => FocusDialog(
          n,
          run,
          widget.store,
          (session, minutes, completed) => change(
            (d) {
              final row = d.at(n.id);
              final day = session.day;
              if (n.spentOn(day) + minutes > 1440) {
                throw const FormatException('请核对分钟数，同一天最多记录 1440 分钟');
              }
              setDayMinutes(row, day, n.spentOn(day) + minutes);
              if (n.recurring) {
                if (completed || n.checked(day)) {
                  final count = completed
                      ? (n.checked(day) ? n.tally(day) : n.tally(day) + 1)
                      : 0;
                  record(
                    row,
                    day,
                    completed && (n.checked(day) || count >= n.goal)
                        ? 'done'
                        : null,
                    count: count,
                  );
                }
              } else {
                finishOnce(row, completed, day);
              }
              return n.id;
            },
            focus: false,
            finishSession: session.encoded,
            reason: '记录专注前',
          ),
        ),
      );
      if (!mounted) return;
      refresh(() {});
      if (saved == true) notify('本次用时已计入回顾');
    } catch (e) {
      notify(failure(e));
    }
  }

  Future<void> autoPlan([TaskNode? source]) async {
    if (locked) return;
    int? firstMinute;
    final first = await showDialog<int>(
      context: context,
      builder: (_) => PlanDialog(data, (items, policy) {
        firstMinute = items.first.start;
        final map = applySchedule(data, items);
        map['prefs'] = policy.json();
        final next = widget.store.commit(map, checkpoint: '自动排程前');
        refresh(() => data = local = next);
      }, source: source),
    );
    if (first != null && mounted) {
      enterPlanner(first);
      if (firstMinute != null) {
        targetMinute = (firstMinute! - 60).clamp(0, 1440);
      }
      remember();
      notify('已加入确认的时段');
    }
  }
}

class SettingsDialog extends StatefulWidget {
  final Workspace data;
  final ValueChanged<ObjectMap> save;
  const SettingsDialog(this.data, this.save, {super.key});
  @override
  State<SettingsDialog> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsDialog> {
  late final d = Draft(widget.data);
  late final templates = d.raw['templates'] as List;
  late int start = d.raw['start'] as int? ?? 0,
      style = d.raw['style'] as int? ?? 0,
      active = widget.data.active;
  String? error;
  Future<void> edit(int? i) async {
    final original = templates[i ?? active];
    var name = i == null ? '' : original['name'] as String,
        rows = (original['rows'] as List).join('\n');
    String? msg;
    final result = await showDialog<ObjectMap>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, refresh) => AlertDialog(
          title: Text(i == null ? '新增作息模板' : '编辑作息模板'),
          scrollable: true,
          content: SizedBox(
            width: 440,
            child: Column(
              children: [
                TextFormField(
                  initialValue: name,
                  onChanged: (v) => name = v.trim(),
                  decoration: field('名称'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  initialValue: rows,
                  onChanged: (v) => rows = v,
                  minLines: 5,
                  maxLines: 12,
                  decoration: field('每行一节，如 08:00-08:45'),
                ),
                if (msg != null)
                  Text(msg!, style: const TextStyle(color: Colors.red)),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                try {
                  if (name.isEmpty ||
                      templates.indexed.any(
                        (p) => p.$1 != i && p.$2['name'] == name,
                      )) {
                    throw const FormatException('名称为空或重名。');
                  }
                  final times = periods(rows);
                  Navigator.pop(ctx, <String, dynamic>{
                    'name': name,
                    'rows': [
                      for (final p in times)
                        '${clock(p.start)}-${clock(p.end)}',
                    ],
                  });
                } catch (e) {
                  refresh(() => msg = failure(e));
                }
              },
              child: const Text('应用'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      if (i == null) {
        templates.add(result);
        active = templates.length - 1;
      } else {
        templates[i] = result;
        active = i;
      }
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
    title: const Text('设置'),
    content: SizedBox(
      width: 480,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<int>(
            initialValue: start,
            isExpanded: true,
            decoration: field('启动页面'),
            items: [
              for (final p in ['任务', '本周课表', '今日日程', '上次浏览位置'].indexed)
                DropdownMenuItem(value: p.$1, child: Text(p.$2)),
            ],
            onChanged: (v) => start = v!,
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<int>(
            initialValue: d.raw['home'] ?? 0,
            isExpanded: true,
            decoration: field('任务首页'),
            items: [
              for (final p in ['待办', '目录', '记住上次选择'].indexed)
                DropdownMenuItem(value: p.$1, child: Text(p.$2)),
            ],
            onChanged: (v) => d.raw['home'] = v,
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<int>(
            initialValue: style,
            isExpanded: true,
            decoration: field('课表样式'),
            items: [
              for (final p in ['平面色块', '浅色卡片'].indexed)
                DropdownMenuItem(value: p.$1, child: Text(p.$2)),
            ],
            onChanged: (v) => style = v!,
          ),
          const SizedBox(height: 16),
          const Text('作息模板', style: bold),
          const Text('选择后用于下次课表导入，已保存的课程不移动。', style: small),
          for (final (i, t) in templates.indexed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              onTap: () => setState(() => active = i),
              title: Text(t['name']),
              subtitle: Text(
                '${t['rows'].length} 节${i == active ? " · 当前" : ""}',
              ),
              leading: Icon(
                i == active
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                color: blue,
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    onPressed: () => edit(i),
                    tooltip: '修改模板',
                    icon: const Icon(Icons.edit_outlined),
                  ),
                  if (templates.length > 1)
                    IconButton(
                      tooltip: '移除模板',
                      onPressed: () => setState(() {
                        templates.removeAt(i);
                        if (active >= i && active > 0) active--;
                      }),
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ),
          TextButton(onPressed: () => edit(null), child: const Text('新增作息模板')),
          if (error != null) Text(error!),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () {
          try {
            d.raw.addAll({'start': start, 'style': style, 'active': active});
            widget.save(d.raw);
            Navigator.pop(context, true);
          } catch (e) {
            setState(() => error = failure(e));
          }
        },
        child: const Text('保存设置'),
      ),
    ],
  );
}

class FocusDialog extends StatefulWidget {
  final TaskNode task;
  final FocusRun initial;
  final LocalStore store;
  final String? Function(FocusRun, int, bool) save;
  const FocusDialog(
    this.task,
    this.initial,
    this.store,
    this.save, {
    super.key,
  });
  @override
  State<FocusDialog> createState() => _FocusState();
}

class _FocusState extends State<FocusDialog> {
  late FocusRun run = widget.initial;
  late final Timer tick;
  late final n = widget.task;
  late final minutes = TextEditingController(text: run.draft);
  late bool completed = run.reviewing
      ? run.completed ?? n.checked(run.day)
      : n.checked(run.day);
  String? error;
  @override
  void initState() {
    super.initState();
    tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && run.running) setState(() {});
    });
  }

  @override
  void dispose() {
    tick.cancel();
    minutes.dispose();
    super.dispose();
  }

  bool persist(FocusRun? value) {
    try {
      widget.store.updateRun(run.encoded, value);
      if (value != null) {
        setState(() {
          run = value;
          error = null;
        });
      }
      return true;
    } catch (e) {
      setState(() => error = failure(e));
      return false;
    }
  }

  Future<void> leave() async {
    if (await confirm(
          context,
          '放弃这次专注？',
          '本次计时和未保存的分钟数将被清除，已保存的记录不受影响。',
          '放弃',
        ) &&
        mounted &&
        persist(null)) {
      Navigator.pop(context);
    }
  }

  Future<void> finish() async {
    if (run.mode == 2 &&
        run.elapsed(nowMs()) < run.target * 60000 &&
        !await confirm(
          context,
          '确认提前结束？',
          '严格模式的预计时间还没到，可继续计时或结束并核对用时。',
          '提前结束',
        )) {
      return;
    }
    if (!mounted) return;
    final paused = run.pause(nowMs());
    minutes.text =
        '${(paused.elapsed(nowMs()) / 60000).ceil().clamp(1, 999999)}';
    persist(paused.edit(minutes.text, completed));
  }

  @override
  Widget build(BuildContext context) {
    final now = nowMs(), elapsed = run.elapsed(now) ~/ 1000;
    final review = run.reviewing;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (p, _) {
        if (!p) Navigator.pop(context);
      },
      child: AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.all(14),
        title: Row(
          children: [
            Expanded(child: Text('专注 · ${["宽松", "引导", "严格"][run.mode]}')),
            IconButton(
              tooltip: '收起专注',
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.keyboard_arrow_down),
            ),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                n.title,
                style: bold,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              if (!review) ...[
                Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      run.display(now),
                      style: bold.copyWith(fontSize: 42, color: blue),
                    ),
                  ),
                ),
                Center(
                  child: Text(
                    !run.running
                        ? '已暂停'
                        : run.mode == 0
                        ? '已专注 · 正计时'
                        : elapsed >= run.target * 60
                        ? '目标已到 · 超时计时中'
                        : '剩余时间',
                    style: small,
                  ),
                ),
                const SizedBox(height: 18),
                if (run.target > 0)
                  LinearProgressIndicator(
                    value: (elapsed / (60 * run.target)).clamp(0, 1),
                  ),
                const SizedBox(height: 12),
                Text(
                  '目标 ${run.target} 分钟  ·  已经用时 ${elapsed ~/ 60} 分钟',
                  style: small,
                ),
                const Text('收起或关闭应用后仍会计时。休息时请点暂停。', style: small),
              ] else ...[
                TextField(
                  controller: minutes,
                  keyboardType: TextInputType.number,
                  onChanged: (v) => persist(run.edit(v, completed)),
                  decoration: field('本次新增用时（分钟）'),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: completed,
                  onChanged: (v) {
                    if (persist(run.edit(minutes.text, v!))) {
                      setState(() => completed = v);
                    }
                  },
                  title: const Text('同时标为完成'),
                ),
                Text('此前累计 ${n.actual ?? 0} 分钟', style: small),
              ],
              Text('计入 ${calendarDate(run.day)}', style: small),
              if (error != null)
                Text(error!, style: const TextStyle(color: Colors.red)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: leave, child: const Text('放弃')),
          if (!review) ...[
            TextButton(
              onPressed: () => persist(
                run.running ? run.pause(nowMs()) : run.resume(nowMs()),
              ),
              child: Text(run.running ? '暂停' : '继续'),
            ),
            FilledButton(onPressed: finish, child: const Text('结束并记录')),
          ] else ...[
            TextButton(
              onPressed: () => persist(run.edit(null, completed)),
              child: const Text('返回计时'),
            ),
            FilledButton(
              onPressed: () {
                final v = int.tryParse(minutes.text);
                if (v == null || v < 0 || v > 1440) {
                  setState(() => error = '请核对分钟数，同一天最多记录 1440 分钟');
                  return;
                }
                final message = widget.save(run, v, completed);
                if (message == null) {
                  Navigator.pop(context, true);
                } else {
                  setState(() => error = message);
                }
              },
              child: const Text('保存记录'),
            ),
          ],
        ],
      ),
    );
  }
}

class PlanDialog extends StatefulWidget {
  final Workspace data;
  final TaskNode? source;
  final void Function(List<Suggestion>, SchedulePrefs) save;
  const PlanDialog(this.data, this.save, {super.key, this.source});
  @override
  State<PlanDialog> createState() => _PlanState();
}

class _PlanState extends State<PlanDialog> {
  late final w = widget.data;
  late final available = w.nodes.values.where(w.eligible).toList();
  late final ids = <int>{};
  final accepted = <int>{};
  List<Suggestion>? options;
  String? error;
  late SchedulePrefs cfg = w.prefs;
  int since = today;
  @override
  void initState() {
    super.initState();
    final n = widget.source;
    if (n != null) {
      final scope = w.subtree(n.id);
      ids.addAll(available.where((t) => scope.contains(t.id)).map((t) => t.id));
      if (n.begin != null && n.begin! > since) since = n.begin!;
    }
  }

  void preview() => setState(() {
    options = propose(
      w,
      ids,
      DateTime.now(),
      cfg.cap,
      config: cfg,
      since: since,
    );
    accepted
      ..clear()
      ..addAll(
        options!.indexed.where((v) => v.$2.day != null).map((v) => v.$1),
      );
    error = null;
  });
  void save() {
    final list = [
      for (final (i, a) in options!.indexed)
        if (accepted.contains(i)) a,
    ];
    final now = DateTime.now();
    if (list.any(
      (o) =>
          o.day! < dayOf(now) ||
          o.day == dayOf(now) && o.start! <= now.hour * 60 + now.minute,
    )) {
      preview();
      setState(() => error = '时间已变化，请重新核对。');
      return;
    }
    try {
      widget.save(list, cfg);
      Navigator.pop(context, list.first.day);
    } catch (e) {
      setState(() => error = failure(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final pick = options == null;
    final chosen = pick ? ids : accepted;
    final rows =
        options ??
        [
          for (final t in available)
            (task: t, day: null, start: null, minutes: t.minutes, note: ''),
        ];
    final total = pick ? 0 : accepted.fold(0, (s, i) => s + rows[i].minutes);
    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      title: Text(pick ? '自动排程' : '排程建议'),
      content: SizedBox(
        width: 580,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pick) ...[
              Wrap(
                spacing: 6,
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      final d = await selectDate(context, since);
                      if (d != null && mounted) {
                        setState(() {
                          since = d < today ? today : d;
                        });
                      }
                    },
                    icon: const Icon(Icons.event_outlined, size: 17),
                    label: Text('${monthDay(since)} 起 ${cfg.horizon} 天'),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final p = await showPolicy(context, cfg);
                      if (p != null && mounted) setState(() => cfg = p);
                    },
                    icon: const Icon(Icons.tune, size: 17),
                    label: const Text('调整规则'),
                  ),
                ],
              ),
              Text(
                '${clock(cfg.from)} – ${clock(cfg.to)}  ·  每天新增 ≤ ${cfg.cap} 段\n每段 ≤ ${cfg.piece} 分钟  ·  间隔 ${cfg.gap} 分钟',
                style: small,
              ),
              if (available.isEmpty)
                const Text(
                  '没有待排事项，请检查预计用时、已有时段及计划状态。每段至少 15 分钟。',
                  style: small,
                ),
            ] else ...[
              Text('选中 ${accepted.length} 段  ·  $total 分钟', style: bold),
              Text(
                '只写入勾选时段。${rows.any((o) => o.task.plan) ? "独立计划会创建一个分次执行待办。" : ""}',
                style: small,
              ),
            ],
            const SizedBox(height: 10),
            const Divider(),
            Expanded(
              child: ListView.builder(
                itemCount: rows.length,
                itemBuilder: (_, i) {
                  final o = rows[i], n = o.task;
                  final key = pick ? n.id : i;
                  final line = pick
                      ? '${n.recurring
                            ? n.frequency
                            : n.plan
                            ? "独立计划"
                            : "剩余"}  ${durationText(n.recurring ? n.minutes : w.remaining(n))}${n.due == null ? "" : "  ·  截止 ${monthDay(n.due!)}"}'
                      : o.day == null
                      ? '${o.note}${o.minutes == 0 ? "" : "  ·  剩 ${o.minutes} 分钟"}'
                      : '${calendarDate(o.day!)}\n${clock(o.start!)} – ${clock(o.start! + o.minutes)}  ·  ${o.minutes} 分钟';
                  return CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(w.path(n.id)),
                    subtitle: Text(line, style: small),
                    value: chosen.contains(key),
                    onChanged: !pick && o.day == null
                        ? null
                        : (v) => setState(() {
                            if (v!) {
                              chosen.add(key);
                            } else {
                              chosen.remove(key);
                            }
                          }),
                  );
                },
              ),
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
        if (!pick)
          TextButton(
            onPressed: () => setState(() => options = null),
            child: const Text('重选'),
          ),
        FilledButton(
          onPressed: chosen.isEmpty
              ? null
              : pick
              ? preview
              : save,
          child: Text(pick ? '预览建议' : '确认安排'),
        ),
      ],
    );
  }
}
