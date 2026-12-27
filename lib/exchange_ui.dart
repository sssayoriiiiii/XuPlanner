part of 'main.dart';

String get _system => Platform.isAndroid ? 'Android' : 'Windows';

extension _Exchange on _ViewerState {
  Widget exchangeTile() => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Material(
      color: pale,
      borderRadius: BorderRadius.circular(16),
      child: ListTile(
        leading: const Icon(Icons.sync_alt_rounded, color: blue),
        title: const Text('双端交换', style: bold),
        subtitle: const Text('在手机和电脑之间传递数据，接收前核对差异', style: small),
        trailing: const Icon(Icons.chevron_right, color: blue),
        onTap: exchangeHome,
      ),
    ),
  );

  Future<void> exchangeHome() async {
    if (locked || busy) return;
    final next = await Navigator.push<Workspace>(
      context,
      MaterialPageRoute(builder: (_) => _ExchangeHome(widget.store, local)),
    );
    if (next != null && mounted) {
      refresh(() => reset(local = next));
      remember();
      notify('已接收。可在「其他 → 历史版本」查看接收前的内容。');
    }
  }
}

class _ExchangeHome extends StatefulWidget {
  final LocalStore store;
  final Workspace data;
  const _ExchangeHome(this.store, this.data);
  @override
  State<_ExchangeHome> createState() => _ExchangeHomeState();
}

Widget _wrapPage(
  String title,
  List<Widget> children, {
  bool busy = false,
  Widget? bottom,
}) => PopScope(
  canPop: !busy,
  child: Scaffold(
    backgroundColor: base,
    appBar: AppBar(title: Text(title, style: bold), centerTitle: false),
    bottomNavigationBar: bottom == null
        ? null
        : SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Center(
                heightFactor: 1,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 780),
                  child: bottom,
                ),
              ),
            ),
          ),
    body: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 820),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [if (busy) const LinearProgressIndicator(), ...children],
          ),
        ),
      ),
    ),
  ),
);

Widget _surface(List<Widget> children, {Color color = Colors.white}) =>
    Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(17),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );

String _summary(Workspace w) =>
    '${w.tasks} 项待办 · ${w.nodes.values.where((n) => n.doc).length} 篇文档 · ${w.blocks.length} 个时段 · ${w.reflections.length} 篇小记';

class _ExchangeHomeState extends State<_ExchangeHome> {
  late final s = widget.store;
  bool busy = false;
  String message = '';
  Future<void> send() async {
    if (busy) return;
    if (!await confirm(
          context,
          '导出完整交换包？',
          '包含文档正文、待办、日程、用时和小记。JSON 文件为明文，请通过你信任的方式传给另一台设备。',
          '选择保存位置',
        ) ||
        !mounted) {
      return;
    }
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final pack = s.prepare(widget.data, _system);
      if (await saveBytes(pack.bytes(), 'exchange')) {
        s.sent(pack);
        message = '已保存交换包。请把这个 JSON 文件传到另一台设备，再选「接收交换包」。';
      }
    } catch (e) {
      message = failure(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> receive() async {
    if (busy) return;
    setState(() {
      busy = true;
      message = '';
    });
    try {
      final bytes = await pickJson();
      if (bytes == null || !mounted) return;
      final parcel = await compute(Parcel.parse, bytes);
      if (!mounted) return;
      final plan = s.compare(widget.data, parcel);
      final accepted = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (_) => _ReviewExchange(plan, s)),
      );
      if (accepted == true && mounted) {
        Navigator.pop(context, s.load());
      }
    } catch (e) {
      message = failure(e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final history = s.exchanges;
    final outgoing = history.where((e) => e.sending).firstOrNull;
    final incoming = history.where((e) => !e.sending).firstOrNull;
    final blocked = s.activeRun != null;
    return _wrapPage('双端交换', [
      _surface([
        Row(
          children: [
            Icon(
              Platform.isAndroid
                  ? Icons.smartphone
                  : Icons.desktop_windows_outlined,
              color: Colors.white,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '本机 · $_system',
                style: bold.copyWith(color: Colors.white, fontSize: 19),
              ),
            ),
            const Icon(Icons.sync_alt_rounded, size: 32, color: Colors.white),
          ],
        ),
        const SizedBox(height: 14),
        Text(_summary(widget.data), style: small.copyWith(color: Colors.white)),
        const SizedBox(height: 18),
        Text(
          '最近导出   ${outgoing?.stamp ?? "尚未导出"}\n最近接收   ${incoming?.stamp ?? "尚未接收"}',
          style: small.copyWith(color: Colors.white, height: 1.9),
        ),
      ], color: blue),
      if (blocked)
        _surface([
          const Text('有未结束的专注。请先返回计时条保存或放弃，再交换数据。', style: bold),
        ], color: const Color(0xfffff1df)),
      if (message.isNotEmpty)
        _surface([
          Text(message, style: bold.copyWith(color: ink, fontSize: 14)),
        ], color: pale),
      _surface([
        const Text('用文件传递，双方都可离线编辑', style: bold),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed:
              busy || blocked || (!widget.data.hasContent && history.isEmpty)
              ? null
              : send,
          icon: const Icon(Icons.file_upload_outlined),
          label: const Text('导出交换包'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: busy || blocked ? null : receive,
          icon: const Icon(Icons.file_download_outlined),
          label: const Text('接收交换包'),
        ),
        const SizedBox(height: 10),
        const Text('接收时先预览。只有最后确认才会写入本机。', style: small),
      ]),
      _surface([
        const Text('第一次使用', style: bold),
        const SizedBox(height: 10),
        for (final (i, t) in [
          '从资料较全的设备导出，把 JSON 文件传到另一端。两边都有重要资料时，建议先分别导出普通备份。',
          '另一端接收，核对后确认。若首次合并两份独立资料，同名项目可能重复。',
          '换设备前，从刚用过的设备导出新包传回。两边都改过时，先处理冲突，再把结果传回另一端。',
        ].indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${i + 1}   ',
                  style: bold.copyWith(color: blue, fontSize: 14),
                ),
                Expanded(child: Text(t, style: small)),
              ],
            ),
          ),
        const Text('仅交换已保存的空间内容。通知设置、草稿、计时状态、历史版本和阅读位置留在本机。', style: small),
      ]),
    ], busy: busy);
  }
}

class _ReviewExchange extends StatefulWidget {
  final ExchangePlan plan;
  final LocalStore store;
  final bool cloud;
  const _ReviewExchange(this.plan, this.store, {this.cloud = false});
  @override
  State<_ReviewExchange> createState() => _ReviewExchangeState();
}

class _ReviewExchangeState extends State<_ReviewExchange> {
  late final p = widget.plan;
  bool onlyConflicts = false;
  String error = '';
  Future<void> commit() async {
    try {
      final result = p.result();
      final replace = p.replace && p.local.hasContent;
      if (!await confirm(
            context,
            replace ? '替换整个个人空间？' : '确认接收？',
            '${replace ? "本机现有资料将被替换。" : "核对后的结果将写入本机。"}\n\n${_summary(result)}\n\n${p.local.hasContent ? "会保留接收前的恢复点。" : "会创建可编辑的个人空间。"}',
            replace ? '确认替换' : '确认接收',
          ) ||
          !mounted) {
        return;
      }
      if (!widget.cloud) widget.store.accept(p);
      Navigator.pop(context, true);
    } catch (e) {
      setState(() => error = failure(e));
    }
  }

  Widget diff(Difference d) {
    Widget side(String label, String value, bool remote) {
      final selected = d.takeOther == remote;
      return Material(
        color: selected ? pale : base,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          onTap: () => setState(() {
            error = '';
            d.takeOther = remote;
          }),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      selected
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked,
                      size: 17,
                      color: selected ? blue : grey,
                    ),
                    Expanded(
                      child: Text(
                        ' $label',
                        style: small.copyWith(
                          color: selected ? blue : ink,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: small,
                  maxLines: 5,
                  overflow: TextOverflow.ellipsis,
                ),
                if (value.length > 60 || value.split('\n').length > 4)
                  TextButton(
                    onPressed: () => showDialog<void>(
                      context: context,
                      builder: (c) => AlertDialog(
                        scrollable: true,
                        title: Text(label),
                        content: SelectableText(value),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(c),
                            child: const Text('关闭'),
                          ),
                        ],
                      ),
                    ),
                    child: const Text('查看全文'),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    final left = side('本机', d.left, false), right = side('传入', d.right, true);
    return _surface([
      Text(
        d.label,
        style: bold.copyWith(fontSize: 15),
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
      ),
      if (d.conflict)
        Text(
          d.takeOther == null
              ? '两端均有修改，请选一边'
              : '已选择${d.takeOther! ? "传入" : "本机"}',
          style: small.copyWith(
            color: d.takeOther == null ? const Color(0xff9d5200) : green,
          ),
        ),
      const SizedBox(height: 10),
      LayoutBuilder(
        builder: (_, box) => box.maxWidth >= 520
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: left),
                  const SizedBox(width: 10),
                  Expanded(child: right),
                ],
              )
            : Column(children: [left, const SizedBox(height: 8), right]),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final list = [
      ...p.changes.where((d) => d.conflict),
      if (!onlyConflicts) ...p.changes.where((d) => !d.conflict),
    ];
    return _wrapPage(
      widget.cloud ? '核对云端更改' : '核对交换包',
      [
        _surface([
          Text('来自 ${p.parcel.platform}  ·  ${p.parcel.created}', style: small),
          const SizedBox(height: 8),
          Text(_summary(p.parcel.data), style: bold),
          const SizedBox(height: 12),
          Text('本机  ·  ${_summary(p.local)}', style: small),
          const Divider(height: 24),
          Text(
            !p.local.hasContent && !p.related
                ? '在空白空间接收'
                : p.related
                ? '已找到共同版本'
                : p.sameContents
                ? '两端内容一致，确认后建立交换记录'
                : '首次配对或没有可用的共同版本',
            style: bold,
          ),
          if (!p.replace)
            Text(
              '传入差异  ·  新增 ${p.additions}  修改 ${p.edits}  删除 ${p.removals}\n仅本机修改 ${p.kept}  ·  两端冲突 ${p.conflicts}',
              style: small,
            ),
          if (!p.replace && p.changes.isNotEmpty)
            const Text('蓝色为将保留的内容。可以逐项改选，日程按整天选择。', style: small),
        ]),
        if (p.firstPair)
          _surface([
            const Text('两端没有共同记录，无法判断哪些条目相同。请先选择接收方式。', style: small),
            for (final choice in [false, true])
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  (choice ? p.replace : p.approvedUnion)
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: blue,
                ),
                title: Text(choice ? '整份替换' : '合并独立资料'),
                subtitle: Text(
                  choice ? '移除本机独有内容，采用传入空间。' : '保留双方条目。同名任务、文档及其用时可能重复。',
                  style: small,
                ),
                onTap: () => setState(() {
                  error = '';
                  p.replace = choice;
                  p.approvedUnion = !choice;
                }),
              ),
          ], color: const Color(0xfffff4e5)),
        if (!p.replace) ...[
          if (p.conflicts > 0)
            SwitchListTile(
              title: const Text('只看冲突'),
              value: onlyConflicts,
              onChanged: (v) => setState(() => onlyConflicts = v),
            ),
          if (p.changes.isEmpty)
            _surface([const Text('无需改变本机内容。确认后记录此次交换。', style: small)]),
          for (final row in list) diff(row),
        ] else
          _surface([
            const Text('传入内容概览', style: bold),
            for (final n in p.parcel.data.nodes.values.take(10))
              Text(
                n.title,
                style: small,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            if (p.parcel.data.nodes.length > 10) const Text('…', style: small),
            if (p.parcel.data.blocks.isNotEmpty)
              Text(
                '日程从 ${calendarDate(p.parcel.data.blocks.first.day)} 至 ${calendarDate(p.parcel.data.blocks.last.day)}',
                style: small,
              ),
          ]),
      ],
      bottom: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error.isNotEmpty)
            Text(error, style: small.copyWith(color: Colors.red)),
          FilledButton(
            onPressed: p.ready ? commit : null,
            child: Text(
              p.unanswered > 0
                  ? '还有 ${p.unanswered} 处冲突'
                  : p.ready
                  ? '核对结果并接收'
                  : '请选择接收方式',
            ),
          ),
        ],
      ),
    );
  }
}
