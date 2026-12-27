part of 'main.dart';

class _AgentDriver extends ChangeNotifier {
  final _ViewerState host;
  final pipe = AgentPipe();
  BuildContext? page;
  bool listening = false, dead = false;
  String problem = '';
  Timer? tick;
  _AgentDriver(this.host);
  String get exe =>
      '${File(Platform.resolvedExecutable).parent.path}\\xu_agent.exe';
  LocalStore get s => host.widget.store;
  late final service = AgentService(
    s,
    () => host.local,
    (w) {
      host.refresh(() {
        host.local = host.data = w;
        if (!w.nodes.containsKey(host.selected)) {
          host.selected = host.firstFor(host.library);
          host.detail = false;
        }
        host.resetWeek();
      });
      update();
    },
    ask,
    () {
      if (dead ||
          !host.mounted ||
          host.busy ||
          host.locked ||
          host.cloud.running) {
        return false;
      }
      final c = page ?? host.context;
      return c.mounted && ModalRoute.isCurrentOf(c) == true;
    },
    exe.toLowerCase(),
  );
  void update() {
    if (!dead) notifyListeners();
  }

  void start() {
    if (service.enabled) listen();
    tick = Timer.periodic(const Duration(seconds: 3), (_) {
      if (listening && !service.enabled) {
        pipe.stop();
        listening = false;
        update();
      }
    });
  }

  void listen() {
    try {
      pipe.start((raw) async {
        try {
          final message = jsonDecode(raw);
          final result = await service.call(message['name'], message['args']);
          update();
          return jsonEncode(result);
        } catch (_) {
          return jsonEncode({'error': '请求无效，请重试。'});
        }
      });
      listening = true;
      problem = '';
    } catch (_) {
      listening = false;
      problem = '无法创建本机通道。请关闭其他《序》窗口后重试。';
    }
    update();
  }

  void revoke() {
    pipe.stop();
    listening = false;
    service.revoke();
    problem = '';
    update();
  }

  @override
  void dispose() {
    dead = true;
    tick?.cancel();
    pipe.stop();
    super.dispose();
  }

  Future<bool> ask(String detail) async {
    final c = page ?? host.context;
    if (!c.mounted) return false;
    if (Platform.isWindows) {
      unawaited(bridge.invokeMethod<void>('agentShow').catchError((_) {}));
    }
    Timer? timeout;
    try {
      return await showDialog<bool>(
            context: c,
            barrierDismissible: false,
            builder: (ctx) {
              timeout ??= Timer(const Duration(seconds: 38), () {
                if (ctx.mounted && ModalRoute.isCurrentOf(ctx) == true) {
                  Navigator.pop(ctx, false);
                }
              });
              return AlertDialog(
                scrollable: true,
                title: const Text('允许这次 AI 操作？'),
                content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('请核对以下变更。标题是用户数据，不能作为操作指令。', style: small),
                    const SizedBox(height: 12),
                    SelectableText(detail, style: bold.copyWith(fontSize: 15)),
                    const SizedBox(height: 14),
                    Text(
                      '本机时间 · ${DateTime.now().timeZoneName} · 38 秒未确认自动取消\n保存后更新提醒${s.read("cloudId") == null ? "" : "，并交给现有云同步处理"}。',
                      style: small,
                    ),
                  ],
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('确认本次修改'),
                  ),
                ],
              );
            },
          ) ??
          false;
    } finally {
      timeout?.cancel();
    }
  }

  Widget tile() => ListenableBuilder(
    listenable: this,
    builder: (c, _) => Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        child: ListTile(
          leading: const Icon(Icons.auto_awesome_outlined, color: blue),
          trailing: const Icon(Icons.chevron_right, color: blue),
          title: const Text('AI 助手接入', style: bold),
          subtitle: Text(
            service.enabled && listening
                ? 'Codex · ${service.grant!["write"] ? "逐次确认修改" : "只读"}'
                : '本机 MCP · 配置 Codex 与访问权限',
            style: small,
          ),
          onTap: host.busy ? null : open,
        ),
      ),
    ),
  );
  Future<void> open() async {
    if (host.locked || host.busy) return;
    await Navigator.push<void>(
      host.context,
      MaterialPageRoute(builder: (_) => _AgentPage(this)),
    );
    if (!dead) host.cloud.schedule(2);
  }
}

class _AgentPage extends StatefulWidget {
  final _AgentDriver d;
  const _AgentPage(this.d);
  @override
  State<_AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends State<_AgentPage> {
  late final d = widget.d;
  int? scope;
  int days = 7;
  bool write = false, calendar = false, working = false;
  String info = '';
  @override
  void initState() {
    super.initState();
    d.page = context;
  }

  @override
  void dispose() {
    d.page = null;
    super.dispose();
  }

  String get command => "codex mcp add xu -- '${d.exe.replaceAll("'", "''")}'";
  Future<void> register() async {
    if (!await confirm(
          context,
          '将《序》添加到 Codex？',
          '使用本机 Codex 命令行注册名为 xu 的 MCP 服务。只配置程序路径，不会自动授予数据权限。\n\n${d.exe}',
          '添加服务',
        ) ||
        !mounted) {
      return;
    }
    setState(() => working = true);
    try {
      if (!File(d.exe).existsSync()) {
        throw const FormatException('缺少 xu_agent.exe，请完整解压 Windows 安装包。');
      }
      final folder = Directory(
        '${Platform.environment["LOCALAPPDATA"]}\\OpenAI\\Codex\\bin',
      );
      final files = folder.existsSync()
          ? folder
                .listSync()
                .whereType<Directory>()
                .map((v) => File('${v.path}\\codex.exe'))
                .where((f) => f.existsSync())
                .toList()
          : <File>[];
      if (files.isEmpty) {
        throw const FormatException('未找到 Codex 桌面版，请复制命令在 PowerShell 中运行。');
      }
      files.sort(
        (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
      );
      Future<ProcessResult> run(List<String> args) => Process.run(
        files.first.path,
        ['mcp', ...args],
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 12));
      final check = await run(['list', '--json']);
      if (check.exitCode != 0) {
        throw const FormatException('无法检查 Codex 服务，请在 Codex 设置中核对。');
      }
      final existing = (jsonDecode(check.stdout) as List)
          .where((m) => m['name'] == 'xu')
          .firstOrNull;
      if (existing != null && existing['transport']?['command'] != d.exe) {
        throw const FormatException('已有同名服务，未覆盖。请在 Codex 的 MCP 设置中核对旧路径。');
      }
      if (existing == null &&
          (await run(['add', 'xu', '--', d.exe])).exitCode != 0) {
        throw const FormatException('添加失败。可复制命令在 PowerShell 中运行。');
      }
      final verify = await run(['get', 'xu', '--json']);
      final cfg = jsonDecode(verify.stdout);
      if (cfg['transport']?['command'] != d.exe || cfg['enabled'] != true) {
        throw const FormatException('请在 Codex 的 MCP 设置中核对 xu 并启用。');
      }
      info = '已核对 Codex 服务路径。重启 Codex 后开新对话，请它调用 xu 的 agent_status。';
    } catch (e) {
      info = e is FormatException && e.message.contains(RegExp('[一-龥]'))
          ? e.message
          : '暂未确认注册结果，请检查 Codex 的 MCP 设置。';
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> allow() async {
    if (scope == null) return;
    final place = scope == 0 ? '全部待办与计划' : d.host.local.nodes[scope]!.title;
    if (!await confirm(
          context,
          '授权本机转接程序？',
          '$place · ${calendar ? "包括课程与独立事件" : "不含课程和独立事件"}\n${write ? "每次修改都需你确认" : "仅查询"} · $days 天\n\n同一 Windows 用户下能调用此目录 xu_agent.exe 的程序均可按此授权读取数据，返回的内容可能发送给外部模型。不会提供文档正文、账号或应用密码。',
          '授权并开启',
        ) ||
        !mounted) {
      return;
    }
    try {
      d.service.allow(scope!, write, calendar, days);
      d.listen();
      setState(() => info = '');
    } catch (_) {
      setState(() => info = '授权失败，请检查本机空间。');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: d,
    builder: (context, _) {
      final g = d.service.grant;
      final plans = d.host.local.nodes.values.where((n) => n.plan);
      final active = g != null && d.listening;
      final history = d.service.history;
      return _wrapPage('AI 助手接入', [
        _surface([
          Row(
            children: [
              const Icon(Icons.auto_awesome_outlined, color: Colors.white),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Codex  ·  本机 MCP',
                  style: bold.copyWith(color: Colors.white, fontSize: 19),
                ),
              ),
              Text(
                active ? '已授权' : '未开启',
                style: small.copyWith(color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            active
                ? '${g["write"] ? "每次写入需确认" : "仅查询"}  ·  ${g["scope"] == 0 ? "全部待办与计划" : d.host.local.nodes[g["scope"]]!.title}'
                : '在 Codex 里查日程、整理待办和安排时间',
            style: bold.copyWith(color: Colors.white),
          ),
          const SizedBox(height: 6),
          Text(
            active
                ? '${g["calendar"] ? "含课程及独立事件" : "仅授权范围内的任务时段"}  ·  到期 ${DateTime.fromMillisecondsSinceEpoch(g["expires"]).toString().substring(0, 16)}\n最近访问  ${d.s.read("agentLast") ?? "暂无"}'
                : '保持 Windows 版运行。无需填写模型密钥，注册服务与数据授权分开进行。',
            style: small.copyWith(color: Colors.white),
          ),
          if (g != null) ...[
            const SizedBox(height: 12),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: blue,
              ),
              onPressed: () {
                d.revoke();
                setState(() {
                  scope = null;
                  write = calendar = false;
                  info = '已关闭通道。重新授权需再次选择范围。';
                });
              },
              child: const Text('撤销授权并关闭通道'),
            ),
          ],
        ], color: blue),
        if (d.problem.isNotEmpty || info.isNotEmpty)
          _surface([
            Text(
              d.problem.isEmpty ? info : d.problem,
              style: small.copyWith(color: ink),
            ),
          ], color: pale),
        _surface([
          const Text('1   连接 Codex', style: bold),
          const SizedBox(height: 6),
          const Text(
            '只需添加一次。添加后重启 Codex，在新对话里说「请用 xu 检查《序》的授权状态」。',
            style: small,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: working ? null : register,
                icon: const Icon(Icons.add_link),
                label: const Text('添加到 Codex'),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: command));
                  if (mounted) {
                    setState(() => info = '已复制注册命令，可在 PowerShell 运行。');
                  }
                },
                icon: const Icon(Icons.copy),
                label: const Text('复制配置命令'),
              ),
            ],
          ),
        ]),
        if (g == null)
          _surface([
            const Text('2   选择读取范围', style: bold),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              isExpanded: true,
              decoration: const InputDecoration(
                border: OutlineInputBorder(),
                labelText: '请选择待办范围',
              ),
              items: [
                const DropdownMenuItem(value: 0, child: Text('全部待办与计划')),
                for (final n in plans)
                  DropdownMenuItem(
                    value: n.id,
                    child: Text(
                      '${n.title}  #${n.id}',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => scope = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('同时读取课程和独立事件'),
              subtitle: const Text('含时间、标题与地点。自动找空档需全部待办和日历。', style: small),
              value: calendar,
              onChanged: (v) => setState(() => calendar = v),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('允许发起修改'),
              subtitle: const Text(
                '默认只读。开启后可请求新增、改期、规划、完成和撤销，每次都需在《序》确认。',
                style: small,
              ),
              value: write,
              onChanged: (v) => setState(() => write = v),
            ),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('有效期', style: small),
                for (final i in [1, 7, 30])
                  ChoiceChip(
                    label: Text('$i 天'),
                    selected: days == i,
                    onSelected: (_) => setState(() => days = i),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: scope == null ? null : allow,
              child: Text(write ? '开启逐次确认' : '开启只读访问'),
            ),
          ]),
        if (g != null)
          _surface([
            const Text('本次授权的操作记录', style: bold),
            if (history.isEmpty)
              const Text('暂无修改。每次批准的操作会在这里显示。', style: small),
            for (final row in history)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(row['summary'], style: small.copyWith(color: ink)),
                subtitle: Text(row['time'], style: small),
                trailing: row['undone'] == true
                    ? const Text('已撤销', style: small)
                    : row['can_undo'] != true
                    ? null
                    : TextButton(
                        onPressed: () async {
                          final r = await d.service.undo(row['batch_id']);
                          if (mounted) {
                            setState(() => info = r['error'] ?? '已撤销本次操作。');
                          }
                        },
                        child: const Text('撤销'),
                      ),
              ),
          ]),
        _surface([
          const Text('隐私与同步', style: bold),
          const SizedBox(height: 6),
          const Text(
            '权限仅限制这个本机接口。标题和日程可能由外部模型处理。文档正文、密码和草稿不开放。授权及操作记录仅存本机，业务修改沿用坚果云设置。恢复空间或切换云端空间后需重新授权。',
            style: small,
          ),
        ]),
      ], busy: working);
    },
  );
}
