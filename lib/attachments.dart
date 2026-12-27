part of 'main.dart';

extension _FileCards on _ViewerState {
  Widget attachments(TaskNode n) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (!locked && n.doc)
        TextButton.icon(
          onPressed: busy ? null : () => addFile(n),
          icon: const Icon(Icons.attach_file, size: 17),
          label: const Text('添加附件'),
        ),
      for (final f in n.files)
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: f['name'].toLowerCase().endsWith('.pdf')
              ? const Icon(Icons.picture_as_pdf_outlined, color: blue)
              : Image.memory(
                  base64Decode(f['bytes']),
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                  cacheWidth: 96,
                  errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
                ),
          title: Text(f['name'], maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(
            '${(f["bytes"].length * 3 / 4096).ceil()} KB · ${f["name"].toLowerCase().endsWith(".pdf") ? "另存 PDF" : "查看大图"}',
            style: small,
          ),
          onTap: () => previewFile(f),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                onPressed: busy ? null : () => saveFile(f),
                tooltip: '另存附件',
                icon: const Icon(Icons.download_outlined),
              ),
              if (!locked)
                IconButton(
                  tooltip: '移除附件',
                  icon: const Icon(Icons.close),
                  onPressed: busy
                      ? null
                      : () async {
                          if (!await confirm(
                                context,
                                '移除附件？',
                                '仅从此条目移除「${f["name"]}」。已导出的副本和历史版本会保留。',
                                '移除',
                              ) ||
                              !mounted) {
                            return;
                          }
                          final err = change(
                            (d) {
                              (d.at(n.id)['attachments'] as List).removeWhere(
                                (e) =>
                                    e['bytes'] == f['bytes'] &&
                                    e['name'] == f['name'],
                              );
                              return n.id;
                            },
                            focus: false,
                            reason: '移除附件前',
                          );
                          if (err != null) notify(err);
                        },
                ),
            ],
          ),
        ),
    ],
  );
  Future<void> addFile(TaskNode n) async {
    if (locked || busy) return;
    refresh(() => busy = true);
    try {
      String name;
      Uint8List bytes;
      if (Platform.isWindows) {
        final path = await bridge.invokeMethod<String>('attachment');
        if (path == null) return;
        final f = File(path);
        if (await f.length() > 2097152) {
          throw const FormatException('附件最大 2 MB。');
        }
        name = f.uri.pathSegments.last;
        bytes = await f.readAsBytes();
      } else {
        final f = await bridge.invokeMapMethod<String, dynamic>('attachment');
        if (f == null) return;
        name = f['name'];
        bytes = f['bytes'];
      }
      if (!validFileName(name) || !validPayload(name, bytes)) {
        throw const FormatException('请选择 2 MB 内的 JPG、PNG 或 PDF，文件名不要含特殊符号。');
      }
      if (!mounted ||
          !await confirm(
            context,
            '添加附件？',
            '将「$name」复制到《序》。附件会随备份、任务包和已启用的坚果云同步传输。原文件保留。',
            '添加',
          ) ||
          !mounted) {
        return;
      }
      final err = change(
        (d) {
          final list = d.at(n.id)['attachments'] ??= <dynamic>[];
          if (list.any((f) => f['name'] == name)) {
            throw const FormatException('已有同名附件，请更名或先移除旧附件。');
          }
          list.add({'name': name, 'bytes': base64Encode(bytes)});
          return n.id;
        },
        focus: false,
        reason: '添加附件前',
      );
      if (err != null) notify(err);
    } on FormatException catch (e) {
      notify(e.message);
    } catch (_) {
      notify('读取失败，请选用本机可访问的 JPG、PNG 或 PDF，单个不超过 2 MB。');
    } finally {
      if (mounted) refresh(() => busy = false);
    }
  }

  Future<void> saveFile(Map f) async {
    final String name = f['name'];
    final bytes = base64Decode(f['bytes']);
    try {
      if (Platform.isWindows) {
        final path = await bridge.invokeMethod<String>('saveAttachment', name);
        if (path == null) return;
        if (path.split('.').last.toLowerCase() !=
            name.split('.').last.toLowerCase()) {
          notify('请保留原文件扩展名。');
          return;
        }
        await File(path).writeAsBytes(bytes, flush: true);
      } else if (await bridge.invokeMethod<bool>('saveAttachment', {
            'name': name,
            'bytes': bytes,
          }) !=
          true) {
        return;
      }
      notify('已另存附件');
    } catch (_) {
      notify('保存失败，请核对文件位置。');
    }
  }

  void previewFile(Map f) {
    if (f['name'].toLowerCase().endsWith('.pdf')) {
      saveFile(f);
      return;
    }
    final bytes = base64Decode(f['bytes']);
    showDialog<void>(
      context: context,
      builder: (c) => Dialog.fullscreen(
        child: Scaffold(
          appBar: AppBar(title: Text(f['name'])),
          body: Center(
            child: InteractiveViewer(
              maxScale: 6,
              child: Image.memory(
                bytes,
                cacheWidth: 1800,
                errorBuilder: (_, _, _) => const Text('图片无法显示'),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
