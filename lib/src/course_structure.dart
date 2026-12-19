class StudioSubtitleCue {
  const StudioSubtitleCue({
    required this.id,
    required this.index,
    required this.startSeconds,
    required this.endSeconds,
    required this.text,
    this.sourcePath = '',
  });

  final String id;
  final int index;
  final double startSeconds;
  final double endSeconds;
  final String text;
  final String sourcePath;

  int get sequence => index;

  bool contains(double seconds) =>
      seconds >= startSeconds && seconds < endSeconds;

  Map<String, dynamic> toJson({
    StudioSubtitleCue? before,
    StudioSubtitleCue? after,
    double? score,
  }) => {
    'sequence': sequence,
    'start_seconds': startSeconds,
    'end_seconds': endSeconds,
    'text': text,
    'source_path': sourcePath,
    'score': ?score,
    if (before != null && before.sourcePath == sourcePath)
      'context_before': before.text,
    if (after != null && after.sourcePath == sourcePath)
      'context_after': after.text,
  };
}

class StudioPart {
  const StudioPart({
    required this.id,
    required this.number,
    required this.title,
    required this.sceneIds,
    this.pauseAfterSeconds = 0,
    this.transition = '',
  });

  final String id;
  final int number;
  final String title;
  final List<String> sceneIds;
  final double pauseAfterSeconds;
  final String transition;
}

class StudioScene {
  const StudioScene({
    required this.id,
    required this.number,
    required this.title,
    required this.startSeconds,
    required this.endSeconds,
    this.partId = '',
    this.partNumber = 0,
    this.partTitle = '',
    this.objective = '',
    this.visualAnchor = '',
    this.narration = '',
    this.subtitleHighlights = const [],
    this.checks = const [],
    this.reviewStatus = '',
    this.reviewSummary = '',
    this.issueIds = const [],
    this.reviewIssueCount = 0,
  });

  final String id;
  final int number;
  final String title;
  final double startSeconds;
  final double endSeconds;
  final String partId;
  final int partNumber;
  final String partTitle;
  final String objective;
  final String visualAnchor;
  final String narration;
  final List<String> subtitleHighlights;
  final List<String> checks;
  final String reviewStatus;
  final String reviewSummary;
  final List<String> issueIds;
  final int reviewIssueCount;

  double get durationSeconds =>
      (endSeconds - startSeconds).clamp(0, double.infinity);

  bool contains(double seconds) =>
      seconds >= startSeconds && seconds < endSeconds;
}

class StudioReviewIssue {
  const StudioReviewIssue({
    required this.id,
    required this.title,
    required this.description,
    required this.kind,
    required this.severity,
    required this.status,
    required this.startSeconds,
    required this.endSeconds,
    this.sceneId = '',
  });

  final String id;
  final String sceneId;
  final String title;
  final String description;
  final String kind;
  final String severity;
  final String status;
  final double startSeconds;
  final double endSeconds;
}

class StudioCourseStructure {
  const StudioCourseStructure({
    required this.parts,
    required this.scenes,
    required this.reviewIssues,
  });

  final List<StudioPart> parts;
  final List<StudioScene> scenes;
  final List<StudioReviewIssue> reviewIssues;

  factory StudioCourseStructure.fromMetadata(
    Map<String, dynamic> metadata, {
    required double durationSeconds,
  }) {
    final rawParts = _asList(metadata['scriptParts']);
    final rawScenes = _asList(metadata['scriptScenes']);
    final rawAlignment = _asList(_asMap(metadata['alignmentReview'])['scenes']);
    final rawIssues = _asList(metadata['reviewIssues']);

    final parts =
        rawParts
            .map((value) {
              final map = _asMap(value);
              return StudioPart(
                id: _asString(map['id']),
                number: _asInt(map['number']),
                title: _asString(map['title'], fallback: '未命名 Part'),
                sceneIds: _asList(map['sceneIds'])
                    .map(_asString)
                    .where((id) => id.isNotEmpty)
                    .toList(),
                pauseAfterSeconds: _asDouble(map['pauseAfterSeconds']),
                transition: _asString(map['transition']),
              );
            })
            .where((part) => part.id.isNotEmpty || part.sceneIds.isNotEmpty)
            .toList()
          ..sort((a, b) => a.number.compareTo(b.number));

    final alignmentById = <String, Map<String, dynamic>>{};
    for (final value in rawAlignment) {
      final map = _asMap(value);
      final id = _asString(map['sceneId']);
      if (id.isNotEmpty) alignmentById[id] = map;
    }

    final issues = rawIssues
        .map((value) {
          final map = _asMap(value);
          return StudioReviewIssue(
            id: _asString(map['id']),
            sceneId: _asString(map['sceneId']),
            title: _asString(map['title'], fallback: '未命名审核问题'),
            description: _asString(map['description']),
            kind: _asString(map['kind']),
            severity: _asString(map['severity']),
            status: _asString(map['status']),
            startSeconds: _asDouble(map['startSeconds']),
            endSeconds: _asDouble(map['endSeconds']),
          );
        })
        .where((issue) => issue.id.isNotEmpty)
        .toList();

    final sceneMaps = <String, Map<String, dynamic>>{};
    for (final value in rawScenes) {
      final map = _asMap(value);
      final id = _asString(map['id']);
      if (id.isNotEmpty) sceneMaps[id] = map;
    }
    for (final value in rawAlignment) {
      final map = _asMap(value);
      final id = _asString(map['sceneId']);
      if (id.isNotEmpty) {
        sceneMaps.putIfAbsent(id, () => <String, dynamic>{'id': id});
      }
    }

    final orderedIds = sceneMaps.keys.toList()
      ..sort((a, b) {
        final aNumber = _asInt(
          sceneMaps[a]!['number'],
          fallback: _sceneNumber(a),
        );
        final bNumber = _asInt(
          sceneMaps[b]!['number'],
          fallback: _sceneNumber(b),
        );
        return aNumber.compareTo(bNumber);
      });
    final limit = durationSeconds.isFinite && durationSeconds > 0
        ? durationSeconds
        : 0.0;
    var cursor = 0.0;
    final scenes = <StudioScene>[];
    for (final id in orderedIds) {
      final script = sceneMaps[id]!;
      final alignment = alignmentById[id] ?? const <String, dynamic>{};
      final part = parts.firstWhere(
        (item) => item.sceneIds.contains(id),
        orElse: () =>
            const StudioPart(id: '', number: 0, title: '', sceneIds: []),
      );
      final target = _asDouble(script['durationTargetSeconds']);
      final start = alignment.containsKey('startSeconds')
          ? _asDouble(alignment['startSeconds'])
          : cursor;
      final end = alignment.containsKey('endSeconds')
          ? _asDouble(alignment['endSeconds'])
          : start + (target > 0 ? target : 0);
      final boundedEnd = end > start ? end : start + (target > 0 ? target : 0);
      final issueIds = issues
          .where((issue) => issue.sceneId == id)
          .map((issue) => issue.id)
          .toList();
      scenes.add(
        StudioScene(
          id: id,
          number: _asInt(script['number'], fallback: _sceneNumber(id)),
          title: _asString(script['title'], fallback: id),
          startSeconds: start.clamp(0.0, limit),
          endSeconds: boundedEnd.clamp(0.0, limit),
          partId: _asString(script['partId'], fallback: part.id),
          partNumber: _asInt(script['partNumber'], fallback: part.number),
          partTitle: _asString(script['partTitle'], fallback: part.title),
          objective: _asString(script['objective']),
          visualAnchor: _asString(script['visualAnchor']),
          narration: _asString(script['narration']),
          subtitleHighlights: _asStringList(script['subtitleHighlights']),
          checks: _asStringList(script['checks']),
          reviewStatus: _asString(alignment['reviewStatus']),
          reviewSummary: _asString(alignment['reviewSummary']),
          issueIds: issueIds,
          reviewIssueCount: issueIds.length,
        ),
      );
      cursor = mathMax(cursor, boundedEnd);
    }

    if (scenes.isEmpty && limit > 0) {
      scenes.add(
        StudioScene(
          id: 'scene-01',
          number: 1,
          title: '整课',
          startSeconds: 0,
          endSeconds: limit,
        ),
      );
    }
    return StudioCourseStructure(
      parts: parts,
      scenes: scenes,
      reviewIssues: issues,
    );
  }

  StudioScene? sceneAt(double seconds) {
    for (final scene in scenes) {
      if (scene.contains(seconds)) return scene;
    }
    return null;
  }

  StudioScene? sceneById(String? id) => id == null
      ? null
      : scenes.cast<StudioScene?>().firstWhere(
          (scene) => scene?.id == id,
          orElse: () => null,
        );
}

final _cueTiming = RegExp(r'^(\S+)\s*-->\s*(\S+)(?:\s+.*)?$');
final _cueTime = RegExp(r'^(?:(\d+):)?([0-5]\d):([0-5]\d)[,.](\d{1,6})$');
final _vttMetadata = RegExp(r'^(?:NOTE|STYLE|REGION)(?:\s|$)');
final _cueMarkup = RegExp(r'<(?:/?[a-zA-Z][^<>\n]*|\d+:[\d:.]+)>');

/// Parses both SRT and WebVTT, preserving line breaks for display and search.
List<StudioSubtitleCue> parseSrt(String content, {String sourcePath = ''}) {
  final cues = <StudioSubtitleCue>[];
  final blocks = content
      .replaceFirst('\uFEFF', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split(RegExp(r'\n\s*\n'));
  for (final block in blocks) {
    final lines = block.trim().split('\n');
    if (lines.length < 2 || _vttMetadata.hasMatch(lines.first)) continue;
    final timingIndex = lines.indexWhere((line) => line.contains('-->'));
    if (timingIndex < 0 || timingIndex + 1 >= lines.length) continue;
    final timing = _cueTiming.firstMatch(lines[timingIndex].trim());
    if (timing == null) continue;
    final start = _parseCueTime(timing[1]!);
    final end = _parseCueTime(timing[2]!);
    if (start == null || end == null || end <= start) continue;
    final text = lines
        .skip(timingIndex + 1)
        .map((line) => line.replaceAll(_cueMarkup, '').trim())
        .join('\n')
        .trim();
    if (text.isEmpty) continue;
    final index = int.tryParse(lines.first.trim()) ?? cues.length + 1;
    cues.add(
      StudioSubtitleCue(
        id: 'subtitle-$index',
        index: index,
        startSeconds: start,
        endSeconds: end,
        text: text,
        sourcePath: sourcePath,
      ),
    );
  }
  cues.sort((a, b) {
    final byTime = a.startSeconds.compareTo(b.startSeconds);
    return byTime != 0 ? byTime : a.index.compareTo(b.index);
  });
  return cues;
}

double? _parseCueTime(String value) {
  final match = _cueTime.firstMatch(value);
  if (match == null) return null;
  final hours = int.tryParse(match[1] ?? '0');
  if (hours == null) return null;
  return hours * 3600.0 +
      int.parse(match[2]!) * 60 +
      int.parse(match[3]!) +
      double.parse('0.${match[4]}');
}

int _sceneNumber(String id) =>
    int.tryParse(RegExp(r'(\d+)$').firstMatch(id)?.group(1) ?? '') ?? 0;

double mathMax(double a, double b) => a > b ? a : b;

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

List<Object?> _asList(Object? value) =>
    value is List ? List<Object?>.from(value) : const [];

List<String> _asStringList(Object? value) =>
    _asList(value).map(_asString).where((item) => item.isNotEmpty).toList();

String _asString(Object? value, {String fallback = ''}) =>
    value is String && value.trim().isNotEmpty ? value.trim() : fallback;

int _asInt(Object? value, {int fallback = 0}) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? fallback;

double _asDouble(Object? value, {double fallback = 0}) =>
    value is num ? value.toDouble() : double.tryParse('$value') ?? fallback;
