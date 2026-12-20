import 'dart:convert';

class TimelineChangeSummary {
  static Map<String, dynamic> compare(
    Map<String, dynamic>? before,
    Map<String, dynamic> after,
  ) {
    if (before == null) {
      return {
        'change_count': 0,
        'changes': const <Map<String, dynamic>>[],
        'headline': '没有可比较的基线。',
      };
    }
    final changes = <Map<String, dynamic>>[];
    _compareCollection(
      changes,
      before['clips'],
      after['clips'],
      idKey: 'id',
      kind: 'clip',
      fields: const [
        'label',
        'kind',
        'assetId',
        'path',
        'text',
        'hidden',
        'locked',
        'startSeconds',
        'durationSeconds',
        'sourceInSeconds',
        'sourceOutSeconds',
        'sourceDurationSeconds',
        'x',
        'y',
        'width',
        'height',
        'opacity',
        'zIndex',
        'trackId',
        'muted',
        'volume',
      ],
    );
    _compareCollection(
      changes,
      before['tracks'],
      after['tracks'],
      idKey: 'id',
      kind: 'track',
      fields: const ['label', 'kind', 'hidden', 'muted', 'volume'],
    );
    // Report a stack move once, without describing every row below a newly
    // inserted or removed row as a separate change.
    final oldTracks = _index(before['tracks'], 'id');
    final newTracks = _index(after['tracks'], 'id');
    final previous = oldTracks.keys.where(newTracks.containsKey).toList();
    final current = newTracks.keys.where(oldTracks.containsKey).toList();
    if (!_same(previous, current)) {
      changes.add({
        'type': 'updated',
        'target': 'track',
        'field': 'order',
        'before': oldTracks.keys.toList(),
        'after': newTracks.keys.toList(),
        'text': '图层顺序已调整（从上到下）',
      });
    }
    _compareCollection(
      changes,
      before['annotations'],
      after['annotations'],
      idKey: 'id',
      kind: 'annotation',
      fields: const [
        'label',
        'note',
        'startSeconds',
        'endSeconds',
        'x',
        'y',
        'width',
        'height',
        'aiInstruction',
        'aiStatus',
      ],
    );
    _compareCollection(
      changes,
      before['aiRequests'],
      after['aiRequests'],
      idKey: 'id',
      kind: 'ai_request',
      fields: const [
        'annotationId',
        'startSeconds',
        'endSeconds',
        'region',
        'instruction',
        'status',
        'error',
      ],
    );
    _compareValue(changes, 'durationSeconds', before, after, '课程时长');
    _compareValue(changes, 'canvasWidth', before, after, '画布宽度');
    _compareValue(changes, 'canvasHeight', before, after, '画布高度');
    _compareValue(changes, 'fps', before, after, '帧率');
    _compareValue(changes, 'selectedAnnotationId', before, after, '当前选中标注');

    final byTarget = <String, int>{};
    final reviewItems = <String>{};
    for (final change in changes) {
      final target = '${change['target'] ?? 'timeline'}';
      byTarget[target] = (byTarget[target] ?? 0) + 1;
      final fields = change['fields'];
      if (target == 'clip' &&
          fields is List &&
          fields.any(
            (field) =>
                field == 'startSeconds' ||
                field == 'durationSeconds' ||
                field == 'sourceInSeconds' ||
                field == 'sourceOutSeconds',
          )) {
        reviewItems.add('确认片段的时间范围和源入点、源出点。');
      }
      if (target == 'track' ||
          (target == 'clip' &&
              fields is List &&
              fields.any(const {'trackId', 'muted', 'volume'}.contains))) {
        reviewItems.add('确认图层叠放顺序、可见性和混音音量。');
      }
      if (target == 'annotation') {
        reviewItems.add('在预览画面确认标注区域、标签和说明。');
      }
      if (target == 'ai_request') {
        reviewItems.add('确认 AI 优化请求的指令和处理状态。');
      }
    }

    return {
      'change_count': changes.length,
      'changes': changes,
      'by_target': byTarget,
      'review_required': changes.isNotEmpty,
      'review_items': reviewItems.toList(),
      'headline': changes.isEmpty
          ? '没有检测到时间线变化。'
          : '检测到 ${changes.length} 项课程时间线变化。',
    };
  }

  static void _compareCollection(
    List<Map<String, dynamic>> changes,
    Object? beforeValue,
    Object? afterValue, {
    required String idKey,
    required String kind,
    required List<String> fields,
  }) {
    final before = _index(beforeValue, idKey);
    final after = _index(afterValue, idKey);
    for (final id in after.keys) {
      if (!before.containsKey(id)) {
        changes.add({
          'type': 'added',
          'target': kind,
          'id': id,
          'after': after[id],
          'text': '${_displayName(kind)} $id 已添加',
        });
        continue;
      }
      final beforeItem = before[id]!;
      final afterItem = after[id]!;
      final changedFields = fields
          .where((field) => !_same(beforeItem[field], afterItem[field]))
          .toList();
      if (changedFields.isNotEmpty) {
        changes.add({
          'type': 'updated',
          'target': kind,
          'id': id,
          'fields': changedFields,
          'before': beforeItem,
          'after': afterItem,
          'text': '${_displayName(kind)} $id 已更新 ${changedFields.join('、')}',
        });
      }
    }
    for (final id in before.keys) {
      if (after.containsKey(id)) continue;
      changes.add({
        'type': 'removed',
        'target': kind,
        'id': id,
        'before': before[id],
        'text': '${_displayName(kind)} $id 已删除',
      });
    }
  }

  static void _compareValue(
    List<Map<String, dynamic>> changes,
    String field,
    Map<String, dynamic> before,
    Map<String, dynamic> after,
    String label,
  ) {
    if (_same(before[field], after[field])) return;
    changes.add({
      'type': 'updated',
      'target': 'timeline',
      'field': field,
      'before': before[field],
      'after': after[field],
      'text': '$label已更新',
    });
  }

  static Map<String, Map<String, dynamic>> _index(Object? value, String idKey) {
    if (value is! List) return {};
    return {
      for (final item in value)
        if (item is Map && item[idKey] != null)
          '${item[idKey]}': Map<String, dynamic>.from(item),
    };
  }

  static bool _same(Object? left, Object? right) =>
      jsonEncode(left) == jsonEncode(right);

  static String _displayName(String kind) {
    switch (kind) {
      case 'clip':
        return 'Clip';
      case 'track':
        return '图层';
      case 'annotation':
        return '标注';
      case 'ai_request':
        return 'AI 请求';
      default:
        return kind;
    }
  }
}
