import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frameweave_studio/main.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';

void main() {
  testWidgets('clip edge handles trim the timeline in both directions', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final clip = FrameWeaveTimelineClip(
      id: 'clip-1',
      assetId: 'image-1',
      label: '封面图片',
      path: '',
      kind: FrameWeaveTimelineAssetKind.image,
      startSeconds: 2,
      durationSeconds: 8,
      sourceInSeconds: 0,
      sourceOutSeconds: 8,
      sourceDurationSeconds: 20,
    );
    final lesson = _lesson(
      FrameWeaveTimelineProject.empty()
        ..durationSeconds = 20
        ..clips.add(clip),
    );

    await tester.pumpWidget(_editor(lesson));
    await tester.pump();

    final tile = find.byKey(const ValueKey('timeline-clip-clip-1'));
    final leftHandle = find.byKey(const ValueKey('timeline-clip-left-clip-1'));
    final rightHandle = find.byKey(
      const ValueKey('timeline-clip-right-clip-1'),
    );
    expect(tile, findsOneWidget);
    expect(leftHandle, findsOneWidget);
    expect(rightHandle, findsOneWidget);
    final tileRect = tester.getRect(tile);
    final scale = tileRect.width / clip.durationSeconds;
    final trimPixels = math.min(84.0, tileRect.width / 4);
    final trimDelta = trimPixels / scale;
    final leftGesture = await tester.startGesture(tester.getCenter(leftHandle));
    await leftGesture.moveBy(Offset(trimPixels, 0));
    await leftGesture.up();
    await tester.pump();
    expect(clip.startSeconds, closeTo(2 + trimDelta, 0.01));
    expect(clip.durationSeconds, closeTo(8 - trimDelta, 0.01));
    expect(clip.sourceInSeconds, closeTo(trimDelta, 0.01));
    expect(clip.effectiveSourceOutSeconds, closeTo(8, 0.01));

    final rightGesture = await tester.startGesture(
      tester.getCenter(rightHandle),
    );
    await rightGesture.moveBy(Offset(-trimPixels, 0));
    await rightGesture.up();
    await tester.pump();
    expect(clip.startSeconds, closeTo(2 + trimDelta, 0.01));
    expect(clip.durationSeconds, closeTo(8 - 2 * trimDelta, 0.01));
    expect(clip.sourceInSeconds, closeTo(trimDelta, 0.01));
    expect(clip.effectiveSourceOutSeconds, closeTo(8 - trimDelta, 0.01));
    expect(lesson.dirty, isTrue);
  });

  testWidgets(
    'selecting a clip without moving it does not mark the lesson dirty',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1440, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final clip = FrameWeaveTimelineClip(
        id: 'clip-1',
        assetId: 'video-1',
        label: '窗口录制',
        path: '',
        kind: FrameWeaveTimelineAssetKind.video,
        startSeconds: 0,
        durationSeconds: 10,
        sourceInSeconds: 0,
        sourceOutSeconds: 10,
        sourceDurationSeconds: 10,
      );
      final lesson = _lesson(
        FrameWeaveTimelineProject.empty()
          ..durationSeconds = 20
          ..clips.add(clip),
      );

      await tester.pumpWidget(_editor(lesson));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('timeline-clip-clip-1')));
      await tester.pump();

      expect(lesson.dirty, isFalse);
      expect(find.text('Clip · 窗口录制'), findsOneWidget);
    },
  );

  testWidgets('drawing an annotation opens the editor and applies fields', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final lesson = _lesson(
      FrameWeaveTimelineProject.empty()..durationSeconds = 20,
    );

    await tester.pumpWidget(_editor(lesson));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('draw-annotation-button')));
    await tester.pump();

    final overlay = find.byKey(const ValueKey('annotation-draw-overlay'));
    expect(overlay, findsOneWidget);
    final overlayRect = tester.getRect(overlay);
    await tester.dragFrom(
      Offset(overlayRect.left + 40, overlayRect.top + 40),
      const Offset(240, 170),
    );
    await tester.pump();

    expect(lesson.timeline.annotations, hasLength(1));
    final annotation = lesson.timeline.annotations.single;
    expect(find.byKey(const ValueKey('annotation-inspector')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('annotation-label-field')),
      '重点按钮',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-note-field')),
      '调整留白并提高对比度',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-start-field')),
      '2.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-end-field')),
      '9.5',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('apply-annotation-button')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('apply-annotation-button')));
    await tester.pump();

    expect(annotation.label, '重点按钮');
    expect(annotation.note, '调整留白并提高对比度');
    expect(annotation.startSeconds, closeTo(2.5, 0.001));
    expect(annotation.endSeconds, closeTo(9.5, 0.001));
    expect(lesson.timeline.selectedAnnotationId, annotation.id);
    expect(lesson.dirty, isTrue);
  });

  testWidgets('dragging an annotation box moves its normalized region', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-1',
      startSeconds: 0,
      endSeconds: 10,
      x: 0.2,
      y: 0.2,
      width: 0.25,
      height: 0.25,
    );
    final lesson = _lesson(
      FrameWeaveTimelineProject.empty()
        ..durationSeconds = 20
        ..annotations.add(annotation),
    );

    await tester.pumpWidget(_editor(lesson));
    await tester.pump();

    final box = find.byKey(const ValueKey('annotation-box-annotation-1'));
    expect(box, findsOneWidget);
    await tester.drag(box, const Offset(80, 40));
    await tester.pump();

    expect(annotation.x, greaterThan(0.2));
    expect(annotation.y, greaterThan(0.2));
    expect(lesson.timeline.selectedAnnotationId, annotation.id);
  });

  testWidgets('moving an annotation stays inside the preview bounds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-boundary-move',
      startSeconds: 0,
      endSeconds: 10,
      x: 0.65,
      y: 0.65,
      width: 0.25,
      height: 0.25,
    );
    final lesson = _lesson(
      FrameWeaveTimelineProject.empty()
        ..durationSeconds = 20
        ..annotations.add(annotation),
    );

    await tester.pumpWidget(_editor(lesson));
    await tester.pump();

    final box = find.byKey(
      const ValueKey('annotation-box-annotation-boundary-move'),
    );
    expect(box, findsOneWidget);
    final canvas = tester.getRect(
      find.byKey(const ValueKey('preview-canvas-stack')),
    );
    await tester.drag(box, Offset(canvas.width * 2, canvas.height * 2));
    await tester.pump();

    expect(annotation.x, closeTo(1 - annotation.width, 0.001));
    expect(annotation.y, closeTo(1 - annotation.height, 0.001));
    expect(annotation.x + annotation.width, lessThanOrEqualTo(1.001));
    expect(annotation.y + annotation.height, lessThanOrEqualTo(1.001));
  });

  testWidgets('resizing an annotation stays inside the preview bounds', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-boundary-resize',
      startSeconds: 0,
      endSeconds: 10,
      x: 0.6,
      y: 0.6,
      width: 0.2,
      height: 0.2,
    );
    final lesson = _lesson(
      FrameWeaveTimelineProject.empty()
        ..durationSeconds = 20
        ..annotations.add(annotation),
    );

    await tester.pumpWidget(_editor(lesson));
    await tester.pump();

    final resizeHandle = find.byKey(
      const ValueKey('annotation-resize-annotation-boundary-resize'),
    );
    expect(resizeHandle, findsOneWidget);
    final annotationBox = find.byKey(
      const ValueKey('annotation-box-annotation-boundary-resize'),
    );
    expect(annotationBox, findsOneWidget);
    final annotationRect = tester.getRect(annotationBox);
    final canvas = tester.getRect(
      find.byKey(const ValueKey('preview-canvas-stack')),
    );
    await tester.dragFrom(
      Offset(annotationRect.right - 4, annotationRect.bottom - 4),
      Offset(canvas.width * 2, canvas.height * 2),
    );
    await tester.pump();

    expect(annotation.x + annotation.width, closeTo(1, 0.001));
    expect(annotation.y + annotation.height, closeTo(1, 0.001));
    expect(annotation.width, greaterThan(0.2));
    expect(annotation.height, greaterThan(0.2));
    expect(annotation.x + annotation.width, lessThanOrEqualTo(1.001));
    expect(annotation.y + annotation.height, lessThanOrEqualTo(1.001));
  });

  testWidgets('deleting the selected annotation clears the editor selection', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-delete',
      startSeconds: 0,
      endSeconds: 10,
      x: 0.1,
      y: 0.1,
      width: 0.3,
      height: 0.3,
    );
    final lesson = _lesson(
      FrameWeaveTimelineProject.empty()
        ..durationSeconds = 20
        ..annotations.add(annotation)
        ..selectedAnnotationId = annotation.id,
    );

    await tester.pumpWidget(_editor(lesson));
    await tester.pump();
    expect(find.byKey(const ValueKey('annotation-inspector')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('annotation-box-annotation-delete')),
      findsOneWidget,
    );

    final deleteButton = find.byTooltip('删除标注');
    await tester.ensureVisible(deleteButton);
    await tester.pumpAndSettle();
    await tester.tap(deleteButton);
    await tester.pump();

    expect(lesson.timeline.annotations, isEmpty);
    expect(lesson.timeline.selectedAnnotationId, isNull);
    expect(find.byKey(const ValueKey('annotation-inspector')), findsNothing);
    expect(
      find.byKey(const ValueKey('annotation-box-annotation-delete')),
      findsNothing,
    );
    expect(lesson.dirty, isTrue);
  });
}

Widget _editor(StudioLesson lesson) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: SizedBox(
      width: 1200,
      height: 900,
      child: TimelineEditor(
        lesson: lesson,
        enablePreview: false,
        onChanged: () {},
      ),
    ),
  ),
);

StudioLesson _lesson(FrameWeaveTimelineProject project) => StudioLesson(
  number: 1,
  slug: 'demo',
  title: 'Demo lesson',
  videoPath: '',
  audioPath: '',
  timeline: project,
  assets: const [],
  metadataPath: '',
  metadataExtras: <String, dynamic>{},
);
