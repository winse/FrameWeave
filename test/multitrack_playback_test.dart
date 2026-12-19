import 'dart:async';

import 'package:frameweave_studio/src/playback_controller.dart';
import 'package:frameweave_studio/src/playback_media.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';

FrameWeaveTimelineClip _clip(
  String id,
  double start,
  double duration, {
  bool audio = false,
  double source = 0,
  String? track,
  String? path,
}) => FrameWeaveTimelineClip(
  id: id,
  assetId: id,
  label: id,
  path: path ?? id,
  trackId: track,
  kind: audio
      ? FrameWeaveTimelineAssetKind.audio
      : FrameWeaveTimelineAssetKind.video,
  startSeconds: start,
  durationSeconds: duration,
  sourceInSeconds: source,
);

class _Texture extends Fake implements VideoController {}

class _Media implements LayerPlaybackMedia {
  _Media(this.gates);
  final Map<String, Completer<void>> gates;
  final texture = _Texture();
  final cues = <(String, Duration, Duration)>[];
  late bool audioOnly;
  late double gain;
  int plays = 0;
  int disposals = 0;
  ValueChanged<Duration>? progress;
  VoidCallback? complete;
  ValueChanged<String>? fail;

  @override
  VideoController? get videoController => audioOnly ? null : texture;

  @override
  Future<void> configure({
    required bool audioOnly,
    required double gain,
  }) async {
    if (cues.isNotEmpty && this.audioOnly != audioOnly) {
      throw StateError('Decoder switched roles');
    }
    this.audioOnly = audioOnly;
    this.gain = gain;
  }

  @override
  Future<void> cue(
    String path,
    Duration start,
    Duration end,
    ValueChanged<String> onError,
  ) async {
    if (progress != null) throw StateError('Cue must start paused');
    cues.add((path, start, end));
    fail = onError;
    await gates[path]?.future;
  }

  @override
  Future<void> play(
    ValueChanged<Duration> onPosition,
    VoidCallback onCompleted,
  ) async {
    if (disposals != 0) throw StateError('Played a disposed decoder');
    plays++;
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
    disposals++;
    await pause();
  }
}

void main() {
  late FrameWeaveTimelineProject project;
  late List<_Media> players;
  late Map<String, Completer<void>> gates;
  late int ended;

  setUp(() {
    project = FrameWeaveTimelineProject.empty()
      ..durationSeconds = 10
      ..fps = 25;
    players = [];
    gates = {};
    ended = 0;
  });

  PlaybackController create({double initial = 0, bool autoDispose = true}) {
    final controller = PlaybackController(
      project: () => project,
      enablePreview: true,
      initialPosition: initial,
      createMedia: () {
        final player = _Media(gates);
        players.add(player);
        return player;
      },
      onEnded: () => ended++,
    );
    if (autoDispose) addTearDown(controller.dispose);
    return controller;
  }

  _Media player(String path, {bool audio = false}) => players.singleWhere(
    (p) => p.cues.last.$1 == path && p.audioOnly == audio && p.disposals == 0,
  );

  testWidgets('layers share a start barrier but not decoders, trims or gain', (
    tester,
  ) async {
    FrameWeaveTimelineTrack track(String id, {bool audio = false}) =>
        FrameWeaveTimelineTrack(
          id: id,
          kind: audio
              ? FrameWeaveTimelineTrackKind.audio
              : FrameWeaveTimelineTrackKind.video,
          label: id,
        );
    final front = track('front')..muted = true;
    final back = track('back')..volume = .5;
    final voice = track('voice', audio: true)..volume = .25;
    final music = track('music', audio: true);
    project.tracks
      ..clear()
      ..addAll([front, back, voice, music, track('off')..hidden = true]);
    final camera = _clip(
      'camera',
      1,
      7,
      track: back.id,
      source: 2,
      path: 'take.mp4',
    )..volume = .8;
    final insert = _clip('insert', 0, 8, track: front.id);
    final speech = _clip(
      'speech',
      2,
      5,
      audio: true,
      track: voice.id,
      source: 4,
      path: 'take.mp4',
    )..volume = .4;
    project.clips.addAll([
      insert,
      speech,
      camera,
      _clip('bed.wav', 0, 10, audio: true, track: music.id),
      _clip('hidden', 0, 9, track: 'off'),
      _clip('muted', 0, 9, audio: true, track: voice.id)..muted = true,
      _clip('offscreen', 0, 9, audio: true, track: voice.id)..hidden = true,
    ]);
    final gate = gates['insert'] = Completer<void>();
    final controller = create(initial: 3);
    final playing = controller.toggle();
    await tester.pump();
    expect(controller.error, isNull);
    expect(players, hasLength(4));
    expect(players.every((p) => p.cues.length == 1 && p.plays == 0), isTrue);
    expect(controller.videoControllerFor(insert), isNull);
    gate.complete();
    await playing;
    final base = player('take.mp4');
    final audio = player('take.mp4', audio: true);
    final overlay = player('insert');
    expect(base.cues.single, (
      'take.mp4',
      const Duration(seconds: 4),
      const Duration(seconds: 9),
    ));
    expect(audio.cues.single, (
      'take.mp4',
      const Duration(seconds: 5),
      const Duration(seconds: 9),
    ));
    expect(base.gain, .4);
    expect(audio.gain, .1);
    expect(overlay.gain, 0);
    expect(controller.audioReady, isTrue);
    expect(controller.videoControllerFor(speech), isNull);
    expect(controller.videoControllerFor(camera), same(base.texture));
    expect(controller.videoControllerFor(insert), same(overlay.texture));
    expect(controller.videoController, same(overlay.texture));
    expect(controller.activeVideo, same(insert));

    project.tracks.remove(back);
    project.tracks.insert(0, back);
    front.muted = false;
    camera.muted = true;
    voice.volume = .5;
    await controller.refresh();
    expect(controller.activeVideo, same(camera));
    expect(controller.videoController, same(base.texture));
    expect(base.gain, 0);
    expect(overlay.gain, 1);
    expect(audio.gain, .2);
    expect(players.every((p) => p.plays == 1 && p.cues.length == 1), isTrue);

    back.hidden = true;
    voice.muted = true;
    music.hidden = true;
    await controller.refresh();
    expect(controller.audioReady, isFalse);
    expect(controller.activeVideo, same(insert));
    expect(controller.videoControllerFor(camera), isNull);
    expect(players.where((p) => p.progress != null), [overlay]);
  });

  testWidgets(
    'unrelated cuts preserve continuous sound, video and one playhead',
    (tester) async {
      project.clips.addAll([
        _clip('bed', 0, 10, audio: true, source: 2),
        _clip('a', 0, 3, source: 8),
        _clip('overlay', 1, 1)..zIndex = 2,
        _clip('b', 3, 3, source: 10),
        _clip('effect', 4, 1, audio: true, source: 9),
      ]);
      final controller = create();
      await controller.toggle();
      final bed = player('bed', audio: true);
      final a = player('a');
      final progress = bed.progress!;
      final firstDone = a.complete!;
      expect(bed.cues.single.$3, const Duration(seconds: 12));
      expect(a.cues.single.$3, const Duration(seconds: 11));
      a.progress!(const Duration(milliseconds: 8900));
      expect(controller.position, 0);
      progress(const Duration(milliseconds: 3010));
      await tester.pump();
      expect(controller.activeVideo?.id, 'overlay');
      expect(a.plays, 1);
      player('overlay').complete!();
      await tester.pump();
      expect(controller.activeVideo?.id, 'a');
      expect(a.cues, hasLength(1));
      progress(const Duration(seconds: 5));
      await tester.pump();
      firstDone();
      expect(controller.position, 3);
      expect(player('b').cues.last.$2, const Duration(seconds: 10));
      progress(const Duration(seconds: 6));
      await tester.pump();
      final effect = player('effect', audio: true);
      expect(effect.cues.single.$2, const Duration(seconds: 9));
      effect.complete!();
      await tester.pump();
      expect(effect.progress, isNull);
      progress(const Duration(seconds: 8));
      await tester.pump();
      expect(controller.videoReady, isFalse);
      expect(controller.audioReady, isTrue);
      expect(bed.plays, 1);
      expect(bed.cues, hasLength(1));
      final done = bed.complete!;
      done();
      done();
      await tester.pump();
      expect(controller.position, 10);
      expect(controller.audioReady, isFalse);
      expect(controller.playing, isFalse);
      expect(ended, 1);
    },
  );

  testWidgets(
    'audio-only lessons cross gaps, respect trims, loop, pause and step',
    (tester) async {
      project.durationSeconds = 6;
      project.clips.add(
        _clip('speech', 1, 4, audio: true, source: 10)..sourceOutSeconds = 13,
      );
      final controller = create(initial: .8);
      await controller.initialize();
      expect(players, isEmpty);
      await controller.toggle();
      await tester.pump(const Duration(milliseconds: 208));
      final audio = player('speech', audio: true);
      expect(controller.videoReady, isFalse);
      expect(controller.audioReady, isTrue);
      expect(audio.cues.single, (
        'speech',
        const Duration(seconds: 10),
        const Duration(seconds: 13),
      ));
      final oldPosition = audio.progress!;
      oldPosition(const Duration(milliseconds: 10500));
      expect(controller.position, 1.5);
      controller.setLoop(1.25, 3.5);
      await tester.pump();
      expect(audio.cues.last.$3, const Duration(milliseconds: 12500));
      audio.complete!();
      await tester.pump();
      oldPosition(const Duration(seconds: 12));
      expect(controller.position, 1.25);
      expect(audio.cues.last.$2, const Duration(milliseconds: 10250));
      expect(ended, 0);
      final done = audio.complete!;
      await controller.pause();
      done();
      expect(audio.progress, isNull);
      expect(controller.audioReady, isTrue);
      await controller.step(1);
      expect(controller.position, closeTo(1.29, 1e-9));
      controller.setLoop(null, null);
      await controller.seek(3.75);
      await controller.toggle();
      audio.complete!();
      await tester.pump();
      expect(controller.position, 4);
      expect(controller.audioReady, isFalse);
      await tester.pump(const Duration(seconds: 2));
      expect(ended, 1);
    },
  );

  testWidgets('seeking past a blocked audio cue does not delay the new mix', (
    tester,
  ) async {
    project.clips.addAll([
      _clip('picture', 0, 10),
      _clip('slow', 0, 3, audio: true),
    ]);
    final gate = gates['slow'] = Completer<void>();
    final controller = create();
    final opening = controller.toggle();
    await tester.pump();
    final stale = player('slow', audio: true);
    final picture = player('picture');
    final seek = controller.seek(6);
    await tester.pump();
    expect(picture.plays, 1);
    expect(picture.cues.last.$2, const Duration(seconds: 6));
    expect(controller.videoReady, isTrue);
    expect(controller.audioReady, isFalse);
    stale.fail!('obsolete');
    gate.completeError(StateError('obsolete'));
    await Future.wait([opening, seek]);
    await tester.pump();
    expect(stale.disposals, 1);
    expect(stale.plays, 0);
    expect(controller.error, isNull);
    expect(controller.position, 6);
  });

  testWidgets('a slow incoming clip catches up to the running track', (
    tester,
  ) async {
    project.clips.addAll([
      _clip('sound', 0, 10, audio: true),
      _clip('slow', 1, 4, source: 5),
    ]);
    final gate = gates['slow'] = Completer<void>();
    final controller = create();
    await controller.toggle();
    final audio = player('sound', audio: true);
    audio.progress!(const Duration(seconds: 1));
    await tester.pump();
    final video = player('slow');
    expect(video.plays, 0);
    audio.progress!(const Duration(milliseconds: 1300));
    gate.complete();
    await tester.pump();
    expect(video.cues.last.$2, const Duration(milliseconds: 5300));
    expect(video.plays, 1);
    expect(audio.plays, 1);
    expect(controller.position, 1.3);
  });

  testWidgets(
    'seek and close silence live players without waiting on a blocked open',
    (tester) async {
      project.clips.addAll([
        _clip('sound', 0, 10, audio: true),
        _clip('picture', 0, 9),
        _clip('slow', 1, 3, audio: true),
      ]);
      final gate = gates['slow'] = Completer<void>();
      final controller = create(autoDispose: false);
      await controller.toggle();
      final audio = player('sound', audio: true);
      final video = player('picture');
      final oldPosition = audio.progress!;
      final oldDone = video.complete!;
      oldPosition(const Duration(seconds: 1));
      await tester.pump();
      final slow = player('slow', audio: true);
      final oldError = slow.fail!;
      final seek = controller.seek(2);
      final pause = controller.pause();
      await tester.pump();
      expect(audio.progress, isNull);
      expect(video.progress, isNull);
      controller.dispose();
      await tester.pump();
      expect(audio.disposals, 1);
      expect(video.disposals, 1);
      oldPosition(const Duration(seconds: 8));
      oldDone();
      oldError('obsolete');
      gate.complete();
      await Future.wait([seek, pause]);
      await tester.pump();
      expect(players.every((p) => p.disposals == 1), isTrue);
      expect(slow.plays, 0);
      expect(controller.position, 2);
      expect(controller.error, isNull);
      expect(ended, 0);
    },
  );

  testWidgets('decoder failure releases the entire mix and allows retry', (
    tester,
  ) async {
    project.clips.addAll([
      _clip('picture', 0, 10),
      _clip('bad', 0, 5, audio: true),
    ]);
    final controller = create();
    await controller.toggle();
    final stale = player('picture').progress!;
    player('bad', audio: true).fail!('broken audio');
    await tester.pump();
    expect(controller.error, contains('broken audio'));
    expect(controller.playing, isFalse);
    expect(controller.videoReady, isFalse);
    expect(controller.audioReady, isFalse);
    expect(players.every((p) => p.disposals == 1), isTrue);
    project.clips.last.muted = true;
    await controller.refresh();
    stale(const Duration(seconds: 8));
    expect(controller.position, 0);
    expect(controller.error, isNull);
    expect(controller.videoReady, isTrue);
    expect(controller.audioReady, isFalse);
  });
}
