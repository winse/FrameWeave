import 'dart:async';
import 'dart:io';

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

class MediaKitPlayback implements PlaybackMedia {
  MediaKitPlayback() {
    MediaKit.ensureInitialized();
    _player = Player();
    videoController = VideoController(_player);
    // VideoController initializes in a post-frame callback, even when the
    // first video is reached from an otherwise idle gap timer.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  late final Player _player;
  @override
  late final VideoController videoController;
  final _events = <StreamSubscription<Object>>[];
  (String, Duration)? _loaded;

  @override
  Future<void> cue(
    String path,
    Duration start,
    Duration end,
    ValueChanged<String> onError,
  ) async {
    await videoController.platform.future;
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
        throw FileSystemException('找不到视频素材', path);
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
      if (!ready.isCompleted &&
          (state.width ?? 0) > 0 &&
          (state.position - start).abs() <= const Duration(milliseconds: 200)) {
        ready.complete();
      }
    }

    check(null);
    if (ready.isCompleted) return;
    final size = _player.stream.width.listen(check);
    final position = _player.stream.position.listen(check);
    try {
      await ready.future.timeout(
        const Duration(seconds: 5),
        onTimeout: () => throw TimeoutException('视频定位超时：$path'),
      );
    } finally {
      await size.cancel();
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
    if (_player.state.playing) await _player.pause();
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
