import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'timeline_models.dart';

/// Edits shared by the desktop, one-shot tools and multi-operation plans.
/// The caller owns the transaction: plans run on a copy, gestures on the live
/// model with a single undo checkpoint on pointer-up.
class TimelineEdits {
  static void move(FrameWeaveTimelineClip clip, double start, double duration) {
    _requireUnlocked(clip);
    clip.startSeconds = start
        .clamp(0, math.max(0, duration - clip.durationSeconds))
        .toDouble();
  }

  static void trim(
    FrameWeaveTimelineClip clip,
    double start,
    double end, {
    double minimum = FrameWeaveTimelineClip.minimumDuration,
  }) {
    _requireUnlocked(clip);
    clip.setTimelineRange(start: start, end: end, minimumDuration: minimum);
  }

  static void _requireUnlocked(FrameWeaveTimelineClip clip) {
    if (clip.locked) throw StateError('片段已锁定：${clip.id}');
  }

  static FrameWeaveTimelineTrack addTrack(
    FrameWeaveTimelineProject project,
    FrameWeaveTimelineTrackKind kind,
  ) {
    final tracks = project.tracks;
    final first = tracks.indexWhere((track) => track.kind == kind);
    var n = first < 0 ? 1 : 2;
    while (tracks.any(
      (track) =>
          track.id == 'layer-${kind.name}-$n' ||
          track.label == '${kind.label} $n',
    )) {
      n++;
    }
    final track = FrameWeaveTimelineTrack(
      id: 'layer-${kind.name}-$n',
      kind: kind,
      label: n == 1 ? kind.label : '${kind.label} $n',
    );
    tracks.insert(first < 0 ? tracks.length : first, track);
    return track;
  }

  static FrameWeaveTimelineTrack _track(
    FrameWeaveTimelineProject project,
    String id,
  ) => project.tracks.firstWhere(
    (track) => track.id == id,
    orElse: () => throw StateError('图层不存在：$id'),
  );

  /// [index] is the final row, after removing the original occurrence.
  static void moveTrack(
    FrameWeaveTimelineProject project,
    String id,
    int index,
  ) {
    final tracks = project.tracks;
    final track = _track(project, id);
    RangeError.checkValidIndex(index, tracks);
    tracks.remove(track);
    tracks.insert(index, track);
  }

  static void removeTrack(FrameWeaveTimelineProject project, String id) {
    final track = _track(project, id);
    if (project.clips.any((clip) => project.trackFor(clip) == track)) {
      throw StateError('请先移走或删除该图层的片段');
    }
    if (!project.tracks.any((t) => t != track && t.kind == track.kind)) {
      throw StateError('请至少保留一个${track.kind.label}图层');
    }
    project.tracks.remove(track);
  }

  static void moveToTrack(
    FrameWeaveTimelineProject project,
    Iterable<FrameWeaveTimelineClip> clips,
    String targetId,
  ) {
    final target = _track(project, targetId);
    final selection = clips.toList();
    for (final clip in selection) {
      _requireUnlocked(clip);
      if (!project.clips.contains(clip)) throw StateError('片段不存在：${clip.id}');
      if (clip.trackKind != target.kind) throw ArgumentError('图层类型不匹配');
    }
    for (final clip in selection) {
      clip.trackId = target.id;
    }
  }

  static void addClip(
    FrameWeaveTimelineProject project,
    FrameWeaveTimelineClip clip, {
    bool findFreeTrack = false,
  }) {
    if (project.clips.any((item) => item.id == clip.id)) {
      throw ArgumentError('片段 ID 重复：${clip.id}');
    }
    clip.normalize(project.durationSeconds);
    if (clip.trackId == null && findFreeTrack) {
      final busy = {
        for (final existing in project.clips)
          if (existing.kind == clip.kind &&
              existing.startSeconds < clip.endSeconds &&
              existing.endSeconds > clip.startSeconds)
            project.trackFor(existing).id,
      };
      final available = project.tracks.where(
        (t) =>
            t.kind == clip.trackKind &&
            !t.hidden &&
            !busy.contains(t.id) &&
            (t.kind != FrameWeaveTimelineTrackKind.audio ||
                (!t.muted && t.volume > 0)),
      );
      clip.trackId =
          (available.firstOrNull ?? addTrack(project, clip.trackKind)).id;
    }
    clip.trackId = project.trackFor(clip).id;
    project.clips.add(clip);
  }

  static FrameWeaveTimelineClip? alignedSound(
    FrameWeaveTimelineProject project,
    FrameWeaveTimelineClip video,
  ) => project.clips
      .where(
        (c) =>
            c.kind == FrameWeaveTimelineAssetKind.audio &&
            p.equals(c.path, video.path) &&
            (c.startSeconds - video.startSeconds).abs() < 1e-6 &&
            (c.sourceInSeconds - video.sourceInSeconds).abs() < 1e-6,
      )
      .firstOrNull;

  /// Reference the original stream, never extract or alter the source file.
  /// Validate before muting the picture so a failed split leaves it audible.
  static FrameWeaveTimelineClip detachAudio(
    FrameWeaveTimelineProject project,
    FrameWeaveTimelineClip video, {
    required String id,
    required String assetId,
    required double? audioDurationSeconds,
    String? trackId,
  }) {
    _requireUnlocked(video);
    if (!project.clips.contains(video) ||
        video.kind != FrameWeaveTimelineAssetKind.video ||
        video.path.isEmpty) {
      throw ArgumentError('请先选择视频片段');
    }
    final sourceIn = video.sourceInSeconds;
    final sourceOut = math.min(
      math.min(
        video.effectiveSourceOutSeconds,
        sourceIn + video.durationSeconds,
      ),
      audioDurationSeconds ?? double.infinity,
    );
    if (!sourceOut.isFinite || sourceOut <= sourceIn) {
      throw StateError('当前裁剪范围内没有可分离的原声');
    }
    final existing = alignedSound(project, video);
    if (existing != null) {
      video.muted = true;
      return existing;
    }
    final origin = project.trackFor(video);
    final sound = FrameWeaveTimelineClip(
      id: id,
      assetId: assetId,
      label: '原声 · ${video.label}',
      path: video.path,
      kind: FrameWeaveTimelineAssetKind.audio,
      trackId: trackId,
      startSeconds: video.startSeconds,
      durationSeconds: sourceOut - sourceIn,
      sourceInSeconds: sourceIn,
      sourceOutSeconds: sourceOut,
      sourceDurationSeconds: audioDurationSeconds,
      hidden: video.hidden || origin.hidden,
      muted: origin.muted,
      volume: video.volume * origin.volume,
    );
    addClip(project, sound, findFreeTrack: true);
    video.muted = true;
    return sound;
  }

  /// Text-field and MCP edits must not silently shift or shrink a region.
  /// Pointer gestures clamp their transient preview before committing instead.
  static void validateAnnotation(
    FrameWeaveTimelineProject project,
    FrameWeaveAnnotationRegion draft,
  ) {
    if (!draft.startSeconds.isFinite ||
        !draft.endSeconds.isFinite ||
        draft.startSeconds < 0 ||
        draft.endSeconds > project.durationSeconds) {
      throw ArgumentError('标注时间须在 0 至 ${project.durationSeconds} 秒之间。');
    }
    if (draft.endSeconds <= draft.startSeconds) {
      throw ArgumentError('结束时间必须晚于开始时间。');
    }
    if (draft.width < .01 || draft.height < .01) {
      throw ArgumentError('标注宽度和高度不能小于 0.01。');
    }
    if (!draft.x.isFinite ||
        !draft.y.isFinite ||
        !draft.width.isFinite ||
        !draft.height.isFinite ||
        draft.x < 0 ||
        draft.y < 0 ||
        draft.x + draft.width > 1 ||
        draft.y + draft.height > 1) {
      throw ArgumentError('标注不能超出画面：X、Y 不得为负，X + 宽度和 Y + 高度不能超过 1。');
    }
  }

  static void addAnnotation(
    FrameWeaveTimelineProject project,
    FrameWeaveAnnotationRegion region,
  ) {
    if (project.annotations.any((item) => item.id == region.id)) {
      throw ArgumentError('标注 ID 重复：${region.id}');
    }
    region.normalize(project.durationSeconds);
    project.annotations.add(region);
    project.selectedAnnotationId = region.id;
  }

  static void removeAnnotation(
    FrameWeaveTimelineProject project,
    String id, {
    bool cascade = false,
  }) {
    if (!project.annotations.any((item) => item.id == id)) {
      throw StateError('标注不存在：$id');
    }
    project.annotations.removeWhere((item) => item.id == id);
    // Outbox entries are historical snapshots, not live pointers to a region.
    if (cascade) {
      project.aiRequests.removeWhere((request) => request.annotationId == id);
    }
    if (project.selectedAnnotationId == id) project.selectedAnnotationId = null;
  }

  static FrameWeaveAiOptimizationRequest request(
    FrameWeaveTimelineProject project,
    FrameWeaveAnnotationRegion annotation,
    String id,
    String instruction, {
    String status = '草稿',
    String annotationStatus = '已生成请求',
  }) {
    if (instruction.trim().isEmpty) throw ArgumentError('instruction 不能为空');
    if (project.aiRequests.any((item) => item.id == id)) {
      throw ArgumentError('请求 ID 重复：$id');
    }
    annotation.aiInstruction = instruction;
    annotation.aiStatus = annotationStatus;
    final request = FrameWeaveAiOptimizationRequest(
      id: id,
      annotationId: annotation.id,
      instruction: instruction,
      status: status,
      startSeconds: annotation.startSeconds,
      endSeconds: annotation.endSeconds,
      x: annotation.x,
      y: annotation.y,
      width: annotation.width,
      height: annotation.height,
    );
    project.aiRequests.add(request);
    project.selectedAnnotationId = annotation.id;
    return request;
  }

  static Map<String, dynamic> apply(
    FrameWeaveTimelineProject project,
    Map<String, dynamic> op, {
    required String idSeed,
    required FrameWeaveTimelineAsset Function(String) image,
  }) {
    String text(String key, [String? fallback]) {
      if (!op.containsKey(key) && fallback != null) return fallback;
      final v = op[key];
      final clearable = key == 'note' || key == 'ai_instruction';
      if (v is! String || (!clearable && v.trim().isEmpty)) {
        throw ArgumentError('$key 必须是有效字符串');
      }
      return v;
    }

    double number(String key, [double? fallback]) {
      if (!op.containsKey(key) && fallback != null) return fallback;
      final v = op[key];
      if (v is! num || !v.isFinite) throw ArgumentError('$key 必须是有限数值');
      return v.toDouble();
    }

    bool flag(String key, {required bool fallback}) {
      if (!op.containsKey(key)) return fallback;
      final v = op[key];
      if (v is! bool) throw ArgumentError('$key 必须是布尔值');
      return v;
    }

    int integer(String key, int fallback) {
      if (!op.containsKey(key)) return fallback;
      final v = op[key];
      if (v is! num || !v.isFinite || v.toInt() != v) {
        throw ArgumentError('$key 必须是整数');
      }
      return v.toInt();
    }

    void range(double start, double end) {
      if (start < 0 || end <= start || end > project.durationSeconds + 1e-6) {
        throw ArgumentError(
          '无效时间范围 $start–$end，课程时长 ${project.durationSeconds}',
        );
      }
    }

    String? validatedTrackId(FrameWeaveTimelineTrackKind expectedKind) {
      if (!op.containsKey('track_id')) return null;
      final target = _track(project, text('track_id'));
      if (target.kind != expectedKind) {
        throw ArgumentError('图层类型不匹配，需要${expectedKind.label}图层');
      }
      return target.id;
    }

    FrameWeaveAnnotationRegion annotation() {
      final id = text('annotation_id');
      return project.annotations.firstWhere(
        (a) => a.id == id,
        orElse: () => throw StateError('标注不存在：$id'),
      );
    }

    final type = text('type');
    for (final key in ['x', 'y', 'width', 'height', 'opacity', 'volume']) {
      if (!op.containsKey(key)) continue;
      final value = number(key);
      if (value < 0 ||
          value > 1 ||
          ((key == 'width' || key == 'height') && value == 0)) {
        throw ArgumentError('$key 超出有效范围');
      }
    }
    switch (type) {
      case 'trim_clip':
        final id = text('clip_id');
        final clip = project.clips.firstWhere(
          (c) => c.id == id,
          orElse: () => throw StateError('片段不存在：$id'),
        );
        final before = clip.toJson();
        if (![
          'start_seconds',
          'end_seconds',
          'left_by',
          'right_by',
        ].any(op.containsKey)) {
          throw ArgumentError('请提供裁剪范围或裁剪量');
        }
        final start =
            number('start_seconds', clip.startSeconds) + number('left_by', 0);
        final end =
            number('end_seconds', clip.endSeconds) - number('right_by', 0);
        range(start, end);
        final minimum = number(
          'minimum_duration',
          FrameWeaveTimelineClip.minimumDuration,
        );
        if (minimum <= 0 || minimum > end - start + 1e-6) {
          throw ArgumentError('minimum_duration 不合法');
        }
        trim(clip, start, end, minimum: minimum);
        clip.normalize(project.durationSeconds);
        return {
          'type': type,
          'before': before,
          'after': clip.toJson(),
          'clip': clip.toJson(),
        };
      case 'add_image_overlay':
        final asset = image(text('asset_id'));
        final start = number('start_seconds');
        final duration = number('duration_seconds');
        range(start, start + duration);
        if (duration < FrameWeaveTimelineClip.minimumDuration) {
          throw ArgumentError('duration_seconds 小于片段最短时长');
        }
        final zIndex = integer('z_index', 1);
        final x = number('x', 0);
        final y = number('y', 0);
        final width = number('width', 1 - x);
        final height = number('height', 1 - y);
        if (width < .05 || height < .05 || x + width > 1 || y + height > 1) {
          throw ArgumentError('叠加图片的宽高不能小于 0.05，且不得超出画面。');
        }
        final targetTrackId = validatedTrackId(
          FrameWeaveTimelineTrackKind.image,
        );
        final findFreeTrack = flag('find_free_track', fallback: false);
        final clip = FrameWeaveTimelineClip(
          id: text('clip_id', 'image-$idSeed'),
          assetId: asset.id,
          label: text('label', asset.label),
          path: asset.path,
          kind: FrameWeaveTimelineAssetKind.image,
          trackId: targetTrackId,
          startSeconds: start,
          durationSeconds: duration,
          x: x,
          y: y,
          width: width,
          height: height,
          opacity: number('opacity', 1),
          zIndex: zIndex,
        );
        addClip(project, clip, findFreeTrack: findFreeTrack);
        return {'type': type, 'clip': clip.toJson()};
      case 'add_text_clip':
        final kindName = text('kind', 'text');
        final clipKind = switch (kindName) {
          'text' => FrameWeaveTimelineAssetKind.text,
          'subtitle' => FrameWeaveTimelineAssetKind.subtitle,
          _ => throw ArgumentError('kind 必须是 text 或 subtitle'),
        };
        final content = text('text');
        final start = number('start_seconds');
        final duration = number('duration_seconds');
        range(start, start + duration);
        if (duration < FrameWeaveTimelineClip.minimumDuration) {
          throw ArgumentError('duration_seconds 小于片段最短时长');
        }
        final zIndex = integer('z_index', 2);
        final isSubtitle = clipKind == FrameWeaveTimelineAssetKind.subtitle;
        final x = number('x', isSubtitle ? 0.06 : 0.1);
        final y = number('y', isSubtitle ? 0.78 : 0.15);
        final defaultWidth = !op.containsKey('x')
            ? (isSubtitle ? 0.88 : 0.8)
            : 1 - x;
        final defaultHeight = !op.containsKey('y')
            ? (isSubtitle ? 0.16 : 0.24)
            : 1 - y;
        final width = number('width', defaultWidth);
        final height = number('height', defaultHeight);
        if (width < .05 ||
            height < .05 ||
            x + width > 1 + 1e-9 ||
            y + height > 1 + 1e-9) {
          throw ArgumentError('文字片段的宽高不能小于 0.05，且不得超出画面。');
        }
        final expectedTrackKind = isSubtitle
            ? FrameWeaveTimelineTrackKind.subtitle
            : FrameWeaveTimelineTrackKind.text;
        final targetTrackId = validatedTrackId(expectedTrackKind);
        final findFreeTrack = flag('find_free_track', fallback: true);
        final trimmed = content.trim();
        final defaultLabel = trimmed.runes.length <= 24
            ? trimmed
            : '${String.fromCharCodes(trimmed.runes.take(24))}…';
        final clip = FrameWeaveTimelineClip(
          id: text('clip_id', '$kindName-$idSeed'),
          assetId: '',
          label: text('label', defaultLabel),
          path: '',
          text: content,
          kind: clipKind,
          trackId: targetTrackId,
          startSeconds: start,
          durationSeconds: duration,
          x: x,
          y: y,
          width: math.min(width, 1 - x),
          height: math.min(height, 1 - y),
          opacity: number('opacity', 1),
          zIndex: zIndex,
        );
        addClip(project, clip, findFreeTrack: findFreeTrack);
        return {'type': type, 'clip': clip.toJson()};
      case 'set_mix_volume':
        if (op.containsKey('track_id') == op.containsKey('clip_id')) {
          throw ArgumentError('请提供且仅提供 track_id 或 clip_id');
        }
        if (!op.containsKey('volume') && !op.containsKey('muted')) {
          throw ArgumentError('请至少提供 volume 或 muted');
        }
        final nextVolume = op.containsKey('volume') ? number('volume') : null;
        final nextMuted = op.containsKey('muted')
            ? flag('muted', fallback: false)
            : null;
        if (op.containsKey('track_id')) {
          final track = _track(project, text('track_id'));
          if (!track.kind.hasSound) {
            throw ArgumentError('该图层不支持音量调节：${track.id}');
          }
          final before = track.toJson();
          if (nextVolume != null) track.volume = nextVolume;
          if (nextMuted != null) track.muted = nextMuted;
          return {
            'type': type,
            'target': 'track',
            'before': before,
            'after': track.toJson(),
            'track': track.toJson(),
          };
        }
        final clipId = text('clip_id');
        final clip = project.clips.firstWhere(
          (c) => c.id == clipId,
          orElse: () => throw StateError('片段不存在：$clipId'),
        );
        _requireUnlocked(clip);
        if (!clip.trackKind.hasSound) {
          throw ArgumentError('该片段不支持音量调节：$clipId');
        }
        final before = clip.toJson();
        if (nextVolume != null) clip.volume = nextVolume;
        if (nextMuted != null) clip.muted = nextMuted;
        clip.normalize(project.durationSeconds);
        return {
          'type': type,
          'target': 'clip',
          'before': before,
          'after': clip.toJson(),
          'clip': clip.toJson(),
        };
      case 'move_clips_to_track':
        final rawIds = op['clip_ids'];
        if (rawIds is! List || rawIds.isEmpty) {
          throw ArgumentError('clip_ids 必须是包含至少一个片段 ID 的数组');
        }
        final ids = <String>[];
        final seen = <String>{};
        for (final item in rawIds) {
          if (item is! String || item.trim().isEmpty) {
            throw ArgumentError('clip_ids 包含无效片段 ID');
          }
          if (seen.add(item)) ids.add(item);
        }
        final clips = [
          for (final id in ids)
            project.clips.firstWhere(
              (c) => c.id == id,
              orElse: () => throw StateError('片段不存在：$id'),
            ),
        ];
        final targetId = text('target_track_id');
        final beforeTracks = {
          for (final clip in clips) clip.id: project.trackFor(clip).id,
        };
        moveToTrack(project, clips, targetId);
        return {
          'type': type,
          'target_track_id': targetId,
          'moved_clip_ids': ids,
          'before_tracks': beforeTracks,
          'clips': [for (final clip in clips) clip.toJson()],
        };
      case 'create_annotation':
        final start = number('start_seconds');
        final end = number('end_seconds');
        range(start, end);
        final item = FrameWeaveAnnotationRegion(
          id: text('annotation_id', 'annotation-$idSeed'),
          startSeconds: start,
          endSeconds: end,
          x: number('x'),
          y: number('y'),
          width: number('width'),
          height: number('height'),
          label: text('label', '待优化区域'),
          note: text('note', ''),
          aiInstruction: text('ai_instruction', ''),
          aiStatus: text('ai_status', '待处理'),
        );
        validateAnnotation(project, item);
        addAnnotation(project, item);
        return {'type': type, 'annotation': item.toJson()};
      case 'update_annotation':
        final item = annotation();
        final before = item.toJson();
        final start = number('start_seconds', item.startSeconds);
        final end = number('end_seconds', item.endSeconds);
        range(start, end);
        item.setTimeRange(start: start, end: end);
        item.setRegion(
          x: number('x', item.x),
          y: number('y', item.y),
          width: number('width', item.width),
          height: number('height', item.height),
        );
        item.label = text('label', item.label);
        item.note = text('note', item.note);
        item.aiInstruction = text('ai_instruction', item.aiInstruction);
        item.aiStatus = text('ai_status', item.aiStatus);
        validateAnnotation(project, item);
        item.normalize(project.durationSeconds);
        project.selectedAnnotationId = item.id;
        return {
          'type': type,
          'before': before,
          'after': item.toJson(),
          'annotation': item.toJson(),
        };
      case 'delete_annotation':
        final id = text('annotation_id');
        removeAnnotation(
          project,
          id,
          cascade: flag('cascade', fallback: false),
        );
        return {'type': type, 'deleted_annotation_id': id};
      case 'create_ai_request':
        final item = annotation();
        final result = request(
          project,
          item,
          text('request_id', 'request-$idSeed'),
          text('instruction'),
          status: text('status', '草稿'),
          annotationStatus: text('annotation_status', '已生成请求'),
        );
        return {
          'type': type,
          'ai_request': result.toJson(),
          'annotation': item.toJson(),
        };
      default:
        throw ArgumentError('Unknown edit operation $type');
    }
  }
}
