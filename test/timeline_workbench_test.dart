import 'package:frameweave_studio/main.dart';
import 'package:frameweave_studio/src/course_structure.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

StudioLesson _lesson(int number, double duration) => StudioLesson(
  number: number,
  slug: 'lesson-$number',
  title: 'Lesson $number',
  videoPath: '',
  audioPath: '',
  metadataPath: '',
  assets: const [],
  timeline: FrameWeaveTimelineProject.empty()..durationSeconds = duration,
  metadataExtras: {
    'scriptScenes': [
      {
        'id': 'scene-01',
        'number': 1,
        'title': 'Scene in $number',
        'durationTargetSeconds': duration,
      },
    ],
  },
);

FrameWeaveTimelineClip _clip(String id, double start, double duration) =>
    FrameWeaveTimelineClip(
      id: id,
      assetId: id,
      label: id,
      path: '',
      kind: FrameWeaveTimelineAssetKind.video,
      startSeconds: start,
      durationSeconds: duration,
      sourceInSeconds: 2,
      sourceOutSeconds: 2 + duration,
      sourceDurationSeconds: duration + 8,
    );

FrameWeaveAnnotationRegion _region() => FrameWeaveAnnotationRegion(
  id: 'precise',
  note: 'Original note',
  startSeconds: 1.234567890123,
  endSeconds: 7.89123456789,
  x: .1234567890123,
  y: .2345678901234,
  width: .3456789012345,
  height: .4567890123456,
);

Finder key(String key) => find.byKey(ValueKey(key));

Future<void> _pump(
  WidgetTester tester,
  List<StudioLesson> lessons, {
  Size size = const Size(1100, 800),
  int current = 0,
  ({List<double> offsets, double? duration})? metrics,
  double time = 0,
  ValueChanged<double>? onTime,
  void Function(int, double)? onSelect,
  void Function(double, double)? onRender,
  VoidCallback? onChanged,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  var duration = 0.0;
  final offsets = <double>[];
  for (final lesson in lessons) {
    offsets.add(duration);
    duration += lesson.courseDuration;
  }
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: TimelineEditor(
          lesson: lessons[current],
          courseLessons: lessons,
          selectedLessonIndex: current,
          courseOffsets: metrics?.offsets ?? offsets,
          courseDurationSeconds: metrics == null ? duration : metrics.duration,
          playhead: time,
          onPlayheadChanged: onTime,
          onLessonTimeSelected: onSelect,
          selectedScene: lessons[current].sceneAt(time),
          onRender: onRender,
          enablePreview: false,
          onChanged: onChanged ?? () {},
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _press(WidgetTester tester, String name) async {
  await tester.tap(key('timeline-$name'));
  await tester.pump();
}

Future<void> _submit(WidgetTester tester, {bool request = false}) async {
  final action = request
      ? find.text('生成 AI 请求')
      : key('apply-annotation-button');
  // Let the focused field finish scrolling to the caret first.
  await tester.pumpAndSettle();
  await tester.ensureVisible(action);
  await tester.pumpAndSettle();
  await tester.tap(action);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'invalid annotation fields reject both actions without touching the model or history',
    (tester) async {
      final lesson = _lesson(1, 20);
      lesson.timeline.annotations.add(_region());
      final before = lesson.timeline.toJson();
      var changes = 0;
      await _pump(
        tester,
        [lesson],
        size: const Size(820, 600),
        time: 2,
        onChanged: () => changes++,
      );
      await tester.tap(key('annotation-box-precise'));
      await tester.pump();
      await tester.enterText(key('annotation-note-field'), 'Draft only');
      await tester.enterText(
        key('annotation-instruction-field'),
        'Draft request',
      );
      for (final (field, value, request) in [
        ('start', 'NaN', false),
        ('end', 'Infinity', true),
        ('start', '-1', true),
        ('end', '1', false),
        ('end', '21', true),
        ('x', 'oops', false),
        ('y', '-Infinity', true),
        ('width', '0', false),
        ('height', '0.99', true),
      ]) {
        final input = key('annotation-$field-field');
        final previous = tester.widget<TextField>(input).controller!.text;
        await tester.enterText(input, value);
        await _submit(tester, request: request);
        expect(lesson.timeline.toJson(), before, reason: '$field=$value');
        expect(lesson.history.undoLabel, isNull);
        expect(lesson.dirty, isFalse);
        expect(changes, 0);
        final error = key('annotation-validation-error');
        expect(tester.widget<Text>(error).data, isNotEmpty);
        expect(error.hitTestable(), findsOneWidget);
        await tester.enterText(input, previous);
      }
      await _submit(tester);
      expect(key('annotation-validation-error'), findsNothing);
      expect(lesson.timeline.annotations.single.note, 'Draft only');
      expect(changes, 1);
    },
  );

  testWidgets(
    'editing a note and generating a request keep precise times and coordinates',
    (tester) async {
      final lesson = _lesson(1, 20);
      final region = _region();
      lesson.timeline
        ..annotations.add(region)
        ..selectedAnnotationId = region.id;
      final before = region.toJson();
      await _pump(tester, [lesson]);
      await tester.enterText(key('annotation-note-field'), 'New note');
      await _submit(tester);
      expect(region.toJson(), {...before, 'note': 'New note'});
      await tester.enterText(
        key('annotation-instruction-field'),
        'Improve contrast',
      );
      await _submit(tester, request: true);
      final request = lesson.timeline.aiRequests.single;
      expect(request.startSeconds, before['startSeconds']);
      expect(request.endSeconds, before['endSeconds']);
      for (final field in ['x', 'y', 'width', 'height']) {
        expect(request.toJson()['region'][field], before[field]);
      }
      await _press(tester, 'undo');
      expect(lesson.timeline.aiRequests, isEmpty);
      expect(lesson.timeline.annotations.single.toJson(), {
        ...before,
        'note': 'New note',
      });
    },
  );

  testWidgets(
    'partial course metrics derive offsets and total without blank lessons',
    (tester) async {
      final lessons = [
        _lesson(1, 10),
        _lesson(2, 30)..durationKnown = false,
        _lesson(3, 10),
      ];
      lessons.last.timeline.clips.add(_clip('last', 0, 2));
      for (final metrics in <({List<double> offsets, double? duration})>[
        (offsets: [], duration: null),
        (offsets: [0], duration: 20),
        (offsets: [0, 10, 10], duration: null),
        (offsets: [0, 10, double.nan], duration: 20),
        (offsets: [0, 10, 10], duration: double.infinity),
      ]) {
        (int, double)? target;
        await _pump(
          tester,
          lessons,
          current: 2,
          metrics: metrics,
          onSelect: (index, seconds) => target = (index, seconds),
        );
        expect(key('timeline-scene-1-scene-01'), findsNothing);
        final ruler = tester.getRect(key('timeline-ruler'));
        final half = (ruler.width - 2) / 2;
        expect(
          tester.getTopLeft(key('timeline-clip-last')).dx,
          closeTo(ruler.left + half, .01),
        );
        await tester.tapAt(Offset(ruler.left + half / 2, ruler.center.dy));
        expect(target!.$1, 0);
        expect(target!.$2, closeTo(5, .01));
      }
    },
  );

  testWidgets(
    'the last tiny clip can be trimmed at fit and after zooming to the end',
    (tester) async {
      final lesson = _lesson(1, 120);
      final clip = _clip('end', 119.6, .4);
      lesson.timeline.clips.add(clip);
      await _pump(tester, [lesson], time: 120, size: const Size(820, 600));
      await _press(tester, 'zoom-fit');
      await tester.pumpAndSettle();
      final handle = key('timeline-clip-right-end');
      expect(tester.getSize(key('timeline-clip-end')).width, 18);
      expect(handle.hitTestable(), findsOneWidget);
      await _press(tester, 'zoom-in');
      await tester.pumpAndSettle();
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: key('timeline-scroll'),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(scroll.position.maxScrollExtent);
      await tester.pump();
      expect(handle.hitTestable(), findsOneWidget);
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await gesture.moveBy(const Offset(-1, 0));
      await gesture.up();
      await tester.pump();
      expect(clip.startSeconds, 119.6);
      expect(clip.durationSeconds, lessThan(.4));
      expect(clip.sourceInSeconds, 2);
    },
  );

  testWidgets(
    'read-only neighbours do not intercept a tiny active lesson handle',
    (tester) async {
      final first = _lesson(1, 1);
      final second = _lesson(2, 120);
      first.timeline.clips.add(_clip('tiny', 0, 1));
      second.timeline.clips.add(_clip('summary', 0, 120));
      await _pump(tester, [first, second], size: const Size(820, 600));
      await _press(tester, 'zoom-fit');
      await tester.pumpAndSettle();
      expect(key('timeline-clip-right-tiny').hitTestable(), findsOneWidget);
      expect(
        key('timeline-course-clip-1-summary').hitTestable(),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'minimum desktop viewport keeps controls reachable and routes editing shortcuts by focus',
    (tester) async {
      final lesson = _lesson(1, 20);
      lesson.timeline
        ..annotations.add(_region())
        ..selectedAnnotationId = 'precise'
        ..clips.add(_clip('cut', 1, 8));
      await _pump(
        tester,
        [lesson],
        size: const Size(820, 600),
        onRender: (_, _) {},
      );
      for (final action in [
        key('timeline-render'),
        key('timeline-zoom-fit'),
        key('draw-annotation-button'),
        find.byTooltip('检索字幕'),
        find.byTooltip('上一帧'),
      ]) {
        expect(action.hitTestable(), findsOneWidget);
      }
      final input = key('annotation-note-field');
      await tester.ensureVisible(input);
      await tester.enterText(input, 'AB');
      final controller = tester.widget<TextField>(input).controller!;
      controller.selection = const TextSelection.collapsed(offset: 0);
      // Flutter coalesces nearby text edits into one undo entry.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump(const Duration(milliseconds: 600));
      expect(controller.text, 'B');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(controller.text, 'AB');
      expect(lesson.dirty, isFalse);
      await _press(tester, 'clip-cut');
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(lesson.timeline.clips, isEmpty);
      expect(lesson.history.undoLabel, '删除片段');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    '18px centre moves without trimming; a single undo and redo restore the whole drag',
    (tester) async {
      final lessons = List.generate(
        69,
        (i) => _lesson(i + 1, i == 0 ? 415.4 : 30),
      );
      final item = _clip('short', 40, 8);
      lessons.first.timeline.clips.add(item);
      await _pump(tester, lessons);
      final tile = key('timeline-clip-short');
      expect(tester.getSize(tile).width, 18);
      final gesture = await tester.startGesture(tester.getCenter(tile));
      await gesture.moveBy(const Offset(.5, 0));
      await tester.pump();
      expect(lessons.first.history.undoLabel, isNull);
      await gesture.moveBy(const Offset(.5, 0));
      await gesture.up();
      await tester.pump();
      expect(item.startSeconds, greaterThan(40));
      expect(
        [item.durationSeconds, item.sourceInSeconds, item.sourceOutSeconds],
        [8, 2, 10],
      );
      await _press(tester, 'undo');
      expect(lessons.first.timeline.clips.single.startSeconds, 40);
      expect(lessons.first.history.undoLabel, isNull);
      expect(lessons.first.dirty, isFalse);
      await _press(tester, 'redo');
      expect(
        lessons.first.timeline.clips.single.startSeconds,
        item.startSeconds,
      );
      expect(lessons.first.dirty, isTrue);
    },
  );

  testWidgets(
    'mouse trim keeps source out fixed across repeated pointer frames',
    (tester) async {
      final lesson = _lesson(1, 12);
      final clip = _clip('mouse', 0, 12);
      lesson.timeline.clips.add(clip);
      await _pump(tester, [lesson, _lesson(2, 12)]);
      final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final start = tester.getCenter(key('timeline-clip-left-mouse'));
      await pointer.addPointer(location: start);
      await tester.pump();
      await pointer.down(start);
      await tester.pump();
      for (var i = 1; i <= 10; i++) {
        await pointer.moveTo(start + Offset(10.0 * i, 0));
        await tester.pump(const Duration(milliseconds: 25));
      }
      await pointer.up();
      await pointer.removePointer();
      await tester.pump();
      expect(clip.startSeconds, greaterThan(2));
      expect(clip.sourceInSeconds, closeTo(2 + clip.startSeconds, 1e-6));
      expect(clip.endSeconds, 12);
      expect(clip.sourceOutSeconds, 14);
      expect(lesson.history.undoLabel, '裁剪片段');
    },
  );

  testWidgets(
    'shared viewport moves ticks, clips and cursor equally and zoom keeps cursor anchored',
    (tester) async {
      final lessons = List.generate(
        69,
        (i) => _lesson(i + 1, i == 0 ? 415.4 : 30),
      );
      lessons.first.timeline.clips.add(_clip('narrow', 200, 8));
      await _pump(tester, lessons, time: 200);
      final elements = [
        'timeline-ruler',
        'timeline-clip-narrow',
        'timeline-playhead',
      ];
      double x(String name) => tester.getTopLeft(key(name)).dx;
      final initial = elements.map(x).toList();
      final scroll = tester.state<ScrollableState>(
        find.descendant(
          of: key('timeline-scroll'),
          matching: find.byType(Scrollable),
        ),
      );
      scroll.position.jumpTo(80);
      await tester.pump();
      for (final (index, name) in elements.indexed) {
        expect(x(name) - initial[index], closeTo(-80, .01));
      }
      final head = x('timeline-playhead');
      await _press(tester, 'zoom-in');
      await tester.pump();
      expect(x('timeline-playhead'), closeTo(head, .01));
      expect(x('timeline-clip-narrow'), closeTo(head, .01));
      expect(key('timeline-scene-68-scene-01'), findsNothing);
      await _press(tester, 'zoom-fit');
      await tester.pump();
      expect(key('timeline-scene-68-scene-01'), findsOneWidget);
    },
  );

  testWidgets(
    'active sound clip and playhead stay in view after switching lessons or shrinking the window',
    (tester) async {
      final lessons = [_lesson(1, 100), _lesson(2, 36)];
      lessons.last.timeline.clips.add(
        _clip('music', 0, 36)..kind = FrameWeaveTimelineAssetKind.audio,
      );
      const wide = Size(1160, 800);
      await _pump(tester, lessons, size: wide);
      await _pump(tester, lessons, current: 1, size: wide);
      await tester.pumpAndSettle();
      expect(key('timeline-clip-music').hitTestable(), findsOneWidget);
      await _pump(tester, lessons, size: wide, current: 1, time: 23);
      await tester.pumpAndSettle();
      await tester.binding.setSurfaceSize(const Size(640, 340));
      await tester.pumpAndSettle();
      final view = tester.getRect(key('timeline-scroll'));
      final x = tester.getCenter(key('timeline-playhead')).dx;
      expect(x, inInclusiveRange(view.left, view.right));
      expect(key('timeline-clip-music').hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'global seeks skip unknown courses; repeated scene IDs have one active owner',
    (tester) async {
      final lessons = [
        _lesson(1, 10),
        _lesson(2, 30)..durationKnown = false,
        _lesson(3, 10),
      ];
      (int, double)? target;
      await _pump(
        tester,
        lessons,
        onSelect: (index, time) => target = (index, time),
      );
      bool active(int i) => tester
          .widget<Semantics>(key('timeline-scene-$i-scene-01'))
          .properties
          .selected!;
      expect(active(0), isTrue);
      expect(key('timeline-scene-1-scene-01'), findsNothing);
      expect(active(2), isFalse);
      final ruler = tester.getRect(key('timeline-ruler'));
      await tester.tapAt(
        Offset(ruler.left + (ruler.width - 2) * .75, ruler.center.dy),
      );
      await tester.pump();
      expect(target!.$1, 2);
      expect(target!.$2, closeTo(5, .01));
      expect(lessons.every((l) => !l.dirty), isTrue);
    },
  );

  testWidgets(
    'Ctrl group drag, selection render, lock, hide, copy and delete share real history',
    (tester) async {
      final lesson = _lesson(1, 40);
      final a = _clip('a', 2, 3);
      final b = _clip('b', 10, 3);
      lesson.timeline.clips.addAll([a, b]);
      (double, double)? range;
      await _pump(tester, [lesson], onRender: (a, b) => range = (a, b));
      await _press(tester, 'clip-a');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await _press(tester, 'clip-b');
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await _press(tester, 'render');
      expect(range, (2.0, 13.0));
      await tester.drag(key('timeline-clip-a'), const Offset(42, 0));
      await tester.pump();
      expect(a.startSeconds, greaterThan(2));
      expect(b.startSeconds - a.startSeconds, closeTo(8, 1e-6));
      await _press(tester, 'lock');
      expect(lesson.timeline.clips.every((c) => c.locked), isTrue);
      final frozen = a.startSeconds;
      await tester.drag(key('timeline-clip-a'), const Offset(100, 0));
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.pump();
      expect(a.startSeconds, frozen);
      expect(lesson.timeline.clips, hasLength(2));
      await _press(tester, 'lock');
      await _press(tester, 'hide');
      expect(lesson.timeline.visibleClips, isEmpty);
      await _press(tester, 'hide');
      await _press(tester, 'copy');
      expect(lesson.timeline.clips.map((c) => c.id).toSet(), hasLength(4));
      await _press(tester, 'delete');
      expect(lesson.timeline.clips.map((c) => c.id), ['a', 'b']);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(lesson.timeline.clips, hasLength(4));
    },
  );

  testWidgets(
    'cancelled trim and annotation drag do not leak into snapshots or history',
    (tester) async {
      final lesson = _lesson(1, 20);
      lesson.timeline.clips.add(_clip('cut', 1, 8));
      lesson.timeline.annotations.add(
        FrameWeaveAnnotationRegion(
          id: 'box',
          startSeconds: 0,
          endSeconds: 10,
          x: .2,
          y: .2,
          width: .4,
          height: .4,
        ),
      );
      final before = lesson.timeline.toJson();
      await _pump(tester, [lesson]);
      for (final name in ['timeline-clip-left-cut', 'annotation-box-box']) {
        final drag = await tester.startGesture(tester.getCenter(key(name)));
        await drag.moveBy(const Offset(40, 10));
        await tester.pump();
        expect(lesson.timeline.toJson(), before);
        await drag.cancel();
        await tester.pump();
        expect(lesson.timeline.toJson(), before);
        expect(lesson.history.undoLabel, isNull);
        expect(lesson.dirty, isFalse);
      }
    },
  );

  testWidgets(
    'subtitle workbench shows matching context, scene and annotation and seeks the cue',
    (tester) async {
      final lesson = _lesson(1, 20);
      lesson.subtitles = parseSrt(
        'WEBVTT\n\n00:01.000 --> 00:02.000\nBefore\n\n00:03.250 --> 00:04.000\nBeta [V1]\n\n00:05.000 --> 00:06.000\nAfter',
        sourcePath: 'demo.vtt',
      );
      lesson.timeline.annotations.add(
        FrameWeaveAnnotationRegion(
          id: 'box',
          label: 'Review',
          startSeconds: 3.5,
          endSeconds: 5,
          x: .2,
          y: .2,
          width: .2,
          height: .2,
        ),
      );
      var time = 0.0;
      await _pump(tester, [lesson], onTime: (t) => time = t);
      await tester.tap(find.byTooltip('检索字幕'));
      await tester.pumpAndSettle();
      await tester.enterText(key('subtitle-query'), '[v1]');
      await tester.pump();
      expect(key('subtitle-cue-0'), findsNothing);
      expect(find.text('Before'), findsOneWidget);
      expect(find.text('After'), findsOneWidget);
      expect(find.textContaining('标注：Review'), findsOneWidget);
      expect(find.textContaining('场景 1 · Scene in 1'), findsOneWidget);
      await tester.tap(key('subtitle-cue-1'));
      await tester.pumpAndSettle();
      expect(time, 3.25);
      expect(key('active-subtitle-cue'), findsOneWidget);
      expect(lesson.dirty, isFalse);
    },
  );
}
