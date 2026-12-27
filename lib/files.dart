import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'backup.dart';
import 'store.dart';

const bridge = MethodChannel('xu/backup');
Future<Workspace?> pick() async {
  final bytes = await pickJson();
  return bytes == null ? null : compute(Workspace.decode, bytes);
}

Future<Uint8List?> pickJson() async {
  Uint8List? bytes;
  if (Platform.isWindows) {
    final path = await bridge.invokeMethod<String>('open');
    if (path == null) return null;
    final file = File(path);
    if (await file.length() > 96000000) {
      throw const FormatException('备份超过 96 MB。');
    }
    bytes = await file.readAsBytes();
  } else {
    bytes = await bridge.invokeMethod<Uint8List>('open');
  }
  return bytes;
}

Future<bool> exportFile(Workspace data) async {
  return saveBytes(utf8.encode(jsonEncode(data.raw)), 'save');
}

Future<bool> saveBytes(Uint8List bytes, String op) async {
  final suffix = op == 'saveMd' ? '.md' : '.json';
  if (Platform.isWindows) {
    final path = await bridge.invokeMethod<String>(op);
    if (path == null) return false;
    if (!path.toLowerCase().endsWith(suffix)) {
      throw FormatException('请保存为 $suffix 文件。');
    }
    await File(path).writeAsBytes(bytes, flush: true);
    return true;
  }
  return await bridge.invokeMethod<bool>(op, bytes) ?? false;
}

typedef Note = ({List<String> parts, String body});
typedef Check = ({String name, bool done, int level});
Iterable<Check> checklist(String text) sync* {
  String fence = '';
  bool front = false;
  final code = RegExp(r'^\s*(~{3,}|[\x60]{3,})');
  final check = RegExp(r'^(\s*)(?:[-*+]|\d+[.)])\s+\[([ xX])\]\s+(.+)$');
  for (final (i, line) in const LineSplitter().convert(text).indexed) {
    if (i == 0 && line.trim() == '---') {
      front = true;
      continue;
    }
    if (front) {
      if (line.trim() == '---') front = false;
      continue;
    }
    final tag = code.firstMatch(line)?[1];
    if (fence.isNotEmpty) {
      if (tag != null && tag.startsWith(fence)) fence = '';
      continue;
    }
    if (tag != null) {
      fence = tag;
      continue;
    }
    final m = check.firstMatch(line);
    if (m != null && m[3]!.trim().isNotEmpty) {
      yield (
        name: m[3]!.trim(),
        done: m[2] != ' ',
        level: m[1]!.replaceAll('\t', '    ').length,
      );
    }
  }
}

const limit = 5242880;
final extension = RegExp(r'\.(md|markdown)$', caseSensitive: false);
Future<List<Note>> readNotes(List<String> paths, bool tree) async {
  final result = <Note>[];
  var total = 0;
  Future<void> scan(String path, List<String> parts) async {
    if (parts.last.startsWith('.')) return;
    final type = await FileSystemEntity.type(path, followLinks: false);
    if (type == FileSystemEntityType.directory && tree) {
      if (parts.length > 48) throw const FormatException('目录过深，请选择子目录。');
      await for (final child in Directory(path).list(followLinks: false)) {
        await scan(child.path, [
          ...parts,
          child.path.split(Platform.pathSeparator).last,
        ]);
      }
    } else if (type == FileSystemEntityType.file &&
        extension.hasMatch(parts.last)) {
      final file = File(path);
      total += await file.length();
      if (total > limit || result.length >= 500) {
        throw const FormatException('请分批导入，每批至多 500 个文件、5 MB。');
      }
      result.add((parts: parts, body: utf8.decode(await file.readAsBytes())));
    }
  }

  for (final p in paths) {
    await scan(p, [p.split(Platform.pathSeparator).last]);
  }
  return result;
}

Future<List<Note>?> pickNotes(bool tree) async {
  final action = tree ? 'folder' : 'markdown';
  List<Note> result;
  if (Platform.isWindows) {
    final files = <String>[];
    if (tree) {
      final dir = await bridge.invokeMethod<String>(action);
      if (dir == null) return null;
      files.add(dir);
    } else {
      final choice = await bridge.invokeListMethod<String>(action);
      if (choice == null) return null;
      if (choice.length == 1) {
        files.add(choice.first);
      } else {
        files.addAll(choice.skip(1).map((name) => '${choice.first}\\$name'));
      }
    }
    result = await readNotes(files, tree);
  } else {
    final raw = await bridge.invokeListMethod<dynamic>(action);
    if (raw == null) return null;
    result = [
      for (final file in raw)
        (
          parts: List<String>.from(file['parts'] as List),
          body: utf8.decode(file['bytes'] as Uint8List),
        ),
    ];
  }
  if (result.isEmpty) throw const FormatException('没有找到 .md 或 .markdown 文件。');
  result.sort((a, b) => a.parts.join('/').compareTo(b.parts.join('/')));
  return result;
}

int importNotes(Draft d, List<Note> notes, int parent, bool extract) {
  final names = <int, Set<String>>{}, folders = <String, int>{};
  for (final n in d.nodes) {
    (names[n['parent']] ??= {}).add(n['name']);
  }
  int count = 0;
  int make(
    int p,
    String title, {
    bool folder = false,
    String body = '',
    bool done = false,
  }) {
    if (++count > 3500) {
      throw const FormatException('本批条目超过 3500 项，请减少文件或关闭待办提取。');
    }
    final used = names[p] ??= {};
    final base = title.trim().isEmpty ? '未命名' : title.trim();
    var name = base, i = 2;
    while (!used.add(name)) {
      name = '$base (${i++})';
    }
    return d.put(item(p, name, folder: folder, body: body, done: done));
  }

  int? first;
  for (final note in notes) {
    var p = parent, key = '';
    for (final dir in note.parts.take(note.parts.length - 1)) {
      key += '/${jsonEncode(dir)}';
      p = folders.putIfAbsent(key, () => make(p, dir, folder: true));
    }
    final task = make(
      p,
      note.parts.last.replaceFirst(extension, ''),
      body: note.body,
    );
    d.at(task)['type'] = 'doc';
    first ??= task;
    if (!extract) continue;
    final stack = <(int, int)>[];
    for (final check in checklist(note.body)) {
      while (stack.isNotEmpty && stack.last.$1 >= check.level) {
        stack.removeLast();
      }
      final id = make(
        stack.isEmpty ? 0 : stack.last.$2,
        check.name,
        done: check.done,
      );
      d.at(id)["link"] = task;
      stack.add((check.level, id));
    }
  }
  return first!;
}
