part of 'main.dart';

extension _Reports on _ViewerState {
  Widget reviewTabs() => Padding(
    padding: const EdgeInsets.only(bottom: 0),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(13),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Row(
          children: [
            for (final (i, label) in ['全部', '日', '周', '月'].indexed)
              Expanded(
                child: Material(
                  color: reviewScale == i ? blue : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => refresh(() => reviewScale = i),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: bold.copyWith(
                          fontSize: 15,
                          color: reviewScale == i ? Colors.white : grey,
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
  );

  void drill(int d) => refresh(() {
    reviewScale = 1;
    reviewDay = d;
  });

  Widget periodReview() {
    final anchor = reviewDay ?? today;
    final r = PeriodReport(data, anchor, reviewScale, today);
    final ranking = r.totals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    void move(int i) =>
        refresh(() => reviewDay = i < 0 ? r.first - 1 : r.last + 1);
    return Material(
      color: base,
      child: panel([
        Row(
          children: [
            IconButton(
              tooltip: '上一期',
              onPressed: () => move(-1),
              icon: const Icon(Icons.chevron_left),
            ),
            Expanded(
              child: TextButton(
                onPressed: () async {
                  final value = await selectDate(context, anchor);
                  if (value != null && mounted) {
                    refresh(() => reviewDay = value);
                  }
                },
                child: Text(r.title, style: bold, textAlign: TextAlign.center),
              ),
            ),
            IconButton(
              tooltip: '下一期',
              onPressed: () => move(1),
              icon: const Icon(Icons.chevron_right),
            ),
            TextButton(
              onPressed: () => refresh(() => reviewDay = null),
              child: Text(['', '今天', '本周', '本月'][reviewScale]),
            ),
            IconButton(
              tooltip: '导出回顾为 Markdown',
              onPressed: busy
                  ? null
                  : () async {
                      refresh(() => busy = true);
                      try {
                        if (await saveBytes(
                          utf8.encode(r.markdown()),
                          'saveMd',
                        )) {
                          notify('回顾及小记已导出为 Markdown');
                        }
                      } catch (e) {
                        notify(failure(e));
                      } finally {
                        if (mounted) refresh(() => busy = false);
                      }
                    },
              icon: const Icon(Icons.file_download_outlined, color: blue),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Material(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (final (key, v, tint) in [
                      ('投入 / 分钟', r.spent, green),
                      ('安排 / 分钟', r.planned, blue),
                      ('完成 / 次', r.count, ink),
                    ])
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(key, style: small),
                            FittedBox(
                              child: Text(
                                '$v',
                                style: bold.copyWith(fontSize: 28, color: tint),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 12),
                Text(
                  '单次完成 ${r.count - r.repeats} 项  ·  打卡 ${r.repeats} 次  ·  跳过 ${r.skips} 次',
                  style: small,
                ),
                if (reviewScale != 1) ...[
                  const SizedBox(height: 18),
                  if (reviewScale == 2) weekGraph(r) else monthGraph(r),
                  const SizedBox(height: 12),
                  Text(
                    '有投入或完成记录的天数  ${r.active} 天',
                    style: bold.copyWith(fontSize: 14),
                  ),
                ],
                if (r.pending > 0)
                  Text('按当前规则推算，至今有 ${r.pending} 次未打卡。', style: small),
              ],
            ),
          ),
        ),
        if (reviewScale == 1)
          ...dailyReview(r.days.single)
        else ...[
          if (ranking.isNotEmpty)
            collection('投入最多的待办  ·  前五项', [
              for (final e in ranking.take(5))
                ListTile(
                  onTap: () => jump(e.key.id),
                  title: Text(
                    e.key.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    '${e.value} 分钟',
                    style: bold.copyWith(fontSize: 14, color: green),
                  ),
                  subtitle: Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: LinearProgressIndicator(
                      value: e.value / r.spent,
                      color: green,
                      backgroundColor: base,
                      minHeight: 5,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ),
            ]),
          if (r.days.any((d) => d.due.isNotEmpty))
            collection('本期截止且尚未完成', [
              for (final d in r.days)
                for (final n in d.due)
                  ListTile(
                    title: Text(n.title),
                    trailing: Text(monthDay(d.day), style: small),
                    onTap: () => jump(n.id),
                  ),
            ]),
          if (r.days.any((d) => d.note.isNotEmpty))
            collection('每日小记', [
              for (final d in r.days)
                if (d.note.isNotEmpty)
                  ListTile(
                    onTap: () => drill(d.day),
                    title: Text(calendarDate(d.day), style: small),
                    subtitle: Text(
                      d.note,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
            ]),
        ],
        const SizedBox(height: 16),
        const Text('只统计待办，安排含未来时段。投入按保存的专注和每日用时计算。', style: small),
        if (r.undated > 0)
          Text('另有 ${r.undated} 分钟没有日期，仅计入「全部」。', style: small),
      ]),
    );
  }

  Widget weekGraph(PeriodReport r) {
    final peak = [
      1,
      for (final d in r.days) ...[d.spent, d.planned],
    ].reduce((a, b) => a > b ? a : b);
    Widget bar(int v, Color c) => Container(
      height: v == 0 ? 0 : (v * 92 / peak).clamp(2, 92).toDouble(),
      width: 8,
      decoration: BoxDecoration(
        color: c,
        borderRadius: BorderRadius.circular(3),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          children: [
            Text('■ 安排', style: small.copyWith(color: blue)),
            Text('■ 投入（分钟）', style: small.copyWith(color: green)),
            const Text('点日期看明细', style: small),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            for (final d in r.days)
              Expanded(
                child: Tooltip(
                  message:
                      '${calendarDate(d.day)}\n安排 ${d.planned} 分钟 · 投入 ${d.spent} 分钟',
                  child: InkWell(
                    key: ValueKey('drill-${d.day}'),
                    onTap: () => drill(d.day),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 22,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              '${d.spent}',
                              style: bold.copyWith(fontSize: 13, color: green),
                            ),
                          ),
                        ),
                        SizedBox(
                          height: 96,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              bar(d.planned, blue),
                              const SizedBox(width: 3),
                              bar(d.spent, green),
                            ],
                          ),
                        ),
                        const Divider(),
                        const SizedBox(height: 6),
                        Text(
                          weekday(d.day),
                          style: small.copyWith(
                            color: d.day == today ? blue : ink,
                          ),
                        ),
                        FittedBox(child: Text(monthDay(d.day), style: small)),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget monthGraph(PeriodReport r) {
    final peak = r.days.fold(1, (v, d) => d.spent > v ? d.spent : v);
    Widget cell(int day) {
      if (day < r.first || day > r.last) return const SizedBox.shrink();
      final d = r.days[day - r.first];
      final ratio = d.spent / peak;
      final color = d.spent == 0
          ? (d.count > 0 ? pale : base)
          : Color.lerp(const Color(0xffd5f4eb), green, ratio)!;
      return InkWell(
        onTap: () => drill(day),
        key: ValueKey('drill-$day'),
        child: Container(
          margin: const EdgeInsets.all(2),
          height: 48,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(7),
            border: day == today ? Border.all(color: blue, width: 2) : null,
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FittedBox(
                  child: Text(
                    '${dateOf(day).day}',
                    style: bold.copyWith(
                      fontSize: 13,
                      color: ratio > 0.6 ? Colors.white : ink,
                    ),
                  ),
                ),
                if (d.spent > 0 || d.count > 0)
                  FittedBox(
                    child: Text(
                      d.spent > 0 ? '${d.spent}' : '✓',
                      style: small.copyWith(
                        fontSize: 11,
                        color: ratio > 0.6 ? Colors.white : blue,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        const Text('下方数字为投入分钟，颜色越深投入越多。✓ 表示只记了完成。点日期看明细。', style: small),
        const SizedBox(height: 10),
        Row(
          children: [
            for (final w in '一二三四五六日'.split(''))
              Expanded(
                child: Text(w, textAlign: TextAlign.center, style: small),
              ),
          ],
        ),
        for (int start = monday(r.first); start <= r.last; start += 7)
          Row(
            children: [
              for (int i = 0; i < 7; i++) Expanded(child: cell(start + i)),
            ],
          ),
      ],
    );
  }

  List<Widget> dailyReview(DayReport d) => [
    collection('每日小记', [
      ListTile(
        leading: const Icon(Icons.edit_note_outlined, color: blue),
        title: Text(
          d.note.isEmpty ? '今天有哪些收获？明天想调整什么？' : d.note,
          style: d.note.isEmpty ? small : null,
        ),
        onTap: locked ? null : () => editReflection(d),
      ),
    ]),
    collection('当日待办', [
      if (d.tasks.isEmpty)
        const Padding(
          padding: EdgeInsets.all(20),
          child: Text('当天没有待办记录。可以从待办详情补记每日用时。', style: small),
        ),
      for (final n in d.tasks)
        ListTile(
          title: Text(n.title),
          subtitle: Text(d.detail(n), style: small),
          onTap: () => jump(n.id),
          trailing: locked || d.day > today
              ? null
              : IconButton(
                  tooltip: '修改当日用时',
                  icon: const Icon(Icons.history, color: blue),
                  onPressed: () => logTime(n, d.day),
                ),
        ),
    ]),
    TextButton.icon(
      onPressed: () {
        enterPlanner(d.day);
        gotoDay(d.day, 3);
      },
      icon: const Icon(Icons.calendar_today_outlined),
      label: const Text('查看当天排布'),
    ),
  ];

  Future<void> editReflection(DayReport d) async {
    String note = d.note;
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(calendarDate(d.day), style: bold),
        content: SizedBox(
          width: 460,
          child: TextFormField(
            key: const Key('note'),
            autofocus: true,
            initialValue: note,
            onChanged: (s) => note = s,
            minLines: 4,
            maxLines: 10,
            maxLength: 4000,
            decoration: const InputDecoration(
              hintText: '写下收获或明天想做的改变。清空后保存可删除。',
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, note.trim()),
            child: const Text('保存小记'),
          ),
        ],
      ),
    );
    if (result == null || result == d.note || !mounted) return;
    if (result.isEmpty &&
        !await confirm(context, '删除小记？', calendarDate(d.day), '删除')) {
      return;
    }
    if (!mounted) return;
    final err = change(
      (draft) {
        final notes = draft.raw['reflections'] ??= <String, dynamic>{};
        if (result.isEmpty) {
          notes.remove('${d.day}');
        } else {
          notes['${d.day}'] = result;
        }
        return selected ?? 0;
      },
      focus: false,
      reason: '修改每日小记前',
    );
    if (err != null) notify(err);
  }

  Future<void> logTime(TaskNode n, int initial) async {
    int d = initial;
    String value = '${n.spentOn(d)}';
    String? error;
    final dates = n.daily.keys.map<int>((k) => int.parse(k)).toList()
      ..sort((a, b) => b.compareTo(a));
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (ctx, update) {
          void chooseDay(int v) => update(() {
            d = v;
            value = '${n.spentOn(v)}';
            error = null;
          });
          return AlertDialog(
            scrollable: true,
            title: Text(
              n.title,
              style: bold,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            content: SizedBox(
              width: 420,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.calendar_today_outlined, size: 17),
                    onPressed: () async {
                      final v = await selectDate(ctx, d);
                      if (v != null && ctx.mounted) chooseDay(v);
                    },
                    label: Text(calendarDate(d)),
                  ),
                  TextFormField(
                    key: ValueKey('minutes-$d'),
                    initialValue: value,
                    onChanged: (s) => value = s,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: '当天总分钟数',
                      errorText: error,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '已计入 ${n.spentOn(d)} 分钟。保存会替换这一天的用时并更新累计，填 0 可清除。',
                    style: small,
                  ),
                  if ((n.actual ?? 0) > n.dated)
                    Text(
                      '未注明日期的 ${(n.actual ?? 0) - n.dated} 分钟仍保留，请勿重复补记。',
                      style: small,
                    ),
                  if (dates.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    const Text('最近记录', style: small),
                    for (final v in dates.take(5))
                      InkWell(
                        onTap: () => chooseDay(v),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            '${calendarDate(v)} · ${n.spentOn(v)} 分钟',
                            style: small.copyWith(color: blue),
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () {
                  final v = int.tryParse(value);
                  if (d > today) return update(() => error = '请选择今天或更早的日期');
                  if (v == null || v < 0 || v > 1440) {
                    return update(() => error = '请输入 0 至 1440 分钟');
                  }
                  final err = change((draft) {
                    setDayMinutes(draft.at(n.id), d, v);
                    return n.id;
                  }, focus: false);
                  if (err != null) {
                    update(() => error = err);
                  } else {
                    Navigator.pop(c);
                  }
                },
                child: const Text('保存用时'),
              ),
            ],
          );
        },
      ),
    );
  }
}
