import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

/// The player only sees source times. Each cue starts paused; pause detaches
/// the previous cue's callbacks before the player can be reused.
abstract interface class PlaybackMedia {
  VideoController? get videoController;
  Future<void> cue(
    String path,
    Duration start,
    Duration end,
    ValueChanged<String> onError,
  );
  Future<void> play(
    ValueChanged<Duration> onPosition,
    VoidCallback onCompleted,
  );
  Future<void> pause();
  Future<void> dispose();
}

/// A mix-capable factory supplies one independent player per concurrent clip.
/// The controller binds each player to one kind and can change its gain live.
abstract interface class LayerPlaybackMedia implements PlaybackMedia {
  Future<void> configure({required bool audioOnly, required double gain});
}

class MediaKitPlayback implements LayerPlaybackMedia {
  MediaKitPlayback() {
    MediaKit.ensureInitialized();
    _player = Player();
  }

  late final Player _player;
  VideoController? _video;
  @override
  VideoController? get videoController => _video;
  final _events = <StreamSubscription<Object>>[];
  (String, Duration)? _loaded;
  bool _audioOnly = false;
  bool _muted = false;

  @override
  Future<void> configure({
    required bool audioOnly,
    required double gain,
  }) async {
    if (audioOnly && !_audioOnly) {
      // An audio clip may reference an MP4. Never attach a video texture or
      // leave video decoding enabled for this player.
      await _player.setVideoTrack(VideoTrack.no());
      _audioOnly = true;
    }
    // libmpv applies (volume / 100)^3. The timeline and FFmpeg use linear
    // amplitude, so a gain of .5 must not become .125 in the preview.
    final volume = math.pow(gain.clamp(0.0, 1.0), 1 / 3).toDouble() * 100;
    await _player.setVolume(volume);
    final mute = gain <= 0;
    if (!audioOnly && _muted != mute) {
      await _player.setAudioTrack(mute ? AudioTrack.no() : AudioTrack.auto());
      _muted = mute;
    }
  }

  @override
  Future<void> cue(
    String path,
    Duration start,
    Duration end,
    ValueChanged<String> onError,
  ) async {
    if (!_audioOnly) {
      if (_video == null) {
        _video = VideoController(_player);
        // VideoController initializes in a post-frame callback, even when the
        // first video is reached from an otherwise idle gap timer.
        WidgetsBinding.instance.ensureVisualUpdate();
      }
      await _video!.platform.future;
    }
    final kind = _audioOnly ? '音频' : '视频';
    final ready = Completer<void>();
    _events.add(
      _player.stream.error.listen((message) {
        _loaded = null;
        if (!ready.isCompleted) ready.complete();
        onError(message);
      }),
    );
    if (_loaded != (path, end)) {
      if (!await File(path).exists()) {
        throw FileSystemException('找不到$kind素材', path);
      }
      _loaded = null;
      await _player.open(Media(path, start: start, end: end), play: false);
      if (!ready.isCompleted) _loaded = (path, end);
    } else if (_player.state.completed || _player.state.position != start) {
      await _player.seek(start);
    }

    // mpv acknowledges an open/seek before it reports the new playhead. Don't
    // subscribe to playback progress while it may still report the old seek.
    void check(Object? _) {
      final state = _player.state;
      final decoded = _audioOnly
          ? (state.audioParams.sampleRate ?? 0) > 0
          : (state.width ?? 0) > 0;
      if (!ready.isCompleted &&
          decoded &&
          (state.position - start).abs() <= const Duration(milliseconds: 200)) {
        ready.complete();
      }
    }

    check(null);
    if (ready.isCompleted) return;
    final format = _audioOnly
        ? _player.stream.audioParams.listen(check)
        : _player.stream.width.listen(check);
    final position = _player.stream.position.listen(check);
    try {
      await ready.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw TimeoutException('$kind定位超时：$path'),
      );
    } finally {
      await format.cancel();
      await position.cancel();
    }
  }

  @override
  Future<void> play(
    ValueChanged<Duration> onPosition,
    VoidCallback onCompleted,
  ) {
    _events.add(_player.stream.position.listen(onPosition));
    _events.add(
      _player.stream.completed.listen((done) {
        if (done) onCompleted();
      }),
    );
    return _player.play();
  }

  @override
  Future<void> pause() async {
    for (final event in _events) {
      await event.cancel();
    }
    _events.clear();
    // At EOF media_kit already reports playing=false. Keep the next seek
    // paused too, until every player in the new mix has been cued.
    if (_player.state.playing || _player.state.completed) {
      await _player.pause();
    }
  }

  @override
  Future<void> dispose() async {
    try {
      await pause();
    } finally {
      await _player.dispose();
    }
  }
}
