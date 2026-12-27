import 'dart:io';
import 'dart:convert';
import 'dart:async';

import 'actions.dart';
import 'report.dart';
import 'notices.dart';
import 'exchange.dart';
import 'cloud.dart';
import 'dav.dart';
import 'agent.dart';

import 'package:xu_bridge/agent_pipe.dart';

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart'
    show RenderRepaintBoundary, ScrollCacheExtent;

import 'package:flutter/services.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';

import 'backup.dart';
import 'files.dart';
import 'store.dart';
import 'timetable.dart';

import 'package:flutter/foundation.dart' show compute;
part 'planner.dart';
part 'attachments.dart';
part 'ranges.dart';
part 'schedule_forms.dart';
part 'editor.dart';
part 'batch.dart';
part 'extras.dart';
part 'hub.dart';
part 'writing.dart';
part 'review.dart';
part 'continuity.dart';
part 'today.dart';
part 'exchange_ui.dart';
part 'cloud_ui.dart';
part 'agent_ui.dart';

const blue = Color(0xff285cd9),
    ink = Color(0xff162744),
    grey = Color(0xff586984),
    pale = Color(0xffe9efff),
    green = Color(0xff107558),
    line = Color(0xffe2e8f3),
    base = Color(0xfff6f8fc);
const small = TextStyle(fontSize: 13, color: grey, height: 1.55);
const bold = TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: ink);
const sections = ['任务', '排布', '回顾', '其他'];
const symbols = [
  Icons.account_tree_outlined,
  Icons.calendar_month_outlined,
  Icons.bar_chart_rounded,
  Icons.grid_view_rounded,
];
String failure(Object e) =>
    e is FormatException && e.message.contains(RegExp('[一-龥]'))
    ? e.message
    : '操作失败。请检查文件格式、访问权限及存储空间。';
Future<bool> confirm(
  BuildContext ctx,
  String title,
  String msg,
  String yes,
) async =>
    await showDialog<bool>(
      context: ctx,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: Text(title),
        content: Text(msg),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: Text(yes),
          ),
        ],
      ),
    ) ??
    false;

ObjectMap example(Workspace demo) {
  final draft = Draft(demo);
  final p = draft.put({
    ...item(0, '英语四级备考', body: '把复习分成小步，每周回看一次进度。'),
    'type': 'plan',
    'begin': today - 24,
    'due': today + 120,
    'len': 6000,
  });
  draft.put({
    ...item(p, '精听一篇英语短文'),
    'rule': '每天',
    'begin': today - 10,
    'len': 25,
    'actual': 240,
  });
  draft.put({
    ...item(p, '完成第一轮词汇复习'),
    'due': today + 9,
    'len': 600,
    'actual': 190,
  });
  draft.put({...item(p, '整理上周错题', done: true), 'actual': 85});
  draft.at(2)['due'] = today;
  draft.raw['lastTask'] = p;

  return draft.raw;
}

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final probe =
      Platform.isWindows &&
      args.contains('--check-space') &&
      Platform.environment['XU_TEST_DIR'] != null;
  try {
    final dir = probe
        ? Platform.environment['XU_TEST_DIR']!
        : Platform.isWindows
        ? '${Platform.environment['LOCALAPPDATA']!}/XuPlanner/personal'
        : (await bridge.invokeMethod<String>('dir'))!;
    final store = LocalStore.open(dir);
    var data = store.load();
    if (probe &&
        (args.contains('--v903') || args.contains('--v904')) &&
        store.read('cloudId') == null) {
      final sample = utf8.encode('xu-test-only');
      final locked = await bridge.invokeMethod<Uint8List>('seal', sample);
      if (locked == null || base64Encode(locked) == base64Encode(sample)) {
        exit(41);
      }
      final restored = await bridge.invokeMethod<Uint8List>('unseal', locked);
      if (restored == null || base64Encode(restored) != base64Encode(sample)) {
        exit(42);
      }
      _agentProbe = !args.contains('--v904');
      if (!_agentProbe) _gridProbe = true;
      final key = GlobalKey();
      runApp(RepaintBoundary(key: key, child: XuApp(data, store)));
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      await Future<void>.delayed(const Duration(milliseconds: 1050));
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/${_gridProbe ? "v904" : "v903"}.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
      store.close();
      exit(0);
    }
    if (probe && args.contains('--v90')) {
      if (data.tasks != (args.contains('--seed') ? 10 : 11) ||
          data.reflections['3'] == null ||
          store.points.length < 2) {
        exit(20);
      }
      final file = File('$dir/phone.json');
      if (args.contains('--seed')) {
        final paused = store.activeRun;
        if (paused == null || paused.elapsed(nowMs()) != 825000) {
          exit(21);
        }
        store.updateRun(paused.encoded, null);
        store.write('reminders8', null);
        final outgoing = store.prepare(data, 'Windows');
        store.sent(outgoing);
        final phone = LocalStore.memory();
        final received = phone.accept(
          phone.compare(blank(), Parcel.parse(outgoing.bytes())),
        );
        final phoneDraft = Draft(received);
        phoneDraft.raw['reflections']['3'] = '午休前完成提纲，晚上找同学练习问答。';
        phoneDraft.put(item(0, '整理听力课笔记'));
        final mobile = phone.commit(phoneDraft.raw);
        final incoming = phone.prepare(mobile, 'Android');
        await file.writeAsBytes(incoming.bytes(), flush: true);
        phone.sent(incoming);
        phone.close();
        final pcDraft = Draft(data);
        pcDraft.raw['reflections']['3'] = '提纲基本完成，明天试讲时要多留一些时间。';
        pcDraft.put(item(0, '打印课堂展示稿'));
        data = store.commit(pcDraft.raw);
      }
      final p = store.compare(data, Parcel.parse(await file.readAsBytes()));
      if (!p.related || p.conflicts != 1 || p.ready) {
        exit(22);
      }
      final key = GlobalKey();
      _exchangeProbe = p;
      runApp(RepaintBoundary(key: key, child: XuApp(data, store)));
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      await Future<void>.delayed(const Duration(milliseconds: 900));
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/v90.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
      if (!args.contains('--seed')) {
        p.changes.firstWhere((e) => e.conflict).takeOther = true;
        if (store.accept(p).tasks != 12 ||
            store.load().reflections['3'] != p.parcel.data.reflections['3']) {
          exit(23);
        }
        if (store.restoreCheckpoint().tasks != 11) {
          exit(24);
        }
      }
      store.close();
      exit(0);
    }
    if (probe && args.contains('--v80')) {
      if (data.tasks != 10 ||
          data.reflections['3'] == null ||
          store.activeRun?.elapsed(nowMs()) != 825000 ||
          store.points.length < 2) {
        exit(16);
      }
      if (args.contains('--seed')) {
        store.write('reminders8', AlertPrefs(enabled: true).encode());
      }
      if (!AlertPrefs.parse(store.read('reminders8')).enabled) {
        exit(17);
      }
      final later = DateTime.now()
          .add(const Duration(days: 1))
          .millisecondsSinceEpoch;
      if (await bridge.invokeMethod<bool>('alerts', [
            true,
            [later, '序', '测试'],
          ]) !=
          true) {
        exit(18);
      }
      _todayProbe = true;
    }
    if (probe && args.contains('--v70')) {
      if (data.tasks != 10 ||
          data.reflections['3'] == null ||
          PeriodReport(data, 4, 2, today).spent != 210) {
        exit(14);
      }
      if (args.contains('--seed') && store.activeRun == null) {
        store.manualPoint();
        final draft = Draft(data);
        draft.at(2)['body'] = '演示稿留出 30 秒提问';
        data = store.commit(draft.raw, reason: '编辑待办前');
        final now = nowMs();
        store.updateRun(
          null,
          FocusRun.start(data.nodes[2]!, 4, 45, now - 825000).pause(now),
        );
      }
      if (store.points.length < 2 ||
          store.snapshot(store.points.first.id).reflections['3'] == null ||
          store.activeRun?.elapsed(nowMs()) != 825000) {
        exit(15);
      }
    }
    if (probe && args.contains('--v60')) {
      if (data.tasks != 10 ||
          data.timings[2]?.length != 3 ||
          data.spans.length != 1) {
        exit(12);
      }
      if (args.contains('--seed')) {
        final draft = Draft(data);
        final habit = data.nodes.values.firstWhere((n) => n.recurring);
        for (final (i, m) in [25, 40, 15, 30, 55, 20].indexed) {
          setDayMinutes(draft.at(2), i, m);
          if (i != 2) record(draft.at(habit.id), i, 'done');
        }
        setDayMinutes(draft.at(4), 3, 25);
        finishOnce(draft.at(4), true, 3);
        draft.raw['reflections'] = {'3': '提纲写好了，明天试讲时记得留出提问时间。'};
        data = store.commit(draft.raw);
      }
      if (PeriodReport(data, 4, 2, today).spent != 210 ||
          data.reflections['3'] == null) {
        exit(13);
      }
      _reviewProbe = true;
    }
    if (probe &&
        (args.contains('--v50') ||
            _reviewProbe ||
            args.contains('--v70') ||
            _todayProbe)) {
      if (args.contains('--seed') &&
          !_reviewProbe &&
          !args.contains('--v70') &&
          !_todayProbe) {
        final legacy = Workspace.decode(
          Uint8List.sublistView(await rootBundle.load('assets/demo.json')),
        );
        final demo = upgrade(legacy);
        if (demo.tasks != legacy.tasks ||
            demo.timings[2]?.length != 2 ||
            demo.nodes[demo.nodes[2]?.link]?.body != legacy.nodes[2]?.body) {
          exit(7);
        }
        final old = store.revision == 0 ? store.commit(example(demo)) : data;
        if (old.tasks != 10 ||
            old.timings[2]?.length != 2 ||
            old.nodes[2]?.link == null) {
          exit(9);
        }
        final test = Draft(old);
        test.raw['term'] = -98;
        test.raw['spans'] = [
          {'name': '期末复习周', 'from': 0, 'to': 6},
        ];
        for (final row in [
          (0, 470, 45, '晨间阅读', 0),
          (1, 590, 145, '聆听与表达', 2),
          (2, 840, 95, '高等数学', 2),
          (3, 640, 95, '英语口语', 2),
          (4, 1070, 70, '朋友聚餐', 0),
          (5, 550, 60, '图书馆还书', 0),
          (0, 930, 95, '大学体育', 2),
          (3, 870, 60, '写出英文提纲', 1),
          (1, 880, 80, '准备英文产品介绍', 1),
          (2, 540, 50, '整理笔记', 0),
        ]) {
          (test.raw['slots'] as List).add({
            'id': test.raw['next']++,
            'k': row.$5,
            'name': row.$4,
            'd': row.$1,
            't': row.$2,
            'len': row.$3,
            'color': row.$1,
            if (row.$5 == 1) 'tid': row.$1 == 3 ? 4 : 2,
          });
        }
        data = store.commit(test.raw, checkpoint: '升级测试');
      }
      if (data.tasks != 10 ||
          data.nodes[2]?.link == null ||
          data.timings[2]?.length != 3 ||
          data.spans.length != 1) {
        exit(8);
      }
      final key = GlobalKey();
      _previewTest = true;
      runApp(RepaintBoundary(key: key, child: XuApp(data, store)));
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File(
        _todayProbe
            ? '$dir/v80.png'
            : args.contains('--v70')
            ? '$dir/v70.png'
            : _reviewProbe
            ? '$dir/v60.png'
            : '$dir/v50.png',
      ).writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
      if (_todayProbe) {
        if (await bridge.invokeMethod<bool>('alerts', [false]) != true) {
          exit(19);
        }
      }
      store.close();
      exit(0);
    }
    final fixture = probe ? Platform.environment['XU_TEST_PDF'] : null;
    if (probe && args.contains('--batch-check')) {
      if (args.contains('--seed') && store.revision == 0) {
        final demo = Workspace.decode(
          Uint8List.sublistView(await rootBundle.load('assets/demo.json')),
        );
        store.commit(demo.raw);
        final batch = BatchSet(demo, {2, 3});
        if (batch.tasks != 4 || batch.slots != 2) exit(4);
        data = store.commit(batch.delete(), checkpoint: '批量删除');
      } else {
        if (data.nodes.containsKey(2)) exit(5);
        data = store.restoreCheckpoint();
        if (data.timings[2]?.length != 2 || data.nodes.length != 9) exit(6);
      }
      final key = GlobalKey();
      _batchCheck = true;
      runApp(RepaintBoundary(key: key, child: XuApp(data, store)));
      await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
      if (!args.contains('--seed')) {
        await Future<void>.delayed(const Duration(milliseconds: 900));
        final box =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        await File('$dir/batch.png').writeAsBytes(bytes!.buffer.asUint8List());
        image.dispose();
      }
      store.close();
      exit(0);
    }
    if (probe) {
      if (args.contains('--seed') && store.revision == 0) {
        final d = Draft(data);
        final f = d.put({...item(0, '测试'), 'type': 'plan'});
        final p = d.put(item(f, '示例', body: '## V0.9'));
        d.put(item(p, '完成', done: true));
        d.raw['lastTask'] = p;
        if (fixture != null) {
          final sheet = await compute(
            parsePdf,
            await File(fixture).readAsBytes(),
          );
          final plan = ImportPlan(
            data,
            sheet.lessons,
            -98,
            periods(defaultTimes(data)),
          );
          plan.apply(d, sheet.notes);
        }
        data = store.commit(d.raw);
      }
      if ((fixture != null && data.blocks.length != 114) ||
          data.completed != 1 ||
          data.nodes[2]?.body != '## V0.9' ||
          data.path(3) != '测试 / 示例 / 完成') {
        exit(3);
      }
    }
    if (!probe) {
      runApp(XuApp(data, store));
      return;
    }
    final key = GlobalKey();
    _previewTest = fixture != null;
    runApp(RepaintBoundary(key: key, child: XuApp(data, store)));
    await WidgetsBinding.instance.waitUntilFirstFrameRasterized;
    if (_previewTest && args.contains('--seed')) {
      final box =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await box.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('$dir/week.png').writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    }
    store.close();
    exit(0);
  } catch (e) {
    if (probe) exit(2);
    runApp(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: Text('个人空间暂时无法打开，已停止写入。\n请检查本机存储空间并重新启动，保留原数据库。'),
          ),
        ),
      ),
    );
  }
}

Widget markdown(String text) {
  if (text.isEmpty) return const Text('暂无正文', style: small);
  if (text.length > 100000) return SelectableText(text);
  return MarkdownBody(
    data: text,
    softLineBreak: true,
    imageBuilder: (uri, title, alt) =>
        Text('〔图片 · ${alt ?? "未加载"}〕', style: small),
    styleSheet: MarkdownStyleSheet(
      p: const TextStyle(fontSize: 15, height: 1.7, color: ink),
      h2: bold.copyWith(fontSize: 19),
      blockSpacing: 12,
      blockquoteDecoration: BoxDecoration(
        color: pale,
        borderRadius: BorderRadius.circular(8),
      ),
    ),
  );
}

bool _previewTest = false;
bool _batchCheck = false;
bool _reviewProbe = false;
bool _todayProbe = false;
bool _cloudProbe = false;
bool _agentProbe = false, _gridProbe = false;
ExchangePlan? _exchangeProbe;

class XuApp extends StatelessWidget {
  final Workspace initial;
  final LocalStore store;
  const XuApp(this.initial, this.store, {super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '序 · V0.9.4',
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'CN'),
    supportedLocales: const [Locale('zh', 'CN')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: blue)
          .copyWith(primary: blue, surface: Colors.white, onSurface: ink),
      fontFamilyFallback: const [
        'Microsoft YaHei UI',
        'Microsoft YaHei',
        'Noto Sans CJK SC',
      ],
      scaffoldBackgroundColor: Colors.white,
      dividerColor: line,
      dividerTheme: const DividerThemeData(color: line, space: 1, thickness: 1),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
        ),
      ),
    ),

    home: Viewer(initial, store),
  );
}

class Viewer extends StatefulWidget {
  final Workspace initial;
  final LocalStore store;
  const Viewer(this.initial, this.store, {super.key});
  @override
  State<Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<Viewer> with WidgetsBindingObserver {
  late final cloud = _CloudDriver(this);
  late final agent = _AgentDriver(this);
  bool noticeFailure = false;
  String? previousQueue;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    cloud.foreground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed && mounted) {
      cloud.schedule(1);
      syncNotices(force: true);
    }
  }

  int reviewScale = 0;
  int? reviewDay;
  late Workspace local, data;
  int? selected;
  bool library = false;
  final foldGroups = <String>{};
  Timer? rollover;
  int onDay = today;
  final search = TextEditingController();
  final collapsed = <int>{};
  String get query => search.text.trim().toLowerCase();
  bool detail = false, source = false, busy = false;
  int tab = 0;
  int day = today, scale = 2;
  bool courseOnly = false;
  bool fitWeek = true;
  final weekScroll = ScrollController(keepScrollOffset: false);
  (int, bool, int, int)? weekAnchor;
  int? targetMinute;
  double? steadyHeight;
  bool hidden = false, pinned = false;
  bool get immersive => tab == 1 && scale == 2 && hidden;
  void hideChrome(bool value, {bool lock = false}) {
    setState(() {
      hidden = value;
      pinned = lock;
      if (!value) steadyHeight = null;
    });
  }

  void resetWeek() {
    hidden = false;
    pinned = false;
    weekAnchor = null;
    steadyHeight = null;
    targetMinute = null;
  }

  void refresh(VoidCallback fn) => setState(fn);
  void gotoDay(int d, int level) => setState(() {
    day = d;
    resetWeek();
    scale = level;
    search.clear();
    remember();
  });
  void enterPlanner(int d) => setState(() {
    resetWeek();
    day = d;
    scale = 2;
    tab = 1;
    detail = false;
    courseOnly = false;
    search.clear();
    remember();
  });
  void updatePlan(ObjectMap raw) {
    final result = widget.store.commit(raw, reason: '修改排布或设置前');
    setState(() {
      local = data = result;
    });
  }

  String? view;
  bool get locked => view != null;
  bool get wide => MediaQuery.sizeOf(context).width >= 900;
  @override
  void initState() {
    super.initState();
    local = widget.initial;
    reset(local);
    startup();
    if (Platform.isWindows) {
      agent.start();
      if (_agentProbe) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) agent.open();
        });
      }
    }
    if (_cloudProbe) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) openCloud();
      });
    }
    if (_exchangeProbe != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute<bool>(
              builder: (_) => _ReviewExchange(_exchangeProbe!, widget.store),
            ),
          );
        }
      });
    }
    WidgetsBinding.instance.addObserver(this);
    cloud.start();
    widget.store.refreshNotices = () => syncNotices();
    syncNotices(force: true);
    rollover = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && (today != onDay || tab == 1 && scale == 2)) {
        if (today != onDay) {
          syncNotices(force: true);
        }
        setState(() => onDay = today);
      }
    });
    if (_gridProbe) {
      tab = 1;
      scale = 2;
      day = today;
    }
    if (_batchCheck && data.nodes.containsKey(2)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) batch(2);
      });
    }
    if (_previewTest) {
      if (_todayProbe) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) todayHub();
        });
      }
      tab = 1;
      day = 4;
      if (_reviewProbe) {
        tab = 2;
        reviewDay = 4;
        reviewScale = 2;
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    cloud.dispose();
    if (Platform.isWindows) agent.dispose();
    widget.store.refreshNotices = null;
    rollover?.cancel();
    weekScroll.dispose();
    search.dispose();
    super.dispose();
  }

  void reset(Workspace next, [String? label]) {
    reviewScale = 0;
    reviewDay = null;
    data = next;
    resetWeek();
    day = today;
    scale = 2;
    courseOnly = false;
    if (next.blocks.isNotEmpty &&
        !next.blocks.any((b) => monday(b.day) == monday(today))) {
      day = next.blocks.first.day;
    }
    view = label;
    library =
        data.raw['home'] == 1 ||
        (data.raw['home'] == 2 && widget.store.read('library') == '1');
    if (!data.nodes.values.any((x) => x.inLibrary == library) &&
        data.nodes.isNotEmpty &&
        label != null) {
      library = !library;
    }
    selected = firstFor(library);
    detail = false;
    source = false;
    tab = 0;
    search.clear();
    collapsed.clear();
    for (final n in data.nodes.values) {
      if (n.folder) collapsed.add(n.id);
    }
    if (!locked) {
      final open = widget.store.read('openFolders') ?? '';
      collapsed.removeAll(open.split(',').map(int.tryParse).whereType<int>());
    }
  }

  void rememberFolders() {
    if (!locked) {
      widget.store.write(
        'openFolders',
        data.nodes.values
            .where((n) => n.folder && !collapsed.contains(n.id))
            .map((n) => n.id)
            .join(','),
      );
    }
  }

  void reveal(int id) {
    for (final n in data.trail(id)) {
      if (n.id != id) collapsed.remove(n.id);
    }
  }

  void choose(int id) => setState(() {
    selected = id;
    library = data.nodes[id]!.inLibrary;
    source = false;
    detail = true;
    reveal(id);
    remember();
    FocusManager.instance.primaryFocus?.unfocus();
  });
  void jump(int id) {
    nav(0);
    choose(id);
  }

  void nav(int i) => setState(() {
    resetWeek();
    tab = i;
    remember();
    search.clear();
    detail = false;
    FocusManager.instance.primaryFocus?.unfocus();
  });
  void notify(String text, {SnackBarAction? action}) {
    if (mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            action: action,
            showCloseIcon: action != null,
            persist: false,
            duration: Duration(seconds: action == null ? 4 : 7),
          ),
        );
    }
  }

  String? change(
    int Function(Draft) apply, {
    bool focus = true,
    bool goBack = false,
    String? finishSession,
    String? reason,
  }) {
    if (locked) return '当前为只读预览。';
    try {
      final draft = Draft(data);
      final id = apply(draft);
      draft.raw['lastTask'] = id;
      final updated = widget.store.commit(
        draft.raw,
        finishSession: finishSession,
        reason:
            reason ??
            (focus
                ? (data.nodes[id] == null
                      ? '新增条目前'
                      : '编辑「${data.nodes[id]!.title}」前')
                : '更新记录前'),
      );
      setState(() {
        data = local = updated;
        if (focus) {
          selected = data.nodes.containsKey(id) ? id : data.firstId;
          if (id == 0) {
            selected = firstFor(library);
          } else {
            library = data.nodes[selected]?.inLibrary ?? library;
          }
          tab = 0;
          search.clear();
          detail = selected != null && !goBack;
          source = false;
          if (selected != null) reveal(selected!);
          remember();
        }
      });
      return null;
    } catch (e) {
      return failure(e);
    }
  }

  int get folderId {
    final n = data.nodes[selected];
    if (n == null || !detail) return 0;
    for (final p in data.trail(n.id).reversed) {
      if (p.folder) return p.id;
    }
    return 0;
  }

  void edit({
    TaskNode? node,
    bool folder = false,
    int? parent,
    bool plan = false,
    int? link,
    String seed = "",
  }) {
    if (locked) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => Editor(
        data,
        node?.parent ?? parent ?? (folder ? folderId : 0),
        node?.folder ?? folder,
        node,
        (entry) => change((d) => d.put(entry)),
        plan: node?.plan ?? plan,
        link: link,
        seed: seed,
      ),
    );
  }

  void celebrate(String label) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (c) => Positioned.fill(
        child: IgnorePointer(
          child: SafeArea(
            child: Align(
              alignment: const Alignment(0, -.66),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0.0, end: 1.0),
                duration: const Duration(milliseconds: 950),
                onEnd: () {
                  entry.remove();
                  entry.dispose();
                },
                builder: (_, t, child) => Opacity(
                  opacity: (1 - (t - .7).clamp(0, .3) / .3)
                      .clamp(0, 1)
                      .toDouble(),
                  child: Transform.translate(
                    offset: Offset(0, -18 * t),
                    child: Transform.scale(
                      scale:
                          .7 +
                          .3 *
                              Curves.easeOutBack.transform((t * 4).clamp(0, 1)),
                      child: child,
                    ),
                  ),
                ),
                child: Material(
                  color: green,
                  borderRadius: BorderRadius.circular(22),
                  elevation: 4,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 9,
                    ),
                    child: Text(
                      '✓  $label',
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    Overlay.of(context).insert(entry);
  }

  void toggle(TaskNode n) {
    if (n.recurring) {
      if (n.actionable(today)) {
        occurrence(n, today, n.checked(today) ? null : 'done');
      }
      return;
    }
    final message = change((d) {
      finishOnce(d.at(n.id), !n.done, today);
      return selected ?? n.id;
    }, focus: false);
    if (message != null) {
      notify(message);
    } else if (!n.done) {
      celebrate('已完成');
    }
  }

  Future<void> remove(TaskNode n) async {
    final ids = data.subtree(n.id);
    final num = data.blocks.where((b) => ids.contains(b.taskId)).length;
    if (!await confirm(
          context,
          '删除「${n.title}」？',
          '将删除 ${ids.length} 个条目和 $num 个关联时段。所含子待办会一并删除。外部关联文档或待办会保留并解除关联。原文件不受影响。',
          '确认删除',
        ) ||
        !mounted) {
      return;
    }
    final before = data;
    final error = change(
      (d) {
        d.remove(ids);
        return n.parent;
      },
      goBack: n.parent == 0,
      reason: '删除「${n.title}」前',
    );
    if (error != null) {
      notify(error);
      return;
    }
    final after = data;
    notify(
      '已删除 ${ids.length} 个条目',
      action: SnackBarAction(
        label: '撤销',
        onPressed: () {
          if (!identical(after, data) || locked) {
            notify('工作区已变更，未覆盖新内容。');
            return;
          }
          try {
            final restored = widget.store.commit({
              ...before.raw,
              'lastTask': n.id,
            });
            setState(() => reset(local = restored));
          } catch (e) {
            notify(failure(e));
          }
        },
      ),
    );
  }

  Future<void> action(String op) async {
    if (busy) return;
    if (op == 'replace' || op == 'merge') {
      await restoreFile(op == 'merge');
      return;
    }
    if (op == 'pdf') {
      await readSheet();
      return;
    }
    if (op == 'local') {
      setState(() => reset(local));
      return;
    }
    if (op == 'adopt') {
      if (local.hasContent) return;
      if (await confirm(
            context,
            '复制到个人空间？',
            '将此备份的任务和排布保存到空白个人空间，原备份文件保持不变。',
            '复制到本机',
          ) &&
          mounted) {
        try {
          final next = widget.store.commit(data.raw, newSpace: true);
          setState(() => reset(local = next));
          notify('已创建可编辑副本');
        } catch (e) {
          notify(failure(e));
        }
      }
      return;
    }
    setState(() => busy = true);
    try {
      if (op == 'demo' || op == 'open') {
        final w = op == 'demo'
            ? Workspace.decode(
                Uint8List.sublistView(
                  await rootBundle.load('assets/demo.json'),
                ),
              )
            : await pick();
        if (mounted && w != null) {
          setState(
            () => reset(
              op == 'demo'
                  ? Workspace.decode(
                      utf8.encode(jsonEncode(example(upgrade(w)))),
                    )
                  : upgrade(w),
              op == 'demo'
                  ? '示例'
                  : w.raw['selection'] == true
                  ? '任务包'
                  : '备份',
            ),
          );
        }
      } else if (op == 'save') {
        if (await exportFile(local)) notify('已导出明文 JSON 备份，请妥善保存');
      } else if (op == 'markdown' || op == 'folder') {
        final notes = await pickNotes(op == 'folder');
        if (notes != null && mounted) {
          await showDialog<void>(
            context: context,
            builder: (_) => ImportDialog(
              data,
              notes,
              folderId,
              (list, parent, extract) =>
                  change((d) => importNotes(d, list, parent, extract)),
            ),
          );
        }
      }
    } catch (e) {
      notify(
        e is PlatformException
            ? '文件访问失败。请使用可读取的文件，Markdown 每批最多 500 个文件、共 5 MB。'
            : failure(e),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget menu() => PopupMenuButton<String>(
    tooltip: '导入',
    onSelected: action,
    enabled: !busy,
    itemBuilder: (_) => [
      if (!locked) ...[
        if (tab == 1 || !library)
          const PopupMenuItem(value: 'pdf', child: Text('导入 PDF 课表')),
        if (tab == 0) ...[
          const PopupMenuItem(value: 'markdown', child: Text('导入 Markdown 文件')),
          const PopupMenuItem(value: 'folder', child: Text('导入文件夹')),
        ],
      ],
      if (locked)
        const PopupMenuItem(value: 'open', child: Text('打开 JSON 备份或任务包')),
      if (locked) const PopupMenuItem(value: 'local', child: Text('返回个人空间')),
    ],
    child: Padding(
      padding: const EdgeInsets.all(10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [const Icon(Icons.more_horiz, color: grey)],
      ),
    ),
  );

  Widget mark([double size = 36]) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xff4776fc), blue],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
      borderRadius: BorderRadius.circular(size * .32),
    ),
    child: Icon(Icons.layers_rounded, color: Colors.white, size: size * .7),
  );
  Widget rail() => SizedBox(
    width: 174,
    child: Material(
      color: base,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 10, 26),
            child: Row(
              children: [
                mark(),
                const SizedBox(width: 10),
                Text('序', style: bold.copyWith(fontSize: 23)),
                const Flexible(
                  child: Text(
                    '  XU',
                    style: small,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: [
                for (final (i, s) in sections.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      selected: tab == i,
                      selectedTileColor: pale,
                      selectedColor: blue,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: Icon(
                        symbols[i],
                        size: 21,
                        color: tab == i ? blue : grey,
                      ),
                      title: Text(
                        s,
                        style: bold.copyWith(
                          color: tab == i ? blue : grey,
                          fontSize: 15,
                        ),
                      ),
                      onTap: () => nav(i),
                    ),
                  ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                Center(
                  child: Text(
                    calendarDate(
                      DateTime.now().difference(DateTime(2026, 12, 14)).inDays,
                    ).split('年').last,
                    style: small,
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 22),
            child: Column(
              children: [
                Text(
                  locked ? '$view · 只读' : '●  个人空间',
                  style: bold.copyWith(
                    fontSize: 14,
                    color: locked ? grey : green,
                  ),
                ),
                const SizedBox(height: 6),
                const Text('V0.9.4', style: small),
              ],
            ),
          ),
        ],
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final back = !wide && tab == 0 && detail;
    return PopScope(
      canPop: !back && !immersive,
      onPopInvokedWithResult: (popped, result) {
        if (!popped && immersive) {
          hideChrome(false);
        } else if (!popped && back) {
          nav(0);
        }
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        bottomNavigationBar: wide || immersive
            ? null
            : NavigationBar(
                height: 64,
                backgroundColor: Colors.white,
                indicatorColor: pale,
                selectedIndex: tab,
                onDestinationSelected: nav,
                destinations: [
                  for (final (i, s) in sections.indexed)
                    NavigationDestination(
                      icon: Icon(symbols[i], color: tab == i ? blue : grey),
                      label: s,
                    ),
                ],
              ),
        body: SafeArea(
          child: Row(
            children: [
              if (wide && !immersive) ...[rail(), const VerticalDivider()],
              Expanded(
                child: Column(
                  children: [
                    if (!immersive)
                      Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: wide ? 24 : 12,
                          vertical: wide ? 14 : 7,
                        ),
                        child: Row(
                          children: [
                            if (back)
                              BackButton(onPressed: () => nav(0))
                            else if (!wide && locked) ...[
                              mark(30),
                              const SizedBox(width: 8),
                            ],
                            Expanded(
                              child: Text(
                                sections[tab],
                                style: bold.copyWith(fontSize: wide ? 23 : 19),
                              ),
                            ),
                            if (wide && !locked)
                              const Text('本机保存    ', style: small),
                            if (!locked && !back)
                              IconButton(
                                tooltip: '今天与提醒',
                                onPressed: todayHub,
                                icon: Icon(
                                  noticeFailure
                                      ? Icons.notifications_off_outlined
                                      : Icons.notifications_none_rounded,
                                  color: noticeFailure ? Colors.red : blue,
                                ),
                              ),
                            if (tab == 1 && !locked && scale != 3) ...[
                              FilledButton.icon(
                                onPressed: () => editSlot(day),
                                icon: const Icon(Icons.add, size: 17),
                                label: Text(wide ? '新建安排' : '安排'),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                  ),
                                ),
                              ),
                            ],
                            if (tab == 0 &&
                                !locked &&
                                !library &&
                                !back &&
                                (data.tasks > 0 ||
                                    data.nodes.values.any((n) => n.plan)))
                              IconButton(
                                tooltip: '自动排程',
                                onPressed: autoPlan,
                                icon: const Icon(
                                  Icons.auto_awesome_outlined,
                                  color: blue,
                                  size: 21,
                                ),
                              ),
                            if (tab == 1 && !locked && !back)
                              IconButton(
                                tooltip: '导入 PDF 课表',
                                onPressed: busy ? null : readSheet,
                                icon: const Icon(
                                  Icons.picture_as_pdf_outlined,
                                  color: grey,
                                  size: 20,
                                ),
                              )
                            else if (tab <= 1 && !back)
                              menu(),
                            if (tab == 0 &&
                                !locked &&
                                !back &&
                                data.nodes.values.any(
                                  (x) => x.inLibrary == library,
                                )) ...[
                              const SizedBox(width: 4),
                              FilledButton.icon(
                                onPressed: quickAdd,
                                icon: const Icon(Icons.add, size: 18),
                                label: const Text('新建'),
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (busy)
                      const LinearProgressIndicator(minHeight: 2)
                    else
                      const Divider(),
                    if (!immersive && !locked) focusStrip(),
                    if (locked && !immersive)
                      Material(
                        color: pale,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            children: [
                              Text('$view · 只读', style: small),
                              if (view == '历史版本' &&
                                  tab == 0 &&
                                  (detail || wide) &&
                                  selected != null &&
                                  data.nodes[selected]?.inLibrary == library)
                                TextButton(
                                  onPressed: () => copyFromHistory(selected!),
                                  child: const Text('找回此项'),
                                ),
                              if (view == '历史版本')
                                TextButton(
                                  onPressed: restoreHistory,
                                  child: const Text('恢复此版本'),
                                ),
                              if (view == '任务包')
                                TextButton(
                                  onPressed: () => action('merge'),
                                  child: const Text('合并到本机'),
                                ),
                              if (view == '备份' && local.hasContent)
                                TextButton(
                                  onPressed: () => action('replace'),
                                  child: const Text('恢复此备份'),
                                ),
                              if (view == '备份' && !local.hasContent)
                                TextButton(
                                  onPressed: () => action('adopt'),
                                  child: const Text('复制到本机'),
                                ),
                              TextButton(
                                onPressed: () => action('local'),
                                child: const Text('返回个人空间'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    Expanded(
                      child: switch (tab) {
                        1 => planner(),
                        2 => ColoredBox(
                          color: base,
                          child: Column(
                            children: [
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 860,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    wide ? 36 : 18,
                                    12,
                                    wide ? 36 : 18,
                                    0,
                                  ),
                                  child: reviewTabs(),
                                ),
                              ),
                              Expanded(
                                child: KeyedSubtree(
                                  key: ValueKey(reviewScale),
                                  child: review(),
                                ),
                              ),
                            ],
                          ),
                        ),
                        3 => more(),
                        _ =>
                          wide
                              ? Row(
                                  children: [
                                    SizedBox(
                                      width:
                                          MediaQuery.sizeOf(context).width >=
                                              1250
                                          ? 344
                                          : 284,
                                      child: hub(),
                                    ),
                                    const VerticalDivider(),
                                    Expanded(child: page()),
                                  ],
                                )
                              : back
                              ? page()
                              : hub(),
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget panel(List<Widget> children, {Widget? bottom}) => Align(
    alignment: Alignment.topCenter,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 860),
      child: bottom == null
          ? ListView(
              padding: EdgeInsets.all(wide ? 36 : 18),
              children: children,
            )
          : Column(
              children: [
                Flexible(
                  flex: 2,
                  fit: FlexFit.loose,
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 0),
                    children: children,
                  ),
                ),
                Expanded(flex: 3, child: bottom),
              ],
            ),
    ),
  );
  Widget searchBox() => TextField(
    controller: search,
    onChanged: (_) => setState(() {}),
    style: const TextStyle(fontSize: 14),
    decoration: InputDecoration(
      isDense: true,
      filled: true,
      fillColor: tab == 0 ? Colors.white : base,
      prefixIcon: const Icon(Icons.search, size: 20, color: grey),
      hintText: tab == 1
          ? '搜索安排或地点'
          : library
          ? '搜索文件夹或正文'
          : '搜索待办或计划',
      suffixIcon: search.text.isEmpty
          ? null
          : IconButton(
              icon: const Icon(Icons.close, size: 18),
              onPressed: () => setState(search.clear),
            ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: blue),
      ),
    ),
  );
  Widget check(TaskNode n) => !n.actionable(today) || locked
      ? symbol(n)
      : IconButton(
          tooltip: n.checked(today) ? '撤销完成 · ${n.title}' : '完成 · ${n.title}',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 32, height: 40),
          onPressed: () => toggle(n),
          icon: symbol(n),
        );
  Widget review() {
    if (reviewScale != 0) return periodReview();
    final tasks = data.nodes.values.where((x) => x.todo);
    final once = tasks.where((x) => !x.recurring),
        repeats = tasks.where((x) => x.recurring);
    final done = once.where((x) => x.done).length;
    final total = tasks.fold(0, (v, n) => v + (n.actual ?? 0));
    final logs = tasks.expand((n) => n.log.values);
    return Material(
      color: base,
      child: panel([
        Text(
          '单次待办  ·  已完成 $done / ${once.length}',
          style: bold.copyWith(fontSize: 21),
        ),
        const SizedBox(height: 16),
        LinearProgressIndicator(
          value: once.isEmpty ? 0 : done / once.length,
          backgroundColor: line,
          minHeight: 8,
          borderRadius: BorderRadius.circular(5),
        ),
        const SizedBox(height: 16),
        Text(
          '重复待办  ·  完成 ${tasks.fold<int>(0, (v, n) => v + n.allChecks)} 次，跳过 ${logs.where((x) => x == "skip").length} 次',
        ),
        Text('累计投入 ${total == 0 ? "0 分钟" : durationText(total)}', style: bold),
        const SizedBox(height: 6),
        const Text('文档、计划容器、课程和独立事件不计入完成率。', style: small),
        effortCard(tasks, total),
        for (final (name, items) in [
          ('待完成', once.where((n) => !n.done)),
          ('重复待办', repeats),
          ('已完成', once.where((n) => n.done)),
        ])
          if (items.isNotEmpty)
            collection(name, [
              for (final n in items)
                ListTile(
                  leading: check(n),
                  title: Text(n.title),
                  subtitle: Text(
                    '${n.recurring ? n.frequency : "预计 ${durationText(n.minutes)}"}  ·  实际 ${n.actual ?? 0} 分钟',
                    style: small,
                  ),
                  onTap: () => jump(n.id),
                ),
            ]),
        if (data.nodes.values.any((x) => x.plan))
          collection('长期计划', [
            for (final n in data.nodes.values.where((x) => x.plan))
              ListTile(
                title: Text(n.title),
                subtitle: planInfo(n),
                onTap: () => jump(n.id),
              ),
          ]),
      ]),
    );
  }

  Widget resources(bool learn) => panel([
    if (learn) ...[
      const SizedBox(height: 12),
      for (final pair in [
        ('间隔练习', '今天学完一组词，隔一天自测，周末再复习易错项。'),
        ('主动回忆', '合上笔记复述三个要点，再对照原文补上遗漏。'),
        ('交错练习', '把易混淆的题型穿插起来，先判断方法，再解题。'),
      ])
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(pair.$1),
          subtitle: Text(pair.$2, style: small),
        ),
    ] else ...[
      const Text('点击网站在浏览器打开，右侧可复制网址。', style: small),
      for (final (index, pair) in [
        ('中国大学 MOOC', 'https://www.icourse163.org/'),
        (
          'British Council · Listening',
          'https://learnenglish.britishcouncil.org/free-resources/listening',
        ),
        ('MIT OpenCourseWare', 'https://ocw.mit.edu/'),
        ('Project Gutenberg', 'https://www.gutenberg.org/'),
      ].indexed)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(pair.$1),
          subtitle: Text(pair.$2, style: small),
          trailing: IconButton(
            icon: const Icon(Icons.copy_outlined, size: 18),
            tooltip: '复制网址',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: pair.$2));
              notify('网址已复制');
            },
          ),
          onTap: () async {
            try {
              if (await bridge.invokeMethod<bool>('resource$index') != true) {
                notify('请复制网址后在浏览器打开');
              }
            } catch (_) {
              notify('请复制网址后在浏览器打开');
            }
          },
        ),
    ],
  ]);
  Widget tree() {
    final rows = <(TaskNode, int)>[];
    void add(int parent, int level) {
      for (final node in data.children(parent)) {
        if (!node.inLibrary) continue;
        rows.add((node, level));
        if (!collapsed.contains(node.id)) add(node.id, level + 1);
      }
    }

    if (query.isEmpty) {
      add(0, 0);
    } else {
      for (final n in data.nodes.values) {
        if (n.inLibrary &&
            '${n.title}\n${n.body}'.toLowerCase().contains(query)) {
          rows.add((n, 0));
        }
      }
    }
    if (rows.isEmpty) return query.isEmpty ? welcome(true) : empty('没有匹配的文档');
    return ListView.builder(
      key: ValueKey(query),
      padding: const EdgeInsets.all(10),
      itemCount: rows.length,
      itemBuilder: (context, i) {
        final (n, level) = rows[i];
        final id = n.id, active = id == selected, fold = collapsed.contains(id);
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 1),
          child: Material(
            color: active ? pale : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              onLongPress: locked ? null : () => batch(id),
              onTap: () => choose(id),
              borderRadius: BorderRadius.circular(10),
              child: Padding(
                padding: EdgeInsets.only(
                  left: level.clamp(0, 6) * 14.0,
                  right: 8,
                ),
                child: Row(
                  children: [
                    if (data.children(id).isNotEmpty && query.isEmpty)
                      IconButton(
                        tooltip: fold ? '展开' : '收起',
                        constraints: const BoxConstraints.tightFor(
                          width: 36,
                          height: 46,
                        ),
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          fold ? Icons.chevron_right : Icons.expand_more,
                          size: 19,
                          color: grey,
                        ),
                        onPressed: () => setState(() {
                          if (fold) {
                            collapsed.remove(id);
                          } else {
                            collapsed.add(id);
                          }
                          rememberFolders();
                        }),
                      )
                    else
                      const SizedBox(width: 36, height: 46),
                    check(n),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        n.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: active
                              ? blue
                              : n.done
                              ? grey
                              : ink,
                          fontWeight: active || n.folder
                              ? FontWeight.w600
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                    if (data.timings.containsKey(id))
                      const Icon(Icons.schedule_rounded, color: grey, size: 16),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget schedule() {
    final rows = data.blocks
        .where(
          (b) => '${b.title} ${b.location} ${b.type}'.toLowerCase().contains(
            query,
          ),
        )
        .toList();
    if (rows.isEmpty) return empty(query.isEmpty ? '暂无安排' : '没有匹配的安排');
    return ListView.builder(
      key: ValueKey((data, query, 'blocks')),
      padding: const EdgeInsets.all(16),
      itemCount: rows.length,
      itemBuilder: (_, i) {
        final b = rows[i];
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (i == 0 || rows[i - 1].day != b.day)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(calendarDate(b.day), style: small),
              ),
            block(b, false),
          ],
        );
      },
    );
  }

  Widget block(TimeBlock b, bool linked) {
    final color = [const Color(0xffad5c16), blue, green][b.kind];
    return Padding(
      padding: const EdgeInsets.only(bottom: 9),
      child: Material(
        color: color.withValues(alpha: .065),
        borderRadius: BorderRadius.circular(10),
        child: ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          onTap: () => inspect(b),
          title: Text(
            linked ? calendarDate(b.day) : b.title,
            style: bold.copyWith(fontSize: 15),
          ),
          subtitle: Text(
            '${b.time}${b.location.isEmpty ? "" : "\n${b.location}"}',
            style: small,
          ),
          trailing: Text(
            linked
                ? '${b.minutes} 分钟'
                : b.kind == 1
                ? '任务 ›'
                : b.type,
            style: small.copyWith(color: color),
          ),
        ),
      ),
    );
  }

  Widget page() {
    final n = data.nodes[selected];
    if (n == null) return welcome(false);
    if (n.doc) return document(n);
    final children = data.children(n.id),
        path = data.trail(n.id),
        blocks = data.timings[n.id] ?? [];
    final inset = wide ? 32.0 : 18.0;
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 920),
        child: ListView(
          key: ValueKey(n.id),
          scrollCacheExtent: const ScrollCacheExtent.pixels(520),
          padding: EdgeInsets.fromLTRB(inset, 18, inset, 48),
          children: [
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Icon(Icons.account_tree_outlined, color: grey, size: 16),
                const SizedBox(width: 8),
                if (path.length == 1) const Text('根目录', style: small),
                for (final p in path.take(path.length - 1))
                  TextButton(
                    onPressed: () => choose(p.id),
                    child: Text('${p.title}   /', style: small),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(n.title, style: bold.copyWith(fontSize: 26)),
                ),
                if (wide && n.todo && !locked)
                  TextButton.icon(
                    onPressed: () => logTime(n, today),
                    icon: const Icon(Icons.history, size: 18),
                    label: const Text('每日用时'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (n.folder)
                  tag('${children.length} 个下级条目', blue)
                else if (n.plan) ...[
                  tag(n.done ? '计划已结束' : '长期计划', blue),
                  if (n.begin != null)
                    tag('开始 ${calendarDate(n.begin!)}', grey),
                  if (n.due != null) tag('结束 ${calendarDate(n.due!)}', grey),
                ] else ...[
                  if (n.recurring)
                    tag('${n.frequency} · ${group(n)}', blue)
                  else
                    tag(n.done ? '已完成' : '待完成', n.done ? green : blue),
                  tag(
                    n.done
                        ? '实际 ${n.actual ?? 0} 分钟'
                        : '预计 ${durationText(n.minutes)}',
                    grey,
                  ),
                  tag(const ['宽松', '引导', '严格'][n.mode], grey),
                  if (n.due != null)
                    tag(
                      n.recurring
                          ? '重复至 ${calendarDate(n.due!)}'
                          : '截止 ${calendarDate(n.due!)}',
                      grey,
                    ),
                ],
              ],
            ),
            if (n.plan) planInfo(n),
            if (n.link != null)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.article_outlined, color: blue),
                title: Text(data.path(n.link!), style: small),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => choose(n.link!),
              ),
            if (n.recurring)
              TextButton(
                onPressed: () => journal(n),
                child: Text('重复记录  ·  已打卡 ${n.allChecks} 次'),
              ),
            if (!locked) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => edit(node: n),
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    label: const Text('编辑'),
                  ),
                  if (n.plan && !n.done)
                    TextButton.icon(
                      onPressed: () => autoPlan(n),
                      icon: const Icon(Icons.auto_awesome_outlined, size: 17),
                      label: const Text('分次排程'),
                    ),
                  if (n.actionable(today))
                    TextButton.icon(
                      onPressed: () => focusOn(n),
                      icon: const Icon(Icons.play_circle_outline, size: 18),
                      label: const Text('专注'),
                    ),
                  if (n.todo && !wide)
                    TextButton.icon(
                      onPressed: () => logTime(n, today),
                      icon: const Icon(Icons.history, size: 18),
                      label: const Text('每日用时'),
                    ),
                  if (n.todo)
                    TextButton.icon(
                      onPressed: () => editSlot(day, task: n),
                      icon: const Icon(Icons.add_task, size: 18),
                      label: const Text('安排时间'),
                    ),
                  if (n.actionable(today))
                    TextButton.icon(
                      onPressed: () => toggle(n),
                      icon: const Icon(Icons.check_circle_outline, size: 18),
                      label: Text(
                        n.checked(today)
                            ? '撤销完成'
                            : n.recurring && n.goal > 1
                            ? '打卡一次 · ${n.progress(today)}'
                            : '标为完成',
                      ),
                    ),
                  if (n.recurring &&
                      n.occurs(today) &&
                      !n.paused &&
                      !n.checked(today) &&
                      n.tally(today) == 0)
                    TextButton(
                      onPressed: () => occurrence(
                        n,
                        today,
                        n.status(today) == 'skip' ? null : 'skip',
                      ),
                      child: Text(n.status(today) == 'skip' ? '撤销跳过' : '跳过今天'),
                    ),
                  TextButton.icon(
                    onPressed: () => n.folder
                        ? writeDoc()
                        : edit(parent: n.id, link: n.link),
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(
                      n.folder
                          ? '新建文档'
                          : n.plan
                          ? '添加待办'
                          : '添加子待办',
                    ),
                  ),
                  if (n.folder)
                    TextButton(
                      onPressed: () => edit(parent: n.id, folder: true),
                      child: const Text('新建子文件夹'),
                    ),
                  if (!n.folder)
                    IconButton(
                      tooltip: '添加附件',
                      icon: const Icon(Icons.attach_file, size: 20),
                      onPressed: busy ? null : () => addFile(n),
                    ),
                  IconButton(
                    onPressed: () => remove(n),
                    tooltip: '删除',
                    icon: const Icon(
                      Icons.delete_outline,
                      color: grey,
                      size: 20,
                    ),
                  ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            const Divider(),
            if (!n.folder && n.files.isNotEmpty) attachments(n),
            if (n.body.isNotEmpty) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  const Text('正文', style: bold),
                  const Spacer(),
                  if (n.body.isNotEmpty && n.body.length <= 100000)
                    TextButton(
                      onPressed: () => setState(() => source = !source),
                      child: Text(source ? '查看预览' : '查看原文'),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (source) SelectableText(n.body) else markdown(n.body),
              const SizedBox(height: 22),
            ],
            if (children.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                n.folder ? '目录内容' : '下级待办  ·  ${children.length}',
                style: bold,
              ),
              for (final child in children)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: check(child),
                  title: Text(child.title),
                  trailing: const Icon(Icons.chevron_right, color: grey),
                  onTap: () => choose(child.id),
                ),
            ],
            if (n.todo) ...[
              const SizedBox(height: 24),
              Text('关联时段  ·  ${blocks.length}', style: bold),
              const SizedBox(height: 12),
              if (blocks.isEmpty) const Text('尚未安排时间', style: small),
              for (final b in blocks) block(b, true),
            ],
          ],
        ),
      ),
    );
  }

  Widget tag(String value, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .08),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(value, style: small.copyWith(color: color)),
  );
  Widget symbol(TaskNode n) => Icon(
    n.doc
        ? Icons.article_outlined
        : n.plan
        ? Icons.flag_outlined
        : n.recurring && !n.actionable(today)
        ? Icons.repeat
        : n.folder
        ? Icons.folder_rounded
        : n.checked(today)
        ? Icons.check_circle_rounded
        : Icons.circle_outlined,
    color: n.folder
        ? const Color(0xffe2a440)
        : n.checked(today)
        ? green
        : grey,
    size: n.folder ? 21 : 17,
  );
  Widget empty(String text) => Center(child: Text(text, style: small));
}
