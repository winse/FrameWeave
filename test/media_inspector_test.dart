import 'dart:async';

import 'package:frameweave_studio/src/edit_commands.dart';
import 'package:frameweave_studio/src/media_probe.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/timeline_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _channel = MethodChannel('frameweave_studio/window');
const _file = r'C:\media\配乐 测试.MP4';
const _audio = FrameWeaveTimelineAssetKind.audio;
const _video = FrameWeaveTimelineAssetKind.video;
const _movie = MediaInfo(
  durationSeconds: 8,
  audioDurationSeconds: 6.5,
  hasAudio: true,
  width: 640,
  height: 360,
  fps: 24,
);

class _Probe extends MediaProbe {
  final paths = <String>[];
  MediaInfo? source = _movie;
  Completer<MediaInfo?>? pending;

  @override
  Future<MediaInfo?> inspect(String path) async {
    paths.add(path);
    return pending?.future ?? Future.value(source);
  }
}

StudioLesson _lesson([int number = 1]) => StudioLesson(
  number: number,
  slug: 'test$number',
  title: 'Test $number',
  videoPath: '',
  audioPath: '',
  timeline: FrameWeaveTimelineProject.empty(),
  assets: const [],
  metadataPath: '',
  metadataExtras: const {},
);

FrameWeaveTimelineClip _add(
  StudioLesson lesson,
  FrameWeaveTimelineAssetKind kind,
) {
  final clip = FrameWeaveTimelineClip(
    id: 'cut',
    assetId: 'take',
    label: 'take',
    path: _file,
    kind: kind,
    startSeconds: 3,
    durationSeconds: 6,
    sourceInSeconds: 1,
    sourceOutSeconds: 7,
    sourceDurationSeconds: 8,
  );
  TimelineEdits.addClip(lesson.timeline, clip);
  return clip;
}

Finder _key(String id) => find.byKey(ValueKey(id));

Future<void> _tap(WidgetTester tester, String id) async {
  await tester.tap(_key(id));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late StudioLesson lesson;
  late _Probe probe;
  late List<String> masks;
  late int edits;
  String? result;
  setUp(() {
    lesson = _lesson();
    probe = _Probe();
    masks = [];
    edits = 0;
    result = _file;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, (call) async {
          expect(call.method, 'pickMedia');
          masks.add(call.arguments as String);
          return result;
        });
  });
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null),
  );

  Future<void> show(
    WidgetTester tester, {
    double time = 0,
    StudioLesson? other,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1100, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: TimelineEditor(
            lesson: other ?? lesson,
            playhead: time,
            enablePreview: false,
            mediaProbe: probe,
            onChanged: () => edits++,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'audio import uses selected layer and playhead, never the video duration or picture',
    (tester) async {
      final target = TimelineEdits.addTrack(
        lesson.timeline,
        FrameWeaveTimelineTrackKind.audio,
      );
      await show(tester, time: 27.5);
      await _tap(tester, 'timeline-track-${target.id}');
      await _tap(tester, 'import-audio');
      expect(
        masks.single.split(';'),
        containsAll(['*.mp4', '*.mp3', '*.wav', '*.m4a']),
      );
      expect(probe.paths, [_file]);
      final clip = lesson.timeline.clips.single;
      expect(clip.kind, _audio);
      expect(clip.trackId, target.id);
      expect(clip.startSeconds, 27.5);
      expect(clip.durationSeconds, 2.5);
      expect(clip.sourceOutSeconds, 2.5);
      expect(clip.sourceDurationSeconds, 6.5);
      expect(lesson.timeline.canvasWidth, 1920);
      expect(lesson.timelineAssets.single.id, clip.assetId);
      expect(lesson.timelineAssets.single.path, _file);
      expect(edits, 1);
      expect(_key('timeline-clip-${clip.id}').hitTestable(), findsOneWidget);
      await _tap(tester, 'timeline-undo');
      expect(lesson.timeline.clips, isEmpty);
      expect(lesson.dirty, isFalse);
      await _tap(tester, 'timeline-redo');
      expect(lesson.timeline.clips.single.trackId, target.id);
    },
  );

  testWidgets('a blank lesson can start with just the sound of an MP4', (
    tester,
  ) async {
    lesson.durationKnown = false;
    await show(tester, time: 12);
    await _tap(tester, 'import-audio');
    final clip = lesson.timeline.clips.single;
    expect(clip.startSeconds, 0);
    expect(clip.durationSeconds, 6.5);
    expect(lesson.courseDuration, 6.5);
    expect(lesson.timeline.canvasWidth, 1920);
    expect(lesson.timeline.fps, 30);
    expect(
      tester.getTopLeft(_key('timeline-playhead')).dx,
      closeTo(tester.getTopLeft(_key('timeline-clip-${clip.id}')).dx, 1),
    );
    await _tap(tester, 'timeline-undo');
    expect(lesson.hasDuration, isFalse);
  });

  testWidgets('a video import creates both sources in one undo step', (
    tester,
  ) async {
    lesson.durationKnown = false;
    await show(tester);
    await _tap(tester, 'add-media');
    await _tap(tester, 'add-media-video');
    final project = lesson.timeline;
    expect(masks.single, contains('*.mp4'));
    expect(masks.single, isNot(contains('*.wav')));
    expect(
      [
        project.durationSeconds,
        project.canvasWidth,
        project.canvasHeight,
        project.fps,
      ],
      [8, 640, 360, 24],
    );
    expect(lesson.assets.map((a) => a.kind), unorderedEquals([_video, _audio]));
    expect(lesson.assets.map((a) => a.path), everyElement(_file));
    expect(project.clips, hasLength(2));
    final video = project.clips.first, sound = project.clips.last;
    expect(video.kind, _video);
    expect(sound.kind, _audio);
    expect(video.muted, isTrue);
    expect(sound.assetId, isNot(video.assetId));
    expect(project.audioGainFor(sound), 1);
    expect(sound.sourceOutSeconds, 6.5);
    expect(sound.trackId, isNot(video.trackId));
    expect(edits, 1);
    await _tap(tester, 'timeline-undo');
    expect(lesson.timeline.clips, isEmpty);
    expect(lesson.timeline.canvasWidth, 1920);
    expect(lesson.history.undoLabel, isNull);
  });

  testWidgets(
    'auto-created soundtrack above a selected video keeps the imported clip in view',
    (tester) async {
      final project = lesson.timeline;
      final music = _add(lesson, _audio)..path = r'C:\media\music.wav';
      TimelineEdits.moveTrack(project, music.trackId!, 1);
      final target = project.tracks.last;
      expect(target.kind, FrameWeaveTimelineTrackKind.video);
      await show(tester, time: 3);
      await _tap(tester, 'timeline-track-${target.id}');
      await _tap(tester, 'add-media');
      await _tap(tester, 'add-media-video');

      final video = project.clips.singleWhere((c) => c.kind == _video);
      final sound = project.clips.singleWhere(
        (c) => c.kind == _audio && c != music,
      );
      expect(video.trackId, target.id);
      expect(project.tracks.indexOf(target), 5);
      expect(sound.trackId, isNot(music.trackId));
      expect(_key('timeline-clip-${video.id}').hitTestable(), findsOneWidget);
      expect(_key('timeline-clip-${sound.id}').hitTestable(), findsOneWidget);
      expect(edits, 1);
    },
  );

  testWidgets(
    'cancel, unsupported, unreadable and silent selections do not edit',
    (tester) async {
      await show(tester);
      result = null;
      await _tap(tester, 'import-audio');
      result = 'invalid.txt';
      await _tap(tester, 'import-audio');
      expect(probe.paths, isEmpty);
      result = _file;
      probe.source = null;
      await _tap(tester, 'import-audio');
      expect(find.textContaining('无法读取媒体时长'), findsOneWidget);
      probe.source = const MediaInfo(
        durationSeconds: 10,
        width: 300,
        height: 200,
      );
      await _tap(tester, 'import-audio');
      expect(find.textContaining('没有可用的音频流'), findsOneWidget);
      expect(lesson.timeline.clips, isEmpty);
      expect(lesson.assets, isEmpty);
      expect(lesson.hasDuration, isTrue);
      expect(edits, 0);
    },
  );

  testWidgets('a pending media probe cannot land in a different lesson', (
    tester,
  ) async {
    final other = _lesson(2);
    probe.pending = Completer<MediaInfo?>();
    await show(tester);
    await _tap(tester, 'import-audio');
    expect(probe.paths, [_file]);
    await show(tester, other: other);
    probe.pending!.complete(_movie);
    await tester.pumpAndSettle();
    for (final l in [lesson, other]) {
      expect(l.timeline.clips, isEmpty);
      expect(l.assets, isEmpty);
    }
    expect(edits, 0);
  });

  testWidgets(
    'manual split keeps trim, selects sound, and locates it without duplicating',
    (tester) async {
      final video = _add(lesson, _video);
      await show(tester);
      await _tap(tester, 'timeline-clip-cut');
      await _tap(tester, 'detach-audio');
      expect(video.muted, isTrue);
      final sound = lesson.timeline.clips.last;
      expect(sound.kind, _audio);
      expect(sound.startSeconds, 3);
      expect(sound.sourceInSeconds, 1);
      expect(sound.sourceOutSeconds, 6.5);
      expect(sound.durationSeconds, 5.5);
      expect(find.text('Clip · ${sound.label}'), findsOneWidget);
      await _tap(tester, 'timeline-clip-cut');
      expect(find.text('定位已分离的原声'), findsOneWidget);
      await _tap(tester, 'detach-audio');
      expect(find.text('Clip · ${sound.label}'), findsOneWidget);
      expect(probe.paths, [_file]);
      expect(edits, 1);
      await _tap(tester, 'timeline-undo');
      expect(lesson.timeline.clips.single.muted, isFalse);
      expect(lesson.dirty, isFalse);
    },
  );

  testWidgets('deleting a video before its probe returns cancels the split', (
    tester,
  ) async {
    _add(lesson, _video);
    probe.pending = Completer<MediaInfo?>();
    await show(tester);
    await _tap(tester, 'timeline-clip-cut');
    await _tap(tester, 'detach-audio');
    await _tap(tester, 'timeline-delete');
    probe.pending!.complete(_movie);
    await tester.pumpAndSettle();
    expect(lesson.timeline.clips, isEmpty);
    expect(lesson.assets, isEmpty);
    expect(edits, 1);
  });

  testWidgets(
    'track and clip sliders commit once on release and undo independently',
    (tester) async {
      final clip = _add(lesson, _audio);
      await show(tester);
      await _tap(tester, 'timeline-clip-cut');
      for (final (i, scope) in ['layer', 'clip'].indexed) {
        final rect = tester.getRect(_key('$scope-volume'));
        final drag = await tester.startGesture(
          rect.centerRight - const Offset(12, 0),
          kind: PointerDeviceKind.mouse,
        );
        for (final dx in [20, 40, 60]) {
          await drag.moveTo(rect.center + Offset(60.0 - dx, 0));
          await tester.pump();
          expect(edits, i);
        }
        await drag.up();
        await tester.pumpAndSettle();
        expect(edits, i + 1);
      }
      expect(lesson.timeline.audioGainFor(clip), closeTo(.25, .02));
      await _tap(tester, 'clip-mute');
      expect(lesson.timeline.audioGainFor(clip), 0);
      await _tap(tester, 'timeline-undo');
      expect(lesson.history.undoLabel, '调整片段音量');
      await _tap(tester, 'timeline-undo');
      expect(
        lesson.timeline.audioGainFor(lesson.timeline.clips.single),
        closeTo(.5, .02),
      );
      await _tap(tester, 'timeline-undo');
      expect(lesson.history.undoLabel, isNull);
      expect(lesson.dirty, isFalse);
    },
  );

  testWidgets(
    'inspector assigns a clip to a compatible layer and respects lock',
    (tester) async {
      final clip = _add(lesson, _audio);
      final target = TimelineEdits.addTrack(
        lesson.timeline,
        FrameWeaveTimelineTrackKind.audio,
      );
      TimelineEdits.moveTrack(lesson.timeline, target.id, 0);
      await show(tester);
      await tester.drag(_key('timeline-track-scroll'), const Offset(0, -90));
      await tester.pumpAndSettle();
      await _tap(tester, 'timeline-clip-cut');
      await _tap(tester, 'clip-track');
      await tester.tap(find.text('所在图层 · ${target.label}').last);
      await tester.pumpAndSettle();
      expect(clip.trackId, target.id);
      expect(edits, 1);
      expect(_key('timeline-clip-cut').hitTestable(), findsOneWidget);
      await _tap(tester, 'timeline-lock');
      expect(
        tester.widget<DropdownButton<String>>(_key('clip-track')).onChanged,
        isNull,
      );
      expect(tester.widget<Slider>(_key('clip-volume')).onChanged, isNull);
      expect(tester.widget<IconButton>(_key('clip-mute')).onPressed, isNull);
      expect(tester.widget<Slider>(_key('layer-volume')).onChanged, isNotNull);
    },
  );

  testWidgets(
    'text and subtitle clips can be created, edited and reordered in the preview',
    (tester) async {
      await show(tester);
      Future<void> enter(String value) async {
        await tester.enterText(_key('caption-input'), value);
        await tester.tap(find.text('确定'));
        await tester.pumpAndSettle();
      }

      await _tap(tester, 'add-media');
      await _tap(tester, 'add-media-text');
      await enter('第一行');
      final title = lesson.timeline.clips.single;
      await _tap(tester, 'timeline-add-track');
      await _tap(tester, 'timeline-add-track-subtitle');
      final top = lesson.timeline.tracks.first;
      await _tap(tester, 'create-caption');
      await enter('初版');
      await _tap(tester, 'edit-caption');
      await enter('更新\n字幕');
      final subtitle = lesson.timeline.clips.singleWhere(
        (c) => c.trackId == top.id,
      );
      expect(subtitle.text, '更新\n字幕');
      expect(subtitle.label, '更新');
      final textKey = ValueKey('preview-text-${title.id}');
      final captionKey = ValueKey('preview-subtitle-${subtitle.id}');
      List<Key?> order() => tester
          .widget<Stack>(_key('preview-canvas-stack'))
          .children
          .map((e) => e.key)
          .where((k) => k == textKey || k == captionKey)
          .toList();
      expect(order(), [textKey, captionKey]);
      await _tap(tester, 'timeline-track-menu-${top.id}');
      await _tap(tester, 'timeline-track-down-${top.id}');
      await _tap(tester, 'timeline-track-menu-${top.id}');
      await _tap(tester, 'timeline-track-down-${top.id}');
      expect(order(), [captionKey, textKey]);
    },
  );
}
