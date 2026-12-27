import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'backup.dart';
import 'store.dart';

DateTime dateOf(int d) => DateTime.utc(2026, 12, 14 + d);
int dayOf(DateTime t) =>
    DateTime.utc(t.year, t.month, t.day).difference(dateOf(0)).inDays;
int get today => dayOf(DateTime.now());
int monday(int d) => d - d % 7;
String weekday(int d) => '周${"一二三四五六日"[d % 7]}';
int? parseClock(String text) {
  final m = RegExp(r'^(\d{1,2}):(\d\d)$')
      .firstMatch(text.trim().replaceAll('：', ':'));
  if (m == null) return null;
  final h = int.parse(m[1]!), n = int.parse(m[2]!);
  return h > 24 || n >= 60 || (h == 24 && n != 0) ? null : h * 60 + n;
}

typedef Period = ({int start, int end});
List<Period> periods(String text) {
  final rows = <Period>[];
  for (final row in text.split(RegExp(r'[\n,，;；]+'))) {
    if (row.trim().isEmpty) continue;
    final bits = row.split(RegExp('[-–—~至]'));
    final start = parseClock(bits.first), end = parseClock(bits.last);
    if (bits.length != 2 ||
        start == null ||
        end == null ||
        end - start < 15 ||
        (rows.isNotEmpty && start < rows.last.end)) {
      throw FormatException('第 ${rows.length + 1} 节格式或顺序有误，请使用 08:00-08:45。');
    }
    rows.add((start: start, end: end));
  }
  if (rows.isEmpty || rows.length > 24) {
    throw const FormatException('作息需要 1 至 24 节。');
  }
  return rows;
}

List<int> weeksOf(String raw) {
  final weeks = <int>{};
  final s = raw
      .replaceAll(RegExp('[第周 ]'), '')
      .replaceAll('（', '(')
      .replaceAll('）', ')');
  for (final part in s.split(RegExp('[,，、]'))) {
    final m = RegExp(r'^(\d+)(?:[-~至—](\d+))?(?:\(([单双])\))?$')
        .firstMatch(part);
    if (m == null) throw FormatException('无法识别周次 $raw');
    final a = int.parse(m[1]!), b = int.parse(m[2] ?? m[1]!);
    if (a < 1 || b > 60 || a > b) {
      throw const FormatException('周次应在 1 至 60 之间。');
    }
    for (var i = a; i <= b; i++) {
      if (m[3] == null || (m[3] == '单') == i.isOdd) weeks.add(i);
    }
  }
  if (weeks.isEmpty) throw const FormatException('没有可用周次。');
  return weeks.toList()..sort();
}

class Lesson {
  final String title, room, teacher, span;
  final int dow, first, last;
  final List<int> weeks;
  Lesson(
    this.title,
    this.dow,
    this.first,
    this.last,
    this.span,
    this.room,
    this.teacher,
  ) : weeks = weeksOf(span) {
    if (first < 1 || last < first || last > 24 || title.isEmpty) {
      throw const FormatException('课程或节次不完整。');
    }
  }
  String get section => first == last ? '第 $first 节' : '第 $first–$last 节';
}

class Sheet {
  final List<Lesson> lessons = [];
  final List<String> notes = [];
  int? year;
  int get count => lessons.fold(0, (n, l) => n + l.weeks.length);
}

// Limited reader for the school's UniGB-UCS2-H text export. No PDF actions are executed.
class _Bounded implements Sink<List<int>> {
  final bytes = BytesBuilder(copy: false);
  final int max;
  _Bounded(this.max);
  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > max) {
      throw const FormatException('课表内容过长。');
    }
    bytes.add(chunk);
  }

  @override
  void close() {}
}

String _literal(String s, int start) {
  final bytes = <int>[];
  const escapes = {110: 10, 114: 13, 116: 9, 98: 8, 102: 12};
  var depth = 1;
  for (int i = start; i < s.length; i++) {
    var b = s.codeUnitAt(i);
    if (b == 92) {
      if (++i >= s.length) break;
      b = s.codeUnitAt(i);
      if (b == 10 || b == 13) {
        if (b == 13 && i + 1 < s.length && s.codeUnitAt(i + 1) == 10) i++;
        continue;
      }
      if (b >= 48 && b <= 55) {
        var v = b - 48;
        for (var j = 0; j < 2 && i + 1 < s.length; j++) {
          final next = s.codeUnitAt(i + 1);
          if (next < 48 || next > 55) break;
          v = v * 8 + next - 48;
          i++;
        }
        b = v & 255;
      } else {
        b = escapes[b] ?? b;
      }
    } else if (b == 40) {
      depth++;
    } else if (b == 41 && --depth == 0) {
      break;
    }
    bytes.add(b);
    if (bytes.length > 8192) throw const FormatException('PDF 文字段异常。');
  }
  if (depth != 0 || bytes.length.isOdd) {
    throw const FormatException('无法读取 PDF 的文字编码。');
  }
  return String.fromCharCodes([
    for (int i = 0; i < bytes.length; i += 2) (bytes[i] << 8) | bytes[i + 1],
  ]).trim();
}

Sheet parsePdf(Uint8List input) {
  const unsupported = FormatException('暂只支持同版式的教务系统文字课表 PDF，不支持扫描件或加密文件。');
  if (input.length > 2097152) throw const FormatException('请选择 2 MB 内的课表 PDF。');
  final pdf = latin1.decode(input);
  if (!pdf.startsWith('%PDF-') ||
      !pdf.contains('/UniGB-UCS2-H') ||
      pdf.contains('/Encrypt')) {
    throw unsupported;
  }
  final page = RegExp(r'/Contents\s+(\d+)\s+0\s+R')
      .allMatches(pdf)
      .map((m) => m[1]!)
      .toList();
  if (page.isEmpty || page.length > 30) throw unsupported;
  final sheet = Sheet();
  final heads = List<double?>.filled(7, null);
  final columns = List.generate(7, (_) => <String>[]);
  var left = 2097152;
  final token = RegExp(
    r'1\s+0\s+0\s+1\s+([\d.]+)\s+[\d.]+\s+Tm\s*(?:(?:/F\d+\s+[\d.]+\s+Tf|[\d.]+\s+(?:Tr|w))\s*)*\(',
  );
  for (final ref in page) {
    final header = RegExp(
      r'(?:^|\n|\r)' + ref + r'\s+0\s+obj\s*<<\s*/Length\s+(\d+)\s*/Filter\s*/FlateDecode\s*>>\s*stream\r?\n',
    ).firstMatch(pdf);
    if (header == null) throw unsupported;
    final end = header.end + int.parse(header[1]!);
    if (end > input.length) throw unsupported;
    final out = _Bounded(left);
    final sink = zlib.decoder.startChunkedConversion(out);
    sink.add(Uint8List.sublistView(input, header.end, end));
    sink.close();
    left -= out.bytes.length;
    final stream = latin1.decode(out.bytes.takeBytes());
    for (final match in token.allMatches(stream)) {
      final x = double.parse(match[1]!);
      final line = _literal(stream, match.end);
      final h = RegExp(r'^星期([一二三四五六日])$').firstMatch(line);
      if (h != null) {
        heads['一二三四五六日'.indexOf(h[1]!)] = x;
        continue;
      }
      final yr = RegExp(r'^(\d{4})-\d{4}学年第1学期').firstMatch(line);
      if (yr != null) sheet.year = int.parse(yr[1]!);
      if (line.startsWith('其他课程')) {
        sheet.notes.addAll(
          line
              .replaceFirst(RegExp(r'^其他课程[：:]?'), '')
              .split(RegExp('[;；]'))
              .where((e) => e.isNotEmpty),
        );
        continue;
      }
      if (heads.contains(null)) continue;
      final step = (heads[6]! - heads[0]!) / 6;
      if (step <= 0) throw unsupported;
      final index = ((x - heads.first!) / step).round();
      if (index >= 0 &&
          index < 7 &&
          x >= heads[0]! - step * .48 &&
          line.isNotEmpty) {
        columns[index].add(line);
      }
    }
  }
  for (final (i, lines) in columns.indexed) {
    for (int j = 0; j < lines.length; j++) {
      if (!RegExp(r'[★●○]$').hasMatch(lines[j])) continue;
      final title = lines[j].substring(0, lines[j].length - 1);
      final detail = lines
          .skip(j + 1)
          .takeWhile((l) => !RegExp(r'[★●○]$').hasMatch(l))
          .join()
          .replaceAll('：', ':');
      final m = RegExp(
        r'^[（(](\d+)(?:-(\d+))?节[）)]([^/]+)/场地:([^/]*)/教师:([^/]*)/',
      ).firstMatch(detail);
      if (m == null) throw FormatException('未能完整识别「$title」，未写入任何内容。');
      sheet.lessons.add(
        Lesson(
          title,
          i,
          int.parse(m[1]!),
          int.parse(m[2] ?? m[1]!),
          m[3]!,
          m[4]!,
          m[5]!,
        ),
      );
    }
  }
  if (sheet.lessons.isEmpty) throw unsupported;
  return sheet;
}

bool overlap(int a, int len, int b, int minutes) =>
    a < b + minutes && b < a + len;

class ImportPlan {
  final List<ObjectMap> additions = [];
  int duplicates = 0;
  final List<String> conflicts = [];
  final int term;
  final List<Period> times;
  ImportPlan(Workspace data, Iterable<Lesson> lessons, this.term, this.times) {
    final occupied = [
      for (final b in data.blocks) (b.day, b.start, b.minutes, b.title, b.kind),
    ];
    for (final l in lessons) {
      if (l.last > times.length) throw FormatException('请先补全第 ${l.last} 节的时间。');
      final start = times[l.first - 1].start,
          len = times[l.last - 1].end - start;
      for (final w in l.weeks) {
        final d = term + (w - 1) * 7 + l.dow;
        if (occupied.any(
          (b) =>
              b.$1 == d &&
              b.$2 == start &&
              b.$3 == len &&
              b.$4 == l.title &&
              b.$5 == 2,
        )) {
          duplicates++;
          continue;
        }
        final hit = occupied.where(
          (b) => b.$1 == d && overlap(start, len, b.$2, b.$3),
        );
        if (hit.isNotEmpty) {
          conflicts.add('${calendarDate(d)}  ${l.title} 与 ${hit.first.$4}');
          continue;
        }
        occupied.add((d, start, len, l.title, 2));
        additions.add({
          'd': d,
          'k': 2,
          't': start,
          'len': len,
          'name': l.title,
          'loc': l.room,
          'teacher': l.teacher,
          'section': l.section,
          'color': l.title.runes.fold(0, (a, b) => a * 31 + b).abs() % 6,
          'week': w,
        });
      }
    }
  }
  void apply(Draft draft, List<String> notes) {
    final map = draft.raw;
    final batch = 'pdf-${map['next']}';
    for (final entry in additions) {
      (map['slots'] as List).add({
        ...entry,
        'id': map['next']++,
        'batch': batch,
      });
    }
    map['term'] = term;
    map['courseNotes'] = {
      ...List<String>.from(map['courseNotes'] ?? []),
      ...notes,
    }.toList();
    saveTimes(map, times);
  }
}

void saveTimes(ObjectMap map, List<Period> times) {
  final templates = map['templates'] as List;
  final rows = [for (final p in times) '${clock(p.start)}-${clock(p.end)}'];
  var index = templates.indexWhere((t) => t['name'] == '课表作息');
  if (index < 0) {
    index = templates.length;
    templates.add({'name': '课表作息', 'rows': rows});
  } else {
    templates[index]['rows'] = rows;
  }
  map['active'] = index;
}
