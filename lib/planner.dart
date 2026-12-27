part of 'main.dart';

const palette = [
  Color(0xff077966),
  Color(0xff7251ac),
  Color(0xffb24075),
  Color(0xff086978),
  Color(0xff78459a),
  Color(0xff54812c),
];
int? termOf(Workspace w) => w.raw['term'] is int ? w.raw['term'] as int : null;
String defaultTimes(Workspace w) {
  final rows = [...w.rows[w.active]];
  if (rows.length == 9 && rows.last == '16:40-17:25') {
    rows.addAll(['18:30-19:15', '19:20-20:05', '20:10-20:55']);
  }
  return rows.join('\n');
}

Future<int?> selectDate(BuildContext ctx, int d) async {
  final dt = dateOf(d);
  final chosen = await showDatePicker(
    context: ctx,
    initialDate: dt,
    firstDate: DateTime(dt.year < 1900 ? dt.year : 1900),
    lastDate: DateTime(dt.year > 2200 ? dt.year : 2200, 12, 31),
  );
  return chosen == null ? null : dayOf(chosen);
}

String monthDay(int d) => '${dateOf(d).month}/${dateOf(d).day}';

class _Elapsed extends CustomPainter {
  final double fraction;
  const _Elapsed([this.fraction = 1]);
  @override
  void paint(Canvas c, Size s) {
    final h = s.height * fraction;
    if (h <= 0) return;
    c.save();
    final r = Rect.fromLTWH(0, 0, s.width, h);
    c.clipRect(r);
    c.drawRect(r, Paint()..color = const Color(0x1362748a));
    final pen = Paint()
      ..color = const Color(0x2462748a)
      ..strokeWidth = .8;
    for (double x = -h; x < s.width; x += 9) {
      c.drawLine(Offset(x, h), Offset(x + h, 0), pen);
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Elapsed old) => fraction != old.fraction;
}

class _SlotTarget extends StatefulWidget {
  final int day;
  final double factor;
  final Future<void> Function(int) open;
  const _SlotTarget(this.day, this.factor, this.open, {super.key});
  @override
  State<_SlotTarget> createState() => _SlotState();
}

class _SlotState extends State<_SlotTarget> {
  int? minute;
  bool editing = false;
  void point(double? y) {
    final next = y == null
        ? null
        : (y / widget.factor ~/ 15 * 15).clamp(0, 1425);
    if (mounted && !editing && next != minute) setState(() => minute = next);
  }

  @override
  Widget build(BuildContext c) => MouseRegion(
    onHover: (e) => point(e.localPosition.dy),
    onExit: (_) => point(null),
    child: Listener(
      onPointerDown: (e) => point(e.localPosition.dy),
      onPointerMove: (e) {
        if (minute != null) point(e.localPosition.dy);
      },
      onPointerCancel: (_) => point(null),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapCancel: () => point(null),
        onTapUp: (p) async {
          point(p.localPosition.dy);
          editing = true;
          try {
            await widget.open(minute!);
          } finally {
            editing = false;
            point(null);
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (minute != null)
              Positioned(
                top: minute! * widget.factor,
                height: 15 * widget.factor,
                left: 0,
                right: 0,
                child: Container(
                  decoration: BoxDecoration(
                    color: pale,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(width: 1.5, color: blue),
                  ),
                  alignment: Alignment.center,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(
                      clock(minute!),
                      style: const TextStyle(
                        color: blue,
                        fontWeight: FontWeight.bold,
                        fontSize: 11,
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
}

extension _Planner on _ViewerState {
  List<TimeBlock> onDate(int d) => data.blocks
      .where((b) => b.day == d && (!courseOnly || b.kind == 2))
      .toList();
  int? weekNo(int d) {
    final t = termOf(data);
    if (t == null || d < t) return null;
    final n = (d - t) ~/ 7 + 1;
    return n <= (data.raw['weeks'] as int? ?? 20) ? n : null;
  }

  String weekLabel(int d) {
    final academic = data.prefs.academic ? weekNo(d) : null;
    return academic == null ? 'W${naturalWeek(d)}' : '第$academic周';
  }

  Widget effortCard(Iterable<TaskNode> tasks, int actual) {
    final once = tasks.where((n) => !n.recurring);
    final estimate = once.fold(0, (s, n) => s + n.minutes);
    final booked = tasks.fold(0, (s, n) => s + data.allocated(n.id));
    final done = once.fold(0, (s, n) => s + (n.actual ?? 0));
    String fmt(int m) => m == 0 ? '0 分钟' : durationText(m);
    final max = [actual, booked, 1].reduce((a, b) => a > b ? a : b);
    return collection('待办投入  ·  全部日期', [
      Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (label, m, c) in [
              ('日历已安排', booked, blue),
              ('实际已记录', actual, green),
            ]) ...[
              Row(
                children: [
                  Expanded(child: Text(label, style: small)),
                  Text(fmt(m), style: bold.copyWith(fontSize: 14)),
                ],
              ),
              const SizedBox(height: 6),
              LinearProgressIndicator(
                value: m / max,
                color: c,
                backgroundColor: line,
                minHeight: 7,
                borderRadius: BorderRadius.circular(8),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              '单次待办预计 ${fmt(estimate)}，实际 ${fmt(done)}。上图包含重复待办的累计时间。',
              style: small,
            ),
          ],
        ),
      ),
    ]);
  }

  String get caption {
    final t = dateOf(day),
        m = monday(day),
        w = data.prefs.academic ? weekNo(day) : null;
    return switch (scale) {
      0 => '${t.year} 年',
      1 => '${t.year} 年 ${t.month} 月',
      2 =>
        '${w == null ? "${dateOf(m + 3).year} 年 · W${naturalWeek(m)}" : "第 $w 周"}   ${monthDay(m)} – ${monthDay(m + 6)}',
      3 => calendarDate(day),
      _ => '全部时段',
    };
  }

  void shift(int delta) {
    final t = dateOf(day);
    gotoDay(switch (scale) {
      0 => dayOf(DateTime.utc(t.year + delta, t.month)),
      1 => dayOf(DateTime.utc(t.year, t.month + delta)),
      2 => day + delta * 7,
      _ => day + delta,
    }, scale);
  }

  Widget planner() {
    final mini =
        MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom <
        450;
    final notes = (data.raw['courseNotes'] as List? ?? [])
        .whereType<String>()
        .where((s) {
          final m = RegExp(r'/(\d+)-(\d+)周').firstMatch(s);
          if (m == null || scale != 2 && scale != 3) return false;
          final w = weekNo(day);
          return w != null && w >= int.parse(m[1]!) && w <= int.parse(m[2]!);
        })
        .toList();
    return Column(
      children: [
        if (!immersive && (!mini || scale != 4))
          Padding(
            padding: EdgeInsets.fromLTRB(wide ? 22 : 8, 8, wide ? 20 : 8, 0),
            child: Row(
              children: [
                Flexible(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(11),
                      color: base,
                    ),
                    padding: const EdgeInsets.all(3),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final (i, title) in [
                          '年',
                          '月',
                          '周',
                          '日',
                          '列表',
                        ].indexed)
                          Flexible(
                            child: Material(
                              color: scale == i ? blue : Colors.transparent,
                              borderRadius: BorderRadius.circular(9),
                              child: InkWell(
                                onTap: () => gotoDay(day, i),
                                borderRadius: BorderRadius.circular(9),
                                child: Container(
                                  width: wide ? 58 : 45,
                                  height: 36,
                                  alignment: Alignment.center,
                                  child: Text(
                                    title,
                                    style: TextStyle(
                                      color: scale == i ? Colors.white : grey,
                                      fontSize: 14,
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
                if (wide) const Spacer(),
                if (scale != 4)
                  IconButton(
                    tooltip: courseOnly ? '显示全部安排' : '只看课程',
                    onPressed: () => refresh(() => courseOnly = !courseOnly),
                    icon: Icon(
                      courseOnly ? Icons.school : Icons.school_outlined,
                      color: courseOnly ? blue : grey,
                    ),
                  ),
                IconButton(
                  onPressed: preferences,
                  tooltip: '学期与作息',
                  icon: const Icon(Icons.tune_rounded, color: grey),
                ),
              ],
            ),
          ),
        if (scale == 4) ...[
          Padding(padding: const EdgeInsets.all(10), child: searchBox()),
          Expanded(child: schedule()),
        ] else ...[
          if (!immersive)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: wide ? 14 : 2),
              child: Row(
                children: [
                  IconButton(
                    tooltip: '向前',
                    onPressed: () => shift(-1),
                    icon: const Icon(Icons.chevron_left),
                  ),
                  Flexible(
                    child: TextButton(
                      onPressed: () async {
                        final next = await selectDate(context, day);
                        if (next != null && mounted) gotoDay(next, scale);
                      },
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(caption, style: bold),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '向后',
                    onPressed: () => shift(1),
                    icon: const Icon(Icons.chevron_right),
                  ),
                  if (wide) const Spacer(),
                  TextButton(
                    onPressed: () => gotoDay(today, scale),
                    child: Text(['今年', '本月', '本周', '今日'][scale]),
                  ),
                ],
              ),
            ),
          if (courseOnly && !immersive)
            TextButton(
              onPressed: () => refresh(() => courseOnly = false),
              child: const Text('仅显示课程   ×'),
            ),
          if (!mini && !immersive && notes.isNotEmpty)
            InkWell(
              onTap: preferences,
              child: Container(
                width: double.infinity,
                color: pale,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 7,
                ),
                child: Text(
                  '本周提醒  ·  ${notes.join("、")}',
                  style: small,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          if (!courseOnly && !mini && !immersive) agendaStrip(),
          const Divider(),
          Expanded(
            child: switch (scale) {
              0 => yearGrid(),
              1 => monthGrid(),
              2 => LayoutBuilder(
                builder: (_, bounds) => weekGrid(bounds.maxHeight),
              ),
              _ => dayList(),
            },
          ),
        ],
      ],
    );
  }

  Widget yearGrid() {
    final year = dateOf(day).year;
    return GridView.count(
      crossAxisCount: wide ? 4 : 2,
      mainAxisExtent: wide ? 136 : 116,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
      padding: const EdgeInsets.all(14),
      children: [
        for (int m = 1; m <= 12; m++)
          Builder(
            builder: (_) {
              final d = dayOf(DateTime.utc(year, m)),
                  count = data.blocks
                      .where(
                        (b) =>
                            b.day >= d &&
                            b.day < dayOf(DateTime.utc(year, m + 1)) &&
                            (!courseOnly || b.kind == 2),
                      )
                      .length;
              final window = periodWindow(d, 1);
              final extra = courseOnly
                  ? 0
                  : spansIn(window).length + plansIn(window).length;
              return Material(
                color: count > 0 ? pale : base,
                borderRadius: BorderRadius.circular(16),
                child: InkWell(
                  onTap: () => gotoDay(d, 1),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text('$m 月', style: bold),
                        const SizedBox(height: 5),
                        Text('$count 个时段', style: small),
                        if (extra > 0)
                          Text(
                            '$extra 项计划或跨期',
                            style: small,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value: (count / 45).clamp(0, 1),
                          minHeight: 4,
                          color: blue,
                          backgroundColor: line,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget monthGrid() {
    final t = dateOf(day),
        first = dayOf(DateTime.utc(t.year, t.month)),
        last = dayOf(DateTime.utc(t.year, t.month + 1)) - 1;
    final cells = monday(last) - monday(first) + 7;
    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        Row(
          children: [
            SizedBox(
              width: wide ? 76 : 44,
              child: const Center(child: Text('周次', style: small)),
            ),
            for (int i = 0; i < 7; i++)
              Expanded(
                child: Center(child: Text(weekday(i), style: small)),
              ),
          ],
        ),
        for (int row = 0; row < cells; row += 7)
          Row(
            children: [
              SizedBox(
                width: wide ? 76 : 44,
                child: TextButton(
                  key: ValueKey('week-${monday(first) + row}'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero),
                  onPressed: () => gotoDay(monday(first) + row, 2),
                  child: FittedBox(
                    child: Text(
                      weekLabel(monday(first) + row),
                      style: small.copyWith(
                        color: blue,
                        fontSize: wide ? 14 : 11,
                      ),
                    ),
                  ),
                ),
              ),
              for (int col = 0; col < 7; col++)
                Expanded(
                  child: Builder(
                    builder: (_) {
                      final d = monday(first) + row + col, items = onDate(d);
                      final extra = repeatsAt(d).length;
                      final range =
                          !courseOnly && spansIn((from: d, to: d)).isNotEmpty;
                      return Padding(
                        padding: const EdgeInsets.all(2),
                        child: Material(
                          color: d == day ? pale : base,
                          borderRadius: BorderRadius.circular(10),
                          child: InkWell(
                            onTap: () => gotoDay(d, 3),
                            child: CustomPaint(
                              painter: d < today ? const _Elapsed() : null,
                              child: SizedBox(
                                height: wide ? 96 : 66,
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      '${dateOf(d).day}',
                                      style: TextStyle(
                                        color: d == today
                                            ? blue
                                            : d < first || d > last
                                            ? Colors.black38
                                            : ink,
                                        fontWeight: d == today
                                            ? FontWeight.bold
                                            : null,
                                      ),
                                    ),
                                    if (range)
                                      Container(
                                        height: 3,
                                        width: 20,
                                        color: green,
                                      ),
                                    if (items.isNotEmpty || extra > 0) ...[
                                      if (wide && items.isNotEmpty)
                                        Text(
                                          items.first.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: small,
                                        ),
                                      Text(
                                        '${items.length + extra} 项',
                                        style: const TextStyle(
                                          color: blue,
                                          fontSize: 11,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        const Padding(
          padding: EdgeInsets.all(10),
          child: Text('灰色斜线表示已过去，绿线表示跨期安排。点周次看周表，点日期看当天。', style: small),
        ),
      ],
    );
  }

  Widget dayList() {
    final items = onDate(day), floating = repeatsAt(day);
    return ListView(
      padding: EdgeInsets.all(wide ? 28 : 14),
      children: [
        Text(
          '${items.length} 个时段   ·   共 ${items.fold(0, (s, b) => s + b.minutes)} 分钟',
          style: small,
        ),
        const SizedBox(height: 14),
        for (final b in items) block(b, false),
        if (floating.isNotEmpty) ...[
          const Text('重复待办 · 未占用时段', style: bold),
          for (final n in floating) repeatRow(n, day),
        ],
        if (!courseOnly)
          for (final r in spansIn(window))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.date_range, color: green),
              title: Text(r['name']),
              subtitle: Text(
                '${monthDay(r["from"])} – ${monthDay(r["to"])} · 跨期安排',
              ),
              onTap: locked ? null : () => span(r),
            ),
        if (items.isEmpty && floating.isEmpty)
          const Text('这一天没有定时安排。', style: small),
        if (!locked)
          TextButton.icon(
            onPressed: () => editSlot(day),
            icon: const Icon(Icons.add),
            label: const Text('添加时段'),
          ),
      ],
    );
  }

  Widget weekGrid(double available) {
    final start = monday(day);
    final entries = [for (int i = 0; i < 7; i++) ...onDate(start + i)];

    const first = 0, last = 24;
    final pref = data.prefs;
    if (!immersive) steadyHeight = available;
    final factor = fitWeek
        ? (((steadyHeight ?? available) - 62) / (pref.viewTo - pref.viewFrom))
              .clamp(.55, 2.0)
        : wide
        ? 1.65
        : 1.45;
    final height = 1440 * factor;
    final left = wide ? 62.0 : 42.0;
    final key = (start, fitWeek, pref.viewFrom, pref.viewTo);
    if (weekAnchor != key) {
      weekAnchor = key;
      final target = targetMinute;
      targetMinute = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && weekAnchor == key && weekScroll.hasClients) {
          final p = weekScroll.position;
          final now = DateTime.now();
          final y = (now.hour * 60 + now.minute) * factor;
          final initial = target != null
              ? target * factor
              : start == monday(today)
              ? (y - p.viewportDimension * .33)
                    .clamp(0.0, pref.viewFrom * factor)
                    .toDouble()
              : pref.viewFrom * factor;
          final offset =
              target == null &&
                  start == monday(today) &&
                  y > initial + p.viewportDimension * .75
              ? y - p.viewportDimension * .35
              : initial;
          weekScroll.jumpTo(
            offset.clamp(0.0, weekScroll.position.maxScrollExtent),
          );
        }
      });
    }
    final now = DateTime.now();
    final minute = now.hour * 60 + now.minute;
    return Column(
      children: [
        Row(
          children: [
            SizedBox(
              width: left,
              child: Column(
                children: [
                  IconButton(
                    tooltip: immersive ? '退出沉浸' : '锁定沉浸',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 28,
                    ),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      immersive ? Icons.fullscreen_exit : Icons.fullscreen,
                      size: 19,
                      color: blue,
                    ),
                    onPressed: () => hideChrome(!immersive, lock: !immersive),
                  ),
                  IconButton(
                    tooltip: fitWeek ? '放大课表' : '适应窗口',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints.tightFor(
                      width: 40,
                      height: 28,
                    ),
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      fitWeek
                          ? Icons.zoom_in_rounded
                          : Icons.fit_screen_outlined,
                      size: 17,
                      color: grey,
                    ),
                    onPressed: () => refresh(() {
                      if (weekScroll.hasClients) {
                        targetMinute = (weekScroll.offset / factor).round();
                      }
                      fitWeek = !fitWeek;
                    }),
                  ),
                ],
              ),
            ),
            for (int i = 0; i < 7; i++)
              Expanded(
                child: Material(
                  color: start + i == today ? pale : Colors.white,
                  child: InkWell(
                    onTap: () => gotoDay(start + i, 3),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        children: [
                          Text(
                            weekday(i),
                            style: TextStyle(
                              fontSize: wide ? 14 : 12,
                              color: start + i == today ? blue : ink,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            monthDay(start + i),
                            style: small.copyWith(fontSize: wide ? 12 : 10),
                          ),
                          const SizedBox(height: 2),
                          Container(
                            width: 15,
                            height: 3,
                            color: repeatsAt(start + i).isNotEmpty
                                ? blue
                                : !courseOnly &&
                                      spansIn((from: start + i, to: start + i))
                                          .isNotEmpty
                                ? green
                                : Colors.transparent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        const Divider(),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: (v) {
                  final dy = switch (v) {
                    ScrollUpdateNotification(
                      :final dragDetails,
                      :final scrollDelta,
                    )
                        when dragDetails != null =>
                      scrollDelta ?? 0.0,
                    OverscrollNotification(
                      :final dragDetails,
                      :final overscroll,
                    )
                        when dragDetails != null =>
                      overscroll,
                    _ => 0.0,
                  };
                  if (!wide &&
                      !pinned &&
                      dy.abs() > 3 &&
                      (dy > 0) != immersive) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted && scale == 2 && tab == 1 && !pinned) {
                        hideChrome(dy > 0);
                      }
                    });
                  }
                  return false;
                },
                child: SingleChildScrollView(
                  controller: weekScroll,
                  child: SizedBox(
                    height: height + 18,
                    child: Stack(
                      children: [
                        for (int h = first; h <= last; h++)
                          Positioned(
                            left: 0,
                            right: 0,
                            top: (h - first) * 60 * factor,
                            child: Row(
                              children: [
                                SizedBox(
                                  width: left,
                                  child: Center(
                                    child: Text(
                                      clock(h * 60),
                                      style: small.copyWith(
                                        color:
                                            start == monday(today) &&
                                                ((h * 60 - minute) * factor)
                                                        .abs() <
                                                    (wide ? 18 : 22)
                                            ? Colors.transparent
                                            : grey,
                                        fontSize: wide ? 12 : 10,
                                      ),
                                    ),
                                  ),
                                ),
                                const Expanded(child: Divider()),
                              ],
                            ),
                          ),
                        if (start == monday(today))
                          Positioned(
                            left: 0,
                            top: (minute * factor - (wide ? 2 : 6)).clamp(
                              0,
                              height - 12,
                            ),
                            width: left,
                            height: wide ? 21 : 29,
                            child: IgnorePointer(
                              child: Container(
                                color: const Color(0xffcf343a),
                                alignment: Alignment.center,
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    wide
                                        ? '现在 ${clock(minute)}'
                                        : '现在\n${clock(minute)}',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      height: 1.13,
                                      fontSize: 11,
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          top: 8,
                          bottom: 10,
                          left: left,
                          right: 0,
                          child: Row(
                            children: [
                              for (int i = 0; i < 7; i++)
                                Expanded(
                                  child: LayoutBuilder(
                                    builder: (_, c) {
                                      final d = start + i;
                                      final blocks = onDate(d);
                                      return Container(
                                        decoration: const BoxDecoration(
                                          border: Border(
                                            left: BorderSide(color: line),
                                          ),
                                        ),
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            if (d <= today)
                                              IgnorePointer(
                                                child: CustomPaint(
                                                  painter: _Elapsed(
                                                    d == today
                                                        ? minute / 1440
                                                        : 1,
                                                  ),
                                                ),
                                              ),
                                            if (!locked)
                                              _SlotTarget(
                                                d,
                                                factor,
                                                (t) => editSlot(d, start: t),
                                                key: ValueKey('slot-$d'),
                                              ),
                                            for (final b in blocks)
                                              Builder(
                                                builder: (_) {
                                                  final others = blocks
                                                      .where(
                                                        (x) => overlap(
                                                          b.start,
                                                          b.minutes,
                                                          x.start,
                                                          x.minutes,
                                                        ),
                                                      )
                                                      .toList();
                                                  final width =
                                                      (c.maxWidth - 1) /
                                                      others.length;
                                                  final size =
                                                      b.minutes * factor;
                                                  return Positioned(
                                                    top:
                                                        (b.start - first * 60) *
                                                        factor,
                                                    height: size,
                                                    left:
                                                        width *
                                                        others.indexOf(b),
                                                    width: width,
                                                    child: slotCard(
                                                      b,
                                                      size,
                                                      width,
                                                    ),
                                                  );
                                                },
                                              ),
                                            if (d == today)
                                              Positioned(
                                                top: minute * factor,
                                                left: 0,
                                                right: 0,
                                                height: 2,
                                                child: const IgnorePointer(
                                                  child: ColoredBox(
                                                    color: Color(0xffdf4343),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              if (!wide)
                Positioned(
                  bottom: 12,
                  right: 12,
                  child: Material(
                    color: pinned ? blue : Colors.white,
                    elevation: 4,
                    shape: const CircleBorder(),
                    child: IconButton(
                      tooltip: pinned ? '解锁并显示导航' : '固定沉浸模式',
                      constraints: const BoxConstraints.tightFor(
                        width: 50,
                        height: 50,
                      ),
                      icon: Icon(
                        pinned
                            ? Icons.lock_open_rounded
                            : Icons.lock_outline_rounded,
                        color: pinned ? Colors.white : blue,
                      ),
                      onPressed: () => hideChrome(!pinned, lock: !pinned),
                    ),
                  ),
                ),
            ],
          ),
        ),
        if (!immersive && entries.isEmpty && !locked)
          Padding(
            padding: const EdgeInsets.all(5),
            child: TextButton.icon(
              onPressed: readSheet,
              icon: const Icon(Icons.file_open_outlined),
              label: const Text('本周暂无安排 · 导入 PDF 课表'),
            ),
          ),
      ],
    );
  }

  Widget slotCard(TimeBlock b, double height, double width) {
    final color = b.kind == 1
        ? blue
        : b.kind == 0
        ? const Color(0xffab5919)
        : palette[b.color % palette.length];
    final pad = width >= 82 ? (height < 72 ? 4.0 : 7.0) : 2.0;
    final compact = width < 78;
    final font = compact ? 11.0 : 13.0;
    final lines = ((height - 2 * pad - 3) / (font * 1.29)).floor().clamp(1, 8);
    return Tooltip(
      message: '${b.title}\n${b.time}  ${b.location}',
      child: Padding(
        padding: const EdgeInsets.all(1),
        child: Material(
          color: Color.alphaBlend(
            color.withValues(alpha: data.raw['style'] == 1 ? 0.065 : 0.135),
            Colors.white,
          ),
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            hoverColor: blue.withValues(alpha: .22),
            highlightColor: blue.withValues(alpha: .23),
            onTap: () => inspect(b),
            child: ClipRect(
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: pad,
                  vertical: height < 35 ? 0 : pad,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Flexible(
                      fit: FlexFit.loose,
                      child: Text(
                        b.kind == 1
                            ? '${data.nodes[b.taskId]!.checked(b.day)
                                  ? "✓"
                                  : data.nodes[b.taskId]!.recurring
                                  ? "↻"
                                  : "○"} ${b.title}'
                            : b.kind == 0
                            ? '◆ ${b.title}'
                            : b.title,
                        overflow: TextOverflow.ellipsis,
                        maxLines: lines,
                        style: TextStyle(
                          fontSize: font,
                          height: 1.24,
                          color: color,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!compact && height >= 70)
                      Text(
                        b.time,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: color),
                      ),
                    if (b.location.isNotEmpty && height >= (compact ? 69 : 45))
                      Text(
                        b.location,
                        maxLines: compact || height < 100 ? 1 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: compact ? 10 : 12,
                          height: 1.22,
                          color: color,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
