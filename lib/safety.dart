part of 'store.dart';

typedef RestorePoint = ({
  int id,
  int rev,
  String stamp,
  String label,
  bool manual,
  int size,
});

extension LocalSafety on LocalStore {
  List<RestorePoint> get points => [
    for (final row in db.select(
      'SELECT id,rev,stamp,label,manual,length(snapshot) AS size FROM restore_points ORDER BY id DESC',
    ))
      (
        id: row['id'] as int,
        rev: row['rev'] as int,
        stamp: row['stamp'] as String,
        label: row['label'] as String,
        manual: row['manual'] == 1,
        size: row['size'] as int,
      ),
  ];

  Workspace snapshot(int id) {
    final rows = db.select('SELECT snapshot FROM restore_points WHERE id=?', [
      id,
    ]);
    if (rows.isEmpty) throw const FormatException('该版本已过期，请刷新列表。');
    return Workspace.decode(rows.first['snapshot'] as Uint8List);
  }

  void _capture(String label, bool manual) {
    db.execute(
      'INSERT INTO restore_points(rev,stamp,label,manual,snapshot) SELECT rev,?,?,?,snapshot FROM history WHERE rev=?',
      [
        DateTime.now().toString().substring(0, 19),
        label,
        manual ? 1 : 0,
        revision,
      ],
    );
    // Keep the state before the first edit on the most recent seven editing days
    // as well as recent individual edits. Manual saves have a separate quota.
    final all = points;
    final auto = all.where((p) => !p.manual);
    final first = <String, int>{
      for (final p in auto) p.stamp.substring(0, 10): p.id,
    };
    final keep = <int>{
      ...first.values.take(7),
      ...auto.take(10).map((p) => p.id),
      ...all.where((p) => p.manual).take(3).map((p) => p.id),
    };
    for (final p in all) {
      if (!keep.contains(p.id)) {
        db.execute('DELETE FROM restore_points WHERE id=?', [p.id]);
      }
    }
  }

  void _guard(void Function() fn) {
    db.execute('BEGIN IMMEDIATE');
    try {
      if (db
              .select('SELECT COALESCE(MAX(rev),0) AS r FROM history')
              .first['r'] !=
          revision) {
        throw const FormatException('另一窗口已修改空间，请重开应用。');
      }
      fn();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void manualPoint() => _guard(() {
    if (revision == 0) throw const FormatException('还没有可保存的内容。');
    _capture('手动保存', true);
  });

  void forgetPoint(int id) => _guard(() {
    db.execute('DELETE FROM restore_points WHERE id=?', [id]);
  });

  FocusRun? get activeRun {
    final raw = read('activeFocus');
    return raw == null ? null : FocusRun.decode(raw);
  }

  void updateRun(String? previous, FocusRun? next) => _guard(() {
    if (read('activeFocus') != previous) {
      throw const FormatException('专注已在另一窗口更改，请重开应用。');
    }
    write('activeFocus', next?.encoded);
    if (refreshNotices != null) Future.microtask(refreshNotices!);
  });
}

class FocusRun {
  final ObjectMap _data;
  FocusRun._(this._data);
  factory FocusRun.start(TaskNode task, int day, int target, int now) =>
      FocusRun._({
        'id': task.id,
        'day': day,
        'target': target,
        'mode': task.mode,
        'repeat': task.recurring,
        'start': now,
        'elapsed': 0,
        'token': DateTime.now().microsecondsSinceEpoch,
      });
  factory FocusRun.decode(String raw) =>
      FocusRun._(jsonDecode(raw) as ObjectMap);
  String get encoded => jsonEncode(_data);
  int get id => _data['id'];
  int get day => _data['day'];
  int get target => _data['target'];
  int get mode => _data['mode'];
  bool get repeat => _data['repeat'];
  bool get running => _data['start'] != null;
  bool get reviewing => _data['draft'] != null;
  String? get draft => _data['draft'];
  bool? get completed => _data['completed'];
  int elapsed(int now) {
    final start = _data['start'] as int?;
    return (_data['elapsed'] as int) +
        (start == null || now < start ? 0 : now - start);
  }

  FocusRun pause(int now) =>
      FocusRun._({..._data, 'elapsed': elapsed(now), 'start': null});
  FocusRun resume(int now) => running
      ? this
      : FocusRun._({..._data, 'start': now, 'draft': null, 'completed': null});
  FocusRun edit(String? text, bool done) =>
      FocusRun._({..._data, 'draft': text, 'completed': done});
  String display(int now) {
    final secs = elapsed(now) ~/ 1000;
    final v = mode == 0 ? secs : (target * 60 - secs).abs();
    return '${(v ~/ 60).toString().padLeft(2, '0')}:${(v % 60).toString().padLeft(2, '0')}';
  }
}
