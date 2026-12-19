import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';

void main() {
  late Directory root;
  late StudioRepository repository;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('frameweave-studio-');
    repository = StudioRepository(root.path);
    await _writeFixture(root);
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('saves and reloads the complete edited timeline', () async {
    final lesson = (await repository.loadLessons()).single;
    final clip = lesson.timeline.clips.single;
    final annotation = lesson.timeline.annotations.single;
    final request = lesson.timeline.aiRequests.single;

    expect(clip.kind, FrameWeaveTimelineAssetKind.image);
    expect(clip.trackKind, FrameWeaveTimelineTrackKind.image);
    expect(lesson.timeline.selectedAnnotationId, annotation.id);
    expect(lesson.metadataExtras['futureMetadataField'], {'keep': true});

    final leftTrim = clip.trimLeftBy(1, minimumDuration: 0.5);
    final rightTrim = clip.trimRightBy(1, minimumDuration: 0.5);
    expect(leftTrim, 1);
    expect(rightTrim, 1);
    expect(clip.startSeconds, 5);
    expect(clip.durationSeconds, 4);
    expect(clip.sourceInSeconds, 1);
    expect(clip.sourceOutSeconds, 5);

    annotation.label = '高亮按钮';
    annotation.note = '调整标题和按钮之间的留白';
    annotation.aiInstruction = '请先保留当前标题布局';
    annotation.aiStatus = '已生成请求';
    annotation.setTimeRange(start: 3.5, end: 8.5);
    annotation.setRegion(x: 0.22, y: 0.18, width: 0.44, height: 0.31);
    lesson.timeline.selectedAnnotationId = annotation.id;

    request.instruction = '请放大按钮并提高对比度';
    request.status = '待发送';
    request.x = annotation.x;
    request.y = annotation.y;
    request.width = annotation.width;
    request.height = annotation.height;
    annotation.aiInstruction = '修改后的草稿指令';

    lesson.dirty = true;
    await repository.saveLesson(lesson);

    expect(lesson.dirty, isFalse);
    final savedFile = File(lesson.metadataPath);
    expect(await savedFile.exists(), isTrue);
    final saved = jsonDecode(await savedFile.readAsString()) as Map;
    expect(saved['schemaVersion'], 3);
    expect(saved['futureMetadataField'], {'keep': true});
    expect(saved['alignmentReview'], {'status': 'manual'});

    final savedTimeline = Map<String, dynamic>.from(saved['timeline'] as Map);
    expect(savedTimeline['schemaVersion'], 3);
    expect(savedTimeline['futureTimelineField'], 'keep');
    expect(savedTimeline['selectedAnnotationId'], annotation.id);
    final savedClip = (savedTimeline['clips'] as List).single as Map;
    expect(savedClip['futureClipField'], 'keep');
    expect(savedClip['kind'], 'image');
    expect(savedClip['startSeconds'], 5);
    expect(savedClip['durationSeconds'], 4);
    expect(savedClip['sourceInSeconds'], 1);
    expect(savedClip['sourceOutSeconds'], 5);

    final savedAnnotation =
        (savedTimeline['annotations'] as List).single as Map;
    expect(savedAnnotation['futureAnnotationField'], 'keep');
    expect(savedAnnotation['label'], '高亮按钮');
    expect(savedAnnotation['note'], '调整标题和按钮之间的留白');
    expect(savedAnnotation['aiInstruction'], '修改后的草稿指令');
    expect(savedAnnotation['startSeconds'], 3.5);
    expect(savedAnnotation['endSeconds'], 8.5);
    expect(savedAnnotation['x'], 0.22);
    expect(savedAnnotation['height'], 0.31);

    final savedRequest = (savedTimeline['aiRequests'] as List).single as Map;
    expect(savedRequest['futureRequestField'], 'keep');
    expect(savedRequest['instruction'], '请放大按钮并提高对比度');
    expect(
      savedRequest['instruction'],
      isNot(equals(savedAnnotation['aiInstruction'])),
    );
    expect(savedRequest['region'], {
      'x': 0.22,
      'y': 0.18,
      'width': 0.44,
      'height': 0.31,
    });

    // Prove reload replaces the in-memory edits with the saved document.
    annotation.label = '临时未保存值';
    lesson.timeline.selectedAnnotationId = null;
    final reloaded = await repository.reloadLesson(lesson);
    expect(identical(reloaded, lesson), isTrue);
    expect(lesson.dirty, isFalse);
    expect(lesson.timeline.selectedAnnotationId, annotation.id);
    expect(lesson.timeline.clips.single.startSeconds, 5);
    expect(lesson.timeline.clips.single.durationSeconds, 4);
    expect(lesson.timeline.annotations.single.label, '高亮按钮');
    expect(lesson.timeline.annotations.single.note, '调整标题和按钮之间的留白');
    expect(lesson.timeline.annotations.single.aiInstruction, '修改后的草稿指令');
    expect(lesson.timeline.aiRequests.single.instruction, '请放大按钮并提高对比度');

    // A fresh repository read must produce the same persisted state.
    final freshLesson = (await repository.loadLessons()).single;
    expect(freshLesson.timeline.selectedAnnotationId, annotation.id);
    expect(
      freshLesson.timeline.clips.single.kind,
      FrameWeaveTimelineAssetKind.image,
    );
    expect(freshLesson.timeline.clips.single.sourceOutSeconds, 5);
    expect(freshLesson.timeline.annotations.single.label, '高亮按钮');
    expect(freshLesson.timeline.annotations.single.note, '调整标题和按钮之间的留白');
    expect(freshLesson.timeline.annotations.single.aiInstruction, '修改后的草稿指令');
    expect(freshLesson.timeline.annotations.single.startSeconds, 3.5);
    expect(freshLesson.timeline.annotations.single.endSeconds, 8.5);
    expect(freshLesson.timeline.annotations.single.x, 0.22);
    expect(freshLesson.timeline.annotations.single.y, 0.18);
    expect(freshLesson.timeline.annotations.single.width, 0.44);
    expect(freshLesson.timeline.annotations.single.height, 0.31);
    expect(freshLesson.timeline.aiRequests.single.status, '待发送');
    expect(freshLesson.timeline.aiRequests.single.instruction, '请放大按钮并提高对比度');
    expect(freshLesson.timeline.aiRequests.single.startSeconds, 1);
    expect(freshLesson.timeline.aiRequests.single.endSeconds, 9);
    expect(freshLesson.timeline.aiRequests.single.x, 0.22);
    expect(freshLesson.timeline.aiRequests.single.y, 0.18);
    expect(freshLesson.timeline.aiRequests.single.width, 0.44);
    expect(freshLesson.timeline.aiRequests.single.height, 0.31);
    expect(freshLesson.metadataExtras['futureMetadataField'], {'keep': true});
  });

  test('deleting the selected annotation survives save and reload', () async {
    final lesson = (await repository.loadLessons()).single;
    final annotationId = lesson.timeline.selectedAnnotationId;
    expect(annotationId, isNotNull);

    lesson.timeline.annotations.removeWhere((item) => item.id == annotationId);
    lesson.timeline.selectedAnnotationId = annotationId;
    lesson.dirty = true;
    await repository.saveLesson(lesson);

    final freshLesson = (await repository.loadLessons()).single;
    expect(freshLesson.timeline.annotations, isEmpty);
    expect(freshLesson.timeline.selectedAnnotationId, isNull);
    expect(freshLesson.timeline.aiRequests, hasLength(1));
    expect(freshLesson.dirty, isFalse);
  });

  test(
    'an image asset added to the image track survives save and reload',
    () async {
      final lesson = (await repository.loadLessons()).single;
      final imageAsset = lesson.assets.firstWhere(
        (asset) => asset.kind == FrameWeaveTimelineAssetKind.image,
      );
      expect(imageAsset.exists, isTrue);

      lesson.timeline.clips.clear();
      final imageClip = FrameWeaveTimelineClip(
        id: 'added-image-clip',
        assetId: imageAsset.id,
        label: imageAsset.label,
        path: imageAsset.path,
        kind: imageAsset.kind,
        startSeconds: 2,
        durationSeconds: 6,
        sourceInSeconds: 0,
        x: 0.12,
        y: 0.18,
        width: 0.64,
        height: 0.42,
        opacity: 0.85,
        zIndex: 1,
      );
      lesson.timeline.clips.add(imageClip);
      lesson.dirty = true;
      await repository.saveLesson(lesson);

      final reloaded = await repository.reloadLesson(lesson);
      expect(reloaded.timeline.clips, hasLength(1));
      final savedClip = reloaded.timeline.clips.single;
      expect(savedClip.assetId, imageAsset.id);
      expect(savedClip.kind, FrameWeaveTimelineAssetKind.image);
      expect(savedClip.trackKind, FrameWeaveTimelineTrackKind.image);
      expect(savedClip.path, imageAsset.path);
      expect(savedClip.startSeconds, 2);
      expect(savedClip.durationSeconds, 6);
      expect(savedClip.x, 0.12);
      expect(savedClip.y, 0.18);
      expect(savedClip.width, 0.64);
      expect(savedClip.height, 0.42);
      expect(savedClip.opacity, 0.85);

      final freshLesson = (await repository.loadLessons()).single;
      final freshClip = freshLesson.timeline.clips.single;
      expect(freshClip.kind, FrameWeaveTimelineAssetKind.image);
      expect(freshClip.trackKind, FrameWeaveTimelineTrackKind.image);
      expect(freshClip.path, imageAsset.path);
      expect(freshLesson.dirty, isFalse);
    },
  );
}

Future<void> _writeFixture(Directory root) async {
  final assetDirectory = Directory(p.join(root.path, 'assets'));
  await assetDirectory.create(recursive: true);
  final imagePath = p.join(assetDirectory.path, 'cover.png');
  await File(imagePath).writeAsBytes(const [0, 1, 2, 3]);

  await File(p.join(root.path, 'manifest.json')).writeAsString(
    jsonEncode({
      'generatedAt': '2026-12-18T00:00:00Z',
      'count': 1,
      'lessons': [
        {
          'number': 1,
          'slug': 'demo',
          'title': 'Demo lesson',
          'videoPath': 'assets/demo.mp4',
          'audioPath': 'assets/demo.mp3',
        },
      ],
    }),
  );

  final metadata = {
    'schemaVersion': 2,
    'lessonNumber': 1,
    'slug': 'demo',
    'futureMetadataField': {'keep': true},
    'alignmentReview': {'status': 'manual'},
    'timeline': {
      'schemaVersion': 2,
      'durationSeconds': 20,
      'canvasWidth': 1920,
      'canvasHeight': 1080,
      'fps': 30,
      'futureTimelineField': 'keep',
      'clips': [
        {
          'id': 'image-clip-1',
          'assetId': 'image-cover',
          'label': '封面图片',
          'path': imagePath,
          'kind': 'image',
          'startSeconds': 4,
          'durationSeconds': 6,
          'sourceInSeconds': 0,
          'sourceOutSeconds': 6,
          'sourceDurationSeconds': 10,
          'x': 0.1,
          'y': 0.2,
          'width': 0.6,
          'height': 0.5,
          'opacity': 0.9,
          'zIndex': 1,
          'futureClipField': 'keep',
        },
      ],
      'annotations': [
        {
          'id': 'annotation-1',
          'startSeconds': 1,
          'endSeconds': 9,
          'x': 0.1,
          'y': 0.2,
          'width': 0.3,
          'height': 0.4,
          'label': '原始区域',
          'note': '原始说明',
          'aiInstruction': '',
          'aiStatus': '待处理',
          'futureAnnotationField': 'keep',
        },
      ],
      'aiRequests': [
        {
          'id': 'request-1',
          'annotationId': 'annotation-1',
          'startSeconds': 1,
          'endSeconds': 9,
          'region': {'x': 0.1, 'y': 0.2, 'width': 0.3, 'height': 0.4},
          'instruction': '请优化这个区域',
          'status': '草稿',
          'futureRequestField': 'keep',
        },
      ],
      'selectedAnnotationId': 'annotation-1',
    },
  };
  final metadataFile = File(
    p.join(root.path, 'video-studio', 'metadata', '01-demo.json'),
  );
  await metadataFile.parent.create(recursive: true);
  await metadataFile.writeAsString(
    '${const JsonEncoder.withIndent('  ').convert(metadata)}\n',
  );
}
