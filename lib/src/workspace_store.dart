import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win32;

const absentRevision = 'absent';

String contentHash(List<int> bytes) => sha256.convert(bytes).toString();
String jsonHash(Object? value) => contentHash(utf8.encode(jsonEncode(value)));

class RevisionConflict implements Exception {
  const RevisionConflict(this.expected, this.actual);
  final String expected;
  final String actual;

  @override
  String toString() => '磁盘上的课程已变更。请比较差异并重新加载，当前修改尚未覆盖磁盘。';
}

class StoredMetadata {
  const StoredMetadata(this.revision, this.fields);
  final String revision;
  final Map<String, dynamic>? fields;
}

/// The same path is used by the desktop and the standalone Dart MCP process.
/// Lock a separate file: replacing the JSON would otherwise invalidate its lock.
class WorkspaceStore {
  WorkspaceStore({Future<void> Function(File, File)? replace})
    : _replace = replace ?? _replaceFile;

  final Future<void> Function(File, File) _replace;
  static final _writers = <String, Future<void>>{};
  static const _encoder = JsonEncoder.withIndent('  ');

  Future<StoredMetadata> read(File file) async {
    final bytes = await _bytes(file);
    if (bytes == null) return const StoredMetadata(absentRevision, null);
    return StoredMetadata(
      contentHash(bytes),
      decodeMetadata(utf8.decode(bytes)),
    );
  }

  static Map<String, dynamic> decodeMetadata(String raw) {
    // The JSON decoder accepts overflowing exponents (e.g. 1e999) as infinity.
    // Even an unknown extension containing one cannot be written back losslessly.
    Object? decode(String text) => jsonDecode(
      text,
      reviver: (key, value) {
        if (value is num && !value.isFinite) {
          throw FormatException('数值超出支持范围：$key');
        }
        return value;
      },
    );
    Object? decoded;
    try {
      decoded = decode(raw);
    } on FormatException {
      // Match strings first: a comma in a note like "x,]" is not JSON syntax.
      final tokens = RegExp(r'"(?:\\.|[^"\\])*"|,(?=\s*[}\]])');
      decoded = decode(
        raw.replaceAllMapped(tokens, (m) => m[0] == ',' ? '' : m[0]!),
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('课程 metadata 必须是 JSON 对象');
    }
    final timeline = decoded['timeline'];
    if (timeline != null && timeline is! Map) {
      throw const FormatException('timeline 格式错误');
    }
    for (final map in [decoded, if (timeline is Map) timeline]) {
      final version = map['schemaVersion'];
      if (version != null) {
        final parsed = num.tryParse('$version');
        if (parsed != 1 && parsed != 2 && parsed != 3) {
          throw FormatException('不支持的课程版本 $version');
        }
      }
      for (final key in [
        if (identical(map, timeline)) 'tracks',
        'clips',
        'annotations',
        'aiRequests',
      ]) {
        final items = map[key];
        if (items != null &&
            (items is! List || items.any((item) => item is! Map))) {
          throw FormatException('$key 格式错误');
        }
      }
    }
    return decoded;
  }

  Future<List<int>?> _bytes(File file) async {
    try {
      return await file.readAsBytes();
    } on PathNotFoundException {
      return null;
    }
  }

  Future<String> revision(File file) async {
    final bytes = await _bytes(file);
    return bytes == null ? absentRevision : contentHash(bytes);
  }

  Future<T> locked<T>(File metadata, Future<T> Function() action) async {
    final path = p.canonicalize(metadata.path);
    final previous = _writers[path];
    final done = Completer<void>();
    _writers[path] = done.future;
    try {
      // POSIX advisory locks alone don't serialize writers in one process.
      if (previous != null) await previous;
      final lock = File(
        p.join(
          metadata.parent.parent.path,
          '.locks',
          '${p.basename(metadata.path)}.lock',
        ),
      );
      await lock.parent.create(recursive: true);
      final handle = await lock.open(mode: FileMode.append);
      try {
        await handle.lock(FileLock.blockingExclusive);
        return await action();
      } finally {
        await handle.close();
      }
    } finally {
      done.complete();
      if (identical(_writers[path], done.future)) {
        final _ = _writers.remove(path);
      }
    }
  }

  Future<String> commit(
    File file,
    String expected,
    Map<String, dynamic> payload,
  ) {
    final bytes = utf8.encode('${_encoder.convert(payload)}\n');
    return locked(file, () async {
      final prior = await _bytes(file);
      final actual = prior == null ? absentRevision : contentHash(prior);
      if (actual != expected) throw RevisionConflict(expected, actual);
      if (prior != null) {
        final history = _historyDirectory(file);
        final name =
            '${DateTime.now().toUtc().microsecondsSinceEpoch}-$actual.json';
        await _write(File(p.join(history.path, name)), prior);
      }
      await _write(file, bytes);
      // Housekeeping must not report a failed commit after the swap succeeded.
      if (prior != null) {
        try {
          for (final version in (await versions(file)).skip(10)) {
            await version.delete();
          }
        } on FileSystemException {
          // Retry pruning on the next save, e.g. if a backup is open on Windows.
        }
      }
      return contentHash(bytes);
    });
  }

  Directory _historyDirectory(File file) => Directory(
    p.join(
      file.parent.parent.path,
      'history',
      p.basenameWithoutExtension(file.path),
    ),
  );

  Future<List<File>> versions(File file) async {
    final dir = _historyDirectory(file);
    if (!await dir.exists()) return [];
    final files = <File>[];
    final pattern = RegExp(r'^\d+-[a-f0-9]{64}\.json$');
    await for (final item in dir.list(followLinks: false)) {
      if (item is File && pattern.hasMatch(p.basename(item.path))) {
        files.add(item);
      }
    }
    return files..sort((a, b) => b.path.compareTo(a.path));
  }

  Future<String> writeJson(File file, Map<String, dynamic> payload) async {
    final bytes = utf8.encode('${_encoder.convert(payload)}\n');
    await _write(file, bytes);
    return contentHash(bytes);
  }

  Future<void> _write(File file, List<int> bytes) async {
    await file.parent.create(recursive: true);
    final suffix =
        '$pid-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 31)}';
    final temp = File('${file.path}.$suffix.tmp');
    await temp.create(exclusive: true);
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await _replace(temp, file);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  static Future<void> _replaceFile(File temp, File target) async {
    if (!Platform.isWindows) {
      await temp.rename(target.path);
      return;
    }
    await using((arena) async {
      final from = temp.absolute.path.toNativeUtf16(allocator: arena);
      final to = target.absolute.path.toNativeUtf16(allocator: arena);
      // Resolve the lazy FFI binding before MoveFileEx sets the thread error.
      win32.GetLastError();
      for (var attempt = 0; ; attempt++) {
        final ok = win32.MoveFileEx(
          from,
          to,
          win32.MOVEFILE_REPLACE_EXISTING | win32.MOVEFILE_WRITE_THROUGH,
        );
        if (ok != 0) return;
        final error = win32.GetLastError();
        // Readers can briefly deny replacement. Even if the FFI call lost the
        // error code (0), retry only the swap of this already-flushed file.
        if (attempt >= 4 ||
            !const {
              0,
              win32.ERROR_ACCESS_DENIED,
              win32.ERROR_SHARING_VIOLATION,
              win32.ERROR_LOCK_VIOLATION,
            }.contains(error)) {
          throw FileSystemException(
            '不能替换文件，原件已保留',
            target.path,
            OSError('MoveFileEx', error),
          );
        }
        await Future<void>.delayed(Duration(milliseconds: 10 << attempt));
      }
    });
  }
}
