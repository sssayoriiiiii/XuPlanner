import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';

import 'backup.dart';
part 'safety.dart';

Workspace blank() => Workspace.decode(
  utf8.encode(
    jsonEncode({
      'format': 'xu-0.4',
      'nodes': [],
      'slots': [],
      'next': 1,
      'start': 0,
      'style': 0,
      'zoom': 72,
      'last': [0, 2, 0],
      'lastTask': 0,
      'templates': [
        {
          'name': '默认作息',
          'rows': [
            '08:00-08:45',
            '08:50-09:35',
            '09:50-10:35',
            '10:40-11:25',
            '11:30-12:15',
            '14:00-14:45',
            '14:50-15:35',
            '15:50-16:35',
            '16:40-17:25',
            '18:30-19:15',
            '19:20-20:05',
            '20:10-20:55',
          ],
        },
      ],
      'active': 0,
      'term': null,
      'weeks': 20,
    }),
  ),
);

class LocalStore {
  void Function()? cloudChanged;
  void Function()? refreshNotices;
  final Database db;
  int revision = 0;
  LocalStore._(this.db) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS agent_log(batch TEXT PRIMARY KEY, grant_id TEXT NOT NULL, request TEXT NOT NULL, preview TEXT NOT NULL, summary TEXT NOT NULL, inverse TEXT NOT NULL, result TEXT NOT NULL, undone INTEGER NOT NULL DEFAULT 0, UNIQUE(grant_id,request), UNIQUE(grant_id,preview))',
    );
    db.execute('PRAGMA busy_timeout=2500');
    db.execute(
      'CREATE TABLE IF NOT EXISTS preferences(k TEXT PRIMARY KEY,v TEXT)',
    );
    db.execute('PRAGMA synchronous=FULL');
    db.execute(
      'CREATE TABLE IF NOT EXISTS transfers(n INTEGER PRIMARY KEY AUTOINCREMENT, token TEXT UNIQUE NOT NULL, stamp TEXT NOT NULL, sending INTEGER NOT NULL, data BLOB NOT NULL)',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS undo(id INTEGER PRIMARY KEY,label TEXT,snapshot BLOB NOT NULL)',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS view_state(id INTEGER PRIMARY KEY,tab INTEGER,scale INTEGER,day INTEGER,node INTEGER)',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS history(rev INTEGER PRIMARY KEY, snapshot BLOB NOT NULL)',
    );
    db.execute(
      'CREATE TABLE IF NOT EXISTS restore_points(id INTEGER PRIMARY KEY AUTOINCREMENT, rev INTEGER NOT NULL, stamp TEXT NOT NULL, label TEXT NOT NULL, manual INTEGER NOT NULL, snapshot BLOB NOT NULL)',
    );
  }
  factory LocalStore.open(String dir) {
    Directory(dir).createSync(recursive: true);
    return LocalStore._(sqlite3.open('$dir/space.sqlite3'));
  }
  factory LocalStore.memory() => LocalStore._(sqlite3.openInMemory());
  Workspace load() {
    final r = db.select(
      'SELECT rev,snapshot FROM history ORDER BY rev DESC LIMIT 1',
    );
    if (r.isEmpty) return blank();
    final value = Workspace.decode(r.first['snapshot'] as Uint8List);
    revision = r.first['rev'] as int;
    return value;
  }

  String? get checkpointLabel {
    final r = db.select('SELECT label FROM undo WHERE id=1');
    return r.isEmpty ? null : r.first['label'] as String;
  }

  Workspace restoreCheckpoint() {
    final r = db.select('SELECT snapshot FROM undo WHERE id=1');
    if (r.isEmpty) throw const FormatException('暂无可恢复的副本。');
    return commit(
      Workspace.decode(r.first['snapshot'] as Uint8List).raw,
      checkpoint: '恢复前的空间',
      newSpace: true,
    );
  }

  void remember(int tab, int scale, int day, int? id) {
    db.execute('INSERT OR REPLACE INTO view_state VALUES(1,?,?,?,?)', [
      tab,
      scale,
      day,
      id,
    ]);
  }

  List<int?> get position {
    final r = db.select('SELECT tab,scale,day,node FROM view_state WHERE id=1');
    return r.isEmpty
        ? []
        : [
            for (final k in ['tab', 'scale', 'day', 'node']) r.first[k] as int?,
          ];
  }

  Workspace commit(
    ObjectMap map, {
    String? checkpoint,
    bool newSpace = false,
    String? finishSession,
    String? reason,
    void Function()? receive,
  }) {
    final raw = jsonEncode(map);
    if (raw.length >= 24000000) throw const FormatException('工作区已满，请分批整理后再试。');
    final bytes = utf8.encode(raw);
    final next = Workspace.decode(bytes);
    db.execute('BEGIN IMMEDIATE');
    try {
      final last = db
          .select('SELECT COALESCE(MAX(rev),0) AS r FROM history')
          .first['r'];
      if (last != revision) {
        throw const FormatException('另一窗口已保存更改，请重新打开应用，避免覆盖。');
      }
      final active = read('activeFocus');
      if (finishSession != null) {
        if (active != finishSession) {
          throw const FormatException('这次专注已变更，请重新打开应用查看。');
        }
        write('activeFocus', null);
      } else if (active != null) {
        final running = FocusRun.decode(active);
        final task = next.nodes[running.id];
        if (newSpace ||
            task == null ||
            !task.todo ||
            task.recurring != running.repeat) {
          throw const FormatException('请先保存或放弃当前专注，再删除待办、切换重复类型或恢复空间。');
        }
        if (running.reviewing && running.completed != null) {
          final original = db.select(
            'SELECT snapshot FROM history WHERE rev=?',
            [revision],
          );
          if (original.isNotEmpty) {
            final previous = Workspace.decode(
              original.single['snapshot'] as Uint8List,
            ).nodes[running.id];
            if (previous?.checked(running.day) != task.checked(running.day)) {
              write(
                'activeFocus',
                running.edit(running.draft, task.checked(running.day)).encoded,
              );
            }
          }
        }
      }
      if (revision > 0) _capture(reason ?? checkpoint ?? '修改前', false);
      if (checkpoint != null && revision != 0) {
        db.execute(
          'INSERT OR REPLACE INTO undo SELECT 1,?,snapshot FROM history WHERE rev=?',
          [checkpoint, revision],
        );
      }
      db.execute('INSERT INTO history VALUES (?,?)', [revision + 1, bytes]);
      db.execute('DELETE FROM history WHERE rev<?', [revision]);
      if (read('cloudId') != null) {
        write('cloudDirty', '1');
        if (newSpace) write('cloudPause', 'restore');
        if (newSpace) write('cloudReview', '1');
      }
      if (newSpace) {
        write('space', '${revision + 1}');
        db.execute('DELETE FROM transfers');
        write('exchangeDevice', null);
      }
      final previousSpace = read('space'), previousCloud = read('cloudId');
      receive?.call();
      if (newSpace ||
          read('space') != previousSpace ||
          read('cloudId') != previousCloud) {
        write('agentGrant', null);
      }
      db.execute('COMMIT');
      revision++;
      if (refreshNotices != null) Future.microtask(refreshNotices!);
      if (cloudChanged != null) Future.microtask(cloudChanged!);
      return next;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  String? read(String k) {
    final r = db.select('SELECT v FROM preferences WHERE k=?', [k]);
    return r.isEmpty ? null : r.first['v'] as String;
  }

  void write(String k, String? v) {
    if (v == null) {
      db.execute('DELETE FROM preferences WHERE k=?', [k]);
    } else {
      db.execute('INSERT OR REPLACE INTO preferences VALUES(?,?)', [k, v]);
    }
  }

  void close() => db.close();
}

class Draft {
  final ObjectMap raw;
  Draft(Workspace original)
    : raw = jsonDecode(jsonEncode(original.raw)) as ObjectMap {
    int max = 0;
    for (final s in [...nodes, ...raw['slots'] as List]) {
      if ((s['id'] as int) > max) max = s['id'] as int;
    }
    raw['next'] = max + 1 > (raw['next'] as int? ?? 0) ? max + 1 : raw['next'];
  }
  List get nodes => raw['nodes'] as List;
  ObjectMap at(int id) => nodes.firstWhere((e) => e['id'] == id) as ObjectMap;
  int put(ObjectMap entry) {
    final id = entry['id'] as int?;
    final copy = {...entry};
    if (id == null) {
      copy['id'] = raw['next']++;
      nodes.add(copy);
    } else {
      at(id).addAll(copy);
    }
    return copy['id'] as int;
  }

  void remove(Set<int> ids) {
    for (final n in nodes) {
      if (ids.contains(n['link'])) n.remove('link');
    }
    nodes.removeWhere((n) => ids.contains(n['id']));
    (raw['slots'] as List).removeWhere(
      (s) => s['k'] == 1 && ids.contains(s['tid']),
    );
  }
}

ObjectMap item(
  int parent,
  String name, {
  bool folder = false,
  String body = '',
  bool done = false,
}) => {
  'parent': parent,
  'name': name,
  'folder': folder,
  if (!folder) ...{
    'body': body,
    'len': 45,
    'done': done,
    'actual': 0,
    'mode': 1,
    'due': null,
  },
};

extension Tree on Workspace {
  Set<int> subtree(int id) {
    final found = <int>{id};
    for (final child in children(id)) {
      found.addAll(subtree(child.id));
    }
    return found;
  }

  String path(int id) =>
      id == 0 ? '根目录' : trail(id).map((e) => e.title).join(' / ');
}

// Read and validate the complete legacy tree before splitting content and actions.
// Keep task IDs untouched so calendar references continue to resolve.
Workspace upgrade(Workspace old) {
  if (old.raw['format'] == 'xu-0.4') return old;
  final d = Draft(old);
  d.raw['format'] = 'xu-0.4';
  for (final n in old.nodes.values.where((n) => n.todo)) {
    final t = d.at(n.id);
    final path = old.trail(n.id).where((x) => x.folder);
    final folder = path.isEmpty ? 0 : path.last.id;
    if (old.nodes[n.parent]?.folder == true) t['parent'] = 0;
    if (n.body.isNotEmpty ||
        folder != 0 && old.nodes[n.parent]?.folder == true) {
      final doc = d.put({
        ...item(folder, n.title, body: n.body),
        'type': 'doc',
      });
      t['link'] = doc;
      t['body'] = '';
    }
  }
  return Workspace.decode(utf8.encode(jsonEncode(d.raw)));
}

// Each occurrence retains its actual number of check-ins, even after editing the goal.
void record(ObjectMap t, int day, String? value, {int? count}) {
  final n = TaskNode(t);
  final total = count ?? (value == 'done' ? n.goal : 0);
  if (total < 0 || total > 12) throw const FormatException('打卡次数无效');
  if (total > 0 && (total > 1 || value != 'done')) {
    (t['counts'] ??= <String, dynamic>{})['$day'] = total;
  } else {
    t['counts']?.remove('$day');
  }
  final map = t['log'] ??= <String, dynamic>{};
  if (value == null) {
    map.remove('$day');
  } else {
    map['$day'] = value;
  }
}

void setDayMinutes(ObjectMap row, int day, int value) {
  if (value < 0 || value > 6000000) throw const FormatException('每日用时超出范围。');
  final task = TaskNode(row);
  row['actual'] = (task.actual ?? 0) - task.spentOn(day) + value;
  final map = row['dailyMinutes'] ??= <String, dynamic>{};
  if (value == 0) {
    map.remove('$day');
  } else {
    map['$day'] = value;
  }
}

void finishOnce(ObjectMap row, bool done, int day) {
  if (!done || row['done'] != true) row['finishedDay'] = done ? day : null;
  row['done'] = done;
}
