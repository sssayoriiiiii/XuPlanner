part of 'main.dart';

extension _Today on _ViewerState {
  AlertPrefs get alertPrefs =>
      AlertPrefs.parse(widget.store.read('reminders8'));
  Future<bool> syncNotices({bool force = false}) async {
    if (!mounted) return false;
    try {
      final prefs = alertPrefs;
      if (Platform.isAndroid) {
        unawaited(
          bridge
              .invokeMethod<bool>(
                'todayWidget',
                dayCards(local, today, prefs.private),
              )
              .catchError((_) => false),
        );
      }
      if (!prefs.enabled &&
          previousQueue == null &&
          widget.store.read('reminders8') == null) {
        return true;
      }
      final events = buildNotices(
        local,
        prefs,
        widget.store.activeRun,
        DateTime.now(),
      );
      final queue = platformQueue(events, prefs);
      final token = jsonEncode(queue);
      if (!force && token == previousQueue && !noticeFailure) return true;
      previousQueue = token;
      final ok = await bridge.invokeMethod<bool>('alerts', queue);
      if (ok != true) throw StateError('queue');
      if (mounted && noticeFailure) refresh(() => noticeFailure = false);
      return true;
    } catch (_) {
      if (mounted && !noticeFailure) refresh(() => noticeFailure = true);
      return false;
    }
  }

  Future<void> alertSettings() async {
    if (locked) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => _NoticeOptions(
          local,
          widget.store.activeRun,
          alertPrefs,
          (p) async {
            widget.store.write('reminders8', p.encode());
            return syncNotices(force: true);
          },
        ),
      ),
    );
  }

  Future<void> todayHub() async {
    if (locked) return;
    final action = await Navigator.push<VoidCallback>(
      context,
      MaterialPageRoute(builder: (c) => _DayHub(this)),
    );
    if (mounted && action != null) action();
  }
}

class _DayHub extends StatefulWidget {
  final _ViewerState viewer;
  const _DayHub(this.viewer);
  @override
  State<_DayHub> createState() => _DayHubState();
}

class _DayHubState extends State<_DayHub> {
  late final Timer tick;
  @override
  void initState() {
    super.initState();
    tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    tick.cancel();
    super.dispose();
  }

  void go(VoidCallback f) => Navigator.pop(context, f);

  @override
  Widget build(BuildContext context) {
    final v = widget.viewer, w = v.local, d = today, now = DateTime.now();
    final m = now.hour * 60 + now.minute;
    final slots = w.blocks.where((b) => b.day == d).toList()
      ..sort((a, b) => a.start.compareTo(b.start));
    final ids = slots.map((b) => b.taskId).toSet();
    final next = slots
        .where(
          (b) =>
              b.start + b.minutes > m &&
              w.nodes[b.taskId]?.checked(d) != true &&
              w.nodes[b.taskId]?.status(d) != 'skip',
        )
        .firstOrNull;
    final untimed = w.nodes.values
        .where(
          (n) =>
              n.actionable(d) &&
              !n.checked(d) &&
              !ids.contains(n.id) &&
              (n.recurring || n.due == d),
        )
        .toList();
    final lateTasks =
        w.nodes.values
            .where(
              (n) =>
                  n.todo &&
                  !n.done &&
                  !n.recurring &&
                  n.due != null &&
                  n.due! < d &&
                  !ids.contains(n.id),
            )
            .toList()
          ..sort((a, b) => a.due!.compareTo(b.due!));
    final r = PeriodReport(w, d, 1, d);
    final prefs = v.alertPrefs;
    final alerts = buildNotices(w, prefs, v.widget.store.activeRun, now);
    Widget taskRow(TaskNode n) => ListTile(
      leading: IconButton(
        tooltip: '完成今天的待办',
        icon: const Icon(Icons.circle_outlined, color: blue),
        onPressed: () {
          v.toggle(n);
          setState(() {});
        },
      ),
      title: Text(n.title),
      subtitle: Text(
        n.recurring
            ? n.goal > 1
                  ? '${n.frequency} · ${n.progress(d)}'
                  : n.frequency
            : n.due == d
            ? '今天截止'
            : '逾期 ${d - n.due!} 天',
        style: small,
      ),
      onTap: () => go(() => v.jump(n.id)),
      trailing: IconButton(
        tooltip: '开始专注',
        icon: const Icon(Icons.play_circle_outline, color: blue),
        onPressed: () => go(() => v.focusOn(n)),
      ),
    );
    Widget slot(TimeBlock b) {
      final n = w.nodes[b.taskId];
      final checked = n?.checked(d) == true;
      final missed = n?.status(d) == 'skip';
      return ListTile(
        leading: Text(
          clock(b.start),
          style: bold.copyWith(color: b == next ? blue : grey, fontSize: 15),
        ),
        title: Text(
          b.title,
          style: TextStyle(
            decoration: checked ? TextDecoration.lineThrough : null,
          ),
        ),
        subtitle: Text(
          [
            b.type,
            '至 ${clock(b.start + b.minutes)}',
            if (b.location.isNotEmpty) b.location,
            if (missed) '已跳过',
            if (checked) '已完成',
          ].join(' · '),
          style: small,
        ),
        onTap: () => go(() => v.inspect(b)),
        trailing: n != null && n.actionable(d) && !checked
            ? IconButton(
                tooltip: '按此时段专注',
                onPressed: () => go(() => v.focusOn(n, duration: b.minutes)),
                icon: const Icon(Icons.play_circle_outline, color: blue),
              )
            : const Icon(Icons.chevron_right, color: grey),
      );
    }

    return Scaffold(
      backgroundColor: base,
      appBar: AppBar(
        title: const Text('今天与提醒', style: bold),
        actions: [
          IconButton(
            tooltip: '提醒设置',
            onPressed: () async {
              await v.alertSettings();
              if (mounted) setState(() {});
            },
            icon: Icon(
              prefs.enabled
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_off_outlined,
              color: blue,
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: v.panel([
          Text(calendarDate(d), style: bold.copyWith(fontSize: 21)),
          const SizedBox(height: 6),
          Text(
            '已完成 ${r.count} 次    ·    投入 ${r.spent} 分钟    ·    ${slots.length} 个时段',
            style: small,
          ),
          const SizedBox(height: 14),
          Material(
            color: blue,
            borderRadius: BorderRadius.circular(17),
            child: InkWell(
              borderRadius: BorderRadius.circular(17),
              onTap: () =>
                  go(() => next == null ? v.editSlot(d) : v.inspect(next)),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      next == null
                          ? '今天没有后续时段'
                          : next.start <= m
                          ? '正在进行  ·  还剩 ${next.start + next.minutes - m} 分钟'
                          : '下一项  ·  ${next.start - m} 分钟后开始',
                      style: small.copyWith(color: Colors.white),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      next?.title ?? '为今天添加安排',
                      style: bold.copyWith(color: Colors.white, fontSize: 22),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (next != null)
                      Text(
                        '${next.time}  ${next.location}',
                        style: small.copyWith(color: Colors.white),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            alignment: WrapAlignment.spaceAround,
            children: [
              TextButton.icon(
                onPressed: () => go(() => v.edit(parent: 0)),
                icon: const Icon(Icons.add_task, size: 18),
                label: const Text('新待办'),
              ),
              TextButton.icon(
                onPressed: () => go(() => v.editSlot(d)),
                icon: const Icon(Icons.access_time, size: 18),
                label: const Text('加时段'),
              ),
              TextButton.icon(
                onPressed: () => go(() {
                  v.enterPlanner(d);
                  v.gotoDay(d, 3);
                }),
                icon: const Icon(Icons.today, size: 18),
                label: const Text('日历'),
              ),
            ],
          ),
          Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            child: ListTile(
              leading: const Icon(
                Icons.notifications_none_rounded,
                color: blue,
              ),
              title: Text(
                v.noticeFailure
                    ? '提醒未成功设置，点此重试'
                    : !prefs.enabled
                    ? '设置本机提醒'
                    : alerts.isEmpty
                    ? '暂无待发提醒'
                    : '下次提醒  ·  ${noticeTime(alerts.first)}',
                style: bold.copyWith(fontSize: 14),
              ),
              subtitle: alerts.isEmpty
                  ? null
                  : Text(
                      alerts.first.body,
                      style: small,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await v.alertSettings();
                if (mounted) setState(() {});
              },
            ),
          ),
          if (untimed.isNotEmpty)
            v.collection('今天待办 · 未定时', [for (final n in untimed) taskRow(n)]),
          if (slots.isNotEmpty)
            v.collection('今日时段', [for (final b in slots) slot(b)]),
          if (lateTasks.isNotEmpty)
            v.collection('逾期待办 · ${lateTasks.length} 项', [
              for (final n in lateTasks) taskRow(n),
            ]),
        ]),
      ),
    );
  }
}

String noticeTime(Notice n) {
  final t = n.time;
  return '${dayOf(t) == today ? "今天" : "${t.month}/${t.day}"} ${clock(t.hour * 60 + t.minute)}';
}

class _NoticeOptions extends StatefulWidget {
  final Workspace data;
  final FocusRun? run;
  final AlertPrefs prefs;
  final Future<bool> Function(AlertPrefs) save;
  const _NoticeOptions(this.data, this.run, this.prefs, this.save);
  @override
  State<_NoticeOptions> createState() => _OptionsState();
}

class _OptionsState extends State<_NoticeOptions> with WidgetsBindingObserver {
  late final p = widget.prefs;
  bool allowed = !Platform.isAndroid, precise = false, busy = false;
  String status = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) check();
  }

  Future<void> check() async {
    if (!Platform.isAndroid) return;
    try {
      final flags = await bridge.invokeListMethod<bool>('alertStatus');
      if (flags != null && mounted) {
        setState(() {
          allowed = flags[0];
          precise = flags[1];
        });
      }
    } catch (_) {
      if (mounted) setState(() => status = '未能读取通知权限，请检查系统设置');
    }
  }

  Future<void> command(String op) async {
    try {
      final ok = await bridge.invokeMethod<bool>(op);
      if (!mounted) return;
      if (ok != true) {
        setState(() => status = '操作未完成，请检查系统通知设置');
        return;
      }
      if (op == 'alertTest') setState(() => status = '已请求发送测试通知，请查看系统通知。');
      if (op == 'alertPermission') await check();
    } catch (_) {
      if (mounted) setState(() => status = '请在系统设置中检查「序」的通知权限。');
    }
  }

  Future<void> update(VoidCallback change) async {
    if (busy) return;
    setState(() {
      change();
      busy = true;
      status = '';
    });
    try {
      final ok = await widget.save(p);
      if (!ok) {
        status = '未能更新系统提醒，请重试';
      }
      if (mounted && p.enabled && Platform.isAndroid) await check();
    } catch (_) {
      status = '设置未保存，请重试';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = buildNotices(widget.data, p, widget.run, DateTime.now());
    final enabled = p.enabled && !busy;
    final win = Platform.isWindows;
    Widget group(List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Material(
        borderRadius: BorderRadius.circular(16),
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        child: Column(children: children),
      ),
    );
    return Scaffold(
      appBar: AppBar(title: const Text('提醒设置', style: bold)),
      backgroundColor: base,
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 780),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                group([
                  SwitchListTile(
                    title: const Text('本机提醒', style: bold),
                    value: p.enabled,
                    subtitle: Text(
                      !p.enabled
                          ? '仅在这台设备生效，开启后自动保存'
                          : win
                          ? '应用运行时发送，关闭窗口后停止。'
                          : !allowed
                          ? '系统通知未开启，暂时无法送达'
                          : precise
                          ? '系统通知已开启 · 精确定时可用'
                          : '系统通知已开启 · 普通定时可能延迟',
                      style: small,
                    ),
                    onChanged: busy
                        ? null
                        : (b) async {
                            await update(() => p.enabled = b);
                            if (b && !allowed && mounted) {
                              await command('alertPermission');
                            }
                          },
                  ),
                  if (p.enabled) ...[
                    Wrap(
                      alignment: WrapAlignment.center,
                      children: [
                        TextButton.icon(
                          icon: const Icon(Icons.send_outlined, size: 17),
                          label: const Text('试发通知'),
                          onPressed: enabled && allowed
                              ? () => command('alertTest')
                              : null,
                        ),
                        if (win)
                          TextButton(
                            onPressed: enabled
                                ? () => command('trayHide')
                                : null,
                            child: const Text('收起到托盘'),
                          ),
                        if (Platform.isAndroid) ...[
                          TextButton(
                            onPressed: () => command('alertSettings'),
                            child: const Text('系统通知设置'),
                          ),
                          if (!precise)
                            TextButton(
                              onPressed: () => command('alertExact'),
                              child: const Text('允许精确定时'),
                            ),
                        ],
                        if (status.isNotEmpty)
                          TextButton(
                            onPressed: () => update(() {}),
                            child: const Text('重新设置'),
                          ),
                      ],
                    ),
                    if (win)
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: Text(
                          '点托盘图标可重新打开，右键可退出。睡眠或勿扰模式可能导致延迟或静音。',
                          style: small,
                        ),
                      ),
                  ],
                  if (status.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Text(status, style: small.copyWith(color: blue)),
                    ),
                ]),
                if (p.enabled) ...[
                  group([
                    for (final i in [2, 1, 0])
                      SwitchListTile(
                        title: Text(['独立事件', '已排时段的待办', '课程'][i]),
                        value: p.kinds[i],
                        onChanged: !enabled
                            ? null
                            : (b) => update(() => p.kinds[i] = b),
                      ),
                    ListTile(
                      title: const Text('时段提醒时间'),
                      trailing: DropdownButton<int>(
                        value: p.minutes,
                        items: [
                          for (final m in leadChoices)
                            DropdownMenuItem(
                              value: m,
                              child: Text(m == 0 ? '开始时' : '提前 $m 分钟'),
                            ),
                        ],
                        onChanged: !enabled
                            ? null
                            : (n) => update(() => p.minutes = n!),
                      ),
                    ),
                  ]),
                  group([
                    for (final i in [3, 4])
                      SwitchListTile(
                        title: Text(i == 3 ? '当日截止的单次待办' : '当天的重复待办'),
                        value: p.kinds[i],
                        onChanged: !enabled
                            ? null
                            : (b) => update(() => p.kinds[i] = b),
                      ),
                    ListTile(
                      title: const Text('未定时时的提醒时间'),
                      subtitle: const Text('当天已有时段提醒的同一待办不重复发送。', style: small),
                      trailing: TextButton(
                        onPressed: !enabled
                            ? null
                            : () async {
                                final t = await showTimePicker(
                                  context: context,
                                  initialTime: TimeOfDay(
                                    hour: p.at ~/ 60,
                                    minute: p.at % 60,
                                  ),
                                );
                                if (t != null && mounted) {
                                  await update(
                                    () => p.at = t.hour * 60 + t.minute,
                                  );
                                }
                              },
                        child: Text(clock(p.at)),
                      ),
                    ),
                  ]),
                  group([
                    SwitchListTile(
                      title: const Text('专注倒计时结束'),
                      subtitle: const Text('只提醒，不会自动结束或打卡', style: small),
                      value: p.kinds[5],
                      onChanged: !enabled
                          ? null
                          : (b) => update(() => p.kinds[5] = b),
                    ),
                    SwitchListTile(
                      title: const Text('隐藏通知详情'),
                      subtitle: Text(
                        win ? '系统通知不显示标题和地点' : '隐藏通知和桌面组件中的标题与地点',
                        style: small,
                      ),
                      value: p.private,
                      onChanged: busy
                          ? null
                          : (b) => update(() => p.private = b),
                    ),
                  ]),
                  const Text('接下来的提醒', style: bold),
                  const SizedBox(height: 6),
                  const Text(
                    '按当前规则展示最近 12 条。已过提醒时间的不补发。每次打开或修改时滚动安排今天起 31 天内最早的 256 个提醒时间。',
                    style: small,
                  ),
                  const SizedBox(height: 10),
                  group([
                    if (rows.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(18),
                        child: Text('近期没有需要提醒的事项', style: small),
                      ),
                    for (final n in rows.take(12))
                      ListTile(
                        title: Text(
                          n.body,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '${noticeTime(n)}  ·  ${alertKinds[n.kind]}',
                          style: small,
                        ),
                      ),
                  ]),
                ] else
                  const Text(
                    '开启后，可以分别设置课程、待办、事件和专注提醒。系统通知可能受权限或省电设置影响。',
                    style: small,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
