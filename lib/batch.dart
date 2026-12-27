part of 'main.dart';

class BatchDialog extends StatefulWidget {
  final Workspace data;
  final int? seed;
  final bool library;
  final void Function(ObjectMap, String) save;
  const BatchDialog(
    this.data,
    this.save, {
    super.key,
    this.seed,
    this.library = false,
  });
  @override
  State<BatchDialog> createState() => _BatchState();
}

class _BatchState extends State<BatchDialog> {
  late final data = widget.data;
  late final chosen = <int>{if (widget.seed != null) widget.seed!};
  final filter = TextEditingController();
  final folded = <int>{};
  bool both = false;
  bool only = false, busy = false;
  String message = '';
  @override
  void dispose() {
    filter.dispose();
    super.dispose();
  }

  void update(VoidCallback fn) => setState(() {
    message = '';
    fn();
  });
  void apply(ObjectMap map, String label) {
    try {
      widget.save(map, label);
      Navigator.pop(context, label);
    } catch (e) {
      setState(() => message = failure(e));
    }
  }

  Future<void> remove(BatchSet pick) async {
    final labels = pick.roots.take(5).map(data.path).join('\n');
    if (!await confirm(
          context,
          '批量删除 ${pick.all.length} 个条目？',
          '涉及${pick.stats}。包含折叠及搜索结果外的下级。\n\n$labels${pick.roots.length > 5 ? "\n…" : ""}\n\n外部关联项仅解除关联。删除前会保留一份本机副本，替换上一次恢复点。课程与独立事件保留。',
          '确认删除',
        ) ||
        !mounted) {
      return;
    }
    apply(pick.delete(), '批量删除');
  }

  Future<void> move(BatchSet pick) async {
    final ids = [0];
    ids.addAll(data.nodes.keys.where(pick.allows));
    final target = await showDialog<int>(
      context: context,
      builder: (c) {
        int? selected;
        String query = '';
        return StatefulBuilder(
          builder: (ctx, set) {
            final matches = ids
                .where((i) => data.path(i).toLowerCase().contains(query))
                .toList();
            return AlertDialog(
              insetPadding: const EdgeInsets.symmetric(
                horizontal: 12,
                vertical: 18,
              ),
              title: const Text('移动到'),
              content: SizedBox(
                width: 460,
                height: 360,
                child: Column(
                  children: [
                    Text('${pick.stats}。下级随父级一起移动。', style: small),
                    TextField(
                      decoration: const InputDecoration(
                        hintText: '搜索目标位置',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (s) => set(() {
                        query = s.trim().toLowerCase();
                        selected = null;
                      }),
                    ),
                    Expanded(
                      child: ListView.builder(
                        itemCount: matches.length,
                        itemBuilder: (_, i) {
                          final id = matches[i];
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            selected: selected == id,
                            leading: Icon(
                              id == 0 || data.nodes[id]!.folder
                                  ? Icons.folder_outlined
                                  : Icons.task_alt,
                            ),
                            title: Text(data.path(id)),
                            trailing: selected == id
                                ? const Icon(Icons.check)
                                : null,
                            onTap: () => set(() => selected = id),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('取消'),
                ),
                FilledButton(
                  onPressed: selected == null
                      ? null
                      : () => Navigator.pop(ctx, selected),
                  child: const Text('确认移动'),
                ),
              ],
            );
          },
        );
      },
    );
    if (!mounted || target == null) return;
    try {
      apply(pick.move(target), '批量移动');
    } catch (e) {
      setState(() => message = failure(e));
    }
  }

  Future<void> exportSelection(BatchSet pick) async {
    final md = await showDialog<bool>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('导出选中内容'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
            child: Text(
              '${pick.stats}。文件是明文，仅保留选区内部关联，不含未选中的其他内容、课程或独立事件。',
              style: small,
            ),
          ),
          ListTile(
            leading: const Icon(Icons.data_object),
            title: const Text('JSON 任务包'),
            subtitle: const Text('保留层级与时段，可合并到个人空间'),
            onTap: () => Navigator.pop(ctx, false),
          ),
          ListTile(
            leading: const Icon(Icons.description_outlined),
            title: const Text('Markdown 文档'),
            subtitle: const Text('汇总到一份 .md，方便阅读和整理'),
            onTap: () => Navigator.pop(ctx, true),
          ),
        ],
      ),
    );
    if (md == null || !mounted) return;
    setState(() => busy = true);
    try {
      final ok = await saveBytes(
        Uint8List.fromList(pick.bytes(md)),
        md ? 'saveMd' : 'selection',
      );
      if (mounted && ok) setState(() => message = '已导出 ${pick.all.length} 个条目');
    } catch (e) {
      if (mounted) setState(() => message = failure(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pick = BatchSet(data, chosen);
    final query = filter.text.toLowerCase().trim();
    final rows = <(TaskNode, int)>[];
    void add(int parent, int level) {
      for (final n in data.children(parent)) {
        if (data.raw['format'] == 'xu-0.4' &&
            !both &&
            widget.library != n.inLibrary) {
          continue;
        }
        if ((!only || pick.all.contains(n.id)) &&
            '${n.title} ${n.body}'.toLowerCase().contains(query)) {
          rows.add((n, level));
        }
        if (query.isNotEmpty || only || !folded.contains(n.id)) {
          add(n.id, level + 1);
        }
      }
    }

    add(0, 0);
    final compact = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
      backgroundColor: Colors.white,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 740),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 6, 6, 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text('多选  ·  ${pick.all.length} 个条目', style: bold),
                  ),
                  TextButton(
                    onPressed: chosen.isEmpty
                        ? null
                        : () => update(() {
                            chosen.clear();
                            only = false;
                          }),
                    child: const Text('清空'),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    tooltip: '退出多选',
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: TextField(
                controller: filter,
                onChanged: (_) => update(() {}),
                decoration: InputDecoration(
                  filled: true,
                  fillColor: base,
                  isDense: true,
                  hintText: '搜索名称或正文',
                  prefixIcon: const Icon(Icons.search),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  suffixIcon: query.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () => update(filter.clear),
                          icon: const Icon(Icons.clear),
                        ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: rows.isEmpty || only
                        ? null
                        : () => update(
                            () => chosen.addAll(rows.map((r) => r.$1.id)),
                          ),
                    child: Text(query.isEmpty ? '全选' : '全选匹配项'),
                  ),
                  TextButton(
                    onPressed: chosen.isEmpty && !only
                        ? null
                        : () => update(() => only = !only),
                    child: Text(only ? '显示全部' : '只看已选'),
                  ),
                  if (data.raw['format'] == 'xu-0.4')
                    Flexible(
                      child: TextButton(
                        onPressed: () => update(() {
                          both = !both;
                          chosen.removeWhere(
                            (id) =>
                                !both &&
                                data.nodes[id]!.inLibrary != widget.library,
                          );
                        }),
                        child: Text(
                          both ? '仅本区' : '跨区选',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (!compact)
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('选中父级会包含全部下级。要单选下级，请先取消父级。', style: small),
                ),
              ),
            const Divider(),
            Expanded(
              child: rows.isEmpty
                  ? const Center(child: Text('没有匹配的条目', style: small))
                  : ListView.builder(
                      itemCount: rows.length,
                      itemBuilder: (_, i) {
                        final (n, depth) = rows[i];
                        final id = n.id,
                            selected = pick.all.contains(id),
                            inherited = selected && !pick.roots.contains(id);
                        void toggle() {
                          FocusManager.instance.primaryFocus?.unfocus();
                          update(() {
                            if (selected) {
                              chosen.removeAll(data.subtree(id));
                            } else {
                              chosen.add(id);
                            }
                            if (chosen.isEmpty) only = false;
                          });
                        }

                        return Material(
                          color: selected ? pale : Colors.white,
                          child: InkWell(
                            key: ValueKey('pick-$id'),
                            onTap: inherited ? null : toggle,
                            child: Padding(
                              padding: EdgeInsets.only(
                                right: 14,
                                left: query.isEmpty && !only
                                    ? depth.clamp(0, 5) * 14.0
                                    : 0,
                              ),
                              child: Row(
                                children: [
                                  if (data.children(id).isNotEmpty &&
                                      query.isEmpty &&
                                      !only)
                                    IconButton(
                                      icon: Icon(
                                        folded.contains(id)
                                            ? Icons.chevron_right
                                            : Icons.expand_more,
                                      ),
                                      onPressed: () => update(() {
                                        if (!folded.add(id)) folded.remove(id);
                                      }),
                                    )
                                  else
                                    const SizedBox(width: 44, height: 48),
                                  Icon(
                                    n.folder
                                        ? Icons.folder_rounded
                                        : Icons.description_outlined,
                                    color: n.folder
                                        ? const Color(0xffca8b28)
                                        : grey,
                                    size: 19,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          n.title,
                                          maxLines: 2,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: inherited ? grey : ink,
                                          ),
                                        ),
                                        if (query.isNotEmpty || only)
                                          Text(
                                            data.path(n.parent),
                                            style: small,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                      ],
                                    ),
                                  ),
                                  Checkbox(
                                    value: selected,
                                    onChanged: inherited
                                        ? null
                                        : (_) => toggle(),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            const Divider(),
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(6),
                child: Text(
                  message,
                  style: TextStyle(
                    color: message.startsWith('已导出') ? green : Colors.red,
                  ),
                ),
              ),
            if (!compact)
              Padding(
                padding: const EdgeInsets.all(10),
                child: Wrap(
                  spacing: 8,
                  children: [
                    for (final a in [
                      ('移动', Icons.drive_file_move_outline, move),
                      ('导出', Icons.file_download_outlined, exportSelection),
                      ('删除', Icons.delete_outline, remove),
                    ])
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: a.$1 == '删除' ? Colors.red : blue,
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                        ),
                        onPressed: busy || chosen.isEmpty
                            ? null
                            : () => a.$3(pick),
                        icon: Icon(a.$2, size: 18),
                        label: Text(a.$1),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
