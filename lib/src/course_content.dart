import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'course_structure.dart';
import 'repository.dart' show StudioLesson;

typedef TranscriptCue = StudioSubtitleCue;
typedef _Source = ({String path, int size, DateTime modified});
typedef _Bindings = Map<(int?, String), List<String>>;

/// A workspace index. A lesson always uses one revision, never a concatenation.
class CourseTranscriptIndex {
  CourseTranscriptIndex(this.rootPath);

  final String rootPath;
  final _parsed =
      <String, ({_Source source, Future<List<StudioSubtitleCue>> cues})>{};
  ({_Source source, Future<_Bindings> bindings})? _index;
  Future<List<_SubtitleFolder>>? _folders;

  Future<List<StudioSubtitleCue>> cuesFor(
    StudioLesson lesson, {
    bool refresh = false,
  }) async {
    if (refresh) {
      _folders = null;
      _index = null;
    }
    final source = await _sourceFor(lesson);
    if (source == null) return const [];
    final cached = _parsed[source.path];
    if (!refresh && cached != null && cached.source == source) {
      return cached.cues;
    }
    final cues = _readCues(source.path);
    _parsed[source.path] = (source: source, cues: cues);
    return cues;
  }

  Future<List<String>> subtitleFilesFor(StudioLesson lesson) async {
    final source = await _sourceFor(lesson);
    return source == null ? const [] : [source.path];
  }

  Future<_Source?> _sourceFor(StudioLesson lesson) async {
    final metadata = lesson.metadataExtras;
    final references = [
      metadata,
      metadata['latestPreview'],
      metadata['alignmentReview'],
    ].whereType<Map>().expand(_references);
    final explicit = await _firstExisting(references.expand(_resolve));
    if (explicit != null) return explicit;

    final bindings = await _bindings();
    final slug = lesson.slug.toLowerCase();
    final indexed = await _firstExisting(
      [
        ...?bindings[(lesson.number, slug)],
        ...?bindings[(lesson.number, '')],
        ...?bindings[(null, slug)],
      ].expand(_resolve),
    );
    if (indexed != null) return indexed;

    // All lessons, including simultaneous requests, share the directory walk.
    final folders = await (_folders ??= _scanFolders());
    return _firstExisting(folders.expand((folder) => folder.pathsFor(lesson)));
  }

  Future<_Source?> _firstExisting(Iterable<String> paths) async {
    final seen = <String>{};
    for (final path in paths) {
      if (!_isSubtitle(path) || !seen.add(path)) continue;
      final source = await _stat(path);
      if (source != null) return source;
      _parsed.remove(path);
    }
    return null;
  }

  static Future<_Source?> _stat(String path) async {
    try {
      final stat = await FileStat.stat(path);
      if (stat.type != FileSystemEntityType.file) return null;
      return (path: path, size: stat.size, modified: stat.modified);
    } on FileSystemException {
      return null;
    }
  }

  static Future<List<StudioSubtitleCue>> _readCues(String path) async {
    try {
      final raw = await File(path).readAsString();
      return List.unmodifiable(parseSrt(raw, sourcePath: path));
    } on FileSystemException {
      return const [];
    } on FormatException {
      return const [];
    }
  }

  Future<_Bindings> _bindings() async {
    final source = await _stat(p.join(rootPath, 'video-studio', 'index.json'));
    if (source == null) {
      _index = null;
      return const {};
    }
    final cached = _index;
    if (cached != null && cached.source == source) return cached.bindings;
    final bindings = _readIndex(source.path);
    _index = (source: source, bindings: bindings);
    return bindings;
  }

  static Future<_Bindings> _readIndex(String path) async {
    final bindings = <(int?, String), List<String>>{};
    try {
      final index = jsonDecode(await File(path).readAsString());
      if (index is! Map) return const {};
      final lessons = index['lessons'];
      if (lessons is! List) return const {};
      for (final entry in lessons.whereType<Map>()) {
        final raw =
            entry['courseNumber'] ?? entry['lessonNumber'] ?? entry['number'];
        final number = int.tryParse('$raw');
        final slug = (entry['slug'] ?? '').toString().trim().toLowerCase();
        if (number == null && slug.isEmpty) continue;
        (bindings[(number, slug)] ??= []).addAll(_references(entry));
      }
    } on FileSystemException {
      return const {};
    } on FormatException {
      // A broken index does not disable discovery in the subtitle folders.
      return const {};
    }
    return bindings;
  }

  static Iterable<String> _references(Map row) sync* {
    final assets = row['assetPaths'];
    for (final raw in [
      row['subtitlePath'],
      row['subtitle_path'],
      row['srtPath'],
      row['srt_path'],
      row['vttPath'],
      row['vtt_path'],
      if (assets is Map) assets['subtitle'],
    ]) {
      if (raw is String && raw.trim().isNotEmpty) yield raw.trim();
    }
  }

  Iterable<String> _resolve(String raw) sync* {
    var value = raw.replaceAll('\\', '/');
    const marker = 'artifacts/palantir-bootcamp-videos/';
    final index = value.toLowerCase().indexOf(marker);
    if (index >= 0) value = value.substring(index + marker.length);
    if (p.isAbsolute(value)) {
      yield p.normalize(value);
      return;
    }
    for (final base in [rootPath, p.join(rootPath, 'video-studio')]) {
      final path = p.normalize(p.join(base, value));
      if (p.isWithin(rootPath, path)) yield path;
    }
  }

  Future<List<_SubtitleFolder>> _scanFolders() async {
    final folders = <_SubtitleFolder>[];
    for (final path in [
      p.join(rootPath, 'subtitles'),
      p.join(rootPath, 'video-studio', 'subtitles'),
      p.join(rootPath, 'video-studio', 'evidence'),
      p.join(rootPath, 'evidence'),
    ]) {
      final files = <String>[];
      try {
        await for (final item in Directory(
          path,
        ).list(recursive: true, followLinks: false)) {
          if (item is File && _isSubtitle(item.path)) files.add(item.path);
        }
      } on FileSystemException {
        // A folder may be absent or only partially accessible.
      }
      if (files.isNotEmpty) folders.add(_SubtitleFolder(files));
    }
    return folders;
  }
}

bool _isSubtitle(String path) =>
    const {'.srt', '.vtt'}.contains(p.extension(path).toLowerCase());

class _SubtitleFolder {
  _SubtitleFolder(List<String> paths) {
    paths.sort((a, b) {
      final byVersion = _versionOf(b).compareTo(_versionOf(a));
      return byVersion != 0 ? byVersion : a.compareTo(b);
    });
    for (final path in paths) {
      final name = p.basenameWithoutExtension(path).toLowerCase();
      (_exact[name] ??= []).add(path);
      // Delimited prefixes match revisions such as 01-demo-aligned-v6, not 010.
      for (final match in _separator.allMatches(name)) {
        (_variants[name.substring(0, match.start)] ??= []).add(path);
      }
    }
  }

  final _exact = <String, List<String>>{};
  final _variants = <String, List<String>>{};
  static final _separator = RegExp(r'[-_.\s]+');
  static final _version = RegExp(
    r'[-_.]v(\d+)(?=[-_.]|$)',
    caseSensitive: false,
  );

  static int _versionOf(String path) =>
      int.tryParse(_version.firstMatch(p.basename(path))?[1] ?? '') ?? 0;

  Iterable<String> pathsFor(StudioLesson lesson) sync* {
    final stem = lesson.stem.toLowerCase();
    final slug = lesson.slug.toLowerCase();
    final number = lesson.number.toString().padLeft(2, '0');
    yield* _exact[stem] ?? const [];
    yield* _exact[slug] ?? const [];
    yield* _variants[stem] ?? const [];
    yield* _variants[slug] ?? const [];
    yield* _exact[number] ?? const [];
    yield* _variants[number] ?? const [];
  }
}
