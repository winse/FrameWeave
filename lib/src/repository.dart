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
  final FrameWeaveTimelineAssetKind kind;
  final bool? _exists;

  bool get exists => _exists ?? (path.isNotEmpty && File(path).existsSync());

  /// The sound-only importer can also take the audio stream of a video.
  static Set<String> extensionsFor(FrameWeaveTimelineAssetKind kind) =>
      switch (kind) {
        FrameWeaveTimelineAssetKind.audio => {
          ..._audioExtensions,
          ..._videoExtensions,
        },
        FrameWeaveTimelineAssetKind.video => _videoExtensions,
        FrameWeaveTimelineAssetKind.image => _imageExtensions,
        _ => const {},
      };

  FrameWeaveTimelineAsset toTimelineAsset() => FrameWeaveTimelineAsset(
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
    String? originalAudioPath,
  }) : originalVideoPath = originalVideoPath ?? videoPath,
       originalAudioPath = originalAudioPath ?? audioPath;

  final int number;
  final String slug;
  String title;
  final String originalVideoPath;
  final String originalAudioPath;
  final double? manifestDuration;
  String videoPath;
  String audioPath;
  FrameWeaveTimelineProject timeline;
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
  List<FrameWeaveTimelineAsset> get timelineAssets =>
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

  void recordEdit(String label, FrameWeaveTimelineProject before) {
    requireWritable();
    if (!dirty) _savedHash ??= jsonHash(before.toJson());
    history.record(label, before);
    dirty = true;
  }

  void replaceTimeline(FrameWeaveTimelineProject candidate, String label) {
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
  final FrameWeaveTimelineProject timeline;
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
  Set<String> _narrationStems = const {};
  final String _session =
      '$pid-${DateTime.now().microsecondsSinceEpoch}-${math.Random.secure().nextInt(1 << 31)}';

  static String resolveRoot() {
    for (final key in ['FRAMEWEAVE_ROOT', 'BOOTCAMP_VIDEO_ROOT']) {
      final env = Platform.environment[key]?.trim();
      if (env != null && env.isNotEmpty) return env;
    }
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
    final library = await _discoverAssets();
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
      final audio = _audioReference(map);
      final lesson = StudioLesson(
        number: number,
        slug: slug,
        title: title,
        manifestDuration: _positive(map['durationSeconds']),
        videoPath: videoPath,
        audioPath: audio.isEmpty ? '' : resolveAsset(audio, audio),
        timeline: FrameWeaveTimelineProject.empty(),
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
        await _populate(lesson, document, library.audio);
      } on FormatException catch (error) {
        lesson.readError = '元数据损坏或版本不兼容：${error.message}';
        lesson.durationKnown = false;
      } on FileSystemException catch (error) {
        lesson.readError = '无法读取课程：${error.message}';
        lesson.durationKnown = false;
      }
      lessons.add(lesson);
    }
    // Bind all course narrations before advertising the remaining sounds as
    // reusable assets. A custom narration can also live in an assets folder.
    _narrationStems = {
      for (final lesson in lessons) ...[
        p.join(rootPath, 'audio', lesson.stem).toLowerCase(),
        p.join(rootPath, 'audio', lesson.slug).toLowerCase(),
        for (final path in _declaredNarrations(lesson, lesson.metadataExtras))
          _fileStem(path),
      ],
    };
    final shared = library.assets.where(_isShared).toList();
    for (final lesson in lessons) {
      if (!lesson.readOnly) await _addLibraryAssets(lesson, shared);
    }
    return lessons..sort((a, b) => a.number.compareTo(b.number));
  }

  Future<void> _populate(
    StudioLesson lesson,
    StoredMetadata document,
    Map<String, String> audioFiles, {
    bool refresh = false,
  }) async {
    final fields = document.fields ?? <String, dynamic>{};
    final (:video, :audio, :original, :timeline, :durationKnown) =
        await _loadTimeline(lesson, fields, audioFiles);
    lesson
      ..videoPath = video.path
      ..audioPath = audio.path
      ..metadataExtras = fields
      ..timeline = timeline
      ..durationKnown = durationKnown
      ..baseRevision = document.revision
      ..assets = [video, audio, ?original];
    lesson.subtitles = await transcripts.cuesFor(lesson, refresh: refresh);
    lesson._savedHash = jsonHash(timeline.toJson());
  }

  Iterable<String> _declaredNarrations(
    StudioLesson lesson,
    Map<String, dynamic> fields,
  ) sync* {
    for (final source in [
      fields['latestPreview'],
      fields['alignmentReview'],
      fields,
    ]) {
      final ref = _audioReference(_asMap(source));
      if (ref.isNotEmpty) {
        yield p.normalize(resolveAsset(ref, p.join('video-studio', ref)));
      }
    }
    if (lesson.originalAudioPath.isNotEmpty) yield lesson.originalAudioPath;
  }

  Iterable<String> _narrationPaths(
    StudioLesson lesson,
    Map<String, dynamic> fields,
    Map<String, String> audioFiles,
  ) sync* {
    yield* _declaredNarrations(lesson, fields);
    for (final name in [lesson.stem, lesson.slug]) {
      for (final extension in _audioExtensions) {
        final path = audioFiles['${name.toLowerCase()}$extension'];
        if (path != null) yield path;
      }
    }
  }

  Future<
    ({
      StudioAsset video,
      StudioAsset audio,
      StudioAsset? original,
      MediaInfo? videoInfo,
      double? audioLength,
    })
  >
  _lessonSources(
    StudioLesson lesson,
    Map<String, dynamic> fields,
    Map<String, String> audioFiles,
    Future<MediaInfo?> Function(String) inspect,
  ) async {
    final preview = _asMap(fields['latestPreview']);
    final alignment = _asMap(fields['alignmentReview']);
    var videoPath = lesson.originalVideoPath;
    for (final ref in [
      _asString(preview['videoPath'] ?? preview['video_path']),
      _asString(alignment['previewPath'] ?? alignment['preview_path']),
    ]) {
      if (ref.isEmpty) continue;
      final path = p.normalize(resolveAsset(ref, p.join('video-studio', ref)));
      if (await File(path).exists()) {
        videoPath = path;
        break;
      }
    }
    final video = StudioAsset(
      id: 'video-${lesson.slug}',
      label: '窗口录制',
      path: videoPath,
      kind: FrameWeaveTimelineAssetKind.video,
      exists: await File(videoPath).exists(),
    );
    final info = video.exists ? await inspect(videoPath) : null;
    final original = info?.hasAudio == true
        ? StudioAsset(
            id: 'audio-original-${lesson.slug}',
            label: '视频原声',
            path: videoPath,
            kind: FrameWeaveTimelineAssetKind.audio,
            exists: true,
          )
        : null;
    String? narration;
    MediaInfo? audioInfo;
    final seen = {p.canonicalize(videoPath)};
    for (final path in _narrationPaths(lesson, fields, audioFiles)) {
      if (!seen.add(p.canonicalize(path)) || !await File(path).exists()) {
        continue;
      }
      final source = await inspect(path);
      if (source?.hasAudio == true) {
        narration = path;
        audioInfo = source;
        break;
      }
      // Without FFprobe a known project length may still be used. Never
      // replace a confirmed soundtrack with an unreadable file, though.
      if (source == null &&
          info == null &&
          _audioExtensions.contains(p.extension(path).toLowerCase())) {
        narration ??= path;
      }
    }
    final missingPath = lesson.originalAudioPath.isEmpty
        ? p.join(rootPath, 'audio', '${lesson.slug}.mp3')
        : lesson.originalAudioPath;
    final audio = narration == null && original != null
        ? original
        : StudioAsset(
            id: 'audio-${lesson.slug}',
            label: '旁白音频',
            path: narration ?? missingPath,
            kind: FrameWeaveTimelineAssetKind.audio,
            exists: narration != null,
          );
    return (
      video: video,
      audio: audio,
      original: narration == null ? null : original,
      videoInfo: info,
      audioLength: audio.exists
          ? _audioLength(narration == null ? info : audioInfo)
          : null,
    );
  }

  /// Load historical versions and the current document by the same rules.
  /// A saved timeline wins over media defaults, including an explicit empty track.
  Future<
    ({
      StudioAsset video,
      StudioAsset audio,
      StudioAsset? original,
      FrameWeaveTimelineProject timeline,
      bool durationKnown,
    })
  >
  _loadTimeline(
    StudioLesson lesson,
    Map<String, dynamic> fields,
    Map<String, String> audioFiles,
  ) async {
    // A recording can be referenced by both default clips and any number of cuts.
    final probes = <String, Future<MediaInfo?>>{};
    Future<MediaInfo?> inspect(String path) =>
        probes.putIfAbsent(p.canonicalize(path), () => probe.inspect(path));
    final (:video, :audio, :original, :videoInfo, :audioLength) =
        await _lessonSources(lesson, fields, audioFiles, inspect);
    final videoLength = _positive(videoInfo?.durationSeconds);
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
        videoLength ??
        audioLength;
    if (duration == null) {
      // Keep the empty editor's working space out of the collection duration.
      data.remove('durationSeconds');
    } else {
      data['durationSeconds'] = duration;
    }
    if (videoInfo != null && videoInfo.width > 0 && videoInfo.height > 0) {
      data['canvasWidth'] ??= videoInfo.width;
      data['canvasHeight'] ??= videoInfo.height;
      if (_positive(videoInfo.fps) != null) data['fps'] ??= videoInfo.fps;
    }
    for (final key in ['clips', 'annotations', 'aiRequests']) {
      if (!data.containsKey(key) && fields[key] is List) {
        data[key] = fields[key];
      }
    }
    final timeline = FrameWeaveTimelineProject.fromJson(data);
    if (!data.containsKey('clips') && duration != null) {
      void seed(StudioAsset asset, double? sourceLength, {bool muted = false}) {
        final length = math.min(duration, sourceLength ?? duration);
        timeline.clips.add(
          FrameWeaveTimelineClip(
            id: 'clip-default-${asset.kind.name}',
            assetId: asset.id,
            label: asset.label,
            path: asset.path,
            kind: asset.kind,
            startSeconds: 0,
            durationSeconds: length,
            sourceDurationSeconds: sourceLength,
            sourceOutSeconds: sourceLength == null ? null : length,
            muted: muted,
          ),
        );
      }

      if (video.exists) seed(video, videoLength, muted: audio.exists);
      if (audio.exists) seed(audio, audioLength);
    } else {
      for (final clip in timeline.clips) {
        if (clip.path.isEmpty) continue;
        clip.path = resolveAsset(clip.path, clip.path);
        if (clip.kind == FrameWeaveTimelineAssetKind.video ||
            clip.kind == FrameWeaveTimelineAssetKind.audio) {
          final source = await inspect(clip.path);
          final length = clip.kind == FrameWeaveTimelineAssetKind.audio
              ? _audioLength(source)
              : _positive(source?.durationSeconds);
          clip.sourceDurationSeconds = length ?? clip.sourceDurationSeconds;
        }
      }
    }
    timeline.normalize();
    return (
      video: video,
      audio: audio,
      original: original,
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
      'schemaVersion': FrameWeaveTimelineProject.currentSchemaVersion,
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
      audioPath: lesson.originalAudioPath,
      metadataPath: lesson.metadataPath,
      metadataExtras: {},
      assets: const [],
      timeline: FrameWeaveTimelineProject.empty(),
    );
    final library = await _discoverAssets();
    await _populate(fresh, document, library.audio, refresh: true);
    await _addLibraryAssets(fresh, library.assets.where(_isShared));
    lesson
      ..metadataExtras = fresh.metadataExtras
      ..videoPath = fresh.videoPath
      ..audioPath = fresh.audioPath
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

  Future<FrameWeaveTimelineProject> versionTimeline(
    StudioLesson lesson,
    File file,
  ) async {
    final document = await store.read(file);
    final fields = document.fields;
    if (fields == null) throw StateError('指定版本不存在');
    final files = await _discoverAssets();
    return (await _loadTimeline(lesson, fields, files.audio)).timeline;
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
            FrameWeaveTimelineProject.fromJson(fields['timeline'])..normalize(),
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
    if (value == fallback || File(candidate).existsSync()) return candidate;
    return p.join(
      rootPath,
      fallback
          .replaceAll('\\', Platform.pathSeparator)
          .replaceAll('/', Platform.pathSeparator),
    );
  }

  String _fileId(FrameWeaveTimelineAssetKind kind, String path) {
    final key = p
        .relative(p.canonicalize(path), from: rootPath)
        .replaceAll('\\', '/');
    return 'file-${kind.name}-${jsonHash(key).substring(0, 20)}';
  }

  bool _isShared(StudioAsset asset) {
    if (asset.kind != FrameWeaveTimelineAssetKind.audio) return true;
    final stem = _fileStem(asset.path);
    if (_narrationStems.contains(stem)) return false;
    if (!p.equals(p.dirname(asset.path), p.join(rootPath, 'audio'))) {
      return true;
    }
    // A partial manifest can sit next to a full set of numbered narration
    // files. Don't offer unlisted lessons or alternate takes as music.
    if (_numberedNarration.hasMatch(p.basename(asset.path))) return false;
    return !_narrationStems.any((name) => stem.startsWith('$name-'));
  }

  Future<void> _addLibraryAssets(
    StudioLesson lesson,
    Iterable<StudioAsset> shared,
  ) async {
    final assets = lesson.assets;
    // A video and its audio stream may deliberately share a file.
    final seen = {
      for (final asset in assets) (asset.kind, p.canonicalize(asset.path)),
    };
    for (final asset in shared) {
      if (seen.add((asset.kind, p.canonicalize(asset.path)))) assets.add(asset);
    }
    final textId = 'text-${lesson.slug}';
    final ids = {textId, for (final asset in assets) asset.id};
    for (final clip in lesson.timeline.clips) {
      if (clip.path.isEmpty ||
          (!clip.trackKind.hasSound &&
              clip.kind != FrameWeaveTimelineAssetKind.image) ||
          !seen.add((clip.kind, p.canonicalize(clip.path)))) {
        continue;
      }
      // Preserve file-picker imports on reopen, even outside the shared folders.
      var id = clip.assetId;
      if (id.isEmpty || ids.contains(id)) id = _fileId(clip.kind, clip.path);
      while (!ids.add(id)) {
        id = '$id-2';
      }
      assets.add(
        StudioAsset(
          id: id,
          label: clip.label,
          path: clip.path,
          kind: clip.kind,
          exists: await File(clip.path).exists(),
        ),
      );
    }
    assets.add(
      StudioAsset(
        id: textId,
        label:
            '文字卡片 · ${lesson.title.substring(0, math.min(18, lesson.title.length))}',
        path: '',
        kind: FrameWeaveTimelineAssetKind.text,
        exists: false,
      ),
    );
  }

  Future<({List<StudioAsset> assets, Map<String, String> audio})>
  _discoverAssets() async {
    final assets = <StudioAsset>[];
    final audio = <String, String>{};
    final audioDir = p.join(rootPath, 'audio');
    var imageId = 2;
    for (final folder in [
      p.join(rootPath, 'video-studio', 'assets'),
      p.join(rootPath, 'assets'),
      rootPath,
      audioDir,
    ]) {
      final paths = <String>[];
      try {
        await for (final file in Directory(folder).list(followLinks: false)) {
          if (file is File) paths.add(file.path);
        }
      } on FileSystemException {
        // Optional folders can be missing or only partly readable.
      }
      for (final path in paths..sort()) {
        final extension = p.extension(path).toLowerCase();
        final FrameWeaveTimelineAssetKind kind;
        if (folder != audioDir && _imageExtensions.contains(extension)) {
          kind = FrameWeaveTimelineAssetKind.image;
        } else if (folder != rootPath && _audioExtensions.contains(extension)) {
          kind = FrameWeaveTimelineAssetKind.audio;
          if (folder == audioDir) audio[p.basename(path).toLowerCase()] = path;
        } else if (folder != rootPath &&
            folder != audioDir &&
            _videoExtensions.contains(extension)) {
          kind = FrameWeaveTimelineAssetKind.video;
        } else {
          continue;
        }
        assets.add(
          StudioAsset(
            id: kind == FrameWeaveTimelineAssetKind.image
                ? 'image-${imageId++}'
                : _fileId(kind, path),
            label: p.basenameWithoutExtension(path),
            path: path,
            kind: kind,
            exists: true,
          ),
        );
      }
    }
    return (assets: assets, audio: audio);
  }
}

final _numberedNarration = RegExp(r'^\d{2,}-');
const _imageExtensions = {'.png', '.jpg', '.jpeg', '.webp', '.gif'};
const _audioExtensions = {
  '.mp3',
  '.wav',
  '.m4a',
  '.aac',
  '.flac',
  '.ogg',
  '.opus',
  '.wma',
  '.aif',
  '.aiff',
};
const _videoExtensions = {
  '.mp4',
  '.mov',
  '.m4v',
  '.mkv',
  '.webm',
  '.avi',
  '.wmv',
  '.flv',
  '.mpeg',
  '.mpg',
};

String _fileStem(String path) =>
    p.withoutExtension(p.normalize(path)).toLowerCase();

String _audioReference(Map<String, dynamic> source) => _asString(
  source['audioPath'] ??
      source['audio_path'] ??
      _asMap(source['assetPaths'])['audio'],
);

double? _audioLength(MediaInfo? info) =>
    _positive(info?.audioDurationSeconds) ?? _positive(info?.durationSeconds);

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
