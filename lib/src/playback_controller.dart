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
    required BootcampTimelineProject Function() project,
    required bool enablePreview,
    required double initialPosition,
    this._onEnded,
    PlaybackMedia Function()? createMedia,
  }) : _project = project,
       _createMedia = enablePreview
           ? createMedia ?? MediaKitPlayback.new
           : null,
       _position = initialPosition
           .clamp(0, project().durationSeconds)
           .toDouble();

  final BootcampTimelineProject Function() _project;
  final PlaybackMedia Function()? _createMedia;
  final VoidCallback? _onEnded;
  PlaybackMedia? _media;
  Timer? _clock;
  Future<void> _pending = Future.value();
  int _revision = 0;
  bool _disposed = false;
  BootcampTimelineClip? _video;
  bool _playing = false;
  double _position;
  String? _error;
  ({double start, double end})? _loop;

  double get position => _position;
  bool get playing => _playing;
  String? get error => _error;
  bool get videoReady => _video != null;
  BootcampTimelineClip? get activeVideo => _video;
  VideoController? get videoController =>
      videoReady ? _media?.videoController : null;
  bool get looping => _loop != null;

  double get _frameSeconds {
    final fps = _project().fps;
    return 1 / (fps.isFinite && fps > 0 ? fps : 30);
  }

  Future<void> initialize() => _locate(_position, play: false, announce: false);
  Future<void> refresh() => seek(_position);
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
    if (!keepFrame || target != _position) _video = null;
    _position = target;
    _playing = play && target < duration;
    _error = null;

    // Announce intent immediately, but serialize native operations. A newer
    // request invalidates both pending work and callbacks already in flight.
    final revision = ++_revision;
    final task = _pending = _pending.then((_) async {
      if (revision != _revision) return;
      try {
        await _sync(revision);
      } catch (error) {
        _fail(revision, error);
      }
    });
    if (announce) notifyListeners();
    return task;
  }

  Future<void> _sync(int revision) async {
    await _media?.pause();
    if (revision != _revision || (!_playing && videoReady)) return;
    final project = _project();
    final duration = project.durationSeconds;
    final last = _position == duration;
    var end = _playing ? _loop?.end ?? duration : duration;
    final videos = project.visibleClips.where(
      (clip) =>
          clip.kind == BootcampTimelineAssetKind.video && clip.path.isNotEmpty,
    );
    BootcampTimelineClip? active;
    if (_createMedia != null) {
      for (final clip in videos) {
        final coversEnd =
            last && clip.startSeconds < duration && clip.endSeconds >= duration;
        if ((clip.isVisibleAt(_position) || coversEnd) &&
            (active == null || clip.zIndex >= active.zIndex)) {
          active = clip;
        }
      }
      if (active != null) end = math.min(end, active.endSeconds);
      // Re-evaluate the visible layer at the next cut, not on every tick.
      for (final clip in videos) {
        if (clip.startSeconds > _position &&
            (active == null || clip.zIndex >= active.zIndex)) {
          end = math.min(end, clip.startSeconds);
        }
      }
    }

    void advance(double value) => _advance(revision, value, end);
    if (active == null) {
      if (_playing) {
        const period = Duration(milliseconds: 16);
        final origin = _position;
        _clock = Timer.periodic(period, (timer) {
          advance(origin + timer.tick * period.inMilliseconds / 1000);
        });
      }
      if (videoReady) {
        _video = null;
        notifyListeners();
      }
      return;
    }

    // Freeze the mapping, not the mutable clip. At the end marker, display
    // the last frame only if this video actually reaches the end of the lesson.
    final offset = active.sourceInSeconds - active.startSeconds;
    final frame = last
        ? math.max(active.startSeconds, duration - _frameSeconds)
        : _position;
    Duration source(double t) => Duration(
      microseconds: ((t + offset) * Duration.microsecondsPerSecond).round(),
    );
    final media = _media ??= _createMedia!();
    await media.cue(
      active.path,
      source(frame),
      source(end),
      (e) => _fail(revision, e),
    );
    if (revision != _revision) return;
    if (_playing) {
      await media.play(
        (t) =>
            advance(t.inMicroseconds / Duration.microsecondsPerSecond - offset),
        () => advance(end),
      );
      if (revision != _revision) return;
    }
    _video = active;
    notifyListeners();
  }

  void _advance(int revision, double value, double end) {
    if (revision != _revision || !_playing) return;
    if (value >= end) {
      final ended = !looping && end >= _project().durationSeconds;
      unawaited(seek(end)); // Also wraps at a loop's exclusive end.
      if (ended && !_disposed) _onEnded?.call();
    } else if (value > _position) {
      _position = value;
      notifyListeners();
    }
  }

  void _fail(int revision, Object error) {
    if (revision != _revision) return;
    _release();
    _error = '视频预览失败：$error';
    notifyListeners();
  }

  void _release() {
    ++_revision;
    _clock?.cancel();
    _playing = false;
    _video = null;
    final media = _media;
    _media = null;
    if (media != null) {
      unawaited(
        _pending.then((_) => media.dispose()).catchError((Object e) {
          debugPrint('释放播放器失败：$e');
        }),
      );
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _release();
    super.dispose();
  }
}
