import 'package:frameweave_studio/src/course_structure.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/timeline_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

StudioLesson _lesson() => StudioLesson(
  number: 1,
  slug: 'preview-test',
  title: 'Preview',
  videoPath: '',
  audioPath: '',
  metadataPath: '',
  assets: const [],
  metadataExtras: const {
    'scriptScenes': [
      {
        'id': 'main',
        'number': 1,
        'title': 'Intro',
        'durationTargetSeconds': 12,
      },
    ],
  },
  subtitles: parseSrt('1\n00:00:01,000 --> 00:00:04,000\nLive caption'),
  timeline: FrameWeaveTimelineProject.empty()
    ..durationSeconds = 12
    ..canvasWidth = 1600
    ..canvasHeight = 1200
    ..clips.add(
      FrameWeaveTimelineClip(
        id: 'title',
        assetId: 'title',
        label: 'Title',
        text: 'Heading',
        path: '',
        kind: FrameWeaveTimelineAssetKind.text,
        startSeconds: 0,
        durationSeconds: 8,
        x: .25,
        y: .25,
        width: .5,
        height: .125,
      ),
    )
    ..annotations.add(
      FrameWeaveAnnotationRegion(
        id: 'box',
        startSeconds: 0,
        endSeconds: 8,
        x: .1,
        y: .1,
        width: .25,
        height: .2,
      ),
    ),
);

Finder _key(String id) => find.byKey(ValueKey(id));

Future<ValueNotifier<bool>> _pumpEditor(
  WidgetTester tester,
  StudioLesson lesson, {
  Size size = const Size(1200, 960),
  ValueChanged<double>? onTime,
  VoidCallback? onChanged,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final fullscreen = ValueNotifier(false);
  addTearDown(fullscreen.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: ValueListenableBuilder(
          valueListenable: fullscreen,
          builder: (_, active, _) => TimelineEditor(
            lesson: lesson,
            enablePreview: false,
            previewFullscreen: active,
            onTogglePreviewFullscreen: () => fullscreen.value = !active,
            playhead: 2,
            selectedScene: lesson.sceneAt(2),
            onPlayheadChanged: onTime,
            onChanged: onChanged ?? () => fail('Preview edited the lesson'),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  return fullscreen;
}

void main() {
  testWidgets(
    'one aspect-fitted canvas keeps playing under the subtitle and controls',
    (tester) async {
      final lesson = _lesson();
      var time = 2.0;
      await _pumpEditor(tester, lesson, onTime: (value) => time = value);
      final canvas = _key('preview-canvas-stack');
      final original = tester.element(canvas);
      expect(find.byTooltip('全屏预览').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      await tester.tap(_key('preview-fullscreen'));
      await tester.pump();

      expect(tester.element(canvas), same(original));
      expect(
        find.byKey(const ValueKey('preview-canvas-stack'), skipOffstage: false),
        findsOneWidget,
      );
      expect(_key('timeline-scroll'), findsNothing);
      expect(find.text('素材库'), findsNothing);
      expect(_key('draw-annotation-button'), findsNothing);
      expect(find.byTooltip('退出全屏预览').hitTestable(), findsOneWidget);
      expect(find.text('Live caption'), findsOneWidget);
      expect(tester.getRect(canvas), const Rect.fromLTWH(0, 30, 1200, 900));
      expect(
        tester.getRect(_key('preview-text-title')),
        const Rect.fromLTWH(300, 255, 600, 112.5),
      );
      expect(
        tester.getRect(_key('annotation-box-box')),
        const Rect.fromLTWH(120, 120, 300, 180),
      );

      await tester.pump(const Duration(milliseconds: 250));
      expect(time, greaterThan(2));
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      await tester.tap(_key('preview-seek'));
      await tester.pump();
      expect(time, closeTo(6, .001));
      expect(find.text('00:06.000 / 00:12.000'), findsOneWidget);
      expect(_key('active-subtitle-cue'), findsNothing);
      expect(tester.getRect(canvas), const Rect.fromLTWH(0, 30, 1200, 900));
      await tester.binding.setSurfaceSize(const Size(1600, 900));
      await tester.pump();
      expect(tester.getRect(canvas), const Rect.fromLTWH(200, 0, 1200, 900));

      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      await tester.tap(find.byTooltip('退出全屏预览'));
      await tester.pump();
      expect(tester.element(canvas), same(original));
      expect(_key('timeline-scroll'), findsOneWidget);
      expect(find.text('素材库'), findsOneWidget);
      expect(find.text('00:06.000 / 00:12.000'), findsOneWidget);
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(lesson.dirty, isFalse);
    },
  );

  testWidgets(
    'preview cannot edit the selection and preserves zoom and undo history',
    (tester) async {
      final lesson = _lesson();
      final initial = lesson.timeline.toJson();
      var edits = 0;
      await _pumpEditor(
        tester,
        lesson,
        size: const Size(820, 600),
        onChanged: () => edits++,
      );
      final ruler = _key('timeline-ruler');
      final fit = tester.getSize(ruler).width;
      await tester.tap(_key('timeline-zoom-in'));
      await tester.pumpAndSettle();
      final zoomed = tester.getSize(ruler).width;
      expect(zoomed, greaterThan(fit));
      await tester.drag(_key('timeline-clip-title'), const Offset(40, 0));
      await tester.pump();
      final edited = lesson.timeline.toJson();
      expect(lesson.history.undoLabel, '移动片段');
      await tester.tap(_key('preview-fullscreen'));
      await tester.pump();

      expect(_key('annotation-resize-box'), findsNothing);
      await tester.tap(_key('preview-seek'));
      await tester.pump();
      await tester.dragFrom(
        tester.getCenter(_key('annotation-box-box')),
        const Offset(60, 30),
      );
      await tester.pump();

      Future<void> undo() async {
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pump();
      }

      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await undo();
      expect(lesson.timeline.toJson(), edited);
      expect(edits, 1);

      await tester.tap(find.byTooltip('退出全屏预览'));
      await tester.pump();
      expect(tester.getSize(ruler).width, zoomed);
      expect(
        tester.widget<IconButton>(_key('timeline-delete')).onPressed,
        isNotNull,
      );
      await undo();
      expect(lesson.timeline.toJson(), initial);
      expect(lesson.history.redoLabel, '移动片段');
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'switching to preview cancels in-flight edits and disables drawing',
    (tester) async {
      final lesson = _lesson();
      final initial = lesson.timeline.toJson();
      final fullscreen = await _pumpEditor(tester, lesson);
      for (final target in [
        'timeline-clip-title',
        'annotation-box-box',
        'annotation-draw-overlay',
      ]) {
        if (target == 'annotation-draw-overlay') {
          await tester.tap(_key('draw-annotation-button'));
          await tester.pump();
        }
        final drag = await tester.startGesture(tester.getCenter(_key(target)));
        await drag.moveBy(const Offset(40, 20));
        await tester.pump();
        fullscreen.value = true;
        await tester.pump();
        await drag.up();
        await tester.pump();
        expect(_key('annotation-draw-overlay'), findsNothing);
        await tester.dragFrom(
          tester.getCenter(_key('preview-canvas-stack')),
          const Offset(60, 30),
        );
        await tester.tap(find.byTooltip('退出全屏预览'));
        await tester.pump();
        expect(lesson.timeline.toJson(), initial, reason: target);
        expect(lesson.history.undoLabel, isNull);
      }
    },
  );
}
