import 'dart:async';

import 'package:frameweave_studio/src/playback_controller.dart';
import 'package:frameweave_studio/src/playback_media.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

FrameWeaveTimelineClip _video(
  String path,
  double start,
  double duration, {
  double source = 0,
}) => FrameWeaveTimelineClip(
  id: path,
  assetId: path,
  label: path,
  path: path,
  kind: FrameWeaveTimelineAssetKind.video,
  startSeconds: start,
  durationSeconds: duration,
  sourceInSeconds: source,
);

class _Media implements PlaybackMedia {
  @override
  Null get videoController => null;
  final cues = <(String, Duration, Duration)>[];
  late final entered = Completer<void>();
  Completer<void>? gate;
  ValueChanged<Duration>? progress;
  VoidCallback? complete;
  ValueChanged<String>? fail;
  bool disposed = false;

  @override
  Future<void> cue(
    String path,
    Duration start,
    Duration end,
    ValueChanged<String> onError,
  ) async {
    cues.add((path, start, end));
    fail = onError;
    if (!entered.isCompleted) entered.complete();
    await gate?.future;
  }

  @override
  Future<void> play(
    ValueChanged<Duration> onPosition,
    VoidCallback onCompleted,
  ) async {
    progress = onPosition;
    complete = onCompleted;
  }

  @override
  Future<void> pause() async {
    progress = null;
    complete = null;
    fail = null;
  }

  @override
  Future<void> dispose() async {
    await pause();
    disposed = true;
  }
}

void main() {
  late FrameWeaveTimelineProject project;
  late _Media media;
  late int ended;
  late int playersCreated;

  setUp(() {
    project = FrameWeaveTimelineProject.empty()
      ..durationSeconds = 20
      ..fps = 25;
    media = _Media();
    ended = 0;
    playersCreated = 0;
  });

  PlaybackController create(
    double initial, {
    bool preview = true,
    bool autoDispose = true,
  }) {
    final controller = PlaybackController(
      project: () => project,
      enablePreview: preview,
      initialPosition: initial,
      createMedia: () {
        playersCreated++;
        return media;
      },
      onEnded: () => ended++,
    );
    if (autoDispose) addTearDown(controller.dispose);
    return controller;
  }

  test('lesson 12 maps to source 4 and back; stale seeks and paused events cannot move it', () async {
    project.clips.add(_video('slice.mp4', 10, 5, source: 2));
    final controller = create(12);
    await controller.initialize();
    expect(media.cues.single, (
      'slice.mp4',
      const Duration(seconds: 4),
      const Duration(seconds: 7),
    ));
    expect(controller.videoReady, isTrue);
    expect(controller.activeVideo, same(project.clips.single));
    expect(controller.playing, isFalse);
    await controller.toggle();
    final oldProgress = media.progress!;
    final oldComplete = media.complete!;
    final oldError = media.fail!;
    await controller.seek(10);
    oldProgress(const Duration(seconds: 6));
    oldComplete();
    oldError('old decoder');
    expect(controller.position, 10);
    expect(controller.error, isNull);
    final progress = media.progress!;
    progress(const Duration(seconds: 4));
    expect(controller.position, 12);
    await controller.pause();
    progress(const Duration(seconds: 5));
    expect(controller.position, 12);
    expect(controller.playing, isFalse);
    expect(media.progress, isNull);
    expect(controller.videoReady, isTrue);
  });

  testWidgets(
    'exclusive cut changes source; natural EOF fires once and cues the last frame',
    (tester) async {
      project.clips.addAll([
        _video('a', 10, 5, source: 2),
        _video('b', 15, 5, source: 30),
      ]);
      final controller = create(14);
      await controller.initialize();
      await controller.toggle();
      final firstDone = media.complete!;
      media.progress!(const Duration(milliseconds: 7010));
      expect(controller.position, 15);
      expect(controller.videoReady, isFalse);
      expect(controller.activeVideo, isNull);
      await tester.pump();
      expect(controller.activeVideo, same(project.clips.last));
      firstDone();
      expect(media.cues.last, (
        'b',
        const Duration(seconds: 30),
        const Duration(seconds: 35),
      ));
      expect(controller.playing, isTrue);
      final lastDone = media.complete!;
      lastDone();
      lastDone();
      await tester.pump();
      expect(controller.position, 20);
      expect(controller.playing, isFalse);
      expect(controller.videoReady, isTrue);
      expect(media.cues.last.$2, const Duration(milliseconds: 34960));
      expect(ended, 1);
      await controller.seek(100);
      expect(ended, 1);
    },
  );

  testWidgets(
    'hidden clips and images are gaps, including a trailing gap; pause freezes gap time',
    (tester) async {
      project.durationSeconds = 4;
      project.clips.addAll([
        _video('a', 0, 1),
        _video('hidden', 1, 1)..hidden = true,
        _video('image', 1, 1)..kind = FrameWeaveTimelineAssetKind.image,
        _video('b', 2, 1, source: 8),
      ]);
      final controller = create(.5);
      await controller.initialize();
      await controller.toggle();
      media.complete!();
      await tester.pump();
      expect(controller.videoReady, isFalse);
      expect(media.progress, isNull);
      await tester.pump(const Duration(milliseconds: 256));
      expect(controller.position, closeTo(1.256, .001));
      await controller.pause();
      await tester.pump(const Duration(seconds: 1));
      expect(controller.position, closeTo(1.256, .001));
      await controller.toggle();
      await tester.pump(const Duration(milliseconds: 800));
      expect(controller.position, 2);
      expect(media.cues.last.$1, 'b');
      expect(controller.videoReady, isTrue);
      media.complete!();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1100));
      expect(controller.position, 4);
      expect(controller.videoReady, isFalse);
      expect(controller.playing, isFalse);
      expect(ended, 1);
    },
  );

  test(
    'preview and export share z-order, track order and stable ties',
    () async {
      final base = _video('video', 0, 20);
      project.clips.addAll([
        _video('text', 0, 20)..kind = FrameWeaveTimelineAssetKind.text,
        _video('z', 0, 20)..kind = FrameWeaveTimelineAssetKind.image,
        _video('a', 0, 20)..kind = FrameWeaveTimelineAssetKind.image,
        base,
        _video('behind', 0, 20)..zIndex = -1,
        _video('hidden', 0, 20)..hidden = true,
      ]);
      final controller = create(3);
      await controller.initialize();
      expect(controller.activeVideo, same(base));
      expect(
        project.layersWhere((clip) => clip.isVisibleAt(3)).map((c) => c.id),
        ['behind', 'video', 'z', 'a', 'text'],
      );
      expect(project.clips.first.id, 'text');
    },
  );

  testWidgets(
    'refresh re-evaluates the top video after edits and project replacement',
    (tester) async {
      final base = _video('base', 0, 20);
      final overlay = _video('upper', 10, 3)..zIndex = 2;
      project.clips.addAll([base, overlay]);
      final controller = create(8);
      await controller.initialize();
      await controller.toggle();
      expect(media.cues.last.$3, const Duration(seconds: 10));
      media.complete!();
      await tester.pump();
      expect(media.cues.last.$1, 'upper');
      final obsolete = media.complete!;
      overlay.hidden = true;
      base.sourceInSeconds = 4;
      await controller.refresh();
      expect(media.cues.last.$1, 'base');
      expect(media.cues.last.$2, const Duration(seconds: 14));
      project = FrameWeaveTimelineProject.empty()..durationSeconds = 5;
      await controller.refresh();
      obsolete();
      expect(controller.position, 5);
      expect(controller.videoReady, isFalse);
      expect(controller.playing, isFalse);
      expect(ended, 0);
    },
  );

  testWidgets(
    'scene loop wraps on its exclusive end; frame steps pause and use project fps',
    (tester) async {
      project.clips.add(_video('a', 10, 10, source: 2));
      final controller = create(0);
      await controller.initialize();
      controller.setLoop(11, 13);
      await controller.toggle();
      expect(controller.looping, isTrue);
      expect(controller.position, 11);
      expect(media.cues.last, (
        'a',
        const Duration(seconds: 3),
        const Duration(seconds: 5),
      ));
      media.progress!(const Duration(seconds: 5));
      await tester.pump();
      expect(controller.position, 11);
      expect(controller.playing, isTrue);
      expect(ended, 0);
      await controller.step(1);
      expect(controller.playing, isFalse);
      expect(controller.position, closeTo(11.04, 1e-9));
      expect(media.cues.last.$2, const Duration(milliseconds: 3040));
      await controller.step(-1);
      expect(controller.position, closeTo(11, 1e-9));
      controller.setLoop(null, null);
      expect(controller.looping, isFalse);
      controller.setLoop(5, 2);
      expect(controller.looping, isFalse);
      await controller.seek(-2);
      expect(controller.position, 0);
    },
  );

  test(
    'rapid requests skip superseded cues and an obsolete open failure',
    () async {
      project.clips.addAll([
        _video('a', 0, 10),
        _video('b', 10, 5),
        _video('c', 15, 5),
      ]);
      final controller = create(2);
      final blocked = media.gate = Completer<void>();
      final opening = controller.initialize();
      await media.entered.future;
      final skipped = controller.seek(12);
      final last = controller.seek(17);
      final playing = controller.toggle();
      expect(controller.position, 17);
      media.gate = null;
      blocked.completeError(StateError('obsolete'));
      await Future.wait([opening, skipped, last, playing]);
      expect(media.cues.map((cue) => cue.$1), ['a', 'c']);
      expect(media.cues.last.$2, const Duration(seconds: 2));
      expect(controller.error, isNull);
      expect(controller.playing, isTrue);
      expect(controller.videoReady, isTrue);
    },
  );

  testWidgets(
    'decoder failure clears stale video; retry and disposal release each player',
    (tester) async {
      project.clips.add(_video('a', 0, 20));
      final controller = create(1, autoDispose: false);
      await controller.initialize();
      await controller.toggle();
      media.fail!('broken');
      await tester.pump();
      expect(controller.error, contains('broken'));
      expect(controller.videoReady, isFalse);
      expect(controller.playing, isFalse);
      expect(media.disposed, isTrue);
      media = _Media();
      await controller.refresh();
      expect(controller.error, isNull);
      await controller.toggle();
      final done = media.complete!;
      final progress = media.progress!;
      controller.dispose();
      done();
      progress(const Duration(seconds: 9));
      await tester.pump();
      expect(controller.position, 1);
      expect(media.disposed, isTrue);
      expect(ended, 0);
    },
  );

  testWidgets('disposing during open cannot resurrect the player', (
    tester,
  ) async {
    project.clips.add(_video('a', 0, 20));
    final controller = create(1, autoDispose: false);
    final blocked = media.gate = Completer<void>();
    final opening = controller.initialize();
    await tester.pump();
    expect(media.cues, hasLength(1));
    controller.dispose();
    media.fail!('obsolete');
    blocked.complete();
    await opening;
    await tester.pump();
    expect(controller.videoReady, isFalse);
    expect(media.disposed, isTrue);
    expect(controller.error, isNull);
  });

  testWidgets(
    'preview disabled never starts the native player and can still loop and replay',
    (tester) async {
      project.clips.add(_video('a', 0, 20));
      final controller = create(19.95, preview: false);
      await controller.initialize();
      controller.setLoop(19.9, 20);
      await controller.toggle();
      await tester.pump(const Duration(milliseconds: 64));
      expect(controller.position, 19.9);
      expect(ended, 0);
      controller.setLoop(null, null);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(ended, 1);
      await controller.toggle();
      expect(controller.position, 0);
      await controller.pause();
      expect(controller.videoController, isNull);
      expect(controller.videoReady, isFalse);
      expect(playersCreated, 0);
    },
  );
}
