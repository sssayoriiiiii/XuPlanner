part of 'main.dart';

extension _Hub on _ViewerState {
  void occurrence(TaskNode n, int day, String? value, {int? count}) {
    final next =
        count ??
        (value == 'done'
            ? n.tally(day) + 1
            : value == null && n.checked(day)
            ? (n.tally(day) - 1).clamp(0, n.goal - 1)
            : 0);
    if (value == 'done' && next < n.goal && count == null) value = null;
    final err = change((d) {
      record(d.at(n.id), day, value, count: next);
      return n.id;
    }, focus: false);
    if (err != null) {
      notify(err);
    } else if (next > n.tally(day)) {
      celebrate(n.goal > 1 ? '打卡 $next/${n.goal}' : '已完成');
    }
  }

  Future<void> journal(TaskNode n) async {
    final days = <int>{
      for (final k in {...n.log.keys, ...n.counts.keys}) int.parse(k),
    };
    for (int day = today; day >= today - 59; day--) {
      if (n.occurs(day)) days.add(day);
    }
    final sorted = days.toList()..sort((a, b) => b.compareTo(a));
    if (days.isEmpty) {
      notify('暂无到期记录');
      return;
    }
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (c, update) => AlertDialog(
          title: const Text('重复记录'),
          content: SizedBox(
            width: 440,
            height: 410,
            child: ListView(
              children: [
                const Text('最近 60 天的应办日期和全部已保存记录，可补记或清除。', style: small),
                for (final day in sorted)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(calendarDate(day), style: small),
                    trailing: DropdownButton<String>(
                      value:
                          data.nodes[n.id]!.status(day) ??
                          (data.nodes[n.id]!.tally(day) > 0
                              ? '${data.nodes[n.id]!.tally(day)}'
                              : ''),
                      items: [
                        for (
                          int i = 1;
                          i < n.goal ||
                              (data.nodes[n.id]!.status(day) == null &&
                                  i <= data.nodes[n.id]!.tally(day));
                          i++
                        )
                          DropdownMenuItem(
                            value: '$i',
                            child: Text('$i/${n.goal}'),
                          ),
                        for (final e in const {
                          '': '未记录',
                          'done': '完成',
                          'skip': '跳过',
                        }.entries)
                          DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: locked
                          ? null
                          : (v) {
                              final hits = int.tryParse(v ?? '');
                              occurrence(
                                data.nodes[n.id]!,
                                day,
                                hits != null || v == '' ? null : v,
                                count: hits ?? (v == 'done' ? n.goal : 0),
                              );
                              update(() {});
                            },
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  Widget planInfo(TaskNode n) {
    final actions = data
        .subtree(n.id)
        .map((i) => data.nodes[i]!)
        .where((x) => x.todo);
    final used = actions.fold(0, (s, x) => s + (x.actual ?? 0));
    final booked = actions.fold(0, (s, x) => s + data.allocated(x.id));
    final single = actions.where((x) => !x.recurring);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Text(
          '累计投入  ${used == 0 ? '0 分钟' : durationText(used)}    /    目标  ${durationText(n.minutes)}',
          style: bold,
        ),
        if (n.minutes > 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: LinearProgressIndicator(
              value: (used / n.minutes).clamp(0, 1),
              minHeight: 7,
              borderRadius: BorderRadius.circular(6),
              backgroundColor: pale,
            ),
          ),
        Text(
          '已安排 ${booked == 0 ? '0 分钟' : durationText(booked)}   ·   单次待办完成 ${single.where((x) => x.done).length} / ${single.length}    ·    重复完成 ${actions.fold(0, (s, x) => s + x.log.values.where((v) => v == "done").length)} 次',
          style: small,
        ),
      ],
    );
  }

  Widget document(TaskNode n) {
    final linked = data.nodes.values.where((v) => v.link == n.id);
    return ListView(
      key: ValueKey(n.id),
      padding: EdgeInsets.all(wide ? 32 : 18),
      children: [
        Text(data.path(n.parent), style: small),
        const SizedBox(height: 12),
        Text(n.title, style: bold.copyWith(fontSize: 26)),
        const SizedBox(height: 16),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: () => readDoc(n),
              icon: const Icon(Icons.menu_book_outlined, size: 17),
              label: const Text('阅读'),
            ),
            if (!locked) ...[
              TextButton.icon(
                onPressed: () => writeDoc(n),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('编辑'),
              ),
              TextButton.icon(
                onPressed: () => edit(link: n.id),
                icon: const Icon(Icons.add_task, size: 16),
                label: const Text('关联待办'),
              ),
              PopupMenuButton<String>(
                tooltip: '文档操作',
                onSelected: (v) {
                  switch (v) {
                    case 'todo':
                      edit(link: n.id, seed: n.title);
                    case 'plan':
                      edit(link: n.id, plan: true, seed: n.title);
                    case 'extract':
                      extractChecks(n);
                    case 'remove':
                      remove(n);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'todo', child: Text('整篇设为待办')),
                  PopupMenuItem(value: 'plan', child: Text('设为长期计划')),
                  PopupMenuItem(value: 'extract', child: Text('提取复选框')),
                  PopupMenuItem(value: 'remove', child: Text('删除文档')),
                ],
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        const Divider(),
        attachments(n),
        if (linked.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('相关待办与计划  ·  ${linked.length}', style: bold),
          for (final t in linked)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: check(t),
              title: Text(t.title),
              onTap: () => choose(t.id),
              trailing: const Icon(Icons.chevron_right),
            ),
          const Divider(),
        ],
        const SizedBox(height: 18),
        Text('正文预览', style: small),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: () => readDoc(n),
          child: markdown(
            n.body.length > 800
                ? '${String.fromCharCodes(n.body.runes.take(800))}…'
                : n.body,
          ),
        ),
        if (n.body.length > 800)
          TextButton(onPressed: () => readDoc(n), child: const Text('阅读全文')),
      ],
    );
  }

  Widget collection(String name, List<Widget> children) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(6, 15, 6, 10),
        child: Text(name, style: small.copyWith(fontWeight: FontWeight.w600)),
      ),
      Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            for (final (i, c) in children.indexed) ...[
              if (i != 0) const Divider(indent: 54),
              c,
            ],
          ],
        ),
      ),
      const SizedBox(height: 10),
    ],
  );
  Widget linkRow(
    IconData icon,
    String text,
    VoidCallback? tap, [
    String? hint,
  ]) => ListTile(
    leading: Icon(icon, size: 22, color: blue),
    title: Text(text),
    subtitle: hint == null ? null : Text(hint, style: small),
    trailing: const Icon(Icons.chevron_right, size: 18),
    onTap: tap,
    enabled: tap != null,
  );
  Widget more() => Material(
    color: base,
    child: panel([
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!locked) ...[
            cloudTile(),
            if (Platform.isWindows) agent.tile(),
            exchangeTile(),
          ],
          if (!locked) ...[
            collection('个性化', [
              linkRow(
                Icons.notifications_none_rounded,
                '提醒设置',
                alertSettings,
                '课程、待办、事件和专注结束',
              ),
              linkRow(
                Icons.schedule_outlined,
                '时间轴与排程',
                policy,
                '周表范围、休息时间与分次规则',
              ),
              linkRow(Icons.tune, '设置', settings, '启动页面、任务首页、课表样式与作息模板'),
            ]),
            collection('数据管理', [
              linkRow(
                Icons.restore_outlined,
                '历史版本',
                showHistory,
                '查看、导出或恢复本机保存的版本',
              ),
              linkRow(
                Icons.file_open_outlined,
                '打开 JSON 备份或任务包',
                () => action('open'),
              ),
              linkRow(Icons.save_alt, '导出个人空间备份', () => action('save')),
              linkRow(
                Icons.history,
                '恢复上次操作前的空间',
                widget.store.checkpointLabel == null ? null : recover,
                widget.store.checkpointLabel ?? '暂无恢复点',
              ),
            ]),
          ],
          collection('学习与探索', [
            for (final v in [true, false])
              linkRow(
                v ? Icons.lightbulb_outline : Icons.language,
                v ? '学习方法' : '资源整合',
                () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: Text(v ? '学习方法' : '资源整合')),
                      body: resources(v),
                    ),
                  ),
                ),
              ),
          ]),
          collection('关于', [
            linkRow(
              Icons.layers_outlined,
              '序   V0.9.4',
              () => action('demo'),
              '查看内置示例',
            ),
          ]),
          const Text('数据保存在本机，切换设备或卸载前请导出备份。', style: small),
        ],
      ),
    ]),
  );

  void switchPane(bool lib) => refresh(() {
    library = lib;
    search.clear();
    detail = false;
    source = false;
    selected = firstFor(lib);
    remember();
  });
  int? firstFor(bool lib) {
    final n = data.nodes[data.firstId];
    if (n != null && n.inLibrary == lib) return n.id;
    return data.nodes.values.where((x) => x.inLibrary == lib).firstOrNull?.id;
  }

  void writeDoc([TaskNode? n]) {
    if (locked) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => Writing(
          data,
          widget.store,
          n,
          n?.parent ?? folderId,
          (entry) => change((d) => d.put(entry)),
        ),
      ),
    );
  }

  Future<void> readDoc(TaskNode n) async {
    final a = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (c) => Scaffold(
          body: Reader(
            n,
            locked ? null : widget.store,
            locked ? null : () => Navigator.pop(c, ''),
            locked ? null : (s) => Navigator.pop(c, s),
            standalone: true,
          ),
        ),
      ),
    );
    if (!mounted || a == null) return;
    if (a.isEmpty) {
      writeDoc(n);
    } else {
      edit(link: n.id, seed: a.split('\n').first);
    }
  }

  Future<void> extractChecks(TaskNode n) async {
    final checks = checklist(n.body).toList();
    final selected = <int>{};
    final names = data.nodes.values
        .where((x) => x.link == n.id)
        .map((x) => x.title)
        .toSet();
    for (final (i, c) in checks.indexed) {
      if (!names.contains(c.name)) selected.add(i);
    }
    if (checks.isEmpty) {
      notify('没有找到 Markdown 复选框');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('提取关联待办'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('同名关联项默认不选，原文不变。', style: small),
                  for (final (i, c) in checks.indexed)
                    CheckboxListTile(
                      title: Text(c.name),
                      value: selected.contains(i),
                      onChanged: (v) => update(() {
                        if (v!) {
                          selected.add(i);
                        } else {
                          selected.remove(i);
                        }
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: Text('提取 ${selected.length} 项'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || ok != true) return;
    final err = change((d) {
      for (final i in selected) {
        final c = checks[i];
        d.put({...item(0, c.name, done: c.done), 'link': n.id});
      }
      return n.id;
    });
    notify(err ?? '已创建 ${selected.length} 项关联待办');
  }

  Future<void> quickAdd() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (title, icon, hint)
                in library
                    ? [
                        ('新建文档', Icons.description_outlined, 'Markdown 正文'),
                        ('新建文件夹', Icons.create_new_folder_outlined, '整理文档'),
                        ('导入 Markdown', Icons.file_open_outlined, '复制本机文件'),
                      ]
                    : [
                        ('新建待办', Icons.add_task, '单次或重复执行'),
                        ('新建长期计划', Icons.flag_outlined, '分解目标，累计投入时间'),
                      ])
              ListTile(
                leading: Icon(icon, color: blue),
                title: Text(title),
                subtitle: Text(hint, style: small),
                onTap: () => Navigator.pop(ctx, title),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case '新建文档':
        writeDoc();
      case '新建文件夹':
        edit(folder: true, parent: folderId);
      case '新建待办':
        edit();
      case '新建长期计划':
        edit(plan: true);
      case '导入 Markdown':
        action('markdown');
    }
  }

  String group(TaskNode n) {
    if (n.plan) return n.done ? '已结束的计划' : '长期计划';
    if (n.checked(today)) return '已完成';
    if (n.recurring) {
      if (n.paused) return '已暂停';
      if (n.status(today) == 'skip') return '今日跳过';
      final next = n.upcoming(today);
      if (next == null) return '已结束';
      return next == today ? '今天' : '即将到来';
    }
    if (n.due != null && n.due! < today) return '已逾期';
    if (n.due == today ||
        data.timings[n.id]?.any((b) => b.day == today) == true) {
      return '今天';
    }
    if (n.due != null ||
        data.timings[n.id]?.any((b) => b.day > today) == true) {
      return '即将到来';
    }
    return '无截止日期';
  }

  String shortDate(int d) {
    final v = dateOf(d);
    return '${v.month}月${v.day}日';
  }

  String summary(TaskNode n) {
    final values = <String>[];
    if (n.parent != 0) values.add(data.nodes[n.parent]!.title);
    if (n.link != null) values.add(data.path(n.link!));
    if (n.plan) values.add('${data.children(n.id).length} 个下级');
    if (n.recurring) {
      if (n.goal > 1) {
        values.insert(
          0,
          n.occurs(today) ? '打卡 ${n.progress(today)}' : '每次 ${n.goal} 遍',
        );
      }
      values.add('↻ ${n.frequency}');
      final next = n.upcoming(today + 1);
      if (next != null) values.add('下次 ${shortDate(next)}');
    } else if (n.due != null) {
      values.add('${shortDate(n.due!)} 截止');
    }
    if (values.isEmpty && n.minutes > 0) values.add(durationText(n.minutes));
    return values.join('  ·  ');
  }

  Widget todos() {
    final groups = <String, List<TaskNode>>{};
    for (final n in data.nodes.values.where((n) => !n.inLibrary)) {
      if (query.isNotEmpty &&
          !'${n.title}\n${n.body}\n${summary(n)}'.toLowerCase().contains(
            query,
          )) {
        continue;
      }
      (groups[group(n)] ??= []).add(n);
    }
    if (groups.isEmpty) return query.isEmpty ? welcome(true) : empty('没有匹配的待办');
    final widgets = <Widget>[];
    for (final title in [
      '今天',
      '已逾期',
      '长期计划',
      '即将到来',
      '无截止日期',
      '今日跳过',
      '已暂停',
      '已结束',
      '已结束的计划',
      '已完成',
    ]) {
      final rows = groups[title];
      if (rows == null) continue;
      rows.sort(
        (a, b) =>
            (a.recurring ? a.upcoming(today) ?? 9999999 : a.due ?? 9999999)
                .compareTo(
                  b.recurring ? b.upcoming(today) ?? 9999999 : b.due ?? 9999999,
                ),
      );
      final ordered = <TaskNode>[];
      final ids = rows.map((e) => e.id).toSet();
      final byParent = <int, List<TaskNode>>{};
      for (final r in rows) {
        (byParent[ids.contains(r.parent) ? r.parent : 0] ??= []).add(r);
      }
      void append(int id) {
        for (final r in byParent[id] ?? const <TaskNode>[]) {
          ordered.add(r);
          append(r.id);
        }
      }

      append(0);
      final fold = foldGroups.contains(title) && query.isEmpty;
      widgets.add(
        InkWell(
          onTap: () => refresh(() {
            if (!foldGroups.remove(title)) foldGroups.add(title);
          }),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 16, 5, 10),
            child: Row(
              children: [
                Text(
                  title,
                  style: bold.copyWith(
                    color: title == '已逾期'
                        ? const Color(0xffb64732)
                        : title == '今天'
                        ? blue
                        : ink,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(width: 8),
                Text('${rows.length}', style: small),
                const Spacer(),
                Icon(
                  fold ? Icons.expand_more : Icons.expand_less,
                  size: 18,
                  color: grey,
                ),
              ],
            ),
          ),
        ),
      );
      if (!fold) {
        for (final (i, n) in ordered.indexed) {
          final sub = summary(n), active = wide && selected == n.id;
          widgets.add(
            Material(
              color: active ? pale : Colors.white,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(i == 0 ? 16 : 0),
                bottom: Radius.circular(i == rows.length - 1 ? 16 : 0),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => choose(n.id),
                onLongPress: locked ? null : () => batch(n.id),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    10 + (data.trail(n.id).length - 1).clamp(0, 3) * 14.0,
                    12,
                    6,
                    12,
                  ),
                  child: Row(
                    children: [
                      if (n.parent != 0)
                        const Icon(
                          Icons.subdirectory_arrow_right,
                          size: 17,
                          color: blue,
                        ),
                      SizedBox(
                        width: 34,
                        height: 36,
                        child: Center(child: check(n)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              n.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                                decoration: n.checked(today)
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: active
                                    ? blue
                                    : n.checked(today)
                                    ? grey
                                    : ink,
                              ),
                            ),
                            if (sub.isNotEmpty)
                              Text(
                                sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: small,
                              ),
                          ],
                        ),
                      ),
                      if (!locked && n.todo && !n.done && !n.paused)
                        IconButton(
                          tooltip: '安排时间 · ${n.title}',
                          onPressed: () => editSlot(
                            n.recurring ? n.upcoming(today) ?? today : today,
                            task: n,
                          ),
                          icon: Icon(
                            data.timings.containsKey(n.id)
                                ? Icons.event_available_outlined
                                : Icons.add_alarm_rounded,
                            size: 20,
                            color: data.timings.containsKey(n.id) ? blue : grey,
                          ),
                        )
                      else if (data.timings.containsKey(n.id))
                        const Icon(
                          Icons.schedule_outlined,
                          size: 16,
                          color: grey,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
          if (i + 1 < rows.length) {
            widgets.add(const Divider(indent: 50, endIndent: 12));
          }
        }
      }
    }
    return ListView.builder(
      key: ValueKey('todos-$query'),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 40),
      itemCount: widgets.length,
      itemBuilder: (_, i) => widgets[i],
    );
  }

  Widget hub() {
    final has = data.nodes.values.any((x) => x.inLibrary == library);
    return Material(
      color: base,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 10, 12),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      color: const Color(0xffe8edf7),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        for (final (v, t) in [(false, '待办'), (true, '目录')])
                          Expanded(
                            child: Material(
                              color: v == library
                                  ? Colors.white
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(11),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(11),
                                onTap: () => switchPane(v),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Center(
                                    child: Text(
                                      t,
                                      style: bold.copyWith(
                                        fontSize: 15,
                                        color: v == library ? blue : grey,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (!locked && has)
                  TextButton(
                    onPressed: () => batch(),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(48, 42),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: const Text('多选'),
                  ),
              ],
            ),
          ),
          if (has)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: searchBox(),
            ),
          Expanded(child: library ? tree() : todos()),
        ],
      ),
    );
  }

  Widget welcome(bool compact) {
    if (locked) return empty(library ? '暂无文档' : '暂无待办');
    if (compact && wide) return empty(library ? '文件夹和文档将显示在这里' : '待办和计划将显示在这里');
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            CircleAvatar(
              radius: 36,
              backgroundColor: pale,
              child: Icon(
                library ? Icons.article_outlined : Icons.task_alt,
                size: 36,
                color: blue,
              ),
            ),
            const SizedBox(height: 22),
            Text(
              library ? '存下你的第一篇文档' : '今天想做些什么？',
              style: bold.copyWith(fontSize: 21),
            ),
            const SizedBox(height: 8),
            Text(
              library ? '导入 Markdown，或从空白页开始' : '写下想做的事，时间可以稍后安排',
              style: small,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: quickAdd,
              icon: const Icon(Icons.add),
              label: Text(library ? '新建或导入' : '添加待办或计划'),
            ),
            if (!library)
              TextButton(
                onPressed: () => action('demo'),
                child: const Text('先看看示例'),
              ),
          ],
        ),
      ),
    );
  }
}

String durationText(int m) => m == 0
    ? '未设置'
    : m < 60
    ? '$m 分钟'
    : '${m ~/ 60} 小时${m % 60 == 0 ? "" : " ${m % 60} 分钟"}';
