import 'dart:math' as math;

import 'timeline_models.dart';

/// Edits shared by the desktop, one-shot tools and multi-operation plans.
/// The caller owns the transaction: plans run on a copy, gestures on the live
/// model with a single undo checkpoint on pointer-up.
class TimelineEdits {
  static void move(BootcampTimelineClip clip, double start, double duration) {
    _requireUnlocked(clip);
    clip.startSeconds = start
        .clamp(0, math.max(0, duration - clip.durationSeconds))
        .toDouble();
  }

  static void trim(
    BootcampTimelineClip clip,
    double start,
    double end, {
    double minimum = BootcampTimelineClip.minimumDuration,
  }) {
    _requireUnlocked(clip);
    clip.setTimelineRange(start: start, end: end, minimumDuration: minimum);
  }

  static void _requireUnlocked(BootcampTimelineClip clip) {
    if (clip.locked) throw StateError('片段已锁定：${clip.id}');
  }

  static void addClip(
    BootcampTimelineProject project,
    BootcampTimelineClip clip,
  ) {
    if (project.clips.any((item) => item.id == clip.id)) {
      throw ArgumentError('片段 ID 重复：${clip.id}');
    }
    clip.normalize(project.durationSeconds);
    project.clips.add(clip);
  }

  /// Text-field and MCP edits must not silently shift or shrink a region.
  /// Pointer gestures clamp their transient preview before committing instead.
  static void validateAnnotation(
    BootcampTimelineProject project,
    BootcampAnnotationRegion draft,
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
    BootcampTimelineProject project,
    BootcampAnnotationRegion region,
  ) {
    if (project.annotations.any((item) => item.id == region.id)) {
      throw ArgumentError('标注 ID 重复：${region.id}');
    }
    region.normalize(project.durationSeconds);
    project.annotations.add(region);
    project.selectedAnnotationId = region.id;
  }

  static void removeAnnotation(
    BootcampTimelineProject project,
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

  static BootcampAiOptimizationRequest request(
    BootcampTimelineProject project,
    BootcampAnnotationRegion annotation,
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
    final request = BootcampAiOptimizationRequest(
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
    BootcampTimelineProject project,
    Map<String, dynamic> op, {
    required String idSeed,
    required BootcampTimelineAsset Function(String) image,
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

    void range(double start, double end) {
      if (start < 0 || end <= start || end > project.durationSeconds + 1e-6) {
        throw ArgumentError(
          '无效时间范围 $start–$end，课程时长 ${project.durationSeconds}',
        );
      }
    }

    BootcampAnnotationRegion annotation() {
      final id = text('annotation_id');
      return project.annotations.firstWhere(
        (a) => a.id == id,
        orElse: () => throw StateError('标注不存在：$id'),
      );
    }

    final type = text('type');
    for (final key in ['x', 'y', 'width', 'height', 'opacity']) {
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
          BootcampTimelineClip.minimumDuration,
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
        if (duration < BootcampTimelineClip.minimumDuration) {
          throw ArgumentError('duration_seconds 小于片段最短时长');
        }
        final zIndex = op.containsKey('z_index') ? op['z_index'] : 1;
        if (zIndex is! num || !zIndex.isFinite || zIndex.toInt() != zIndex) {
          throw ArgumentError('z_index 必须是整数');
        }
        final x = number('x', 0);
        final y = number('y', 0);
        final width = number('width', 1 - x);
        final height = number('height', 1 - y);
        if (width < .05 || height < .05 || x + width > 1 || y + height > 1) {
          throw ArgumentError('叠加图片的宽高不能小于 0.05，且不得超出画面。');
        }
        final clip = BootcampTimelineClip(
          id: text('clip_id', 'image-$idSeed'),
          assetId: asset.id,
          label: text('label', asset.label),
          path: asset.path,
          kind: BootcampTimelineAssetKind.image,
          startSeconds: start,
          durationSeconds: duration,
          x: x,
          y: y,
          width: width,
          height: height,
          opacity: number('opacity', 1),
          zIndex: zIndex.toInt(),
        );
        addClip(project, clip);
        return {'type': type, 'clip': clip.toJson()};
      case 'create_annotation':
        final start = number('start_seconds');
        final end = number('end_seconds');
        range(start, end);
        final item = BootcampAnnotationRegion(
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
        if (op.containsKey('cascade') && op['cascade'] is! bool) {
          throw ArgumentError('cascade 必须是布尔值');
        }
        removeAnnotation(project, id, cascade: op['cascade'] == true);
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
