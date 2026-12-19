part of 'render_tasks.dart';

class _RenderFiles {
  _RenderFiles(String rootPath) : root = p.normalize(p.absolute(rootPath));

  final String root;
  late final previews = p.join(root, 'video-studio', 'previews');
  late final _tasks = p.join(root, 'video-studio', 'render-tasks');
  static final _safeId = RegExp(r'^[a-zA-Z0-9_-]+$');
  static final _invalidName = RegExp(
    r'[<>:"|?*\x00-\x1f]|[. ]$|^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)',
    caseSensitive: false,
  );

  // Check each component *before* creating descendants. A workspace may
  // contain links/junctions leading outside the selected directory.
  bool _directory(String path, {required bool create}) {
    final workspace = Directory(root);
    if (!workspace.existsSync()) {
      if (!create) return false;
      workspace.createSync(recursive: true);
    }
    var expected = workspace.resolveSymbolicLinksSync();
    var current = root;
    for (final part in p.split(p.relative(path, from: root))) {
      current = p.join(current, part);
      expected = p.join(expected, part);
      final directory = Directory(current);
      final type = FileSystemEntity.typeSync(current, followLinks: false);
      if (type == FileSystemEntityType.notFound) {
        if (!create) return false;
        directory.createSync();
      } else if (type != FileSystemEntityType.directory) {
        throw ArgumentError('Unsafe preview directory: $current');
      }
      if (!p.equals(directory.resolveSymbolicLinksSync(), expected)) {
        throw ArgumentError(
          'Preview directory resolves outside the workspace: $current',
        );
      }
    }
    return true;
  }

  String prepareOutput(String id, String? requested) {
    final value = requested == null || requested.trim().isEmpty
        ? p.join(previews, '$id.mp4')
        : _nativePath(requested);
    final output = p.normalize(p.join(root, value));
    if (p.split(value).contains('..') ||
        !p.isWithin(previews, output) ||
        p.extension(output).toLowerCase() != '.mp4' ||
        p
            .split(p.relative(output, from: previews))
            .any(_invalidName.hasMatch)) {
      throw ArgumentError(
        'output_path must be an MP4 inside video-studio/previews.',
      );
    }
    _directory(p.dirname(output), create: true);
    if (FileSystemEntity.typeSync(output, followLinks: false) !=
        FileSystemEntityType.notFound) {
      throw ArgumentError('Preview output already exists: $output');
    }
    _directory(_tasks, create: true);
    return output;
  }

  void publish(File encoded, String output) {
    if (!encoded.existsSync() || encoded.lengthSync() == 0) {
      throw StateError('ffmpeg produced no preview file.');
    }
    _directory(p.dirname(output), create: true);
    // A second render (or an external writer) could have taken the name
    // during encoding. Reserve it exclusively, then replace only our own
    // empty reservation, on the same volume and without an async gap.
    final target = File(output);
    try {
      target.createSync(exclusive: true);
    } on FileSystemException {
      if (target.existsSync()) {
        throw StateError('Preview output already exists: $output');
      }
      rethrow;
    }
    try {
      encoded.renameSync(output);
    } catch (_) {
      target.deleteSync();
      rethrow;
    }
  }

  File _record(String id) => File(p.join(_tasks, '$id.json'));
  File _owner(String id) => File(p.join(_tasks, '$id.owner'));
  File cancelRequest(String id) => File(p.join(_tasks, '$id.cancel'));

  Stream<String> ids() async* {
    if (!_directory(_tasks, create: false)) return;
    await for (final file in Directory(_tasks).list(followLinks: false)) {
      if (file is File && p.extension(file.path) == '.json') {
        yield p.basenameWithoutExtension(file.path);
      }
    }
  }

  Future<void> save(PreviewRenderTask task) async {
    final record = _record(task.id);
    final temporary = await File('${record.path}.${_nonce()}.tmp')
        .create(exclusive: true);
    try {
      await temporary.writeAsString(
        '${jsonEncode(task.toJson())}\n',
        flush: true,
      );
      await temporary.rename(record.path);
    } finally {
      await _removeIfPresent(temporary);
    }
  }

  // The OS drops the lock on owner exit, including abnormal termination.
  // Unlike the FFmpeg PID, this covers queueing and media inspection too.
  Future<RandomAccessFile?> tryClaim(String id) async {
    final file = _owner(id);
    if (await FileSystemEntity.isLink(file.path)) {
      throw StateError('Invalid render owner file.');
    }
    final handle = await file.open(mode: FileMode.append);
    try {
      return await handle.lock(FileLock.exclusive);
    } on FileSystemException {
      await handle.close();
      return null;
    }
  }

  Future<void> release(String id, RandomAccessFile owner) async {
    await owner.close();
    await _removeIfPresent(_owner(id));
    await _removeIfPresent(cancelRequest(id));
  }

  Future<PreviewRenderTask?> _read(String id) async {
    final file = _record(id);
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      return null;
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final task = PreviewRenderTask.fromJson(decoded);
      return task.id == id && task.lesson.isNotEmpty ? task : null;
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _clearAbandonedScripts(String id, RandomAccessFile owner) async {
    // Treat the lease contents as untrusted. Only remove generated filter inputs
    // in this job's own scratch folder, never an encoder output or a link.
    try {
      final length = await owner.length();
      if (length == 0 || length > 255) return;
      await owner.setPosition(0);
      final name = utf8.decode(await owner.read(length));
      final prefix = '.$id-';
      if (!name.startsWith(prefix) ||
          !_safeId.hasMatch(name.substring(prefix.length))) {
        return;
      }
      final dir = Directory(p.join(previews, name));
      if (!_directory(dir.path, create: false)) return;
      final files = await dir.list(followLinks: false).toList();
      final script = RegExp(r'^(graph\.txt|text-\d+\.txt)$');
      if (files.any(
        (file) => file is! File || !script.hasMatch(p.basename(file.path)),
      )) {
        return;
      }
      for (final file in files) {
        await file.delete();
      }
      await dir.delete();
    } on FileSystemException {
      // A locked file is not a reason to lose the terminal task status.
    } on FormatException {
      // Not a lease produced by this version of the renderer.
    } on ArgumentError {
      // An unsafe directory must be left untouched.
    }
  }

  Future<PreviewRenderTask?> load(String id) async {
    if (!_safeId.hasMatch(id) || !_directory(_tasks, create: false)) {
      return null;
    }
    final task = await _read(id);
    if (task == null || !task._active) return task;
    // POSIX locks are per process; opening and closing a second handle in
    // the owner process would drop the original lock.
    if (!Platform.isWindows &&
        task.ownerPid == pid &&
        await _owner(id).exists()) {
      return task;
    }
    final owner = await tryClaim(id);
    if (owner == null) return task;
    try {
      // Finishing and releasing the lease can race our first read.
      final latest = await _read(id);
      if (latest == null || !latest._active) return latest;
      latest.status = 'failed';
      latest.error = latest.ownerPid == null
          ? 'MCP server restarted before this render completed.'
          : 'Render owner stopped before this render completed.';
      latest.completedAt = _now();
      if (latest.ownerPid != null && latest.processId == null) {
        await _clearAbandonedScripts(id, owner);
      }
      latest.processId = null;
      await save(latest);
      return latest;
    } finally {
      await release(id, owner);
    }
  }
}

Future<void> _removeIfPresent(FileSystemEntity entity) async {
  try {
    if (await entity.exists()) {
      await entity.delete(recursive: entity is Directory);
    }
  } on FileSystemException {
    // Cleanup must not turn a published preview into a failed task.
  }
}

String _nativePath(String value) => value
    .replaceAll('\\', Platform.pathSeparator)
    .replaceAll('/', Platform.pathSeparator);
