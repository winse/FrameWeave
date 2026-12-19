import 'package:frameweave_studio/src/edit_commands.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/timeline_editor.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

StudioLesson _lesson([int number = 1]) => StudioLesson(
  number: number,
  slug: 'layers-$number',
  title: 'Layers $number',
  videoPath: '',
  audioPath: '',
  metadataPath: '',
  assets: const [
    StudioAsset(
      id: 'title',
      label: '标题',
      path: '',
      kind: FrameWeaveTimelineAssetKind.text,
    ),
  ],
  metadataExtras: const {
    'scriptScenes': [
      {
        'id': 'scene',
        'number': 1,
        'title': 'Intro',
        'durationTargetSeconds': 30,
      },
    ],
  },
  timeline: FrameWeaveTimelineProject.empty(),
);

FrameWeaveTimelineTrack _first(
  StudioLesson lesson,
  FrameWeaveTimelineTrackKind kind,
) => lesson.timeline.tracks.firstWhere((t) => t.kind == kind);

void _clip(
  StudioLesson lesson,
  FrameWeaveTimelineTrack track,
  String id, [
  double start = 1,
]) {
  TimelineEdits.addClip(
    lesson.timeline,
    FrameWeaveTimelineClip(
      id: id,
      assetId: id,
      label: id,
      path: '',
      trackId: track.id,
      kind: FrameWeaveTimelineAssetKind.values.byName(track.kind.name),
      startSeconds: start,
      durationSeconds: 4,
    ),
  );
}

Future<void> _pump(
  WidgetTester tester,
  StudioLesson lesson, {
  Size size = const Size(1100, 800),
  StudioLesson? other,
  VoidCallback? onChanged,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: TimelineEditor(
          lesson: lesson,
          courseLessons: [lesson, ?other],
          enablePreview: false,
          onRender: (_, _) {},
          onChanged: onChanged ?? () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

Finder _key(String id) => find.byKey(ValueKey('timeline-$id'));

Future<void> _tap(WidgetTester tester, String id) async {
  await tester.tap(_key(id));
  await tester.pumpAndSettle();
}

Future<void> _action(WidgetTester tester, String track, String action) async {
  await _tap(tester, 'track-menu-$track');
  await _tap(tester, 'track-$action-$track');
}

void main() {
  testWidgets(
    'taller timeline exposes more lanes and keeps the selected one on shrink',
    (tester) async {
      final lesson = _lesson();
      final last = lesson.timeline.tracks.last;
      for (var i = 0; i < 3; i++) {
        TimelineEdits.addTrack(
          lesson.timeline,
          FrameWeaveTimelineTrackKind.text,
        );
      }
      await _pump(tester, lesson);
      final lastLabel = _key('track-${last.id}');
      final divider = find.byKey(const ValueKey('split-tracks'));
      expect(lastLabel.hitTestable(), findsNothing);
      await tester.drag(divider, const Offset(0, -150));
      await tester.pumpAndSettle();
      expect(lastLabel.hitTestable(), findsOneWidget);
      await tester.tap(lastLabel);
      await tester.pumpAndSettle();
      await tester.drag(divider, const Offset(0, 150));
      await tester.pumpAndSettle();
      expect(lastLabel.hitTestable(), findsOneWidget);
      expect(
        _key('track-${lesson.timeline.tracks.first.id}').hitTestable(),
        findsNothing,
      );
      expect(lesson.dirty, isFalse);
    },
  );

  testWidgets(
    'compact editor adds every layer kind without shrinking rows or scrolling the time strip',
    (tester) async {
      final lesson = _lesson();
      var edits = 0;
      await _pump(
        tester,
        lesson,
        size: const Size(640, 340),
        onChanged: () => edits++,
      );
      expect(find.text('音频').hitTestable(), findsOneWidget);
      expect(_key('render').hitTestable(), findsOneWidget);
      final ruler = tester.getRect(_key('ruler'));
      final scene = tester.getRect(_key('scene-0-scene'));
      final first = lesson.timeline.tracks.first;
      final height = tester.getSize(_key('track-row-${first.id}')).height;
      for (final kind in FrameWeaveTimelineTrackKind.values) {
        final old = _first(lesson, kind);
        final index = lesson.timeline.tracks.indexOf(old);
        await _tap(tester, 'add-track');
        await _tap(tester, 'add-track-${kind.name}');
        final added = _first(lesson, kind);
        expect(added.id, isNot(old.id));
        expect(lesson.timeline.tracks[index + 1].id, old.id);
        final label = _key('track-${added.id}');
        expect(label.hitTestable(), findsOneWidget);
        expect(tester.widget<Semantics>(label).properties.selected, isTrue);
        expect(tester.getSize(_key('track-row-${added.id}')).height, height);
      }
      expect(edits, 5);
      expect(lesson.timeline.tracks, hasLength(10));
      expect(_key('track-${first.id}').hitTestable(), findsNothing);
      await tester.drag(_key('track-scroll'), const Offset(0, 155));
      await tester.pumpAndSettle();
      expect(_key('track-${first.id}').hitTestable(), findsOneWidget);
      expect(tester.getRect(_key('ruler')), ruler);
      expect(tester.getRect(_key('scene-0-scene')), scene);
      await _tap(tester, 'undo');
      expect(lesson.timeline.tracks, hasLength(9));
      await _tap(tester, 'redo');
      expect(lesson.timeline.tracks, hasLength(10));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'reorder is one edit; labels and clips follow the active lesson, not neighbour IDs',
    (tester) async {
      final lesson = _lesson();
      final other = _lesson(2);
      const video = FrameWeaveTimelineTrackKind.video;
      final base = _first(lesson, video);
      final top = TimelineEdits.addTrack(lesson.timeline, video);
      final index = lesson.timeline.tracks.indexOf(top);
      _clip(lesson, top, 'main');
      _clip(lesson, base, 'base');
      _clip(other, _first(other, video), 'third', 15);
      _clip(other, TimelineEdits.addTrack(other.timeline, video), 'second', 8);
      _clip(other, TimelineEdits.addTrack(other.timeline, video), 'first');
      final before = lesson.timeline.toJson();
      final otherBefore = other.timeline.toJson();
      var edits = 0;
      await _pump(tester, lesson, other: other, onChanged: () => edits++);
      double y(String id) => tester.getCenter(_key(id)).dy;
      void aligned() {
        expect(y('clip-main'), y('track-${top.id}'));
        expect(y('clip-base'), y('track-${base.id}'));
        expect(y('course-clip-1-first'), y('clip-main'));
        expect(y('course-clip-1-second'), y('clip-base'));
        expect(y('course-clip-1-third'), y('clip-base'));
      }

      aligned();
      final grip = _key('track-drag-${top.id}');
      final delta = Offset(0, -2 * tester.getSize(grip).height);
      for (final cancel in [true, false]) {
        final drag = await tester.startGesture(
          tester.getCenter(grip),
          kind: PointerDeviceKind.mouse,
        );
        await drag.moveBy(delta);
        await tester.pump(const Duration(milliseconds: 100));
        expect(lesson.timeline.toJson(), before);
        if (cancel) {
          await drag.cancel();
        } else {
          await drag.up();
        }
        await tester.pumpAndSettle();
        expect(edits, cancel ? 0 : 1);
      }
      expect(lesson.timeline.tracks[index - 2].id, top.id);
      aligned();
      await _tap(tester, 'undo');
      expect(lesson.timeline.toJson(), before);
      expect(lesson.dirty, isFalse);
      await _tap(tester, 'redo');
      expect(lesson.timeline.tracks[index - 2].id, top.id);
      await tester.drag(grip, -delta - const Offset(0, 2));
      await tester.pumpAndSettle();
      expect(lesson.timeline.tracks[index].id, top.id);
      await _tap(tester, 'track-${base.id}');
      await _action(tester, base.id, 'down');
      expect(lesson.timeline.tracks.last.id, base.id);
      expect(_key('clip-base').hitTestable(), findsOneWidget);
      aligned();
      await _action(tester, base.id, 'up');
      expect(
        lesson.timeline.tracks.last.kind,
        FrameWeaveTimelineTrackKind.audio,
      );
      expect(other.timeline.toJson(), otherBefore);
      expect(other.dirty, isFalse);
    },
  );

  testWidgets(
    'audio mute, visibility and renaming have independent undo checkpoints',
    (tester) async {
      final lesson = _lesson();
      const audio = FrameWeaveTimelineTrackKind.audio;
      final id = _first(lesson, audio).id;
      _clip(lesson, _first(lesson, audio), 'voice');
      await _pump(tester, lesson);
      await _tap(tester, 'track-$id');
      await _tap(tester, 'track-drag-$id');
      expect(lesson.history.undoLabel, isNull);
      await _tap(tester, 'track-mute-$id');
      expect(_first(lesson, audio).muted, isTrue);
      expect(lesson.timeline.clips.single.hidden, isFalse);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
      expect(_first(lesson, audio).muted, isFalse);
      await _tap(tester, 'redo');
      await _tap(tester, 'track-visibility-$id');
      expect(_first(lesson, audio).hidden, isTrue);
      await _action(tester, id, 'rename');
      await tester.enterText(_key('track-name'), '  旁白  ');
      await tester.tap(find.text('确定'));
      await tester.pumpAndSettle();
      expect(_first(lesson, audio).label, '旁白');
      await _tap(tester, 'undo');
      expect(_first(lesson, audio).label, '音频');
      await _tap(tester, 'undo');
      expect(_first(lesson, audio).hidden, isFalse);
      expect(_first(lesson, audio).muted, isTrue);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'selection targets assets without deselecting clips; only empty extras can be removed',
    (tester) async {
      final lesson = _lesson();
      const kind = FrameWeaveTimelineTrackKind.text;
      final original = _first(lesson, kind).id;
      await _pump(tester, lesson);
      await _tap(tester, 'add-track');
      await _tap(tester, 'add-track-text');
      final added = _first(lesson, kind).id;
      await tester.tap(find.byKey(const ValueKey('asset-button-title')));
      await tester.pumpAndSettle();
      final clip = lesson.timeline.clips.single;
      expect(lesson.timeline.trackFor(clip).id, added);
      await _tap(tester, 'track-$original');
      expect(tester.widget<IconButton>(_key('delete')).onPressed, isNotNull);
      await _tap(tester, 'track-menu-$added');
      expect(find.text('请先移走或删除层内片段'), findsOneWidget);
      await tester.tapAt(const Offset(900, 10));
      await tester.pumpAndSettle();
      await _action(tester, original, 'receive');
      expect(lesson.timeline.trackFor(clip).id, original);
      await _action(tester, added, 'remove');
      expect(lesson.timeline.tracks, hasLength(5));
      expect(_key('track-$added'), findsNothing);
      await _tap(tester, 'track-menu-$original');
      expect(find.text('至少保留一个文字图层'), findsOneWidget);
    },
  );

  testWidgets(
    'a scrolled audio row pans with the ruler and playhead, not its label',
    (tester) async {
      final lesson = _lesson();
      final audio = _first(lesson, FrameWeaveTimelineTrackKind.audio);
      for (var i = 0; i < 6; i++) {
        TimelineEdits.addTrack(
          lesson.timeline,
          FrameWeaveTimelineTrackKind.text,
        );
      }
      _clip(lesson, audio, 'music', 10);
      await _pump(tester, lesson);
      await _tap(tester, 'zoom-in');
      await tester.drag(_key('track-scroll'), const Offset(0, -300));
      await tester.pumpAndSettle();
      final label = _key('track-${audio.id}');
      expect(label.hitTestable(), findsOneWidget);
      final center = tester.getCenter(label);
      expect(tester.getCenter(_key('clip-music')).dy, center.dy);
      double left(String id) => tester.getTopLeft(_key(id)).dx;
      final blank = Offset(left('ruler') + 180, center.dy);
      await tester.tapAt(blank);
      await tester.pumpAndSettle();
      expect(left('playhead'), closeTo(blank.dx, .01));
      final positions = {
        for (final id in ['ruler', 'scene-0-scene', 'clip-music', 'playhead'])
          id: left(id),
      };
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendEventToBinding(
        PointerScrollEvent(
          kind: PointerDeviceKind.mouse,
          position: blank,
          scrollDelta: const Offset(0, 72),
        ),
      );
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      for (final entry in positions.entries) {
        expect(left(entry.key), closeTo(entry.value - 72, .01));
      }
      expect(tester.getCenter(label), center);
      expect(lesson.history.undoLabel, isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('changing lesson while dragging never reorders either project', (
    tester,
  ) async {
    final lesson = _lesson();
    final other = _lesson(2);
    await _pump(tester, lesson);
    final id = lesson.timeline.tracks.first.id;
    final drag = await tester.startGesture(
      tester.getCenter(_key('track-drag-$id')),
    );
    await drag.moveBy(const Offset(0, 88));
    await tester.pump(const Duration(milliseconds: 100));
    await _pump(tester, other);
    await drag.up();
    await tester.pumpAndSettle();
    expect(lesson.history.undoLabel, isNull);
    expect(other.history.undoLabel, isNull);
  });
}
