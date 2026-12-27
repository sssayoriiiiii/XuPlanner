import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show listEquals;

import 'backup.dart';
import 'dav.dart';
import 'exchange.dart';
import 'store.dart';

const _manifest = '$root/manifest.json';
const _broken = CloudError('云端版本缺失或数据损坏，已停止写入。请核对坚果云目录。');
const _changed = CloudError('内容已变化，将重新核对。', stop: false);
final _valid = RegExp(r'^[0-9a-f]{32}$');
const _keys = [
  'cloudId',
  'cloudPause',
  'cloudReview',
  'cloudDirty',
  'cloudTip',
  'cloudLast',
  'cloudIssue',
  'cloudLog',
  'cloudAuth',
  'cloudRetry',
  'cloudProbed',
  'cloudGen',
];

class _Limit implements Sink<List<int>> {
  final data = BytesBuilder();
  @override
  void add(List<int> value) {
    if (data.length + value.length > 96000000) throw _broken;
    data.add(value);
  }

  @override
  void close() {}
}

// Immutable compressed full versions. The previous token links consecutive
// publications. Each snapshot includes deletions relative to our pinned base.
class Version {
  final Parcel p;
  final Uint8List bytes;
  Version(this.p, this.bytes);
  int get n => p.serial;
  static Version create(String id, Parcel p) {
    final data = gzip.encode(p.bytes());
    final hash = sha256.convert(data);
    final bytes = Uint8List.fromList([...ascii.encode('XU1$id$hash'), ...data]);
    if (bytes.length > maxFile) throw const CloudError('压缩后超过 32 MB，请精简空间后重试。');
    return Version(p, bytes);
  }

  static Version parse(String id, int n, Uint8List? bytes) {
    try {
      if (bytes == null || bytes.length < 100 || bytes.length > maxFile) {
        throw _broken;
      }
      final data = Uint8List.sublistView(bytes, 99);
      if (ascii.decode(bytes.sublist(0, 99)) !=
          'XU1$id${sha256.convert(data)}') {
        throw _broken;
      }
      final buffer = _Limit();
      final sink = gzip.decoder.startChunkedConversion(buffer);
      sink.add(data);
      sink.close();
      final p = Parcel.parse(buffer.data.takeBytes());
      if (p.serial != n || p.parents.length != (n == 1 ? 0 : 1)) throw _broken;
      return Version(p, bytes);
    } catch (_) {
      throw _broken;
    }
  }
}

extension CloudLocal on LocalStore {
  void cloudTransaction(void Function() f) {
    db.execute('BEGIN IMMEDIATE');
    try {
      if (db
              .select('SELECT COALESCE(MAX(rev),0) AS r FROM history')
              .first['r'] !=
          revision) {
        throw const CloudError('另一窗口已编辑，重开应用后再同步。');
      }
      f();
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  Uint8List? blob(String key) =>
      db.select('SELECT v FROM preferences WHERE k=?', [key]).firstOrNull?['v']
          as Uint8List?;
  void putBlob(String key, Uint8List? data) {
    if (data == null) {
      write(key, null);
      return;
    }
    db.execute('INSERT OR REPLACE INTO preferences VALUES(?,?)', [key, data]);
  }

  void unbind() {
    cloudTransaction(() {
      write('agentGrant', null);
      for (final key in [..._keys, 'cloudBase', 'cloudPending']) {
        write(key, null);
      }
    });
  }

  void cloudLog(String text) {
    final prior = read('cloudLog')?.split('\n') ?? [];
    write('cloudLog', ['${stampNow()}   $text', ...prior.take(14)].join('\n'));
  }
}

class CloudSync {
  final LocalStore s;
  final Remote remote;
  final String platform;
  final bool Function() safe;
  final Future<bool> Function(ExchangePlan plan)? review;
  final void Function(Workspace) applied;
  final String? protectedAuth;
  CloudSync(
    this.s,
    this.remote,
    this.platform, {
    required this.safe,
    required this.applied,
    this.protectedAuth,
    this.review,
  });
  late int rev;
  late String? generation;
  late String? tip;
  late String id;
  late Workspace local;
  bool get restoring => s.read('cloudReview') != null;
  void guard() {
    if (!safe() ||
        s.revision != rev ||
        s.read('cloudGen') != generation ||
        s.read('cloudTip') != tip ||
        s.activeRun != null) {
      throw _changed;
    }
  }

  void atomic(void Function() f) {
    s.cloudTransaction(() {
      guard();
      f();
    });
  }

  Future<String?> lookup() async {
    final raw = await remote.read(_manifest);
    if (raw == null) return null;
    try {
      final m = jsonDecode(utf8.decode(raw));
      if (m['format'] != 1 || !_valid.hasMatch(m['id'])) throw _broken;
      return m['id'] as String;
    } catch (_) {
      throw _broken;
    }
  }

  String get dir => '$root/$id';
  String block(int n) => '$dir/b${(n - 1) ~/ 256}';
  String path(int n) => '${block(n)}/$n.xu';
  Future<Version> fetch(int n) async =>
      Version.parse(id, n, await remote.read(path(n)));
  // Only compare complete snapshots. Check contiguous names and never
  // interpret a missing cloud directory as a request to clear local data.
  Future<int> latest() async {
    final groups = await remote.list(dir);
    if (groups.isEmpty || groups.length > 700) throw _broken;
    for (var i = 0; i < groups.length; i++) {
      if (!groups.contains('b$i')) throw _broken;
    }
    var offset = (groups.length - 1) * 256;
    var files = await remote.list('$dir/b${groups.length - 1}');
    if (files.isEmpty && offset > 0) {
      offset -= 256;
      files = await remote.list(block(offset + 1));
      if (files.length != 256) throw _broken;
    }
    if (files.isEmpty || files.length > 256) throw _broken;
    for (var i = 1; i <= files.length; i++) {
      if (!files.contains('${offset + i}.xu')) throw _broken;
    }
    return offset + files.length;
  }

  Version make(Version? prev) {
    final n = (prev?.n ?? 0) + 1;
    return Version.create(
      id,
      Parcel(cloudToken(), s.deviceId, platform, stampNow(), n, [
        if (prev != null) prev.p.token,
      ], cloudSpace(local, s.deviceId)),
    );
  }

  Future<Version> publish(Version v) async {
    if ((v.n - 1) % 256 == 0) await remote.mkdir(block(v.n));
    guard();
    final ok = await remote.publish(path(v.n), v.bytes);
    final winner = await fetch(v.n);
    if (!listEquals(winner.bytes, v.bytes) &&
        (ok || winner.p.token == v.p.token)) {
      throw _broken;
    }
    return winner;
  }

  bool differs(Workspace w, Version head) {
    final p = ExchangePlan(cloudSpace(w, s.deviceId), head.p, head.p.data, rev);
    return p.kept > 0 || p.changes.isNotEmpty;
  }

  void remember(Version v, bool dirty) {
    if (protectedAuth != null) s.write('cloudAuth', protectedAuth);
    s.putBlob('cloudBase', v.bytes);
    s.putBlob('cloudPending', null);
    s.write('cloudTip', '${v.n}');
    s.write('cloudDirty', dirty ? '1' : null);
    s.write('cloudReview', null);
    s.write('cloudPause', null);
    s.write('cloudIssue', null);
    if (s.read('cloudId') != id) s.write('agentGrant', null);
    s.write('cloudId', id);
    s.write('cloudGen', cloudToken());
  }

  void reload() {
    rev = s.revision;
    tip = s.read('cloudTip');
    generation = s.read('cloudGen');
  }

  Future<void> run(
    Workspace w, {
    bool create = false,
    bool join = false,
  }) async {
    reload();
    local = w;
    if (s.activeRun != null) {
      throw const CloudError('专注结束并保存后再同步。', stop: false);
    }
    final bound = s.read('cloudId');
    if ((bound == null) != (create || join)) throw _changed;
    if (bound != null && !_valid.hasMatch(bound)) throw _broken;
    final found = await lookup();
    guard();
    if (create) {
      if (found != null) throw const CloudError('云端已有空间，请加入已有空间。');
      if (!local.hasContent) {
        throw const CloudError('本机为空，请先添加内容，或加入另一台设备创建的空间。');
      }
      s.manualPoint();
      id = cloudToken();
      final first = make(null);
      await remote.mkdir(root);
      await remote.mkdir(dir);
      if ((await publish(first)).p.token != first.p.token) throw _broken;
      guard();
      await remote.publish(
        _manifest,
        utf8.encode(jsonEncode({'format': 1, 'id': id})),
      );
      if (await lookup() != id) throw const CloudError('另一台设备已创建空间，请重新验证并加入。');
      atomic(() => remember(first, false));
      return;
    }
    if (found == null || bound != null && found != bound) {
      throw const CloudError('云端空间消失或身份改变。请检查账号与目录，本机数据已保留。');
    }
    id = found;
    Version? base;
    if (bound != null) {
      base = Version.parse(id, int.parse(tip!), s.blob('cloudBase'));
    }
    for (var attempt = 0; attempt < 4; attempt++) {
      final n = await latest();
      guard();
      if (base != null && n < base.n) throw _broken;
      final staged = s.blob('cloudPending');
      if (base != null && staged != null && !restoring) {
        final pending = Version.parse(id, base.n + 1, staged);
        if (pending.p.parents.single != base.p.token) throw _broken;
        if (n == base.n) {
          if (!listEquals((await fetch(n)).bytes, base.bytes)) throw _broken;
          guard();
        }
        final winner = n > base.n
            ? await fetch(pending.n)
            : await publish(pending);
        guard();
        if (winner.p.parents.single != base.p.token) throw _broken;
        if (winner.p.token == pending.p.token) {
          if (!listEquals(winner.bytes, pending.bytes)) throw _broken;
          final dirty = differs(local, winner);
          atomic(() => remember(winner, dirty));
          reload();
          base = winner;
          if (!dirty && n <= winner.n) return;
          continue;
        }
        atomic(() => s.putBlob('cloudPending', null));
      }
      if (base == null || n > base.n || restoring) {
        final head = await fetch(n);
        if (base != null) {
          if (n == base.n && !listEquals(head.bytes, base.bytes)) throw _broken;
          if (n == base.n + 1 && head.p.parents.single != base.p.token) {
            throw _broken;
          }
          if (n > base.n + 1 &&
              !listEquals((await fetch(base.n)).bytes, base.bytes)) {
            throw _broken;
          }
        }
        guard();
        final plan = ExchangePlan(
          cloudSpace(local, s.deviceId, local: true),
          head.p,
          restoring ? null : base?.p.data,
          rev,
        );
        var manual = base == null || restoring || !plan.ready;
        if (!manual) {
          try {
            plan.result();
          } on FormatException {
            manual = true;
          }
        }
        if (manual) {
          if (review == null || !await review!(plan)) {
            throw const CloudError('有待核对的变更，打开「云同步」处理。');
          }
          guard();
          if (await lookup() != id || await latest() != n) throw _changed;
        }
        guard();
        final next = plan.result();
        final dirty = differs(next, head);
        if (manual || plan.changes.isNotEmpty) {
          if (manual && s.revision > 0) s.manualPoint();
          local = s.commit(
            next.raw,
            checkpoint: '云同步前',
            receive: () {
              guard();
              if (plan.replace) s.write('space', '${rev + 1}');
              remember(head, dirty);
            },
          );
          applied(local);
        } else {
          atomic(() => remember(head, dirty));
        }
        reload();
        base = head;
        if (!dirty) return;
      }
      guard();
      if (!differs(local, base)) {
        if (s.read('cloudDirty') != null) {
          atomic(() => s.write('cloudDirty', null));
        }
        return;
      }
      if (!listEquals((await fetch(base.n)).bytes, base.bytes) ||
          await lookup() != id) {
        throw _broken;
      }
      final candidate = make(base);
      atomic(() => s.putBlob('cloudPending', candidate.bytes));
      final actual = await publish(candidate);
      if (actual.p.token == candidate.p.token) {
        atomic(() => remember(candidate, false));
        return;
      }
      // A different client won. Reconcile the original staged path next.
    }
    throw const CloudError('另一端正在更新，将稍后重试。', stop: false);
  }
}
