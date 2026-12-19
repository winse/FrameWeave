import 'dart:math' as math;

enum BootcampTimelineAssetKind { video, image, audio, text, subtitle }

enum BootcampTimelineTrackKind { video, image, text, subtitle, audio }

class BootcampTimelineAsset {
  BootcampTimelineAsset({
    required this.id,
    required this.label,
    required this.path,
    required this.kind,
    required this.exists,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory BootcampTimelineAsset.fromJson(Object? value) {
    final map = _asMap(value);
    return BootcampTimelineAsset(
      id: _asString(map['id']),
      label: _asString(map['label'], fallback: '未命名素材'),
      path: _asString(map['path']),
      kind: _assetKindFromJson(map['kind']),
      exists: _asBool(map['exists']),
      extra: _withoutKnownKeys(map, const {
        'id',
        'label',
        'path',
        'kind',
        'exists',
      }),
    );
  }

  final String id;
  final String label;
  final String path;
  final BootcampTimelineAssetKind kind;
  final bool exists;
  final Map<String, dynamic> extra;

  BootcampTimelineTrackKind get trackKind {
    switch (kind) {
      case BootcampTimelineAssetKind.video:
        return BootcampTimelineTrackKind.video;
      case BootcampTimelineAssetKind.image:
        return BootcampTimelineTrackKind.image;
      case BootcampTimelineAssetKind.audio:
        return BootcampTimelineTrackKind.audio;
      case BootcampTimelineAssetKind.text:
        return BootcampTimelineTrackKind.text;
      case BootcampTimelineAssetKind.subtitle:
        return BootcampTimelineTrackKind.subtitle;
    }
  }

  Map<String, dynamic> toJson() => {
    ..._cloneMap(extra),
    'id': id,
    'label': label,
    'path': path,
    'kind': kind.name,
    'exists': exists,
  };
}

class BootcampTimelineClip {
  BootcampTimelineClip({
    required this.id,
    required this.assetId,
    required this.label,
    required this.path,
    required this.kind,
    required this.startSeconds,
    required this.durationSeconds,
    this.sourceInSeconds = 0,
    this.sourceOutSeconds,
    this.sourceDurationSeconds,
    this.x = 0,
    this.y = 0,
    this.width = 1,
    this.height = 1,
    this.opacity = 1,
    this.zIndex = 0,
    this.locked = false,
    this.hidden = false,
    this.text,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory BootcampTimelineClip.fromJson(Object? value) {
    final map = _asMap(value);
    return BootcampTimelineClip(
      id: _asString(
        map['id'],
        fallback: 'clip-${DateTime.now().microsecondsSinceEpoch}',
      ),
      assetId: _asString(map['assetId']),
      label: _asString(map['label'], fallback: '未命名素材'),
      path: _asString(map['path']),
      kind: _assetKindFromJson(map['kind']),
      startSeconds: _asDouble(map['startSeconds']),
      durationSeconds: math.max(
        _minimumClipDuration,
        _asDouble(map['durationSeconds'], fallback: 1),
      ),
      sourceInSeconds: _asDouble(map['sourceInSeconds']),
      sourceOutSeconds: map['sourceOutSeconds'] == null
          ? null
          : _asDouble(map['sourceOutSeconds']),
      sourceDurationSeconds: map['sourceDurationSeconds'] == null
          ? null
          : _asDouble(map['sourceDurationSeconds']),
      x: _asDouble(map['x']),
      y: _asDouble(map['y']),
      width: _asDouble(map['width'], fallback: 1),
      height: _asDouble(map['height'], fallback: 1),
      opacity: _asDouble(map['opacity'], fallback: 1),
      zIndex: _asInt(map['zIndex']),
      locked: _asBool(map['locked']),
      hidden: _asBool(map['hidden']),
      text: map['text'] == null ? null : _asString(map['text']),
      extra: _withoutKnownKeys(map, const {
        'id',
        'assetId',
        'label',
        'path',
        'kind',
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
        'locked',
        'hidden',
        'text',
      }),
    );
  }

  static const double minimumDuration = _minimumClipDuration;

  String id;
  String assetId;
  String label;
  String path;
  BootcampTimelineAssetKind kind;
  double startSeconds;
  double durationSeconds;
  double sourceInSeconds;
  double? sourceOutSeconds;
  double? sourceDurationSeconds;
  double x;
  double y;
  double width;
  double height;
  double opacity;
  int zIndex;
  bool locked;
  bool hidden;
  String? text;
  final Map<String, dynamic> extra;

  double get endSeconds => startSeconds + durationSeconds;

  double get effectiveSourceOutSeconds =>
      sourceOutSeconds ?? sourceInSeconds + durationSeconds;

  bool isVisibleAt(double seconds) =>
      !hidden && seconds >= startSeconds && seconds < endSeconds;

  BootcampTimelineTrackKind get trackKind {
    switch (kind) {
      case BootcampTimelineAssetKind.video:
        return BootcampTimelineTrackKind.video;
      case BootcampTimelineAssetKind.image:
        return BootcampTimelineTrackKind.image;
      case BootcampTimelineAssetKind.audio:
        return BootcampTimelineTrackKind.audio;
      case BootcampTimelineAssetKind.text:
        return BootcampTimelineTrackKind.text;
      case BootcampTimelineAssetKind.subtitle:
        return BootcampTimelineTrackKind.subtitle;
    }
  }

  BootcampTimelineClip copy() => BootcampTimelineClip(
    id: id,
    assetId: assetId,
    label: label,
    path: path,
    kind: kind,
    startSeconds: startSeconds,
    durationSeconds: durationSeconds,
    sourceInSeconds: sourceInSeconds,
    sourceOutSeconds: sourceOutSeconds,
    sourceDurationSeconds: sourceDurationSeconds,
    x: x,
    y: y,
    width: width,
    height: height,
    opacity: opacity,
    zIndex: zIndex,
    locked: locked,
    hidden: hidden,
    text: text,
    extra: extra,
  );

  /// Moves the left edge by [seconds] while preserving the right edge.
  ///
  /// Positive values crop the beginning of the source. Negative values extend
  /// a previously cropped beginning when source bounds allow it.
  double trimLeftBy(
    double seconds, {
    double minimumDuration = _minimumClipDuration,
  }) {
    final oldStart = startSeconds;
    final requestedStart = startSeconds + seconds;
    setTimelineRange(
      start: requestedStart,
      end: endSeconds,
      minimumDuration: minimumDuration,
    );
    return startSeconds - oldStart;
  }

  /// Moves the right edge by [seconds] while preserving the left edge.
  ///
  /// Positive values crop the end of the source. Negative values extend a
  /// previously cropped end when source bounds allow it.
  double trimRightBy(
    double seconds, {
    double minimumDuration = _minimumClipDuration,
  }) {
    final oldEnd = endSeconds;
    final requestedEnd = endSeconds - seconds;
    setTimelineRange(
      start: startSeconds,
      end: requestedEnd,
      minimumDuration: minimumDuration,
    );
    return oldEnd - endSeconds;
  }

  /// Sets both timeline edges and updates source offsets for a one-to-one clip.
  void setTimelineRange({
    required double start,
    required double end,
    double minimumDuration = _minimumClipDuration,
  }) {
    final minimum = _effectiveMinimum(minimumDuration);
    final timedSource =
        kind == BootcampTimelineAssetKind.video ||
        kind == BootcampTimelineAssetKind.audio;
    final earliest = timedSource
        ? math.max(0.0, startSeconds - sourceInSeconds)
        : 0.0;
    var requestedStart = math.max(earliest, start);
    var requestedEnd = math.max(0.0, end);
    if (requestedEnd < requestedStart + minimum) {
      // Keep the opposite edge fixed while a trim handle crosses the
      // minimum duration. This prevents dragging the left edge from moving
      // the right edge along with it.
      if (requestedStart > startSeconds) {
        requestedStart = math.max(0.0, requestedEnd - minimum).toDouble();
      } else {
        requestedEnd = requestedStart + minimum;
      }
    }
    final requestedDuration = requestedEnd - requestedStart;
    final sourceDelta = requestedStart - startSeconds;
    var nextSourceIn = math.max(0.0, sourceInSeconds + sourceDelta).toDouble();

    final sourceDuration = sourceDurationSeconds;
    if (sourceDuration != null) {
      final maximumSourceIn = math.max(0, sourceDuration - minimum);
      nextSourceIn = nextSourceIn.clamp(0, maximumSourceIn).toDouble();
    }

    var nextDuration = requestedDuration;
    if (sourceDuration != null) {
      nextDuration = math
          .min(nextDuration, sourceDuration - nextSourceIn)
          .toDouble();
    }
    nextDuration = math.max(minimum, nextDuration).toDouble();

    startSeconds = requestedStart;
    durationSeconds = nextDuration;
    sourceInSeconds = nextSourceIn;
    if (sourceOutSeconds != null) {
      sourceOutSeconds = sourceInSeconds + durationSeconds;
    }
  }

  // A normal trim stops at 100 ms, but neither a one-frame source nor a
  // shorter project can be extended just to satisfy that editing preference.
  double _effectiveMinimum(double requested) {
    final length = sourceDurationSeconds;
    final minimum = math.max(_minimumProjectDuration, requested);
    return length != null && length > 0 ? math.min(minimum, length) : minimum;
  }

  void normalize(
    double projectDuration, {
    double minimumDuration = _minimumClipDuration,
  }) {
    final boundedProjectDuration = math.max(
      _minimumProjectDuration,
      projectDuration,
    );
    final minimum = math.min(
      _effectiveMinimum(minimumDuration),
      boundedProjectDuration,
    );
    startSeconds = startSeconds
        .clamp(0, math.max(0, boundedProjectDuration - minimum))
        .toDouble();
    durationSeconds = math.max(minimum, durationSeconds);
    durationSeconds = math.min(
      durationSeconds,
      boundedProjectDuration - startSeconds,
    );
    sourceInSeconds = math.max(0, sourceInSeconds);
    if (sourceDurationSeconds != null) {
      sourceDurationSeconds = math.max(minimum, sourceDurationSeconds!);
      sourceInSeconds = sourceInSeconds
          .clamp(0, math.max(0, sourceDurationSeconds! - minimum))
          .toDouble();
      durationSeconds = math.min(
        durationSeconds,
        sourceDurationSeconds! - sourceInSeconds,
      );
    }
    if (sourceOutSeconds != null) {
      sourceOutSeconds = math.max(sourceInSeconds + minimum, sourceOutSeconds!);
      if (sourceDurationSeconds != null) {
        sourceOutSeconds = math.min(sourceOutSeconds!, sourceDurationSeconds!);
      }
      durationSeconds = math.min(
        durationSeconds,
        sourceOutSeconds! - sourceInSeconds,
      );
    }
    durationSeconds = math.max(minimum, durationSeconds);
    if (sourceOutSeconds != null) {
      sourceOutSeconds = sourceInSeconds + durationSeconds;
    }
    x = x.clamp(0, 0.95).toDouble();
    y = y.clamp(0, 0.95).toDouble();
    width = width.clamp(0.05, math.max(0.05, 1 - x)).toDouble();
    height = height.clamp(0.05, math.max(0.05, 1 - y)).toDouble();
    opacity = opacity.clamp(0, 1).toDouble();
  }

  Map<String, dynamic> toJson() => {
    ..._cloneMap(extra),
    'id': id,
    'assetId': assetId,
    'label': label,
    'path': path,
    'kind': kind.name,
    'startSeconds': startSeconds,
    'durationSeconds': durationSeconds,
    'sourceInSeconds': sourceInSeconds,
    if (sourceOutSeconds != null) 'sourceOutSeconds': sourceOutSeconds,
    if (sourceDurationSeconds != null)
      'sourceDurationSeconds': sourceDurationSeconds,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'opacity': opacity,
    'zIndex': zIndex,
    if (locked) 'locked': true,
    if (hidden) 'hidden': true,
    if (text != null) 'text': text,
  };
}

class BootcampAnnotationRegion {
  BootcampAnnotationRegion({
    required this.id,
    required this.startSeconds,
    required this.endSeconds,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.label = '待优化区域',
    this.note = '',
    this.aiInstruction = '',
    this.aiStatus = '待处理',
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory BootcampAnnotationRegion.fromJson(Object? value) {
    final map = _asMap(value);
    return BootcampAnnotationRegion(
      id: _asString(
        map['id'],
        fallback: 'annotation-${DateTime.now().microsecondsSinceEpoch}',
      ),
      startSeconds: _asDouble(map['startSeconds']),
      endSeconds: _asDouble(map['endSeconds'], fallback: 1),
      x: _asDouble(map['x']),
      y: _asDouble(map['y']),
      width: _asDouble(map['width'], fallback: 0.2),
      height: _asDouble(map['height'], fallback: 0.2),
      label: _asString(map['label'], fallback: '待优化区域'),
      note: _asString(map['note']),
      aiInstruction: _asString(map['aiInstruction']),
      aiStatus: _asString(map['aiStatus'], fallback: '待处理'),
      extra: _withoutKnownKeys(map, const {
        'id',
        'startSeconds',
        'endSeconds',
        'x',
        'y',
        'width',
        'height',
        'label',
        'note',
        'aiInstruction',
        'aiStatus',
      }),
    );
  }

  String id;
  double startSeconds;
  double endSeconds;
  double x;
  double y;
  double width;
  double height;
  String label;
  String note;
  String aiInstruction;
  String aiStatus;
  final Map<String, dynamic> extra;

  bool isVisibleAt(double seconds) =>
      seconds >= startSeconds && seconds < endSeconds;

  void setTimeRange({required double start, required double end}) {
    startSeconds = math.max(0, start);
    endSeconds = math.max(startSeconds, end);
  }

  void setRegion({double? x, double? y, double? width, double? height}) {
    if (x != null) this.x = x;
    if (y != null) this.y = y;
    if (width != null) this.width = width;
    if (height != null) this.height = height;
  }

  void normalize(double projectDuration) {
    startSeconds = startSeconds.clamp(0, projectDuration).toDouble();
    endSeconds = endSeconds.clamp(startSeconds, projectDuration).toDouble();
    const minimumRegionWidth = 0.01;
    const minimumRegionHeight = 0.01;
    x = x.clamp(0, math.max(0, 1 - minimumRegionWidth)).toDouble();
    y = y.clamp(0, math.max(0, 1 - minimumRegionHeight)).toDouble();
    width = width
        .clamp(minimumRegionWidth, math.max(minimumRegionWidth, 1 - x))
        .toDouble();
    height = height
        .clamp(minimumRegionHeight, math.max(minimumRegionHeight, 1 - y))
        .toDouble();
  }

  BootcampAnnotationRegion copy() => BootcampAnnotationRegion(
    id: id,
    startSeconds: startSeconds,
    endSeconds: endSeconds,
    x: x,
    y: y,
    width: width,
    height: height,
    label: label,
    note: note,
    aiInstruction: aiInstruction,
    aiStatus: aiStatus,
    extra: extra,
  );

  Map<String, dynamic> toJson() => {
    ..._cloneMap(extra),
    'id': id,
    'startSeconds': startSeconds,
    'endSeconds': endSeconds,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'label': label,
    'note': note,
    'aiInstruction': aiInstruction,
    'aiStatus': aiStatus,
  };
}

class BootcampAiOptimizationRequest {
  BootcampAiOptimizationRequest({
    required this.id,
    required this.annotationId,
    required this.startSeconds,
    required this.endSeconds,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.instruction,
    this.status = '待发送',
    this.error,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory BootcampAiOptimizationRequest.fromJson(Object? value) {
    final map = _asMap(value);
    final region = _asMap(map['region']);
    return BootcampAiOptimizationRequest(
        id: _asString(
          map['id'],
          fallback: 'request-${DateTime.now().microsecondsSinceEpoch}',
        ),
        annotationId: _asString(map['annotationId']),
        startSeconds: _asDouble(map['startSeconds']),
        endSeconds: _asDouble(map['endSeconds'], fallback: 1),
        x: _asDouble(region['x']),
        y: _asDouble(region['y']),
        width: _asDouble(region['width'], fallback: 0.2),
        height: _asDouble(region['height'], fallback: 0.2),
        instruction: _asString(map['instruction']),
        status: _asString(map['status'], fallback: '待发送'),
        error: map['error'] == null ? null : _asString(map['error']),
        extra: _withoutKnownKeys(map, const {
          'id',
          'annotationId',
          'startSeconds',
          'endSeconds',
          'region',
          'instruction',
          'status',
          'error',
        }),
      )
      ..regionExtra.addAll(
        _withoutKnownKeys(region, const {'x', 'y', 'width', 'height'}),
      );
  }

  String id;
  String annotationId;
  double startSeconds;
  double endSeconds;
  double x;
  double y;
  double width;
  double height;
  String instruction;
  String status;
  String? error;
  final Map<String, dynamic> extra;
  final Map<String, dynamic> regionExtra = {};

  BootcampAiOptimizationRequest copy() => BootcampAiOptimizationRequest(
    id: id,
    annotationId: annotationId,
    startSeconds: startSeconds,
    endSeconds: endSeconds,
    x: x,
    y: y,
    width: width,
    height: height,
    instruction: instruction,
    status: status,
    error: error,
    extra: extra,
  )..regionExtra.addAll(_cloneMap(regionExtra));

  void normalize(double projectDuration) {
    startSeconds = startSeconds.clamp(0, projectDuration).toDouble();
    endSeconds = endSeconds.clamp(startSeconds, projectDuration).toDouble();
    x = x.clamp(0, 0.99).toDouble();
    y = y.clamp(0, 0.99).toDouble();
    width = width.clamp(0.01, math.max(0.01, 1 - x)).toDouble();
    height = height.clamp(0.01, math.max(0.01, 1 - y)).toDouble();
  }

  Map<String, dynamic> toJson() => {
    ..._cloneMap(extra),
    'id': id,
    'annotationId': annotationId,
    'startSeconds': startSeconds,
    'endSeconds': endSeconds,
    'region': {
      ..._cloneMap(regionExtra),
      'x': x,
      'y': y,
      'width': width,
      'height': height,
    },
    'instruction': instruction,
    'status': status,
    if (error != null) 'error': error,
  };
}

class BootcampTimelineProject {
  BootcampTimelineProject({
    required this.durationSeconds,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.fps,
    required this.clips,
    required this.annotations,
    required this.aiRequests,
    this.selectedAnnotationId,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory BootcampTimelineProject.empty() => BootcampTimelineProject(
    durationSeconds: 30,
    canvasWidth: 1920,
    canvasHeight: 1080,
    fps: 30,
    clips: [],
    annotations: [],
    aiRequests: [],
  );

  factory BootcampTimelineProject.fromJson(Object? value) {
    final map = _asMap(value);
    final clips = _asList(map['clips'])
        .map(BootcampTimelineClip.fromJson)
        .toList();
    final annotationData = _asList(map['annotations']);
    final annotations = annotationData
        .map(BootcampAnnotationRegion.fromJson)
        .toList();
    final aiRequests = _asList(map['aiRequests'])
        .map(BootcampAiOptimizationRequest.fromJson)
        .toList();
    for (final (index, annotation) in annotations.indexed) {
      // Only legacy annotations without this field need a draft suggestion.
      // An explicitly cleared instruction must not be resurrected by a replay.
      final raw = annotationData[index];
      if (raw is Map && raw['aiInstruction'] != null) continue;
      for (final request in aiRequests.reversed) {
        if (request.annotationId != annotation.id ||
            request.instruction.trim().isEmpty) {
          continue;
        }
        annotation.aiInstruction = request.instruction;
        break;
      }
    }
    final duration = math.max(
      _minimumProjectDuration,
      _asDouble(map['durationSeconds'], fallback: 30),
    );
    for (final clip in clips) {
      clip.normalize(duration);
    }
    return BootcampTimelineProject(
      durationSeconds: duration,
      canvasWidth: _asInt(map['canvasWidth'], fallback: 1920),
      canvasHeight: _asInt(map['canvasHeight'], fallback: 1080),
      fps: _asDouble(map['fps'], fallback: 30),
      clips: clips,
      annotations: annotations,
      aiRequests: aiRequests,
      selectedAnnotationId: map['selectedAnnotationId'] == null
          ? null
          : _asString(map['selectedAnnotationId']),
      extra: _withoutKnownKeys(map, const {
        'schemaVersion',
        'durationSeconds',
        'canvasWidth',
        'canvasHeight',
        'fps',
        'clips',
        'annotations',
        'aiRequests',
        'selectedAnnotationId',
      }),
    );
  }

  static const int currentSchemaVersion = 3;

  double durationSeconds;
  int canvasWidth;
  int canvasHeight;
  double fps;
  List<BootcampTimelineClip> clips;
  List<BootcampAnnotationRegion> annotations;
  List<BootcampAiOptimizationRequest> aiRequests;
  String? selectedAnnotationId;
  final Map<String, dynamic> extra;

  Iterable<BootcampTimelineClip> get visibleClips =>
      clips.where((clip) => !clip.hidden);

  /// Desktop and FFmpeg paint from bottom to top. Resolve ties by track and
  /// then by position in the project, without sorting the editable list.
  Iterable<BootcampTimelineClip> layersWhere(
    bool Function(BootcampTimelineClip) include,
  ) {
    final layers = visibleClips.where(include).indexed.toList()
      ..sort((a, b) {
        final layer = a.$2.zIndex.compareTo(b.$2.zIndex);
        if (layer != 0) return layer;
        final track = a.$2.trackKind.index.compareTo(b.$2.trackKind.index);
        return track != 0 ? track : a.$1.compareTo(b.$1);
      });
    return layers.map((entry) => entry.$2);
  }

  BootcampTimelineProject copy() => BootcampTimelineProject(
    durationSeconds: durationSeconds,
    canvasWidth: canvasWidth,
    canvasHeight: canvasHeight,
    fps: fps,
    clips: clips.map((clip) => clip.copy()).toList(),
    annotations: annotations.map((annotation) => annotation.copy()).toList(),
    aiRequests: aiRequests.map((request) => request.copy()).toList(),
    selectedAnnotationId: selectedAnnotationId,
    extra: extra,
  );

  void normalize() {
    durationSeconds = math.max(_minimumProjectDuration, durationSeconds);
    canvasWidth = math.max(1, canvasWidth);
    canvasHeight = math.max(1, canvasHeight);
    fps = math.max(1, fps);
    for (final clip in clips) {
      clip.normalize(durationSeconds);
    }
    for (final annotation in annotations) {
      annotation.normalize(durationSeconds);
    }
    for (final request in aiRequests) {
      request.normalize(durationSeconds);
    }
    clips.sort((a, b) {
      final track = a.trackKind.index.compareTo(b.trackKind.index);
      if (track != 0) return track;
      final start = a.startSeconds.compareTo(b.startSeconds);
      return start == 0 ? a.id.compareTo(b.id) : start;
    });
    if (selectedAnnotationId != null &&
        !annotations.any(
          (annotation) => annotation.id == selectedAnnotationId,
        )) {
      selectedAnnotationId = null;
    }
  }

  // Serializing a draft, diff or dry run must never sort or trim live edits.
  Map<String, dynamic> toJson() => (copy()..normalize())._snapshotJson();

  Map<String, dynamic> _snapshotJson() {
    return {
      ..._cloneMap(extra),
      'schemaVersion': currentSchemaVersion,
      'durationSeconds': durationSeconds,
      'canvasWidth': canvasWidth,
      'canvasHeight': canvasHeight,
      'fps': fps,
      'clips': clips.map((clip) => clip.toJson()).toList(),
      'annotations': annotations
          .map((annotation) => annotation.toJson())
          .toList(),
      'aiRequests': aiRequests.map((request) => request.toJson()).toList(),
      if (selectedAnnotationId != null)
        'selectedAnnotationId': selectedAnnotationId,
    };
  }
}

const double _minimumProjectDuration = 0.001;
const double _minimumClipDuration = 0.1;

BootcampTimelineAssetKind _assetKindFromJson(Object? value) {
  switch ('$value') {
    case 'video':
      return BootcampTimelineAssetKind.video;
    case 'image':
      return BootcampTimelineAssetKind.image;
    case 'audio':
      return BootcampTimelineAssetKind.audio;
    case 'subtitle':
      return BootcampTimelineAssetKind.subtitle;
    default:
      return BootcampTimelineAssetKind.text;
  }
}

Map<String, dynamic> _asMap(Object? value) {
  if (value is! Map) return <String, dynamic>{};
  return <String, dynamic>{
    for (final entry in value.entries)
      if (entry.key is String)
        entry.key as String: _cloneJsonValue(entry.value),
  };
}

List<Object?> _asList(Object? value) =>
    value is List ? List<Object?>.from(value) : const [];

Map<String, dynamic> _withoutKnownKeys(
  Map<String, dynamic> map,
  Set<String> knownKeys,
) => <String, dynamic>{
  for (final entry in map.entries)
    if (!knownKeys.contains(entry.key)) entry.key: _cloneJsonValue(entry.value),
};

Map<String, dynamic> _cloneMap(Map<String, dynamic>? value) =>
    value == null ? <String, dynamic>{} : _withoutKnownKeys(value, const {});

Object? _cloneJsonValue(Object? value) {
  if (value is Map) {
    return <String, dynamic>{
      for (final entry in value.entries)
        if (entry.key is String)
          entry.key as String: _cloneJsonValue(entry.value),
    };
  }
  if (value is List) return value.map(_cloneJsonValue).toList();
  return value;
}

String _asString(Object? value, {String fallback = ''}) =>
    value is String && value.trim().isNotEmpty ? value : fallback;

double _asDouble(Object? value, {double fallback = 0}) {
  if (value == null) return fallback;
  final number = value is num ? value.toDouble() : double.tryParse('$value');
  if (number == null || !number.isFinite) {
    throw FormatException('时间线数值无效：$value');
  }
  return number;
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value == null) return fallback;
  final number = _asDouble(value);
  if (number != number.toInt()) throw FormatException('时间线整数无效：$value');
  return number.toInt();
}

bool _asBool(Object? value, {bool fallback = false}) =>
    value is bool ? value : fallback;
