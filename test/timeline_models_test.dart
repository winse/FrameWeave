import 'package:flutter_test/flutter_test.dart';

import 'package:frameweave_studio/src/timeline_models.dart';

void main() {
  test('trimming a clip updates timeline and source bounds', () {
    final clip = FrameWeaveTimelineClip(
      id: 'clip-1',
      assetId: 'video-1',
      label: '窗口录制',
      path: r'C:\video.mp4',
      kind: FrameWeaveTimelineAssetKind.video,
      startSeconds: 4,
      durationSeconds: 12,
      sourceInSeconds: 10,
      sourceOutSeconds: 22,
      sourceDurationSeconds: 40,
    );

    expect(clip.trimLeftBy(2), 2);
    expect(clip.startSeconds, 6);
    expect(clip.durationSeconds, 10);
    expect(clip.sourceInSeconds, 12);
    expect(clip.sourceOutSeconds, 22);

    expect(clip.trimRightBy(3), 3);
    expect(clip.endSeconds, 13);
    expect(clip.durationSeconds, 7);
    expect(clip.sourceOutSeconds, 19);

    clip.trimLeftBy(-100);
    expect(clip.sourceInSeconds, 6);
    expect(clip.durationSeconds, greaterThanOrEqualTo(0.1));
  });

  test('project normalizes image clips and preserves unknown fields', () {
    final project = FrameWeaveTimelineProject.fromJson({
      'schemaVersion': 1,
      'durationSeconds': 10,
      'futureProjectField': {'keep': true},
      'clips': [
        {
          'id': 'image-1',
          'assetId': 'asset-1',
          'label': '封面',
          'path': r'C:\cover.png',
          'kind': 'image',
          'startSeconds': -2,
          'durationSeconds': 30,
          'futureClipField': 'keep',
        },
      ],
    });

    final json = project.toJson();

    expect(json['schemaVersion'], 3);
    expect(json['futureProjectField'], {'keep': true});
    expect(json['clips'], hasLength(1));
    expect((json['clips'] as List).single['futureClipField'], 'keep');
    expect(project.clips.single.kind, FrameWeaveTimelineAssetKind.image);
    expect(project.clips.single.startSeconds, 0);
    expect(project.clips.single.durationSeconds, 10);
  });

  test('annotation editor fields and selection survive save and reload', () {
    final project = FrameWeaveTimelineProject.empty();
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-1',
      startSeconds: 2,
      endSeconds: 7,
      x: 0.1,
      y: 0.2,
      width: 0.3,
      height: 0.4,
      label: '按钮区域',
      note: '突出按钮',
      aiInstruction: '提高按钮对比度',
      aiStatus: '待处理',
    );
    project.annotations.add(annotation);
    project.selectedAnnotationId = annotation.id;

    final restored = FrameWeaveTimelineProject.fromJson(project.toJson());

    expect(restored.selectedAnnotationId, 'annotation-1');
    expect(restored.annotations.single.label, '按钮区域');
    expect(restored.annotations.single.note, '突出按钮');
    expect(restored.annotations.single.aiInstruction, '提高按钮对比度');
    expect(restored.annotations.single.x, 0.1);
    expect(restored.annotations.single.height, 0.4);
  });

  test('legacy annotations recover the latest AI instruction as a draft', () {
    final restored = FrameWeaveTimelineProject.fromJson({
      'durationSeconds': 10,
      'annotations': [
        {
          'id': 'annotation-1',
          'startSeconds': 0,
          'endSeconds': 5,
          'x': 0.1,
          'y': 0.1,
          'width': 0.3,
          'height': 0.3,
          'note': '保留说明',
        },
      ],
      'aiRequests': [
        {
          'id': 'request-old',
          'annotationId': 'annotation-1',
          'startSeconds': 0,
          'endSeconds': 5,
          'region': {'x': 0.1, 'y': 0.1, 'width': 0.3, 'height': 0.3},
          'instruction': '旧指令',
        },
        {
          'id': 'request-latest',
          'annotationId': 'annotation-1',
          'startSeconds': 0,
          'endSeconds': 5,
          'region': {'x': 0.1, 'y': 0.1, 'width': 0.3, 'height': 0.3},
          'instruction': '最新指令',
        },
      ],
    });

    expect(restored.annotations.single.aiInstruction, '最新指令');
  });

  test('deleted selected annotation clears the persisted selection', () {
    final project = FrameWeaveTimelineProject.empty();
    project.annotations.add(
      FrameWeaveAnnotationRegion(
        id: 'annotation-1',
        startSeconds: 0,
        endSeconds: 2,
        x: 0,
        y: 0,
        width: 0.2,
        height: 0.2,
      ),
    );
    project.selectedAnnotationId = 'annotation-1';
    project.annotations.clear();

    expect(project.toJson().containsKey('selectedAnnotationId'), isFalse);
  });
}
