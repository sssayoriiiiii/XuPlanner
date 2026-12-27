part of 'main.dart';

extension _CloudEntry on _ViewerState {
  Widget cloudTile() => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      child: ListenableBuilder(
        listenable: cloud,
        builder: (c, _) => ListTile(
          leading: Icon(
            cloud.problem ? Icons.cloud_off_outlined : Icons.cloud_outlined,
            color: cloud.problem ? Colors.deepOrange : blue,
          ),
          title: const Text('云同步', style: bold),
          subtitle: Text(
            cloud.linked ? cloud.status : '坚果云 · 自动同步电脑与手机',
            style: small,
          ),
          trailing: const Icon(Icons.chevron_right, color: blue),
          onTap: busy ? null : openCloud,
        ),
      ),
    ),
  );
  Future<void> openCloud() async {
    if (locked || busy) return;
    await Navigator.push(
      context,
      MaterialPageRoute<void>(builder: (_) => _CloudPage(cloud)),
    );
    if (mounted) cloud.schedule(3);
  }
}

class _CloudDriver extends ChangeNotifier {
  final _ViewerState host;
  _CloudDriver(this.host);
  LocalStore get s => host.widget.store;
  bool running = false, foreground = true, dead = false;
  Timer? tick, edit;
  int failures = 0;
  DateTime? lastAuto;
  NutDav? live;
  String note = '';
  bool get linked => s.read('cloudId') != null;
  bool get paused => s.read('cloudPause') != null;
  bool get problem => s.read('cloudIssue') != null;
  bool get dirty => s.read('cloudDirty') != null;
  String get status {
    if (running) return '正在核对云端…';
    if (s.read('cloudReview') != null) return '空间已恢复或替换，请重新核对';
    if (paused) return '自动同步已暂停';
    if (problem) return s.read('cloudIssue')!;
    if (!linked) return '尚未开启';
    if (s.activeRun != null) return '专注结束后继续同步';
    if (dirty) return '已存本机 · 有更改待上传';
    return '云端已确认 · 第 ${s.read("cloudTip")} 版';
  }

  void changed() {
    if (!dead) notifyListeners();
  }

  void schedule(int seconds) {
    if (dead || !linked) return;
    edit?.cancel();
    edit = Timer(Duration(seconds: seconds), () => sync());
  }

  void start() {
    s.cloudChanged = () {
      if (dead || !linked) return;
      changed();
      if (dirty) schedule(5);
    };
    schedule(2);
    tick = Timer.periodic(const Duration(minutes: 1), (_) {
      if (edit?.isActive != true) sync();
    });
  }

  @override
  void dispose() {
    dead = true;
    live?.close();
    edit?.cancel();
    tick?.cancel();
    s.cloudChanged = null;
    super.dispose();
  }

  void pause() {
    if (running) return;
    s.write('cloudPause', 'user');
    changed();
  }

  void unlink() {
    if (running) return;
    s.unbind();
    note = '已断开。本机和云端的资料均已保留。';
    changed();
  }

  bool usable(BuildContext c) =>
      !dead &&
      host.mounted &&
      c.mounted &&
      !host.busy &&
      !host.locked &&
      ModalRoute.isCurrentOf(c) == true;
  Future<void> sync({
    BuildContext? page,
    String? user,
    String? password,
    bool verify = false,
  }) async {
    if (dead || running) return;
    final manual = page != null;
    final c = page ?? host.context;
    if (!usable(c)) return;
    if (!manual &&
        (!linked ||
            paused ||
            !foreground ||
            s.activeRun != null ||
            s.read('cloudRetry') == 'stop')) {
      return;
    }
    final after = DateTime.tryParse(s.read('cloudRetry') ?? '');
    if (!manual && after != null && DateTime.now().isBefore(after)) return;
    if (!linked && !verify) return;
    if (!manual) {
      final wait = lastAuto
          ?.add(const Duration(seconds: 30))
          .difference(DateTime.now())
          .inSeconds;
      if (wait != null && wait >= 0) {
        schedule(wait + 1);
        return;
      }
      lastAuto = DateTime.now();
    }
    running = true;
    note = '';
    changed();
    NutDav? dav;
    final before = s.read('cloudTip');
    final startingRev = s.revision;
    final bound = s.read('cloudId');
    final originalAuth = s.read('cloudAuth');
    try {
      String? sealed;
      if (verify) {
        if (user == null ||
            user.isEmpty ||
            user.contains(':') ||
            password == null ||
            password.isEmpty) {
          throw const CloudError('请填写坚果云账号与应用密码。');
        }
        dav = NutDav(user, password);
        live = dav;
        await dav.probe(bound: bound != null);
        if (!c.mounted || !usable(c)) return;
        final protected = await bridge.invokeMethod<Uint8List>(
          'seal',
          utf8.encode(jsonEncode([user, password])),
        );
        if (protected == null) throw const CloudError('设备未能保护凭据。');
        sealed = base64Encode(protected);
      } else {
        if (originalAuth == null) throw const CloudError('请重新验证坚果云授权。');
        final raw = await bridge.invokeMethod<Uint8List>(
          'unseal',
          base64Decode(originalAuth),
        );
        if (raw == null) throw const CloudError('请重新验证坚果云授权。');
        final credentials = jsonDecode(utf8.decode(raw));
        dav = NutDav(credentials[0], credentials[1]);
        live = dav;
      }
      if (!c.mounted || !usable(c)) return;
      final engine = CloudSync(
        s,
        dav,
        _system,
        protectedAuth: sealed,
        safe: () => usable(c) && (manual || foreground && !paused),
        applied: (next) {
          host.refresh(() {
            host.local = host.data = next;
            if (!next.nodes.containsKey(host.selected)) {
              host.selected = host.firstFor(host.library);
              host.detail = false;
            } else {
              host.library = next.nodes[host.selected]!.inLibrary;
            }
            host.resetWeek();
          });
        },
        review: page == null
            ? null
            : (plan) async {
                if (!page.mounted) return false;
                return await Navigator.push<bool>(
                      page,
                      MaterialPageRoute(
                        builder: (_) => _ReviewExchange(plan, s, cloud: true),
                      ),
                    ) ==
                    true;
              },
      );
      bool create = false, join = false;
      if (verify) {
        final id = await engine.lookup();
        if (bound != null && bound != id) {
          throw const CloudError('该账号与已绑定空间不一致，未更换授权。');
        }
        create = bound == null && id == null;
        join = bound == null && id != null;
        if (!c.mounted ||
            !await confirm(
              c,
              create
                  ? '创建云端空间？'
                  : join
                  ? '加入已有云端空间？'
                  : '重新授权并同步？',
              '连接与防覆盖测试通过。\n\n${create
                  ? "将上传本机已保存的内容。"
                  : join
                  ? "会先核对两端内容，再确认接收。"
                  : "继续使用原来的云端空间。"}\n\n任务、文档全文、日程、回顾和小记将保存在坚果云的 XuPlanner-v1 目录中。历史快照可读取，未做端到端加密。请先备份两端资料。',
              create
                  ? '创建并开启'
                  : join
                  ? '核对并加入'
                  : '重新授权',
            )) {
          return;
        }
      }
      if (!c.mounted ||
          !usable(c) ||
          s.revision != startingRev ||
          s.read('cloudId') != bound ||
          s.read('cloudAuth') != originalAuth) {
        throw const CloudError('空间发生变化，请重新核对。');
      }
      if (sealed != null && bound != null) s.write('cloudAuth', sealed);
      await engine.run(host.local, create: create, join: join);
      if (dead) return;
      s.write('cloudPause', null);
      s.write('cloudRetry', null);
      s.write('cloudIssue', null);
      s.write('cloudLast', stampNow());
      failures = 0;
      if (manual || s.read('cloudTip') != before) {
        s.cloudLog('云端已确认 · 第 ${s.read("cloudTip")} 版');
      }
      note = '已核对云端。另一台设备下次同步时才会收到更新。';
    } catch (e) {
      if (dead) return;
      final error = e is CloudError
          ? e
          : e is PlatformException
          ? const CloudError('系统凭据不可用，请重新验证。')
          : e is IOException || e is TimeoutException
          ? const CloudError('连接未完成，已保留本机更改。', stop: false)
          : const CloudError('数据或目录无法安全核对，已停止自动写入。请检查后重试。');
      note = error.message;
      if (linked &&
          (!verify || bound == null || s.read('cloudAuth') != originalAuth)) {
        final was = s.read('cloudIssue');
        s.write('cloudIssue', note);
        failures = (failures + 1).clamp(1, 7);
        var seconds = (5 << failures) + DateTime.now().millisecond % 6;
        if ((error.wait ?? 0) > seconds) seconds = error.wait!.clamp(1, 86400);
        s.write(
          'cloudRetry',
          error.stop
              ? 'stop'
              : DateTime.now()
                    .add(Duration(seconds: seconds))
                    .toString()
                    .substring(0, 19),
        );
        if (was != note || manual) s.cloudLog(note);
        if (!manual && error.stop && was != note) {
          host.notify('云同步需要核对，请打开「其他 → 云同步」。');
        }
      }
    } finally {
      dav?.close();
      live = null;
      running = false;
      changed();
    }
  }
}

class _CloudPage extends StatefulWidget {
  final _CloudDriver driver;
  const _CloudPage(this.driver);
  @override
  State<_CloudPage> createState() => _CloudPageState();
}

class _CloudPageState extends State<_CloudPage> {
  late final d = widget.driver;
  final user = TextEditingController(), password = TextEditingController();
  bool auth = false;
  @override
  void dispose() {
    user.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> connect() async {
    await d.sync(
      page: context,
      user: user.text.trim(),
      password: password.text.trim(),
      verify: true,
    );
    if (mounted) {
      password.clear();
      if (d.linked && !d.problem) setState(() => auth = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: d,
    builder: (context, _) {
      final s = d.s;
      final retry = s.read('cloudRetry');
      final logs = s.read('cloudLog');
      return _wrapPage('云同步', [
        _surface([
          Row(
            children: [
              const Icon(Icons.cloud_outlined, color: Colors.white, size: 29),
              const SizedBox(width: 10),
              Text(
                '坚果云',
                style: bold.copyWith(color: Colors.white, fontSize: 20),
              ),
              const Spacer(),
              Text(
                d.linked ? '已绑定' : '未绑定',
                style: small.copyWith(color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(d.status, style: bold.copyWith(color: Colors.white)),
          const SizedBox(height: 6),
          Text(
            d.linked
                ? '上次确认  ${s.read("cloudLast") ?? "等待首次同步"}\n${d.dirty ? "本机有待上传内容" : "本机已保存"}'
                : '在手机与电脑上接着做同一件事。\n离线时照常使用，联网后打开应用即可同步。',
            style: small.copyWith(color: Colors.white),
          ),
          if (d.linked) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: blue,
              ),
              onPressed: d.running ? null : () => d.sync(page: this.context),
              icon: const Icon(Icons.sync),
              label: Text(
                d.problem || s.read('cloudReview') != null
                    ? '重新核对并同步'
                    : d.paused
                    ? '恢复并同步'
                    : '立即同步',
              ),
            ),
          ],
        ], color: blue),
        if (d.note.isNotEmpty || d.problem || s.read('cloudReview') != null)
          _surface([
            Text(
              d.note.isNotEmpty
                  ? d.note
                  : s.read('cloudIssue') ?? '上次恢复或替换了空间。请核对差异后继续。',
              style: small.copyWith(color: ink),
            ),
            if (retry != null)
              Text(retry == 'stop' ? '自动重试已停止' : '$retry 后重试', style: small),
          ], color: pale),
        if (!d.linked || auth)
          _surface([
            Text(d.linked ? '更新本机授权' : '连接坚果云', style: bold),
            const SizedBox(height: 10),
            const Text(
              '在坚果云网页版「账户信息 → 安全选项 → 第三方应用管理」为这台设备生成应用密码。请勿使用登录密码。',
              style: small,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: user,
              enabled: !d.running,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: '坚果云账号',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: password,
              enabled: !d.running,
              obscureText: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: const InputDecoration(
                labelText: '应用密码',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: d.running ? null : connect,
              child: const Text('验证连接与防覆盖能力'),
            ),
            const SizedBox(height: 10),
            const Text(
              '验证会复用或创建坚果云根目录下的 XuPlanner-v1 文件夹，写入并清理随机测试文件。确认创建或加入后才同步个人资料。账号和应用密码由本机系统保护。',
              style: small,
            ),
          ]),
        if (d.linked)
          _surface([
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: !d.paused && retry != 'stop',
              title: const Text('自动同步', style: bold),
              subtitle: const Text(
                '启动、回到前台、保存后约 5 秒和前台每分钟检查。专注或编辑时可能推迟。',
                style: small,
              ),
              onChanged: d.running
                  ? null
                  : (v) {
                      if (v) {
                        d.sync(page: this.context);
                      } else {
                        d.pause();
                      }
                    },
            ),
            if (logs != null)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text('同步记录', style: bold),
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(logs, style: small),
                  ),
                ],
              ),
            TextButton(
              onPressed: d.running ? null : () => setState(() => auth = !auth),
              child: Text(auth ? '收起授权设置' : '更新应用密码'),
            ),
            TextButton(
              onPressed: d.running
                  ? null
                  : () async {
                      if (await confirm(
                            context,
                            '断开这台设备？',
                            '删除本机保存的授权和同步进度。本机内容及云端历史保留。重新加入时需核对两端差异。',
                            '断开',
                          ) &&
                          mounted) {
                        d.unlink();
                      }
                    },
              child: const Text('断开这台设备'),
            ),
          ]),
        _surface([
          const Text('哪些内容会同步', style: bold),
          const SizedBox(height: 8),
          const Text(
            '任务、文件夹、文档、课程、日程、打卡、用时与小记随个人空间同步。提醒、草稿、当前计时、启动页和阅读位置仅留在本机。',
            style: small,
          ),
          const SizedBox(height: 8),
          const Text(
            '云端保留可读取的历史快照，删除本机条目不会清除旧快照。请勿手动改动 XuPlanner-v1 目录。建议定期另存普通备份。',
            style: small,
          ),
        ]),
      ], busy: d.running);
    },
  );
}
