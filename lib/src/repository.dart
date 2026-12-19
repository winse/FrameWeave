import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'course_content.dart';
import 'course_structure.dart';
import 'edit_history.dart';
import 'media_probe.dart';
import 'timeline_models.dart';
import 'workspace_store.dart';

export 'workspace_store.dart' show RevisionConflict;

class StudioAsset {
  const StudioAsset({
    required this.id,
    required this.label,
    required this.path,
    required this.kind,
    this._exists,
  });

  final String id;
  final String label;
  final String path;
  final BootcampTimelineAssetKind kind;
  final bool? _exists;

  bool get exists => _exists ?? (path.isNotEmpty && File(path).existsSync());

  BootcampTimelineAsset toTimelineAsset() => BootcampTimelineAsset(
    id: id,
    label: label,
    path: path,
    kind: kind,
    exists: exists,
  );
}

class StudioLesson {
  StudioLesson({
    required this.number,
    required this.slug,
    required this.title,
    required this.videoPath,
    required this.audioPath,
    required this.timeline,
    required this.assets,
    required this.metadataPath,
    required this.metadataExtras,
    this.subtitles = const [],
    this.baseRevision = absentRevision,
    this.readError,
    this.durationKnown = true,
    this.manifestDuration,
    String? originalVideoPath,
  }) : originalVideoPath = originalVideoPath ?? videoPath;

  final int number;
  final String slug;
  String title;
  final String originalVideoPath;
  final double? manifestDuration;
  String videoPath;
  String audioPath;
  BootcampTimelineProject timeline;
  List<StudioAsset> assets;
  final String metadataPath;
  Map<String, dynamic> metadataExtras;
  List<StudioSubtitleCue> subtitles;
  bool dirty = false;
  bool durationKnown;
  String baseRevision;
  String? readError;
  final history = TimelineHistory();
  String? _savedHash;
  String? _draftRevision;
  List<String> draftReadErrors = const [];
  StudioCourseStructure? _structure;
  Map<String, dynamic>? _structureMetadata;
  double? _structureDuration;

  bool get readOnly => readError != null;
  String get stem => '${number.toString().padLeft(2, '0')}-$slug';
  int get revision => _asInt(metadataExtras['studioRevision']);
  bool get hasDuration =>
      durationKnown ||
      timeline.clips.isNotEmpty ||
      timeline.annotations.isNotEmpty;
  double get courseDuration => hasDuration ? timeline.durationSeconds : 0;
  List<BootcampTimelineAsset> get timelineAssets =>
      assets.map((item) => item.toTimelineAsset()).toList();

  StudioCourseStructure get courseStructure {
    if (_structure == null ||
        !identical(_structureMetadata, metadataExtras) ||
        _structureDuration != timeline.durationSeconds) {
      _structureMetadata = metadataExtras;
      _structureDuration = timeline.durationSeconds;
      _structure = StudioCourseStructure.fromMetadata(
        metadataExtras,
        durationSeconds: timeline.durationSeconds,
      );
    }
    return _structure!;
  }

  StudioScene? sceneAt(double seconds) => courseStructure.sceneAt(seconds);
  StudioScene? sceneById(String? id) => courseStructure.sceneById(id);

  int subtitleIndexAt(double seconds) {
    var start = 0;
    var end = subtitles.length;
    while (start < end) {
      final mid = (start + end) ~/ 2;
      if (subtitles[mid].startSeconds <= seconds) {
        start = mid + 1;
      } else {
        end = mid;
      }
    }
    return start > 0 && subtitles[start - 1].contains(seconds) ? start - 1 : -1;
  }

  StudioSubtitleCue? subtitleAt(double seconds) {
    final index = subtitleIndexAt(seconds);
    return index < 0 ? null : subtitles[index];
  }

  void requireWritable() {
    if (readOnly) throw StateError('课程只读：$readError');
  }

  void recordEdit(String label, BootcampTimelineProject before) {
    requireWritable();
    if (!dirty) _savedHash ??= jsonHash(before.toJson());
    history.record(label, before);
    dirty = true;
  }

  void replaceTimeline(BootcampTimelineProject candidate, String label) {
    recordEdit(label, timeline.copy());
    timeline = candidate;
  }

  bool restoreEdit({bool redo = false}) {
    requireWritable();
    final next = redo ? history.redo(timeline) : history.undo(timeline);
    if (next == null) return false;
    timeline = next;
    dirty = _savedHash != jsonHash(timeline.toJson());
    return true;
  }
}

class StudioDraft {
  const StudioDraft(this.file, this.baseRevision, this.timeline, this.revision);
  final File file;
  final String baseRevision;
  final BootcampTimelineProject timeline;
  final String revision;
}

class StudioRepository {
  StudioRepository(String rootPath, {WorkspaceStore? store, MediaProbe? probe})
    : rootPath = p.normalize(p.absolute(rootPath)),
      store = store ?? WorkspaceStore(),
      probe = probe ?? MediaProbe();

  final String rootPath;
  final WorkspaceStore store;
  final MediaProbe probe;
  late final transcripts = CourseTranscriptIndex(rootPath);
  final String _session =
      '$pid-${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 31)}';

  static String resolveRoot() {
    final env = Platform.environment['BOOTCAMP_VIDEO_ROOT']?.trim();
    if (env != null && env.isNotEmpty) return env;
    final folders = [
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];
    for (var folder in folders) {
      while (true) {
        final candidate = p.join(
          folder.path,
          'data',
          'palantir-bootcamp-videos',
        );
        if (File(p.join(candidate, 'manifest.json')).existsSync()) {
          return candidate;
        }
        if (folder.parent.path == folder.path) break;
        folder = folder.parent;
      }
    }
    return p.join(Directory.current.path, 'data', 'palantir-bootcamp-videos');
  }

  Future<List<StudioLesson>> loadLessons() async {
    final manifestFile = File(p.join(rootPath, 'manifest.json'));
    if (!await manifestFile.exists()) {
      throw StateError('未找到 manifest.json。当前工作区 $rootPath');
    }
    final manifest = _asMap(jsonDecode(await manifestFile.readAsString()));
    final lessons = <StudioLesson>[];
    final images = await _discoverImages();
    final stems = <String>{};
    for (final value in _asList(manifest['lessons'])) {
      final map = _asMap(value);
      final number = _asInt(map['number'], fallback: lessons.length + 1);
      final slug = _asString(map['slug'], fallback: 'lesson-$number');
      final title = _asString(map['title'], fallback: slug);
      final stem = '${number.toString().padLeft(2, '0')}-$slug';
      if (slug.contains(RegExp(r'[/\\:\x00]')) ||
          !stems.add(stem.toLowerCase())) {
        throw FormatException('课程文件名无效或重复：$stem');
      }
      var videoPath = resolveAsset(
        map['videoPath'],
        p.join('videos', '$slug.mp4'),
      );
      final bundled = File(p.join(rootPath, 'test-lesson8.mp4'));
      if (number == 8 &&
          !await File(videoPath).exists() &&
          await bundled.exists()) {
        videoPath = bundled.path;
      }
      final lesson = StudioLesson(
        number: number,
        slug: slug,
        title: title,
        manifestDuration: _positive(map['durationSeconds']),
        videoPath: videoPath,
        audioPath: resolveAsset(map['audioPath'], p.join('audio', '$slug.mp3')),
        timeline: BootcampTimelineProject.empty(),
        assets: const [],
        metadataPath: p.join(
          rootPath,
          'video-studio',
          'metadata',
          '$stem.json',
        ),
        metadataExtras: {},
      );
      try {
        final document = await store.read(File(lesson.metadataPath));
        await _populate(lesson, document, images);
      } on FormatException catch (error) {
        lesson.readError = '元数据损坏或版本不兼容：${error.message}';
        lesson.durationKnown = false;
      } on FileSystemException catch (error) {
        lesson.readError = '无法读取课程：${error.message}';
        lesson.durationKnown = false;
      }
      lessons.add(lesson);
    }
    return lessons..sort((a, b) => a.number.compareTo(b.number));
  }

  Future<void> _populate(
    StudioLesson lesson,
    StoredMetadata document,
    List<StudioAsset> images, {
    bool refresh = false,
  }) async {
    final fields = document.fields ?? <String, dynamic>{};
    final (:video, :hasVideo, :hasAudio, :timeline, :durationKnown) =
        await _loadTimeline(lesson, fields);
    lesson
      ..videoPath = video
      ..metadataExtras = fields
      ..timeline = timeline
      ..durationKnown = durationKnown
      ..baseRevision = document.revision
      ..assets = [
        StudioAsset(
          id: 'video-${lesson.slug}',
          label: '窗口录制',
          path: video,
          kind: BootcampTimelineAssetKind.video,
          exists: hasVideo,
        ),
        StudioAsset(
          id: 'audio-${lesson.slug}',
          label: '旁白音频',
          path: lesson.audioPath,
          kind: BootcampTimelineAssetKind.audio,
          exists: hasAudio,
        ),
        ...images,
        StudioAsset(
          id: 'text-${lesson.slug}',
          label:
              '文字卡片 · ${lesson.title.substring(0, math.min(18, lesson.title.length))}',
          path: '',
          kind: BootcampTimelineAssetKind.text,
          exists: false,
        ),
      ];
    lesson.subtitles = await transcripts.cuesFor(lesson, refresh: refresh);
    lesson._savedHash = jsonHash(timeline.toJson());
  }

  /// Load historical versions and the current document by the same rules.
  /// A saved timeline wins over media defaults, including an explicit empty track.
  Future<
    ({
      String video,
      bool hasVideo,
      bool hasAudio,
      BootcampTimelineProject timeline,
      bool durationKnown,
    })
  >
  _loadTimeline(StudioLesson lesson, Map<String, dynamic> fields) async {
    final preview = _asMap(fields['latestPreview']);
    final ref = _asString(preview['videoPath'] ?? preview['video_path']);
    var video = lesson.originalVideoPath;
    if (ref.isNotEmpty) {
      final path = resolveAsset(ref, p.join('video-studio', ref));
      if (await File(path).exists()) video = path;
    }
    final hasVideo = await File(video).exists();
    final hasAudio = await File(lesson.audioPath).exists();
    final path = hasVideo ? video : lesson.audioPath;
    final info = hasVideo || hasAudio ? await probe.inspect(path) : null;
    final sourceLength = _positive(info?.durationSeconds);
    final data = _asMap(fields['timeline']);
    final savedDuration = data['durationSeconds'];
    if (savedDuration != null &&
        double.tryParse('$savedDuration')?.isFinite != true) {
      throw const FormatException('时间线时长无效');
    }
    final duration =
        _positive(savedDuration) ??
        _metadataDuration(fields) ??
        lesson.manifestDuration ??
        sourceLength;
    if (duration == null) {
      // Keep the empty editor's working space out of the collection duration.
      data.remove('durationSeconds');
    } else {
      data['durationSeconds'] = duration;
    }
    if (info != null && info.width > 0 && info.height > 0) {
      data['canvasWidth'] ??= info.width;
      data['canvasHeight'] ??= info.height;
      if (_positive(info.fps) != null) data['fps'] ??= info.fps;
    }
    for (final key in ['annotations', 'aiRequests']) {
      if (!data.containsKey(key) && fields[key] is List) {
        data[key] = fields[key];
      }
    }
    final timeline = BootcampTimelineProject.fromJson(data);
    if (!data.containsKey('clips') &&
        duration != null &&
        (hasVideo || hasAudio)) {
      final kind = hasVideo
          ? BootcampTimelineAssetKind.video
          : BootcampTimelineAssetKind.audio;
      final length = sourceLength == null
          ? duration
          : math.min(duration, sourceLength);
      timeline.clips.add(
        BootcampTimelineClip(
          id: 'clip-default-${kind.name}',
          assetId: '${kind.name}-default',
          label: hasVideo ? '窗口录制' : '旁白音频',
          path: path,
          kind: kind,
          startSeconds: 0,
          durationSeconds: length,
          sourceDurationSeconds: sourceLength,
          sourceOutSeconds: sourceLength == null ? null : length,
        ),
      );
    } else {
      for (final clip in timeline.clips) {
        if (clip.path.isEmpty) continue;
        clip.path = resolveAsset(clip.path, clip.path);
        if (clip.kind == BootcampTimelineAssetKind.video ||
            clip.kind == BootcampTimelineAssetKind.audio) {
          final source = p.equals(clip.path, path)
              ? info
              : await probe.inspect(clip.path);
          clip.sourceDurationSeconds =
              _positive(source?.durationSeconds) ?? clip.sourceDurationSeconds;
        }
      }
    }
    timeline.normalize();
    return (
      video: video,
      hasVideo: hasVideo,
      hasAudio: hasAudio,
      timeline: timeline,
      durationKnown: duration != null,
    );
  }

  Future<void> saveLesson(
    StudioLesson lesson, {
    String source = 'desktop',
    String? operationId,
  }) async {
    lesson.requireWritable();
    // Freeze before the first await. A user may keep editing during file I/O.
    final timeline = lesson.timeline.toJson();
    final snapshot = jsonHash(timeline);
    final base = lesson.baseRevision;
    final now = DateTime.now().toUtc();
    final payload = <String, dynamic>{
      ...lesson.metadataExtras,
      'schemaVersion': BootcampTimelineProject.currentSchemaVersion,
      'lessonNumber': lesson.number,
      'slug': lesson.slug,
      'updatedAt': now.toIso8601String(),
      'studioRevision': lesson.revision + 1,
      'studioEdit': {
        'baseRevision': base,
        'source': source,
        'operationId': operationId ?? '$source-${now.microsecondsSinceEpoch}',
      },
      'timeline': timeline,
      'annotations': timeline['annotations'],
      'aiRequests': timeline['aiRequests'],
    };
    final revision = await store.commit(
      File(lesson.metadataPath),
      base,
      payload,
    );
    lesson
      ..metadataExtras = payload
      ..baseRevision = revision
      .._savedHash = snapshot
      ..durationKnown = true
      ..dirty = jsonHash(lesson.timeline.toJson()) != snapshot;
  }

  Future<StudioLesson> reloadLesson(StudioLesson lesson) async {
    final document = await store.read(File(lesson.metadataPath));
    if (document.fields == null && lesson.baseRevision != absentRevision) {
      throw StateError('课程文件已被删除，未替换当前编辑内容。');
    }
    // Only replace live state after all files and subtitles have loaded.
    final fresh = StudioLesson(
      number: lesson.number,
      slug: lesson.slug,
      title: lesson.title,
      manifestDuration: lesson.manifestDuration,
      videoPath: lesson.originalVideoPath,
      audioPath: lesson.audioPath,
      metadataPath: lesson.metadataPath,
      metadataExtras: {},
      assets: const [],
      timeline: BootcampTimelineProject.empty(),
    );
    await _populate(fresh, document, await _discoverImages(), refresh: true);
    lesson
      ..metadataExtras = fresh.metadataExtras
      ..videoPath = fresh.videoPath
      ..assets = fresh.assets
      ..subtitles = fresh.subtitles
      ..timeline = fresh.timeline
      .._savedHash = fresh._savedHash
      ..durationKnown = fresh.durationKnown
      ..baseRevision = fresh.baseRevision
      ..readError = null
      ..dirty = false;
    lesson.history.clear();
    return lesson;
  }

  Future<List<File>> versions(StudioLesson lesson) =>
      store.versions(File(lesson.metadataPath));

  Future<BootcampTimelineProject> versionTimeline(
    StudioLesson lesson,
    File file,
  ) async {
    final document = await store.read(file);
    final fields = document.fields;
    if (fields == null) throw StateError('指定版本不存在');
    return (await _loadTimeline(lesson, fields)).timeline;
  }

  Directory _draftDirectory(StudioLesson lesson) =>
      Directory(p.join(rootPath, 'video-studio', 'drafts', lesson.stem));

  File _sessionDraft(StudioLesson lesson) =>
      File(p.join(_draftDirectory(lesson).path, '$_session.json'));

  Future<void> saveDraft(StudioLesson lesson) async {
    lesson.requireWritable();
    if (!lesson.dirty) return;
    final base = lesson.baseRevision;
    final data = {'baseRevision': base, 'timeline': lesson.timeline.toJson()};
    final file = _sessionDraft(lesson);
    lesson._draftRevision ??= absentRevision;
    await store.locked(File(lesson.metadataPath), () async {
      if (lesson.baseRevision != base || !lesson.dirty) return;
      final actual = await store.revision(file);
      if (actual != absentRevision && actual != lesson._draftRevision) {
        throw StateError('草稿已在其他窗口变更，未覆盖。请重新查看草稿。');
      }
      lesson._draftRevision = await store.writeJson(file, data);
    });
  }

  Future<List<StudioDraft>> drafts(StudioLesson lesson) async {
    final dir = _draftDirectory(lesson);
    final errors = <String>[];
    lesson.draftReadErrors = errors;
    if (!await dir.exists()) return [];
    final drafts = <StudioDraft>[];
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File || p.extension(file.path) != '.json') continue;
      try {
        final document = await store.read(file);
        final fields = document.fields;
        if (fields == null) continue;
        final base = _asString(fields['baseRevision']);
        if (fields['timeline'] is! Map || base.isEmpty) {
          throw const FormatException('草稿缺少时间线或基线');
        }
        drafts.add(
          StudioDraft(
            file,
            base,
            BootcampTimelineProject.fromJson(fields['timeline'])..normalize(),
            document.revision,
          ),
        );
      } on FormatException catch (error) {
        errors.add('${p.basename(file.path)}：${error.message}');
      } on FileSystemException catch (error) {
        errors.add('${p.basename(file.path)}：${error.message}');
      }
    }
    return drafts;
  }

  void _checkDraftLocation(StudioLesson lesson, StudioDraft draft) {
    if (!p.equals(draft.file.parent.path, _draftDirectory(lesson).path) ||
        p.extension(draft.file.path) != '.json') {
      throw StateError('草稿不属于当前课程');
    }
  }

  void recoverDraft(StudioLesson lesson, StudioDraft draft) {
    _checkDraftLocation(lesson, draft);
    if (lesson.baseRevision != draft.baseRevision) {
      throw RevisionConflict(draft.baseRevision, lesson.baseRevision);
    }
    if (lesson.dirty) throw StateError('请先保存或放弃本地修改，再恢复草稿。');
    lesson.replaceTimeline(draft.timeline.copy(), '恢复自动草稿');
    // A recovered draft may belong to another *live* app. Only resume our
    // own file; otherwise future autosaves and cleanup must use a new file.
    if (p.equals(draft.file.path, _sessionDraft(lesson).path)) {
      lesson._draftRevision = draft.revision;
    }
  }

  Future<void> discardDraft(StudioLesson lesson, [StudioDraft? draft]) async {
    if (draft == null && lesson._draftRevision == null) return;
    if (draft != null) _checkDraftLocation(lesson, draft);
    final own = _sessionDraft(lesson);
    final file = draft?.file ?? own;
    await store.locked(File(lesson.metadataPath), () async {
      final actual = await store.revision(file);
      if (actual != absentRevision) {
        if (actual != (draft?.revision ?? lesson._draftRevision)) {
          throw StateError('草稿在查看后已更改，未删除。请重新比较。');
        }
        await file.delete();
      }
      if (p.equals(own.path, file.path)) lesson._draftRevision = null;
    });
  }

  String resolveAsset(Object? raw, String fallback) {
    final value = _asString(raw);
    if (value.isEmpty) return p.join(rootPath, fallback);
    var normalized = value
        .replaceAll('\\', Platform.pathSeparator)
        .replaceAll('/', Platform.pathSeparator);
    final marker =
        'artifacts${Platform.pathSeparator}palantir-bootcamp-videos${Platform.pathSeparator}';
    final index = normalized.toLowerCase().indexOf(marker.toLowerCase());
    if (index >= 0) normalized = normalized.substring(index + marker.length);
    if (p.isAbsolute(normalized)) return normalized;
    final candidate = p.join(rootPath, normalized);
    if (File(candidate).existsSync()) return candidate;
    return p.join(
      rootPath,
      fallback
          .replaceAll('\\', Platform.pathSeparator)
          .replaceAll('/', Platform.pathSeparator),
    );
  }

  Future<List<StudioAsset>> _discoverImages() async {
    final images = <StudioAsset>[];
    final seen = <String>{};
    for (final dir in [
      Directory(p.join(rootPath, 'video-studio', 'assets')),
      Directory(p.join(rootPath, 'assets')),
      Directory(rootPath),
    ]) {
      if (!await dir.exists()) continue;
      await for (final file in dir.list(followLinks: false)) {
        if (file is! File ||
            ![
              '.png',
              '.jpg',
              '.jpeg',
              '.webp',
              '.gif',
            ].contains(p.extension(file.path).toLowerCase())) {
          continue;
        }
        if (!seen.add(file.path.toLowerCase())) continue;
        images.add(
          StudioAsset(
            id: 'image-${images.length + 2}',
            label: p.basenameWithoutExtension(file.path),
            path: file.path,
            kind: BootcampTimelineAssetKind.image,
            exists: true,
          ),
        );
      }
    }
    return images;
  }
}

double? _positive(Object? raw) {
  final value = _asDouble(raw);
  return value.isFinite && value > 0 ? value : null;
}

double? _metadataDuration(Map<String, dynamic> metadata) {
  final alignment = _asMap(metadata['alignmentReview']);
  for (final value in [
    alignment['previewDurationSeconds'],
    alignment['audioDurationSeconds'],
    metadata['durationSeconds'],
  ]) {
    final duration = _asDouble(value);
    if (duration.isFinite && duration > 0) return duration;
  }
  var maximum = 0.0;
  for (final item in _asList(alignment['scenes'])) {
    final end = _asDouble(_asMap(item)['endSeconds']);
    if (end.isFinite && end > maximum) maximum = end;
  }
  return maximum > 0 ? maximum : null;
}

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
List<Object?> _asList(Object? value) =>
    value is List ? List<Object?>.from(value) : const [];
String _asString(Object? value, {String fallback = ''}) {
  if (value is String && value.trim().isNotEmpty) {
    return value
        .trim()
        .replaceAll(' 鈥?', ' — ')
        .replaceAll('鈥?', '—')
        .replaceAll('â€”', '—');
  }
  return fallback;
}

int _asInt(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? fallback;

double _asDouble(Object? value) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
