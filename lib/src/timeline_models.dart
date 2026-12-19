import 'dart:math' as math;

enum FrameWeaveTimelineAssetKind { video, image, audio, text, subtitle }

enum FrameWeaveTimelineTrackKind {
  video('视频'),
  image('图片'),
  text('文字'),
  subtitle('字幕'),
  audio('音频');

  const FrameWeaveTimelineTrackKind(this.label);
  final String label;

  bool get hasSound => this == video || this == audio;
}

/// A row is identified independently of its kind and current position.
class FrameWeaveTimelineTrack {
  FrameWeaveTimelineTrack({
    required this.id,
    required this.kind,
    required this.label,
    this.hidden = false,
    this.muted = false,
    this.volume = 1,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory FrameWeaveTimelineTrack.fromJson(Object? value) {
    final map = _asMap(value);
    final id = _asString(map['id']);
    final kind = FrameWeaveTimelineTrackKind.values
        .where((item) => item.name == map['kind'])
        .firstOrNull;
    if (id.isEmpty || kind == null) {
      throw const FormatException('图层 ID 或类型无效');
    }
    return FrameWeaveTimelineTrack(
      id: id,
      kind: kind,
      label: _asString(map['label'], fallback: kind.label),
      hidden: _asBool(map['hidden']),
      muted: _asBool(map['muted']),
      volume: _volume(map['volume']),
      extra: _withoutKnownKeys(map, const {
        'id',
        'kind',
        'label',
        'hidden',
        'muted',
        'volume',
      }),
    );
  }

  final String id;
  final FrameWeaveTimelineTrackKind kind;
  String label;
  bool hidden;
  bool muted;
  double volume;
  final Map<String, dynamic> extra;

  FrameWeaveTimelineTrack copy() => FrameWeaveTimelineTrack(
    id: id,
    kind: kind,
    label: label,
    hidden: hidden,
    muted: muted,
    volume: volume,
    extra: extra,
  );

  Map<String, dynamic> toJson() => {
    ..._cloneMap(extra),
    'id': id,
    'kind': kind.name,
    'label': label,
    if (hidden) 'hidden': true,
    if (muted) 'muted': true,
    if (volume != 1) 'volume': volume,
  };
}

double _volume(Object? value) {
  final gain = _asDouble(value, fallback: 1);
  if (gain < 0 || gain > 1) throw const FormatException('音量须在 0 到 1 之间');
  return gain;
}

class FrameWeaveTimelineAsset {
  FrameWeaveTimelineAsset({
    required this.id,
    required this.label,
    required this.path,
    required this.kind,
    required this.exists,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory FrameWeaveTimelineAsset.fromJson(Object? value) {
    final map = _asMap(value);
    return FrameWeaveTimelineAsset(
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
  final FrameWeaveTimelineAssetKind kind;
  final bool exists;
  final Map<String, dynamic> extra;

  FrameWeaveTimelineTrackKind get trackKind =>
      FrameWeaveTimelineTrackKind.values.byName(kind.name);

  Map<String, dynamic> toJson() => {
    ..._cloneMap(extra),
    'id': id,
    'label': label,
    'path': path,
    'kind': kind.name,
    'exists': exists,
  };
}

class FrameWeaveTimelineClip {
  FrameWeaveTimelineClip({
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
    this.trackId,
    this.muted = false,
    this.volume = 1,
    this.locked = false,
    this.hidden = false,
    this.text,
    Map<String, dynamic>? extra,
  }) : extra = _cloneMap(extra);

  factory FrameWeaveTimelineClip.fromJson(Object? value) {
    final map = _asMap(value);
    return FrameWeaveTimelineClip(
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
      trackId: map['trackId'] == null ? null : _asString(map['trackId']),
      muted: _asBool(map['muted']),
      volume: _volume(map['volume']),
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
        'trackId',
        'muted',
        'volume',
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
  FrameWeaveTimelineAssetKind kind;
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
  String? trackId;
  bool muted;
  double volume;
  bool locked;
  bool hidden;
  String? text;
  final Map<String, dynamic> extra;

  double get endSeconds => startSeconds + durationSeconds;

  double get effectiveSourceOutSeconds =>
      sourceOutSeconds ?? sourceInSeconds + durationSeconds;

  bool isVisibleAt(double seconds) =>
      !hidden && seconds >= startSeconds && seconds < endSeconds;

  FrameWeaveTimelineTrackKind get trackKind =>
      FrameWeaveTimelineTrackKind.values.byName(kind.name);

  FrameWeaveTimelineClip copy() => FrameWeaveTimelineClip(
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
    trackId: trackId,
    muted: muted,
    volume: volume,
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
        kind == FrameWeaveTimelineAssetKind.video ||
        kind == FrameWeaveTimelineAssetKind.audio;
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
    // A detached stream can have less than 100 ms left after the source
    // in-point. Never move this trim earlier merely to meet a drag minimum.
    final span = effectiveSourceOutSeconds - sourceInSeconds;
    final retained = trackKind.hasSound && sourceOutSeconds != null && span > 0
        ? math.min(minimumDuration, span)
        : minimumDuration;
    final minimum = math.min(
      _effectiveMinimum(retained),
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
    volume = _volume(volume);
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
    if (trackId != null) 'trackId': trackId,
    if (muted) 'muted': true,
    if (volume != 1) 'volume': volume,
    if (locked) 'locked': true,
    if (hidden) 'hidden': true,
    if (text != null) 'text': text,
  };
}

class FrameWeaveAnnotationRegion {
  FrameWeaveAnnotationRegion({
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

  factory FrameWeaveAnnotationRegion.fromJson(Object? value) {
    final map = _asMap(value);
    return FrameWeaveAnnotationRegion(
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

  FrameWeaveAnnotationRegion copy() => FrameWeaveAnnotationRegion(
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

class FrameWeaveAiOptimizationRequest {
  FrameWeaveAiOptimizationRequest({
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

  factory FrameWeaveAiOptimizationRequest.fromJson(Object? value) {
    final map = _asMap(value);
    final region = _asMap(map['region']);
    return FrameWeaveAiOptimizationRequest(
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

  FrameWeaveAiOptimizationRequest copy() => FrameWeaveAiOptimizationRequest(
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

class FrameWeaveTimelineProject {
  FrameWeaveTimelineProject({
    required this.durationSeconds,
    required this.canvasWidth,
    required this.canvasHeight,
    required this.fps,
    required this.clips,
    required this.annotations,
    required this.aiRequests,
    List<FrameWeaveTimelineTrack>? tracks,
    this.selectedAnnotationId,
    Map<String, dynamic>? extra,
  }) : _tracks = tracks?.toList(),
       extra = _cloneMap(extra);

  factory FrameWeaveTimelineProject.empty() => FrameWeaveTimelineProject(
    durationSeconds: 30,
    canvasWidth: 1920,
    canvasHeight: 1080,
    fps: 30,
    clips: [],
    annotations: [],
    aiRequests: [],
  );

  factory FrameWeaveTimelineProject.fromJson(Object? value) {
    final map = _asMap(value);
    if (map.containsKey('tracks') && map['tracks'] is! List) {
      throw const FormatException('时间线图层列表无效');
    }
    final tracks = (map['tracks'] as List?)
        ?.map(FrameWeaveTimelineTrack.fromJson)
        .toList();
    final clips = _asList(map['clips'])
        .map(FrameWeaveTimelineClip.fromJson)
        .toList();
    final annotationData = _asList(map['annotations']);
    final annotations = annotationData
        .map(FrameWeaveAnnotationRegion.fromJson)
        .toList();
    final aiRequests = _asList(map['aiRequests'])
        .map(FrameWeaveAiOptimizationRequest.fromJson)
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
    return FrameWeaveTimelineProject(
      durationSeconds: duration,
      canvasWidth: _asInt(map['canvasWidth'], fallback: 1920),
      canvasHeight: _asInt(map['canvasHeight'], fallback: 1080),
      fps: _asDouble(map['fps'], fallback: 30),
      tracks: tracks,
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
        'tracks',
        'clips',
        'annotations',
        'aiRequests',
        'selectedAnnotationId',
      }),
    ).._bindTracks();
  }

  static const int currentSchemaVersion = 3;

  double durationSeconds;
  int canvasWidth;
  int canvasHeight;
  double fps;
  List<FrameWeaveTimelineClip> clips;
  List<FrameWeaveAnnotationRegion> annotations;
  List<FrameWeaveAiOptimizationRequest> aiRequests;
  String? selectedAnnotationId;
  final Map<String, dynamic> extra;

  /// UI order, frontmost first. A save or an edit never sorts these rows.
  List<FrameWeaveTimelineTrack>? _tracks;
  List<FrameWeaveTimelineTrack> get tracks => _tracks ??= _legacyTracks();

  // Old projects interleaved kinds by zIndex. An image below the video and an
  // image above it must migrate to distinct rows, not one generic image row.
  List<FrameWeaveTimelineTrack> _legacyTracks() {
    final levels = <(FrameWeaveTimelineTrackKind, int)>{
      for (final clip in clips) (clip.trackKind, clip.zIndex),
    };
    for (final kind in FrameWeaveTimelineTrackKind.values) {
      if (!levels.any((level) => level.$1 == kind)) levels.add((kind, 0));
    }
    final ordered = levels.toList()
      ..sort((a, b) {
        if (a.$1 != b.$1) {
          if (a.$1 == FrameWeaveTimelineTrackKind.audio) return 1;
          if (b.$1 == FrameWeaveTimelineTrackKind.audio) return -1;
        }
        final depth = b.$2.compareTo(a.$2);
        return depth != 0 ? depth : b.$1.index.compareTo(a.$1.index);
      });
    final counts = <FrameWeaveTimelineTrackKind, int>{};
    return ordered.map((level) {
      final (kind, z) = level;
      final n = counts[kind] = (counts[kind] ?? 0) + 1;
      return FrameWeaveTimelineTrack(
        id: 'track-${kind.name}-$z',
        kind: kind,
        label: n == 1 ? kind.label : '${kind.label} $n',
      );
    }).toList();
  }

  FrameWeaveTimelineTrack trackFor(FrameWeaveTimelineClip clip) {
    final kind = clip.trackKind;
    final id = clip.trackId ?? 'track-${kind.name}-${clip.zIndex}';
    final track = tracks.where((item) => item.id == id).firstOrNull;
    if (track != null && track.kind == kind) return track;
    if (clip.trackId == null) {
      final fallback = tracks.where((item) => item.kind == kind).firstOrNull;
      if (fallback != null) return fallback;
    }
    throw FormatException('片段 ${clip.id} 的图层不存在或类型不匹配：$id');
  }

  void _bindTracks() {
    final ids = <String>{};
    for (final track in tracks) {
      if (track.id.trim().isEmpty || !ids.add(track.id)) {
        throw FormatException('图层 ID 为空或重复：${track.id}');
      }
      track.volume = _volume(track.volume);
    }
    for (final clip in clips) {
      clip.trackId = trackFor(clip).id;
    }
    // A partial, explicit stack may omit kinds that have no clips yet.
    for (final kind in FrameWeaveTimelineTrackKind.values) {
      if (tracks.any((track) => track.kind == kind)) continue;
      var n = 0;
      while (ids.contains('track-${kind.name}-$n')) {
        n++;
      }
      tracks.add(
        FrameWeaveTimelineTrack(
          id: 'track-${kind.name}-$n',
          kind: kind,
          label: kind.label,
        ),
      );
    }
  }

  double audioGainFor(FrameWeaveTimelineClip clip) {
    if (clip.hidden || clip.muted || !clip.trackKind.hasSound) return 0;
    final track = trackFor(clip);
    if (track.hidden || track.muted) return 0;
    return (track.volume * clip.volume).clamp(0.0, 1.0).toDouble();
  }

  Iterable<FrameWeaveTimelineClip> get visibleClips =>
      clips.where((clip) => !clip.hidden && !trackFor(clip).hidden);

  /// Both compositors paint back to front. zIndex breaks ties *within* a row;
  /// it must never override a row the user has explicitly moved.
  Iterable<FrameWeaveTimelineClip> layersWhere(
    bool Function(FrameWeaveTimelineClip) include,
  ) {
    final order = {
      for (final (index, track) in tracks.indexed)
        if (!track.hidden) track.id: index,
    };
    final layers = <(int, int, FrameWeaveTimelineClip)>[];
    for (final (i, clip) in clips.indexed) {
      if (clip.hidden) continue;
      final row = order[clip.trackId ?? trackFor(clip).id];
      if (row != null && include(clip)) layers.add((row, i, clip));
    }
    layers.sort((a, b) {
      final row = b.$1.compareTo(a.$1);
      if (row != 0) return row;
      final depth = a.$3.zIndex.compareTo(b.$3.zIndex);
      return depth != 0 ? depth : a.$2.compareTo(b.$2);
    });
    return layers.map((entry) => entry.$3);
  }

  FrameWeaveTimelineProject copy() => FrameWeaveTimelineProject(
    durationSeconds: durationSeconds,
    canvasWidth: canvasWidth,
    canvasHeight: canvasHeight,
    fps: fps,
    tracks: _tracks?.map((track) => track.copy()).toList(),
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
    _bindTracks();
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
      'tracks': tracks.map((track) => track.toJson()).toList(),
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

FrameWeaveTimelineAssetKind _assetKindFromJson(Object? value) {
  switch ('$value') {
    case 'video':
      return FrameWeaveTimelineAssetKind.video;
    case 'image':
      return FrameWeaveTimelineAssetKind.image;
    case 'audio':
      return FrameWeaveTimelineAssetKind.audio;
    case 'subtitle':
      return FrameWeaveTimelineAssetKind.subtitle;
    default:
      return FrameWeaveTimelineAssetKind.text;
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
