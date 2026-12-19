import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:bootcamp_video_studio/src/course_structure.dart';

void main() {
  test('parses lesson parts, scenes, timing, and review issues', () {
    final sample = File(
      'data/palantir-bootcamp-videos/video-studio/metadata/01-palantir-company-overview.json',
    );
    final file = sample.existsSync()
        ? sample
        : File('test/fixtures/lesson-structure.json');
    expect(file.existsSync(), isTrue);
    final raw = file.readAsStringSync();
    final metadata = jsonDecode(
      raw.replaceAll(RegExp(r',(?=\s*[}\]])'), ''),
    ) as Map<String, dynamic>;
    final structure = StudioCourseStructure.fromMetadata(
      metadata,
      durationSeconds: 415.4,
    );

    expect(structure.parts, hasLength(4));
    expect(structure.scenes, hasLength(10));
    final scene = structure.sceneById('scene-07');
    expect(scene, isNotNull);
    expect(scene!.title, contains('Foundry'));
    expect(scene.startSeconds, closeTo(264.163220, 0.000001));
    expect(scene.endSeconds, closeTo(315.933533, 0.000001));
    expect(scene.partId, 'part-03');
    expect(scene.reviewIssueCount, greaterThan(0));
    expect(structure.sceneAt(280)?.id, 'scene-07');
    expect(structure.sceneAt(315.933533)?.id, 'scene-08');
  });

  test('falls back to target durations without alignment metadata', () {
    final structure = StudioCourseStructure.fromMetadata({
      'scriptParts': [
        {
          'id': 'part-01',
          'number': 1,
          'title': '第一部分',
          'sceneIds': ['scene-01', 'scene-02'],
        },
      ],
      'scriptScenes': [
        {
          'id': 'scene-01',
          'number': 1,
          'title': '开场',
          'durationTargetSeconds': 10,
          'partId': 'part-01',
        },
        {
          'id': 'scene-02',
          'number': 2,
          'title': '收束',
          'durationTargetSeconds': 8,
          'partId': 'part-01',
        },
      ],
    }, durationSeconds: 18);

    expect(structure.scenes, hasLength(2));
    expect(structure.scenes[0].startSeconds, 0);
    expect(structure.scenes[0].endSeconds, 10);
    expect(structure.scenes[1].startSeconds, 10);
    expect(structure.scenes[1].endSeconds, 18);
    expect(structure.sceneAt(17)?.id, 'scene-02');
  });

  test(
    'creates a safe whole-course scene when metadata has no scene index',
    () {
      final structure = StudioCourseStructure.fromMetadata(
        const <String, dynamic>{},
        durationSeconds: 42,
      );

      expect(structure.scenes, hasLength(1));
      expect(structure.scenes.single.startSeconds, 0);
      expect(structure.scenes.single.endSeconds, 42);
      expect(structure.sceneAt(21)?.id, 'scene-01');
    },
  );

  test('parses SRT cues with multiline text and millisecond precision', () {
    final cues = parseSrt('''
1
00:00:01,250 --> 00:00:03,500
第一行
第二行

2
00:00:04,000 --> 00:00:05,250
下一句
''');

    expect(cues, hasLength(2));
    expect(cues.first.startSeconds, closeTo(1.25, 0.0001));
    expect(cues.first.endSeconds, closeTo(3.5, 0.0001));
    expect(cues.first.text, '第一行\n第二行');
    expect(cues[1].contains(4.5), isTrue);
  });
}
