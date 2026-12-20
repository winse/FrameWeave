import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'playback_media.dart';
import 'timeline_models.dart';

/// One lesson-local playhead. The course view owns lesson offsets; only the
/// media adapter receives source times.
class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required FrameWeaveTimelineProject Function() project,
    required bool enablePreview,
    required double initialPosition,
    this._onEnded,
    PlaybackMedia Function()? createMedia,
    this.maxIdleVideoDecoders = 1,
    this.maxIdleAudioDecoders = 2,
  }) : _project = project,
       _createMedia = enablePreview
           ? createMedia ?? MediaKitPlayback.new
           : null,
       _position = initialPosition
           .clamp(0, project().durationSeconds)
           .toDouble() {
    _positionNotifier = ValueNotifier<double>(_position);
  }

  final FrameWeaveTimelineProject Function() _project;
  final PlaybackMedia Function()? _createMedia;
  final VoidCallback? _onEnded;
  final int maxIdleVideoDecoders;
  final int maxIdleAudioDecoders;
  final _decoders = <_Decoder>{};
  late final ValueNotifier<double> _positionNotifier;
  Map<FrameWeaveTimelineClip, _Cue> _mix = {};
  _Cue? _master;
  double _cut = 0;
  Timer? _clock;
  Future<void> _pending = Future.value();
  int _revision = 0;
  bool _disposed = false;
  bool _playing = false;
  double _position;
  String? _error;
  ({double start, double end})? _loop;

  double get position => _position;
  ValueListenable<double> get positionListenable => _positionNotifier;
  int get liveDecoderCount => _decoders.length;
  bool get playing => _playing;
  String? get error => _error;
  bool get looping => _loop != null;
  bool get audioReady => _mix.values.any((c) => c.ready && c.decoder.audioOnly);
  bool get videoReady => activeVideo != null;
  FrameWeaveTimelineClip? get activeVideo => _mix.values
      .where((c) => c.ready && !c.decoder.audioOnly)
      .lastOrNull
      ?.clip;
  VideoController? get videoController =>
      _mix[activeVideo]?.decoder.media.videoController;

  VideoController? videoControllerFor(FrameWeaveTimelineClip clip) {
    final cue = _mix[clip];
    return cue != null && cue.ready && !cue.decoder.audioOnly
        ? cue.decoder.media.videoController
        : null;
  }

  double get _frameSeconds {
    final fps = _project().fps;
    return 1 / (fps.isFinite && fps > 0 ? fps : 30);
  }

  void _setPosition(double value) {
    _position = value;
    if (!_disposed) _positionNotifier.value = value;
  }

  Future<void> initialize() => _locate(_position, play: false, announce: false);
  Future<void> refresh() => _locate(_position, play: _playing, carry: true);
  Future<void> seek(double seconds) => _locate(seconds, play: _playing);

  Future<void> toggle() {
    if (_disposed || _playing) return pause();
    final start = _position >= _project().durationSeconds ? 0.0 : _position;
    return _locate(start, play: true, keepFrame: true);
  }

  Future<void> pause() =>
      _playing ? _locate(_position, play: false, keepFrame: true) : _pending;

  Future<void> step(int frames) => _disposed
      ? _pending
      : _locate(_position + frames * _frameSeconds, play: false);

  void setLoop(double? start, double? end) {
    if (_disposed) return;
    final from = math.max(0.0, start ?? 0);
    final to = math.min(_project().durationSeconds, end ?? 0);
    final next = start != null && from < to ? (start: from, end: to) : null;
    if (_loop == next) return;
    _loop = next;
    if (_playing) {
      unawaited(refresh());
    } else {
      notifyListeners();
    }
  }

  Future<void> _locate(
    double seconds, {
    required bool play,
    bool keepFrame = false,
    bool carry = false,
    bool announce = true,
  }) {
    if (_disposed) return _pending;
    final duration = _project().durationSeconds;
    if (_loop != null && _loop!.end > duration) _loop = null;
    final loop = _loop;
    var target = seconds.clamp(0, duration).toDouble();
    if (play && loop != null && (target < loop.start || target >= loop.end)) {
      target = loop.start;
    }
    _clock?.cancel();
    final retainFrame = keepFrame && target == _position;
    _setPosition(target);
    _playing = play && target < duration;
    _error = null;

    // Replace the cue map synchronously so stale callbacks can't move the
    // playhead, even while a superseded native open is still completing.
    final revision = ++_revision;
    final task = _pending = _sync(
      revision,
      carry: carry && _playing && target == seconds,
      keepFrame: retainFrame,
    ).catchError((Object error) => _fail(revision, error));
    if (announce) notifyListeners();
    return task;
  }

  _Decoder _create(FrameWeaveTimelineClip clip) {
    final media = _createMedia!();
    final decoder = _Decoder(
      media,
      audioOnly:
          media is LayerPlaybackMedia &&
          clip.kind == FrameWeaveTimelineAssetKind.audio,
    );
    _decoders.add(decoder);
    return decoder;
  }

  _Decoder? _selectSpare(Set<_Decoder> spare, FrameWeaveTimelineClip clip) {
    _Decoder? fallback;
    for (final decoder in spare) {
      if (!decoder.accepts(clip) || decoder.busyOpening) continue;
      if (decoder.lastPath == clip.path) return decoder;
      fallback ??= decoder;
    }
    if (fallback != null) return fallback;
    return spare.where((d) => d.accepts(clip)).firstOrNull;
  }

  /// Keep a decoder through unrelated cuts, but never share one between
  /// overlapping clips, even if they refer to the very same file.
  Set<_Decoder> _plan({required bool carry, required bool keepFrame}) {
    final project = _project();
    final duration = project.durationSeconds;
    final last = _position == duration;
    final horizon = _playing ? _loop?.end ?? duration : duration;
    final layers = _createMedia == null
        ? <FrameWeaveTimelineClip>[]
        : project.layersWhere((clip) {
            if (clip.path.isEmpty || clip.startSeconds >= horizon) return false;
            final video = clip.kind == FrameWeaveTimelineAssetKind.video;
            final audio = clip.kind == FrameWeaveTimelineAssetKind.audio;
            if (!video && !(audio && !last && project.audioGainFor(clip) > 0)) {
              return false;
            }
            final end = _mediaEnd(clip);
            return last ? end >= duration : end > _position;
          }).toList();
    final active = layers
        .where((clip) => clip.startSeconds <= _position)
        .toList();
    if (_decoders.isEmpty && active.isNotEmpty) _create(active.first);

    // A legacy PlaybackMedia factory can return the same video-only instance
    // every time. Respect its single-picture contract and cue to the next cut.
    final single =
        _decoders.isNotEmpty && _decoders.first.media is! LayerPlaybackMedia;
    if (single) {
      active.removeWhere(
        (clip) => clip.kind != FrameWeaveTimelineAssetKind.video,
      );
      if (active.length > 1) active.removeRange(0, active.length - 1);
    }
    _cut = horizon;
    for (final clip in layers.reversed) {
      if (single && clip == active.lastOrNull) break;
      if (clip.startSeconds > _position &&
          (!single || clip.kind == FrameWeaveTimelineAssetKind.video)) {
        _cut = math.min(_cut, clip.startSeconds);
      }
    }

    final spare = _decoders.toSet();
    for (final clip in active) {
      final decoder = _mix[clip]?.decoder;
      if (decoder != null && decoder.accepts(clip)) spare.remove(decoder);
    }
    final next = <FrameWeaveTimelineClip, _Cue>{};
    for (final clip in active) {
      final old = _mix[clip];
      final decoder = old != null && old.decoder.accepts(clip)
          ? old.decoder
          : _selectSpare(spare, clip) ?? _create(clip);
      spare.remove(decoder);
      final end = math.min(_mediaEnd(clip), single ? _cut : horizon);
      _cut = math.min(_cut, end);
      final gain = project.audioGainFor(clip);
      final offset = clip.sourceInSeconds - clip.startSeconds;
      if (carry &&
          old != null &&
          old.running &&
          old.decoder == decoder &&
          old.path == clip.path &&
          old.offset == offset &&
          old.end == end) {
        next[clip] = old..gain = gain;
      } else {
        next[clip] = _Cue(clip, decoder, offset, end, gain)
          ..ready =
              keepFrame && old != null && old.ready && old.decoder == decoder;
      }
    }
    _mix = next;
    return spare;
  }

  Future<void> _sync(
    int revision, {
    required bool carry,
    required bool keepFrame,
  }) async {
    final origin = _position;
    final spare = _plan(carry: carry, keepFrame: keepFrame);
    final opening = _mix.values.where((cue) => !cue.running).toList();
    final continuing = _mix.values.where((cue) => cue.running).toList();
    _master = _chooseMaster(continuing);

    final toPauseInPool = <_Decoder>[];
    var pooledVideos = 0;
    var pooledAudios = 0;
    for (final decoder in spare) {
      if (decoder.media is LayerPlaybackMedia) {
        final limit = decoder.audioOnly
            ? maxIdleAudioDecoders
            : maxIdleVideoDecoders;
        final currentCount = decoder.audioOnly ? pooledAudios : pooledVideos;
        if (!decoder.busyOpening && currentCount < limit) {
          if (decoder.audioOnly) {
            pooledAudios++;
          } else {
            pooledVideos++;
          }
          toPauseInPool.add(decoder);
        } else {
          // Blocked opens or excess idle decoders are detached and disposed
          // asynchronously without delaying the next seek.
          unawaited(_retire(decoder));
        }
      } else {
        toPauseInPool.add(decoder);
      }
    }
    await Future.wait([
      for (final decoder in toPauseInPool) decoder.run(decoder.media.pause),
      for (final cue in continuing)
        cue.decoder.run(() async {
          if (_current(cue)) await cue.decoder.configure(cue.gain);
        }),
      for (final cue in opening) _prepare(cue, origin),
    ], eagerError: true);
    if (revision != _revision) return;

    if (_playing && _mix.isEmpty) {
      const period = Duration(milliseconds: 16);
      _clock = Timer.periodic(period, (timer) {
        if (revision == _revision) {
          _advance(origin + timer.tick * period.inMilliseconds / 1000);
        }
      });
    } else if (_playing) {
      // A continuous bed may have advanced while another file was opening.
      // Catch up the newcomers, not the running players.
      if (_position - origin > _frameSeconds) {
        await Future.wait([
          for (final cue in opening) _prepare(cue, _position),
        ]);
        if (revision != _revision) return;
      }
      _master ??= _chooseMaster(opening);
      await Future.wait([
        for (final cue in opening) _play(cue),
      ], eagerError: true);
      if (revision != _revision) return;
    }
    for (final cue in opening) {
      cue.ready = true;
      cue.running = _playing;
    }
    notifyListeners();
  }

  bool _current(_Cue cue) => _mix[cue.clip] == cue;

  Future<void> _prepare(_Cue cue, double position) => cue.decoder.run(() async {
    if (!_current(cue)) return;
    final media = cue.decoder.media;
    await media.pause();
    if (!_current(cue) || (!_playing && cue.ready)) return;
    await cue.decoder.configure(cue.gain);
    if (!_current(cue)) return;
    // Only a video that reaches the lesson end is cued at the last frame.
    final frame = position == _project().durationSeconds
        ? math.max(cue.clip.startSeconds, position - _frameSeconds)
        : position;
    cue.decoder.busyOpening = true;
    try {
      await media.cue(cue.path, cue.source(frame), cue.source(cue.end), (
        message,
      ) {
        if (_current(cue)) _fail(_revision, message);
      });
      cue.decoder.lastPath = cue.path;
    } finally {
      cue.decoder.busyOpening = false;
    }
  });

  // Use one native clock: keep it while possible, then prefer the longest
  // remaining clip. A secondary decoder's position cannot race the playhead.
  _Cue? _chooseMaster(List<_Cue> cues) {
    if (cues.contains(_master)) return _master;
    _Cue? result;
    for (final cue in cues) {
      if (result == null || cue.end > result.end) result = cue;
    }
    return result;
  }

  Future<void> _play(_Cue cue) => cue.decoder.run(() async {
    if (!_current(cue)) return;
    await cue.decoder.media.play(
      (source) {
        if (_master == cue) {
          _advance(
            source.inMicroseconds / Duration.microsecondsPerSecond - cue.offset,
          );
        }
      },
      () {
        if (_current(cue) && (cue == _master || cue.end <= _cut)) {
          cue.running = false;
          _advance(cue.end);
        }
      },
    );
  });

  bool _crossedVisualOverlayBoundary(double from, double to) {
    final project = _project();
    for (final clip in project.clips) {
      if (clip.hidden ||
          clip.kind == FrameWeaveTimelineAssetKind.video ||
          clip.kind == FrameWeaveTimelineAssetKind.audio) {
        continue;
      }
      if (clip.isVisibleAt(from) != clip.isVisibleAt(to) ||
          (clip.startSeconds > from && clip.startSeconds <= to)) {
        return true;
      }
    }
    for (final annotation in project.annotations) {
      if (annotation.isVisibleAt(from) != annotation.isVisibleAt(to) ||
          (annotation.startSeconds > from && annotation.startSeconds <= to)) {
        return true;
      }
    }
    return false;
  }

  void _advance(double value) {
    if (!_playing) return;
    if (value >= _cut) {
      final ended = !looping && _cut >= _project().durationSeconds;
      unawaited(_locate(_cut, play: true, carry: true));
      if (ended && !_disposed) _onEnded?.call();
    } else if (value > _position) {
      final previous = _position;
      _setPosition(value);
      if (_crossedVisualOverlayBoundary(previous, value)) {
        notifyListeners();
      }
    }
  }

  void _fail(int revision, Object error) {
    if (revision != _revision) return;
    _release();
    _error = '媒体预览失败：$error';
    notifyListeners();
  }

  Future<void> _retire(_Decoder decoder) {
    _decoders.remove(decoder);
    return decoder.run(decoder.media.dispose).catchError((Object e) {
      debugPrint('释放播放器失败：$e');
    });
  }

  void _release() {
    ++_revision;
    _clock?.cancel();
    _playing = false;
    _master = null;
    _mix.clear();
    for (final decoder in _decoders.toList()) {
      unawaited(_retire(decoder));
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _release();
    _positionNotifier.dispose();
    super.dispose();
  }
}

// Match the export window even for unnormalised edits with a shorter trim.
double _mediaEnd(FrameWeaveTimelineClip clip) {
  final end = math.min(
    clip.effectiveSourceOutSeconds,
    clip.sourceDurationSeconds ?? double.infinity,
  );
  return end < clip.sourceInSeconds + clip.durationSeconds
      ? clip.startSeconds + (end - clip.sourceInSeconds)
      : clip.endSeconds;
}

/// Freeze each source mapping independently of subsequent edits to its clip.
class _Cue {
  _Cue(this.clip, this.decoder, this.offset, this.end, this.gain)
    : path = clip.path;

  final FrameWeaveTimelineClip clip;
  final String path;
  final _Decoder decoder;
  final double offset;
  final double end;
  double gain;
  bool ready = false;
  bool running = false;

  Duration source(double seconds) => Duration(
    microseconds: ((seconds + offset) * Duration.microsecondsPerSecond).round(),
  );
}

/// Serialize operations per native player, not per lesson. A slow open must
/// not delay pausing or disposing other players that are already audible.
class _Decoder {
  _Decoder(this.media, {required this.audioOnly});
  final PlaybackMedia media;
  final bool audioOnly;
  bool busyOpening = false;
  String? lastPath;
  double? _gain;
  Future<void> _tail = Future.value();

  bool accepts(FrameWeaveTimelineClip clip) =>
      audioOnly == (clip.kind == FrameWeaveTimelineAssetKind.audio);

  Future<void> configure(double gain) async {
    final player = media;
    if (player is LayerPlaybackMedia && gain != _gain) {
      await player.configure(audioOnly: audioOnly, gain: gain);
      _gain = gain;
    }
  }

  Future<void> run(Future<void> Function() action) {
    final task = _tail.then((_) => action());
    // Report errors to the caller but leave the queue usable for cleanup.
    _tail = task.catchError((Object _) {});
    return task;
  }
}
