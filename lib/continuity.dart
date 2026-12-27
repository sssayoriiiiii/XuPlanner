part of 'main.dart';

int nowMs() => DateTime.now().millisecondsSinceEpoch;

extension _Continuity on _ViewerState {
  Widget focusStrip() {
    final run = widget.store.activeRun;
    if (run == null) return const SizedBox.shrink();
    final n = data.nodes[run.id];
    return _RunStrip(
      run,
      n?.title ?? '原待办已不存在',
      open: () async {
        if (n != null) {
          await focusOn(n);
        } else if (await confirm(
              context,
              '清除失效的计时？',
              '找不到对应待办，本次计时无法写入回顾。',
              '清除',
            ) &&
            mounted) {
          try {
            widget.store.updateRun(run.encoded, null);
            refresh(() {});
          } catch (e) {
            notify(failure(e));
          }
        }
      },
      flip: () {
        try {
          widget.store.updateRun(
            run.encoded,
            run.running ? run.pause(nowMs()) : run.resume(nowMs()),
          );
          refresh(() {});
        } catch (e) {
          notify(failure(e));
        }
      },
    );
  }

  Future<void> showHistory() async {
    if (locked) return;
    final store = widget.store;
    final preview = await showDialog<Workspace>(
      context: context,
      builder: (c) => _HistoryDialog(store),
    );
    if (!mounted || preview == null) return;
    refresh(() => reset(preview, '历史版本'));
  }

  Future<void> restoreHistory() async {
    if (view != '历史版本') return;
    if (!await confirm(
          context,
          '恢复整个个人空间？',
          '此版本包含 ${data.tasks} 项待办、${data.blocks.length} 个时段、${data.reflections.length} 篇小记。当前内容将被替换，恢复前会保留当前版本。',
          '确认恢复',
        ) ||
        !mounted) {
      return;
    }
    try {
      final next = widget.store.commit(
        data.raw,
        newSpace: true,
        checkpoint: '恢复历史版本前',
      );
      refresh(() => reset(local = next));
      remember();
      notify('已恢复。可在「其他」中找回刚才的空间。');
    } catch (e) {
      notify(failure(e));
    }
  }

  Future<void> copyFromHistory(int id) async {
    if (view != '历史版本') return;
    try {
      final selection = BatchSet(data, {id});
      final part = Workspace.decode(
        utf8.encode(jsonEncode(selection.subset())),
      );
      final plan = MergePlan(local, part);
      if (!await confirm(
            context,
            '找回「${data.nodes[id]!.title}」？',
            '将复制到根目录，包括下级，共 ${selection.stats}。同名自动编号 ${plan.renamed} 项，跳过冲突时段 ${plan.skipped} 个。只保留选区内部关联。\n\n现有内容不变。复制已有待办会重复统计其用时和完成记录。',
            '复制到个人空间',
          ) ||
          !mounted) {
        return;
      }
      final next = widget.store.commit(plan.draft.raw, checkpoint: '找回历史条目前');
      refresh(() => reset(local = next));
      jump(next.raw['lastTask']);
      notify('已找回到根目录，原有内容保留。');
    } catch (e) {
      notify(failure(e));
    }
  }
}

class _RunStrip extends StatefulWidget {
  final FocusRun run;
  final String title;
  final VoidCallback open, flip;
  const _RunStrip(
    this.run,
    this.title, {
    required this.open,
    required this.flip,
  });
  @override
  State<_RunStrip> createState() => _RunStripState();
}

class _RunStripState extends State<_RunStrip> {
  late final Timer timer;
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && widget.run.running) setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.run, now = nowMs();
    final label = r.reviewing
        ? '待保存'
        : !r.running
        ? '已暂停'
        : r.mode == 0
        ? '正计时'
        : r.elapsed(now) >= r.target * 60000
        ? '已超时'
        : '剩余';
    return Material(
      color: pale,
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: const Key('focus-strip'),
              onTap: widget.open,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    const Icon(Icons.timelapse_outlined, color: blue, size: 20),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: bold.copyWith(fontSize: 14),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      r.reviewing ? label : '$label  ${r.display(now)}',
                      style: bold.copyWith(color: blue, fontSize: 14),
                    ),
                    const Icon(Icons.chevron_right, color: blue, size: 18),
                  ],
                ),
              ),
            ),
          ),
          if (!r.reviewing)
            IconButton(
              tooltip: r.running ? '暂停专注' : '继续专注',
              onPressed: widget.flip,
              icon: Icon(
                r.running
                    ? Icons.pause_circle_outline
                    : Icons.play_circle_outline,
                color: blue,
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryDialog extends StatefulWidget {
  final LocalStore store;
  const _HistoryDialog(this.store);
  @override
  State<_HistoryDialog> createState() => _HistoryState();
}

class _HistoryState extends State<_HistoryDialog> {
  late final s = widget.store;
  String status = '';
  bool busy = false;
  Future<void> act(String action, [RestorePoint? point]) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (action == 'create') {
        if (s.points.where((p) => p.manual).length >= 3 &&
            !await confirm(
              context,
              '替换最早的手动版本？',
              '只保留最近三份手动版本。需要长期保留时请先导出。',
              '保存新版本',
            )) {
          return;
        }
        s.manualPoint();
        status = '已保存当前版本';
      } else if (action == 'remove') {
        if (!await confirm(
          context,
          '删除这份历史版本？',
          '将永久移除 ${point!.stamp} 的这份本机副本，不影响当前空间。',
          '删除副本',
        )) {
          return;
        }
        s.forgetPoint(point.id);
        status = '已删除副本';
      } else {
        final w = s.snapshot(point!.id);
        if (action == 'preview') {
          Navigator.pop(context, w);
          return;
        }
        if (await exportFile(w)) status = '已导出明文 JSON，请妥善保管';
      }
    } catch (e) {
      status = failure(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = s.points;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 24),
      child: SizedBox(
        width: 570,
        height: 640,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 10, 6, 4),
              child: Row(
                children: [
                  const Expanded(child: Text('历史版本', style: bold)),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: busy ? null : () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: [
                  const Text(
                    '点版本只读查看，确认后才能恢复。自动保留最近 10 次修改前的内容，以及最近 7 个编辑日首次修改前的内容。手动版本另存 3 份。',
                    style: small,
                  ),
                  const SizedBox(height: 6),
                  const Text('仅保存在本机，卸载或设备损坏可能丢失。重要版本请导出到其他位置。', style: small),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => act('create'),
                    icon: const Icon(Icons.add),
                    label: const Text('保存当前版本'),
                  ),
                  if (status.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Text(status, style: small.copyWith(color: blue)),
                    ),
                  if (rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(20),
                      child: Text(
                        '尚无历史版本',
                        textAlign: TextAlign.center,
                        style: small,
                      ),
                    ),
                  for (final m in [true, false])
                    if (rows.any((p) => p.manual == m)) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 14, bottom: 4),
                        child: Text(m ? '手动保存' : '自动保存', style: small),
                      ),
                      for (final p in rows.where((p) => p.manual == m)) ...[
                        ListTile(
                          key: ValueKey('point-${p.id}'),
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            p.stamp,
                            style: bold.copyWith(fontSize: 15),
                          ),
                          subtitle: Text(
                            '${p.label} · 第 ${p.rev} 版 · ${(p.size / 1024).ceil()} KB',
                            style: small,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          onTap: busy ? null : () => act('preview', p),
                          trailing: PopupMenuButton<String>(
                            enabled: !busy,
                            tooltip: '版本操作',
                            onSelected: (v) => act(v, p),
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'preview',
                                child: Text('只读查看'),
                              ),
                              const PopupMenuItem(
                                value: 'export',
                                child: Text('导出 JSON'),
                              ),
                              const PopupMenuItem(
                                value: 'remove',
                                child: Text('删除这份副本'),
                              ),
                            ],
                          ),
                        ),
                        const Divider(),
                      ],
                    ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
