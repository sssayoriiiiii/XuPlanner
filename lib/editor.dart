part of 'main.dart';

InputDecoration field(String label, {String? hint}) => InputDecoration(
  labelText: label,
  hintText: hint,
  alignLabelWithHint: true,
  filled: true,
  fillColor: Colors.white,
  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
  enabledBorder: OutlineInputBorder(
    borderRadius: BorderRadius.circular(12),
    borderSide: const BorderSide(color: line),
  ),
);

Widget destination(
  Workspace data,
  int parent,
  ValueChanged<int> change, {
  bool foldersOnly = false,
  int? except,
}) {
  final excluded = except == null ? <int>{} : data.subtree(except);
  return DropdownButtonFormField<int>(
    initialValue: parent,
    isExpanded: true,
    decoration: field(foldersOnly ? '所在位置' : '所属计划或父待办'),
    items: [
      for (final id in [0, ...data.nodes.keys])
        if (!excluded.contains(id) &&
            (id == 0 ||
                (foldersOnly
                    ? data.nodes[id]!.folder
                    : !data.nodes[id]!.inLibrary)))
          DropdownMenuItem(
            value: id,
            child: Text(
              id == 0 && !foldersOnly ? '独立待办' : data.path(id),
              overflow: TextOverflow.ellipsis,
            ),
          ),
    ],
    onChanged: (v) {
      if (v != null) change(v);
    },
  );
}

class Editor extends StatefulWidget {
  final Workspace data;
  final TaskNode? node;
  final bool folder;
  final int parent;
  final String? Function(ObjectMap) save;
  final int? link;
  final bool plan;
  final Window? window;
  final String seed;
  const Editor(
    this.data,
    this.parent,
    this.folder,
    this.node,
    this.save, {
    this.window,
    this.link,
    this.plan = false,
    this.seed = '',
    super.key,
  });
  @override
  State<Editor> createState() => _EditorState();
}

const modeHints = ['正计时，随时结束并记录实际用时。', '按预计用时倒计时，结束时核对记录。', '倒计时，提前结束需要再次确认。'];
const rules = ['', '每天', '工作日', '每周', '每月', '间隔'];
Future<int?> pickActionDate(BuildContext context, int? value) async {
  final dt = value == null ? DateTime.now() : dateOf(value);
  final v = await showDatePicker(
    context: context,
    initialDate: dt,
    firstDate: DateTime(dt.year < 1900 ? dt.year : 1900),
    lastDate: DateTime(dt.year > 2200 ? dt.year : 2200, 12, 31),
  );
  return v == null ? null : dayOf(v);
}

class _EditorState extends State<Editor> {
  late final n = widget.node;
  late final name = TextEditingController(text: n?.title ?? widget.seed);
  late final body = TextEditingController(text: n?.body);
  late final hours = TextEditingController(
    text: ((n?.minutes ?? 0) ~/ 60) == 0 ? '' : '${n!.minutes ~/ 60}',
  );
  late final minutes = TextEditingController(
    text: '${(n?.minutes ?? (widget.plan ? 0 : 45)) % 60}',
  );
  late final interval = TextEditingController(text: '${n?.interval ?? 2}');
  late final actual = TextEditingController(text: '${n?.actual ?? 0}');
  late int parent = widget.parent, mode = n?.mode ?? 1;
  late int? link = n?.link ?? widget.link,
      due = n != null ? n!.due : widget.window?.to,
      begin = n?.begin ?? widget.window?.from ?? (widget.plan ? today : null);
  late int goal = n?.goal ?? 1, lead = n?.lead ?? -2;
  late String rule = n?.rule ?? '';
  late final days = <int>{
    ...?(n?.weekdays.cast<int>()),
    if (n?.weekdays.isNotEmpty != true) today % 7,
  };
  late bool done = n?.done ?? false, paused = n?.paused ?? false;
  String? error;
  bool get repeat => rule.isNotEmpty;
  @override
  void dispose() {
    for (final c in [name, body, hours, minutes, actual, interval]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> cancel() async {
    if (await confirm(context, '放弃本次编辑？', '尚未保存的内容将丢失。', '放弃编辑') && mounted) {
      Navigator.pop(context);
    }
  }

  void save() {
    void warn(String v) => setState(() => error = v);
    final title = name.text.trim();
    if (title.isEmpty) return warn('请填写名称。');
    if (widget.folder &&
        widget.data
            .children(parent)
            .any((v) => v.inLibrary && v.id != n?.id && v.title == title)) {
      return warn('同一目录下已有此名称。');
    }
    final h = int.tryParse(hours.text.isEmpty ? '0' : hours.text),
        m = int.tryParse(minutes.text.isEmpty ? '0' : minutes.text),
        spent = int.tryParse(actual.text),
        step = int.tryParse(interval.text);
    if (h == null ||
        m == null ||
        h < 0 ||
        m < 0 ||
        h > 99999 ||
        m > 6000000 ||
        h * 60 + m > 6000000) {
      return warn('请输入有效的小时和分钟。');
    }
    if (spent == null || spent < 0) return warn('实际用时请填非负整数。');
    if (spent < (n?.dated ?? 0)) {
      return warn('已按日期记录 ${n!.dated} 分钟。请先在待办详情的「每日用时」中调整。');
    }
    if (repeat && rule == '每周' && days.isEmpty) return warn('请选择重复的星期。');
    if (rule == '间隔' && (step == null || step < 1 || step > 365)) {
      return warn('间隔请填 1 至 365 天。');
    }
    if ((repeat || widget.plan) &&
        begin != null &&
        due != null &&
        begin! > due!) {
      return warn('结束日期早于开始日期。');
    }
    if (repeat &&
        n != null &&
        n!.counts.keys.any(
          (k) => n!.status(int.parse(k)) == null && n!.counts[k] >= goal,
        )) {
      return warn('有未完成的打卡次数已达到新目标，请先在重复记录中结清或调整。');
    }
    final result = widget.save({
      if (n != null) 'id': n!.id,
      'parent': parent,
      'name': title,
      'folder': widget.folder,
      if (!widget.folder) ...{
        'type': widget.plan ? 'plan' : 'todo',
        'body': body.text,
        'link': link,
        'len': h * 60 + m,
        'mode': h + m == 0 ? 0 : mode,
        'actual': spent,
        'done': !repeat && done,
        'finishedDay': !repeat && done && !widget.plan
            ? (n?.done == true ? n?.finishedDay : today)
            : null,
        'rule': rule,
        'begin': repeat || widget.plan ? begin : null,
        'due': due,
        'interval': rule == '间隔' ? step : 1,
        'days': days.toList()..sort(),
        'paused': repeat && paused,
        if (!widget.plan) 'lead': lead == -2 ? null : lead,
        if (repeat) 'goal': goal,
      },
    });
    if (result == null) {
      if (widget.window != null) {
        Navigator.pop(context, begin);
      } else {
        Navigator.pop(context);
      }
    } else {
      warn(result);
    }
  }

  Widget number(TextEditingController c, String title) => TextField(
    controller: c,
    keyboardType: TextInputType.number,
    decoration: field(title),
    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
  );
  Widget pickDay(bool first) => TextButton.icon(
    icon: const Icon(Icons.calendar_today_outlined, size: 16),
    label: Text(
      first
          ? '开始  ${calendarDate(begin!)}'
          : due == null
          ? (repeat || widget.plan ? '设置结束日期' : '添加截止日期')
          : '${repeat || widget.plan ? "结束" : "截止"}  ${calendarDate(due!)}',
    ),
    onPressed: () async {
      final value = await pickActionDate(context, first ? begin : due);
      if (mounted && value != null) {
        setState(() {
          if (first) {
            begin = value;
          } else {
            due = value;
          }
        });
      }
    },
  );
  @override
  Widget build(BuildContext context) {
    final plan = widget.plan, folder = widget.folder;
    final title = folder
        ? '文件夹'
        : plan
        ? '长期计划'
        : parent != 0 && widget.data.nodes[parent]?.todo == true
        ? '子待办'
        : '待办';
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (p, r) {
        if (!p) cancel();
      },
      child: Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        backgroundColor: Colors.white,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: folder ? 440 : 580,
            maxHeight: 810,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${n == null ? "新建" : "编辑"}$title',
                        style: bold.copyWith(fontSize: 19),
                      ),
                    ),
                    IconButton(
                      onPressed: cancel,
                      tooltip: '关闭',
                      icon: const Icon(Icons.close),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 8,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: 14,
                    children: [
                      TextField(
                        key: const Key('name'),
                        controller: name,
                        autofocus: n == null,
                        decoration: field('$title名称'),
                        onSubmitted: folder ? (_) => save() : null,
                      ),
                      if (!plan)
                        destination(
                          widget.data,
                          parent,
                          (v) => setState(() => parent = v),
                          foldersOnly: folder,
                          except: n?.id,
                        ),
                      if (!folder) ...[
                        if (widget.data.nodes.values.any((x) => x.doc))
                          DropdownButtonFormField<int>(
                            initialValue: link ?? 0,
                            isExpanded: true,
                            decoration: field('关联文档'),
                            items: [
                              const DropdownMenuItem(
                                value: 0,
                                child: Text('独立创建'),
                              ),
                              for (final x in widget.data.nodes.values.where(
                                (e) => e.doc,
                              ))
                                DropdownMenuItem(
                                  value: x.id,
                                  child: Text(
                                    widget.data.path(x.id),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                            ],
                            onChanged: (v) =>
                                setState(() => link = v == 0 ? null : v),
                          ),
                        if (!plan) ...[
                          DropdownButtonFormField<String>(
                            initialValue: rule,
                            decoration: field('重复'),
                            items: [
                              for (final r in rules)
                                DropdownMenuItem(
                                  value: r,
                                  child: Text(
                                    r.isEmpty
                                        ? '仅一次'
                                        : r == '间隔'
                                        ? '每隔若干天'
                                        : r,
                                  ),
                                ),
                            ],
                            onChanged: (v) => setState(() {
                              if (rule.isEmpty && v != '') due = null;
                              rule = v!;
                              if (repeat) begin ??= today;
                            }),
                          ),
                          if (rule == '每周')
                            Wrap(
                              spacing: 4,
                              children: [
                                for (int i = 0; i < 7; i++)
                                  FilterChip(
                                    showCheckmark: false,
                                    label: Text('一二三四五六日'[i]),
                                    selected: days.contains(i),
                                    onSelected: (v) => setState(() {
                                      if (v) {
                                        days.add(i);
                                      } else {
                                        days.remove(i);
                                      }
                                    }),
                                  ),
                              ],
                            ),
                          if (rule == '间隔') number(interval, '每几天一次'),
                          if (rule == '每月')
                            const Text('按开始日重复。月份较短时取当月最后一天。', style: small),
                        ],
                        if (repeat || plan) pickDay(true),
                        Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            pickDay(false),
                            if (due != null)
                              IconButton(
                                onPressed: () => setState(() => due = null),
                                tooltip: '取消截止日期',
                                icon: const Icon(Icons.close, size: 17),
                              ),
                          ],
                        ),
                        Text(
                          plan
                              ? '累计目标'
                              : repeat
                              ? '每次预计用时'
                              : '预计用时',
                          style: bold,
                        ),
                        Row(
                          children: [
                            Expanded(child: number(hours, '小时')),
                            const SizedBox(width: 12),
                            Expanded(child: number(minutes, '分钟')),
                          ],
                        ),
                        if (!plan) ...[
                          DropdownButtonFormField<int>(
                            initialValue: mode,
                            decoration: field('执行模式'),
                            items: [
                              for (final m in ['宽松', '引导', '严格'].indexed)
                                DropdownMenuItem(
                                  value: m.$1,
                                  child: Text(m.$2),
                                ),
                            ],
                            onChanged: (v) => setState(() => mode = v!),
                          ),
                          Text('${modeHints[mode]} 未填用时按宽松模式计时。', style: small),
                        ],
                        if (repeat)
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('暂停重复'),
                            value: paused,
                            onChanged: (v) => setState(() => paused = v),
                          )
                        else
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(plan ? '计划已结束' : '已完成'),
                            value: done,
                            onChanged: (v) => setState(() => done = v!),
                          ),
                        if (repeat) ...[
                          DropdownButtonFormField<int>(
                            decoration: field('每个应办日打卡次数'),
                            initialValue: goal,
                            items: [
                              for (int i = 1; i <= 12; i++)
                                DropdownMenuItem(
                                  value: i,
                                  child: Text(
                                    i == 2 ? '2 次 · 例如早晚各一次' : '$i 次',
                                  ),
                                ),
                            ],
                            onChanged: (v) => setState(() => goal = v!),
                          ),
                          const Text('累计达到目标后算完成。预计时间按当天合计填写。', style: small),
                          const SizedBox(height: 12),
                        ],
                        if (!plan) ...[
                          DropdownButtonFormField<int>(
                            decoration: field('排布时段提醒'),
                            initialValue: lead,
                            isExpanded: true,
                            items: [
                              for (final i in {
                                -2,
                                -1,
                                ...leadChoices,
                                90,
                                120,
                                lead,
                              })
                                DropdownMenuItem(
                                  value: i,
                                  child: Text(switch (i) {
                                    -2 => '跟随本机设置',
                                    -1 => '该待办不提醒',
                                    0 => '开始时提醒',
                                    _ => '提前 $i 分钟',
                                  }),
                                ),
                            ],
                            onChanged: (v) => setState(() => lead = v!),
                          ),
                          const Text('仅在本机已开启待办时段提醒时生效。', style: small),
                          const SizedBox(height: 12),
                        ],
                        if (!plan) number(actual, '累计实际用时（分钟）'),
                        if (!plan)
                          Text(
                            '其中 ${n?.dated ?? 0} 分钟已有日期。这里修改的差额只计入累计，按天补记请用「每日用时」。',
                            style: small,
                          ),
                        TextField(
                          key: const Key('body'),
                          controller: body,
                          keyboardType: TextInputType.multiline,
                          minLines: 2,
                          maxLines: null,
                          decoration: field('备注（可选）', hint: '长文可在目录中编辑并关联'),
                        ),
                        const Text('保存后不会自动占用日历。', style: small),
                      ],
                    ],
                  ),
                ),
              ),
              if (error != null)
                Text(error!, style: const TextStyle(color: Colors.red)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 20, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(onPressed: cancel, child: const Text('取消')),
                    const SizedBox(width: 12),
                    FilledButton(onPressed: save, child: const Text('保存')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class ImportDialog extends StatefulWidget {
  final Workspace data;
  final List<Note> files;
  final int parent;
  final String? Function(List<Note>, int, bool) save;
  const ImportDialog(
    this.data,
    this.files,
    this.parent,
    this.save, {
    super.key,
  });
  @override
  State<ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<ImportDialog> {
  late int parent = widget.parent;
  late final selected = widget.files.toSet();
  bool extract = false;
  String? error;
  @override
  Widget build(BuildContext context) => AlertDialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 18),
    scrollable: true,
    title: const Text('导入 Markdown'),
    content: SizedBox(
      width: 510,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('默认仅导入文档。重名自动加编号，原文件保持不变。', style: small),
          const SizedBox(height: 16),
          destination(
            widget.data,
            parent,
            (v) => parent = v,
            foldersOnly: true,
          ),
          TextButton(
            onPressed: () => setState(() {
              if (selected.length == widget.files.length) {
                selected.clear();
              } else {
                selected.addAll(widget.files);
              }
            }),
            child: Text(
              '全选 / 取消选择   ${selected.length} / ${widget.files.length}',
            ),
          ),
          SizedBox(
            height: 180,
            child: ListView.builder(
              itemCount: widget.files.length,
              itemBuilder: (_, i) {
                final f = widget.files[i];
                return CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(f.parts.join(' / ')),
                  value: selected.contains(f),
                  onChanged: (v) => setState(() {
                    if (v!) {
                      selected.add(f);
                    } else {
                      selected.remove(f);
                    }
                  }),
                );
              },
            ),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: extract,
            title: const Text('将复选框提取为关联待办'),
            onChanged: (v) => setState(() => extract = v!),
          ),
          const Text('提取后独立勾选，正文中的复选框保持原样。', style: small),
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
      FilledButton(
        onPressed: selected.isEmpty
            ? null
            : () {
                final result = widget.save(
                  widget.files.where(selected.contains).toList(),
                  parent,
                  extract,
                );
                if (result == null) {
                  Navigator.pop(context);
                } else {
                  setState(() => error = result);
                }
              },
        child: const Text('复制并导入'),
      ),
    ],
  );
}
