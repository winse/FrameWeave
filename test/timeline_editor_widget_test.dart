import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:frameweave_studio/main.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';

void main() {
  testWidgets('adding an image asset creates an image track clip and preview', (
    tester,
  ) async {
    final sample = File('data/palantir-bootcamp-videos/test-lesson8.png');
    final imagePath =
        (sample.existsSync() ? sample : File('test/fixtures/cover.png'))
            .absolute
            .path;
    expect(File(imagePath).existsSync(), isTrue);
    final lesson = _lesson(
      timeline: FrameWeaveTimelineProject.empty(),
      assets: [
        StudioAsset(
          id: 'image-cover',
          label: '封面图片',
          path: imagePath,
          kind: FrameWeaveTimelineAssetKind.image,
        ),
      ],
    );

    await _pumpEditor(tester, lesson);
    final assetButton = find.byKey(const ValueKey('asset-button-image-cover'));
    expect(assetButton, findsOneWidget);
    await tester.tap(assetButton);
    await tester.pump();

    expect(lesson.timeline.clips, hasLength(1));
    final clip = lesson.timeline.clips.single;
    expect(clip.kind, FrameWeaveTimelineAssetKind.image);
    expect(clip.trackKind, FrameWeaveTimelineTrackKind.image);
    expect(clip.assetId, 'image-cover');
    expect(clip.path, imagePath);
    expect(find.byKey(ValueKey('preview-image-${clip.id}')), findsOneWidget);
    expect(find.byKey(ValueKey('timeline-clip-${clip.id}')), findsOneWidget);
    expect(lesson.dirty, isTrue);
  });

  testWidgets('default timeline keeps a short lesson clip edge visible', (
    tester,
  ) async {
    final clip = FrameWeaveTimelineClip(
      id: 'clip-default',
      assetId: 'video-1',
      label: '窗口录制',
      path: '',
      kind: FrameWeaveTimelineAssetKind.video,
      startSeconds: 0,
      durationSeconds: 30,
      sourceInSeconds: 0,
      sourceOutSeconds: 30,
      sourceDurationSeconds: 30,
    );
    final lesson = _lesson(
      timeline: FrameWeaveTimelineProject(
        durationSeconds: 30,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        clips: [clip],
        annotations: [],
        aiRequests: [],
      ),
    );

    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: SizedBox(
            width: 820,
            height: 900,
            child: TimelineEditor(
              lesson: lesson,
              enablePreview: false,
              onChanged: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final rightHandle = find.byKey(
      const ValueKey('timeline-clip-right-clip-default'),
    );
    expect(rightHandle, findsOneWidget);
    expect(tester.getRect(rightHandle).right, lessThanOrEqualTo(820));
  });

  testWidgets('trims a clip from both edges through the timeline', (
    tester,
  ) async {
    final clip = FrameWeaveTimelineClip(
      id: 'clip-image',
      assetId: 'image-1',
      label: '裁剪图片',
      path: '',
      kind: FrameWeaveTimelineAssetKind.image,
      startSeconds: 2,
      durationSeconds: 4,
      sourceInSeconds: 1,
      sourceOutSeconds: 5,
      sourceDurationSeconds: 12,
    );
    final lesson = _lesson(
      timeline: FrameWeaveTimelineProject(
        durationSeconds: 20,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        clips: [clip],
        annotations: [],
        aiRequests: [],
      ),
    );

    await _pumpEditor(tester, lesson);

    final tile = find.byKey(const ValueKey('timeline-clip-clip-image'));
    final leftHandle = find.byKey(
      const ValueKey('timeline-clip-left-clip-image'),
    );
    expect(tile, findsOneWidget);
    expect(leftHandle, findsOneWidget);
    final tileRect = tester.getRect(tile);
    final scale = tileRect.width / clip.durationSeconds;
    final trimPixels = math.min(84.0, tileRect.width / 4);
    final trimDelta = trimPixels / scale;
    final leftGesture = await tester.startGesture(tester.getCenter(leftHandle));
    await leftGesture.moveBy(Offset(trimPixels, 0));
    await leftGesture.up();
    await tester.pump();

    expect(clip.startSeconds, closeTo(2 + trimDelta, 0.01));
    expect(clip.durationSeconds, closeTo(4 - trimDelta, 0.01));
    expect(clip.sourceInSeconds, closeTo(1 + trimDelta, 0.01));
    expect(clip.sourceOutSeconds, closeTo(5, 0.01));

    final rightHandle = find.byKey(
      const ValueKey('timeline-clip-right-clip-image'),
    );
    expect(rightHandle, findsOneWidget);
    final rightGesture = await tester.startGesture(
      tester.getCenter(rightHandle),
    );
    await rightGesture.moveBy(Offset(-trimPixels, 0));
    await rightGesture.up();
    await tester.pump();

    expect(clip.startSeconds, closeTo(2 + trimDelta, 0.01));
    expect(clip.durationSeconds, closeTo(4 - 2 * trimDelta, 0.01));
    expect(clip.sourceInSeconds, closeTo(1 + trimDelta, 0.01));
    expect(clip.sourceOutSeconds, closeTo(5 - trimDelta, 0.01));
  });

  testWidgets('框选 creates an annotation and editor applies its fields', (
    tester,
  ) async {
    final lesson = _lesson(timeline: FrameWeaveTimelineProject.empty());

    await _pumpEditor(tester, lesson);
    await tester.tap(find.byKey(const ValueKey('draw-annotation-button')));
    await tester.pump();
    expect(find.text('拖拽框选标注区域'), findsOneWidget);

    final canvas = tester.getRect(
      find.byKey(const ValueKey('annotation-draw-overlay')),
    );
    await tester.dragFrom(
      Offset(canvas.left + 80, canvas.top + 60),
      const Offset(240, 140),
    );
    await tester.pump();

    expect(lesson.timeline.annotations, hasLength(1));
    final annotation = lesson.timeline.annotations.single;
    expect(lesson.timeline.selectedAnnotationId, annotation.id);
    expect(find.byKey(const ValueKey('annotation-inspector')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('annotation-label-field')),
      '重点区域',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-note-field')),
      '请保持按钮和标题的间距',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-start-field')),
      '1.50',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-end-field')),
      '6.50',
    );
    await tester.enterText(
      find.byKey(const ValueKey('annotation-instruction-field')),
      'improve contrast',
    );
    final applyButton = find.byKey(const ValueKey('apply-annotation-button'));
    await tester.ensureVisible(applyButton);
    await tester.pumpAndSettle();
    await tester.tap(applyButton);
    await tester.pump();

    expect(annotation.label, '重点区域');
    expect(annotation.aiInstruction, 'improve contrast');
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('annotation-instruction-field')),
          )
          .controller!
          .text,
      'improve contrast',
    );
  });

  testWidgets('selected annotation can be moved in the preview', (
    tester,
  ) async {
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-1',
      startSeconds: 0,
      endSeconds: 8,
      x: 0.1,
      y: 0.1,
      width: 0.3,
      height: 0.25,
      label: '可移动区域',
    );
    final lesson = _lesson(
      timeline: FrameWeaveTimelineProject(
        durationSeconds: 20,
        canvasWidth: 1920,
        canvasHeight: 1080,
        fps: 30,
        clips: [],
        annotations: [annotation],
        aiRequests: [],
        selectedAnnotationId: annotation.id,
      ),
    );

    await _pumpEditor(tester, lesson);
    final canvas = tester.getRect(
      find.byKey(const ValueKey('preview-canvas-stack')),
    );
    final before = Offset(
      canvas.left + (annotation.x + annotation.width / 2) * canvas.width,
      canvas.top + (annotation.y + annotation.height / 2) * canvas.height,
    );
    await tester.dragFrom(before, const Offset(60, 30));
    await tester.pump();

    expect(annotation.x, closeTo(0.1 + 60 / canvas.width, 0.03));
    expect(annotation.y, closeTo(0.1 + 30 / canvas.height, 0.03));
  });

  testWidgets('scene markers expose the active scene and seek by scene', (
    tester,
  ) async {
    final lesson = _lesson(
      timeline: FrameWeaveTimelineProject.empty()..durationSeconds = 20,
      metadataExtras: {
        'scriptParts': [
          {
            'id': 'part-01',
            'number': 1,
            'title': '基础',
            'sceneIds': ['scene-01', 'scene-02'],
          },
        ],
        'scriptScenes': [
          {
            'id': 'scene-01',
            'number': 1,
            'title': '开场',
            'durationTargetSeconds': 8,
            'partId': 'part-01',
            'objective': '建立背景',
          },
          {
            'id': 'scene-02',
            'number': 2,
            'title': '工作链路',
            'durationTargetSeconds': 12,
            'partId': 'part-01',
            'objective': '解释链路',
          },
        ],
      },
    );
    var lastPlayhead = -1.0;
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: TimelineEditor(
            lesson: lesson,
            playhead: 0,
            selectedScene: lesson.courseStructure.scenes.first,
            onPlayheadChanged: (value) => lastPlayhead = value,
            onChanged: () {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(
      find.byKey(const ValueKey('timeline-scene-0-scene-02')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('scene-inspector-scene-01')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('timeline-scene-0-scene-02')));
    await tester.pump();
    expect(lastPlayhead, closeTo(8, 0.01));
  });

  testWidgets(
    'course timeline spans lessons and routes a scene click to its lesson',
    (tester) async {
      final first = _lesson(
        timeline: FrameWeaveTimelineProject.empty()..durationSeconds = 10,
        metadataExtras: {
          'scriptScenes': [
            {
              'id': 'scene-01',
              'number': 1,
              'title': '第一课开场',
              'durationTargetSeconds': 10,
            },
          ],
        },
      );
      final second = _lesson(
        timeline: FrameWeaveTimelineProject.empty()..durationSeconds = 8,
        metadataExtras: {
          'scriptScenes': [
            {
              'id': 'scene-02',
              'number': 2,
              'title': '第二课开场',
              'durationTargetSeconds': 8,
            },
          ],
        },
      );
      final firstClip = FrameWeaveTimelineClip(
        id: 'first-clip',
        assetId: 'video-first',
        label: '第一课视频',
        path: '',
        kind: FrameWeaveTimelineAssetKind.video,
        startSeconds: 0,
        durationSeconds: 10,
      );
      final secondClip = FrameWeaveTimelineClip(
        id: 'second-clip',
        assetId: 'video-second',
        label: '第二课视频',
        path: '',
        kind: FrameWeaveTimelineAssetKind.video,
        startSeconds: 0,
        durationSeconds: 8,
      );
      first.timeline.clips.add(firstClip);
      second.timeline.clips.add(secondClip);
      var selectedLesson = -1;
      var selectedScene = '';

      await tester.binding.setSurfaceSize(const Size(1200, 900));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: TimelineEditor(
              lesson: first,
              courseLessons: [first, second],
              courseOffsets: const [0, 10],
              selectedLessonIndex: 0,
              courseDurationSeconds: 18,
              selectedScene: first.courseStructure.scenes.single,
              onCourseSceneSelected: (lessonIndex, sceneId) {
                selectedLesson = lessonIndex;
                selectedScene = sceneId;
              },
              onChanged: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final firstRect = tester.getRect(
        find.byKey(const ValueKey('timeline-clip-first-clip')),
      );
      final secondRect = tester.getRect(
        find.byKey(const ValueKey('timeline-course-clip-1-second-clip')),
      );
      expect(secondRect.left, greaterThan(firstRect.left));
      await tester.tap(find.byKey(const ValueKey('timeline-scene-1-scene-02')));
      await tester.pump();
      expect(selectedLesson, 1);
      expect(selectedScene, 'scene-02');
    },
  );
}

StudioLesson _lesson({
  required FrameWeaveTimelineProject timeline,
  List<StudioAsset> assets = const [],
  Map<String, dynamic> metadataExtras = const {},
}) => StudioLesson(
  number: 1,
  slug: 'widget-test',
  title: 'Widget test lesson',
  videoPath: '',
  audioPath: '',
  timeline: timeline,
  assets: assets,
  metadataPath: 'widget-test.json',
  metadataExtras: metadataExtras,
);

Future<void> _pumpEditor(WidgetTester tester, StudioLesson lesson) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: TimelineEditor(
          lesson: lesson,
          enablePreview: false,
          onChanged: () {},
        ),
      ),
    ),
  );
  await tester.pump();
}
