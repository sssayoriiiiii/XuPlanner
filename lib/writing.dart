part of 'main.dart';

class Writing extends StatefulWidget {
  final Workspace data;
  final LocalStore store;
  final TaskNode? node;
  final int folder;
  final String? Function(ObjectMap) save;
  const Writing(
    this.data,
    this.store,
    this.node,
    this.folder,
    this.save, {
    super.key,
  });
  @override
  State<Writing> createState() => _WritingState();
}

class _WritingState extends State<Writing> with WidgetsBindingObserver {
  late final n = widget.node;
  late int parent = widget.folder;
  final title = TextEditingController(), body = TextEditingController();
  late final key = 'draft-${widget.store.read("space") ?? "0"}-${n?.id ?? 0}';
  Timer? debounce;
  bool render = false, dirty = false, finished = false, restored = false;
  String status = '', error = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    title.text = n?.title ?? '';
    body.text = n?.body ?? '';
    final saved = widget.store.read(key);
    if (saved != null) {
      final draft = jsonDecode(saved);
      title.text = draft['name'];
      body.text = draft['body'];
      if (draft['parent'] == 0 ||
          widget.data.nodes[draft['parent']]?.folder == true) {
        parent = draft['parent'];
      }
      restored = dirty = true;
      status = '已恢复草稿';
    }
    title.addListener(changed);
    body.addListener(changed);
  }

  void changed() {
    if (finished || !mounted) return;
    debounce?.cancel();
    setState(() {
      dirty = true;
      status = '正在编辑';
    });
    debounce = Timer(const Duration(milliseconds: 550), flush);
  }

  void flush() {
    debounce?.cancel();
    if (!dirty || finished) return;
    try {
      widget.store.write(
        key,
        jsonEncode({'name': title.text, 'body': body.text, 'parent': parent}),
      );
      status = '草稿已存本机';
    } catch (_) {
      status = '草稿保存失败';
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flush();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    debounce?.cancel();
    title.dispose();
    body.dispose();
    super.dispose();
  }

  Future<void> leave() async {
    if (!dirty) {
      Navigator.pop(context);
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('退出编辑？'),
        content: const Text('保留的草稿将在下次编辑时打开。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('继续写'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, 'discard'),
            child: const Text('丢弃草稿'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'keep'),
            child: const Text('保留草稿'),
          ),
        ],
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'keep') {
      flush();
      if (status == '草稿保存失败') return;
    } else {
      widget.store.write(key, null);
    }
    finished = true;
    Navigator.pop(context);
  }

  void save() {
    final name = title.text.trim();
    if (name.isEmpty) {
      setState(() => error = '请填写文档标题');
      return;
    }
    if (widget.data
        .children(parent)
        .any((v) => v.inLibrary && v.id != n?.id && v.title == name)) {
      setState(() => error = '同一目录已存在此名称');
      return;
    }
    final result = widget.save({
      ...item(parent, name, body: body.text),
      'type': 'doc',
      if (n != null) 'id': n!.id,
    });
    if (result != null) {
      setState(() => error = result);
      return;
    }
    finished = true;
    debounce?.cancel();
    widget.store.write(key, null);
    Navigator.pop(context);
  }

  void insert(String l, [String r = '']) {
    final s = body.selection;
    final a = s.isValid ? s.start : body.text.length, b = s.isValid ? s.end : a;
    final value = body.text;
    body.value = TextEditingValue(
      text: value.replaceRange(a, b, l + value.substring(a, b) + r),
      selection: TextSelection.collapsed(offset: b + l.length),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 960;
    final editing = TextField(
      key: const Key('body'),
      controller: body,
      expands: true,
      minLines: null,
      maxLines: null,
      keyboardType: TextInputType.multiline,
      textAlignVertical: TextAlignVertical.top,
      style: const TextStyle(fontSize: 16, height: 1.72),
      decoration: const InputDecoration(
        border: InputBorder.none,
        hintText: '以 Markdown 写下想法…',
        contentPadding: EdgeInsets.all(18),
      ),
    );
    final preview = SingleChildScrollView(
      padding: const EdgeInsets.all(18),
      child: markdown(body.text),
    );
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (p, r) {
        if (!p) leave();
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): save,
        },
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.white,
            leading: BackButton(onPressed: leave),
            titleSpacing: 0,
            title: Text(n == null ? '新文档' : '编辑文档', style: bold),
            actions: [
              TextButton(
                onPressed: () => setState(() => render = !render),
                child: Text(render ? '继续编辑' : '预览'),
              ),
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: FilledButton(onPressed: save, child: const Text('保存')),
              ),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1440),
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: TextField(
                        key: const Key('title'),
                        controller: title,
                        style: bold.copyWith(fontSize: 22),
                        decoration: const InputDecoration(
                          hintText: '文档标题',
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.folder_outlined,
                            size: 18,
                            color: grey,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: DropdownButton<int>(
                              isDense: true,
                              isExpanded: true,
                              underline: const SizedBox(),
                              value: parent,
                              items: [
                                for (final id in [
                                  0,
                                  ...widget.data.nodes.values
                                      .where((x) => x.folder)
                                      .map((x) => x.id),
                                ])
                                  DropdownMenuItem(
                                    value: id,
                                    child: Text(
                                      widget.data.path(id),
                                      style: small,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (v) {
                                parent = v!;
                                changed();
                              },
                            ),
                          ),
                          Text(status, style: small),
                        ],
                      ),
                    ),
                    if (error.isNotEmpty)
                      Text(error, style: const TextStyle(color: Colors.red)),
                    const SizedBox(height: 10),
                    const Divider(),
                    Expanded(
                      child: render
                          ? SizedBox(width: 820, child: preview)
                          : Row(
                              children: [
                                Expanded(child: editing),
                                if (wide) ...[
                                  const VerticalDivider(),
                                  Expanded(child: preview),
                                ],
                              ],
                            ),
                    ),
                    if (!render)
                      Material(
                        color: base,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final t in [
                                ('标题', '## ', ''),
                                ('加粗', '**', '**'),
                                ('斜体', '*', '*'),
                                ('待办', '- [ ] ', ''),
                                ('列表', '- ', ''),
                                ('引用', '> ', ''),
                                ('链接', '[', ']()'),
                              ])
                                TextButton(
                                  onPressed: () => insert(t.$2, t.$3),
                                  child: Text(t.$1),
                                ),
                            ],
                          ),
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

class Reader extends StatefulWidget {
  final TaskNode n;
  final LocalStore? store;
  final VoidCallback? edit;
  final void Function(String)? extract;
  final bool standalone;
  const Reader(
    this.n,
    this.store,
    this.edit,
    this.extract, {
    this.standalone = false,
    super.key,
  });
  @override
  State<Reader> createState() => _ReaderState();
}

class _ReaderState extends State<Reader> {
  late final key = 'read-${widget.store?.read("space") ?? "0"}-${widget.n.id}';
  late final scroll = ScrollController(
    initialScrollOffset: double.tryParse(widget.store?.read(key) ?? '') ?? 0,
    keepScrollOffset: false,
  );
  bool hidden = false, source = false;
  String selection = '';
  double pos = 0, previous = 0;
  void remember() {
    try {
      widget.store?.write(key, '$pos');
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    pos = previous = scroll.initialScrollOffset;
    scroll.addListener(() {
      if (!scroll.hasClients) return;
      pos = scroll.offset.clamp(0, scroll.position.maxScrollExtent);
      if ((pos - previous).abs() > 28 || pos <= 0) {
        final value = pos > previous && pos > 40;
        previous = pos;
        if (hidden != value && widget.standalone) {
          setState(() => hidden = value);
        }
      }
    });
  }

  @override
  void dispose() {
    remember();
    scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.n;
    return Material(
      color: Colors.white,
      child: SafeArea(
        child: Column(
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 160),
              child: hidden
                  ? const SizedBox.shrink()
                  : Row(
                      children: [
                        if (widget.standalone)
                          BackButton(onPressed: () => Navigator.pop(context)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            n.title,
                            style: bold,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        IconButton(
                          tooltip: source ? '查看预览' : '查看原文',
                          icon: Icon(
                            source ? Icons.visibility_outlined : Icons.code,
                          ),
                          onPressed: () => setState(() => source = !source),
                        ),
                        if (widget.edit != null)
                          IconButton(
                            tooltip: '编辑文档',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: widget.edit,
                          ),
                      ],
                    ),
            ),
            Expanded(
              child: NotificationListener<ScrollEndNotification>(
                onNotification: (_) {
                  remember();
                  return false;
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: () => setState(() => hidden = !hidden),
                  child: SingleChildScrollView(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 80),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 820),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(n.title, style: bold.copyWith(fontSize: 26)),
                            const SizedBox(height: 22),
                            SelectionArea(
                              onSelectionChanged: (v) {
                                final s = v?.plainText.trim() ?? '';
                                if (selection != s && mounted) {
                                  setState(() => selection = s);
                                }
                              },
                              child: source || n.body.length > 100000
                                  ? Text(
                                      n.body,
                                      style: const TextStyle(
                                        fontSize: 16,
                                        height: 1.7,
                                      ),
                                    )
                                  : markdown(n.body),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (selection.isNotEmpty && widget.extract != null)
              TextButton.icon(
                onPressed: () {
                  final value = selection;
                  widget.extract!(value);
                },
                label: const Text('选中内容创建待办'),
                icon: const Icon(Icons.add_task),
              ),
          ],
        ),
      ),
    );
  }
}
