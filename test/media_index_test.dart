import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bootcamp_video_studio/src/course_content.dart';
import 'package:bootcamp_video_studio/src/course_structure.dart';
import 'package:bootcamp_video_studio/src/media_probe.dart';
import 'package:bootcamp_video_studio/src/repository.dart';
import 'package:bootcamp_video_studio/src/timeline_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late CourseTranscriptIndex index;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('bootcamp-media-index-');
    index = CourseTranscriptIndex(root.path);
  });
  tearDown(() => root.delete(recursive: true));

  Future<File> write(String path, String content) async {
    final file = File(p.normalize(p.join(root.path, path)));
    await file.parent.create(recursive: true);
    return file.writeAsString(content);
  }

  StudioLesson lesson([int number = 1, String slug = 'demo']) => StudioLesson(
    number: number,
    slug: slug,
    title: slug,
    videoPath: '',
    audioPath: '',
    timeline: BootcampTimelineProject.empty(),
    assets: const [],
    metadataPath: p.join(root.path, 'video-studio', 'metadata', '$slug.json'),
    metadataExtras: {},
  );

  test(
    'SRT and VTT share precision, multiline text and source-safe context',
    () {
      final cues = parseSrt(
        '\uFEFFWEBVTT - review\r\n\r\n'
        'NOTE ignored\r\n00:00.000 --> 00:00.500\r\ncomment\r\n\r\n'
        'intro\r\n00:01.234567 --> 00:02.500 align:start position:15%\r\n'
        '<v Speaker><b>第一行</b>\r\n第二行\r\n\r\n'
        '9\r\n00:00:02.500 --> 00:00:04.000\tline:90%\r\n下一句\r\n\r\n'
        '00:03.000 --> 00:02.000\r\nbackwards\r\n\r\n'
        '00:60.000 --> 00:65.000\r\ninvalid',
        sourcePath: 'approved.vtt',
      );
      final other = parseSrt(
        '\uFEFF12\r00:00:05,001 --> 00:00:07,002\r其它版本',
        sourcePath: 'draft.srt',
      ).single;
      expect(other.sequence, 12);
      expect(other.startSeconds, closeTo(5.001, 1e-9));
      expect(cues, hasLength(2));
      expect(cues.first.startSeconds, closeTo(1.234567, 1e-9));
      expect(cues.first.contains(2.5), isFalse);
      expect(cues.last.toJson(before: cues.first, after: other, score: 0.8), {
        'sequence': 9,
        'start_seconds': 2.5,
        'end_seconds': 4.0,
        'text': '下一句',
        'source_path': 'approved.vtt',
        'score': 0.8,
        'context_before': '第一行\n第二行',
      });
    },
  );

  test(
    'metadata and index bindings select a single revision before folders',
    () async {
      final direct = await write('approved.srt', _srt('approved'));
      final preview = await write(
        'video-studio/evidence/review/take.vtt',
        'WEBVTT\n\n00:01.000 --> 00:04.000\npreview',
      );
      final indexed = await write('tracks/master.srt', _srt('index'));
      final standalone = await write(
        'subtitles/01-demo.srt',
        _srt('standalone'),
      );
      final indexFile = await write(
        'video-studio/index.json',
        jsonEncode({
          'lessons': [
            {
              'courseNumber': 1,
              'slug': 'demo',
              'assetPaths': {'subtitle': '../tracks/master.srt'},
            },
          ],
        }),
      );
      final item = lesson();
      item.metadataExtras = {
        'subtitle_path':
            r'C:\old\artifacts\palantir-bootcamp-videos\approved.srt',
        'latestPreview': {'subtitlePath': r'evidence\review\take.vtt'},
      };
      expect((await index.cuesFor(item)).single.sourcePath, direct.path);
      item.metadataExtras.remove('subtitle_path');
      expect((await index.cuesFor(item)).single.text, 'preview');
      expect(await index.subtitleFilesFor(item), [preview.path]);
      await preview.delete();
      expect((await index.cuesFor(item)).single.sourcePath, indexed.path);
      await indexFile.writeAsString('{broken');
      expect((await index.cuesFor(item)).single.text, 'standalone');
      expect(await index.subtitleFilesFor(item), [standalone.path]);
    },
  );

  test(
    'one folder walk serves 69 lessons and picks the latest matching revision',
    () async {
      await write('subtitles/010-demo.srt', _srt('wrong number'));
      await write('subtitles/01-demo-v2.srt', _srt('old'));
      await write('subtitles/01-demo-v10.srt', _srt('current'));
      await write('video-studio/subtitles/02-next.srt', _srt('second'));
      await write('video-studio/evidence/nested/03-last.VTT', _srt('third'));
      final reads = _CountDirectory(p.join(root.path, 'subtitles'));
      final all = await IOOverrides.runWithIOOverrides(
        () => Future.wait([
          index.cuesFor(lesson()),
          index.cuesFor(lesson(2, 'next')),
          index.cuesFor(lesson(3, 'last')),
          for (var n = 4; n <= 69; n++) index.cuesFor(lesson(n, 'lesson-$n')),
        ]),
        reads,
      );
      expect(reads.count, 1);
      expect(all[0].single.text, 'current');
      expect(all[1].single.text, 'second');
      expect(all[2].single.text, 'third');
      expect(all.skip(3).expand((cues) => cues), isEmpty);
    },
  );

  test(
    'cue cache detects edits, and refresh sees same-stamp edits and new files',
    () async {
      final file = await write('subtitles/01-demo.srt', _srt('red'));
      final item = lesson();
      final original = await index.cuesFor(item);
      expect(await index.cuesFor(item), same(original));
      await file.writeAsString(_srt('blue'));
      expect((await index.cuesFor(item)).single.text, 'blue');
      final stamp = await file.lastModified();
      await file.writeAsString(_srt('pink'));
      await file.setLastModified(stamp);
      expect((await index.cuesFor(item, refresh: true)).single.text, 'pink');
      await write('subtitles/02-new.srt', _srt('new'));
      expect(
        (await index.cuesFor(lesson(2, 'new'), refresh: true)).single.text,
        'new',
      );
    },
  );

  test(
    'scene lookup respects gaps, clamped bounds and half-open intervals',
    () {
      final structure = StudioCourseStructure.fromMetadata({
        'alignmentReview': {
          'scenes': [
            {'sceneId': 'scene-01', 'startSeconds': -2, 'endSeconds': 1},
            {'sceneId': 'scene-02', 'startSeconds': 3, 'endSeconds': 8},
            {'sceneId': 'scene-03', 'startSeconds': 9, 'endSeconds': 12},
          ],
        },
      }, durationSeconds: 6);
      expect(structure.sceneAt(-1), isNull);
      expect(structure.sceneAt(0)?.id, 'scene-01');
      expect(structure.sceneAt(1), isNull);
      expect(structure.sceneAt(2), isNull);
      expect(structure.sceneAt(3)?.id, 'scene-02');
      expect(structure.sceneAt(6), isNull);
      expect(structure.sceneAt(10), isNull);
      expect(structure.scenes.last.startSeconds, 6);
      expect(structure.scenes.last.endSeconds, 6);
    },
  );

  test(
    'media probing tolerates a missing tool, absent source and corrupt bytes',
    () async {
      final file = await write('bad.mp4', 'not a video');
      final missing = MediaProbe(executable: p.join(root.path, 'no-ffprobe'));
      expect(await missing.inspect(file.path), isNull);
      expect(await MediaProbe().inspect(file.path), isNull);
      expect(
        await MediaProbe().inspect(p.join(root.path, 'absent.mp4')),
        isNull,
      );
    },
  );

  test('the probe deadline also covers an unresponsive file system', () async {
    final blocked = Completer<FileStat>();
    final probe = MediaProbe(timeout: const Duration(milliseconds: 10));
    final result = await IOOverrides.runZoned(
      () => probe.inspect(p.join(root.path, 'blocked.mp4')),
      stat: (_) => blocked.future,
    );
    expect(result, isNull);
  });

  test(
    'a missing probe cannot turn a placeholder into 30 seconds of video',
    () async {
      await write(
        'manifest.json',
        '{"lessons":[{"slug":"demo"},{"slug":"other","durationSeconds":21}]}',
      );
      await write('videos/demo.mp4', 'not playable');
      await write('videos/other.mp4', 'not playable');
      await write(
        'video-studio/metadata/01-demo.json',
        '{"timeline":{"fps":24}}',
      );
      final repository = StudioRepository(
        root.path,
        probe: MediaProbe(executable: p.join(root.path, 'missing')),
      );
      final lessons = await repository.loadLessons();
      final first = lessons.first;
      expect(first.readOnly, isFalse);
      expect(first.hasDuration, isFalse);
      expect(first.courseDuration, 0);
      expect(
        first.timeline.durationSeconds,
        30,
        reason: 'the editor still has working space',
      );
      expect(first.timeline.clips, isEmpty);
      expect(first.timeline.fps, 24);
      final last = lessons.last;
      expect(last.courseDuration, 21);
      expect(last.timeline.clips.single.sourceDurationSeconds, isNull);
      expect(last.timeline.clips.single.sourceOutSeconds, isNull);
      await repository.reloadLesson(last);
      expect(last.courseDuration, 21);
    },
  );

  test('fresh and partial timelines use the source, but edited dimensions and cuts win', () async {
    await write('manifest.json', '{"lessons":[{"slug":"demo"}]}');
    await write('videos/demo.mp4', 'sample');
    const metadata = 'video-studio/metadata/01-demo.json';
    await write(metadata, '{"timeline":{"custom":"keep"}}');
    final repository = StudioRepository(root.path, probe: _SampleProbe(.4));
    final item = (await repository.loadLessons()).single;
    expect(item.courseDuration, .4);
    expect(item.timeline.canvasWidth, 320);
    expect(item.timeline.canvasHeight, 180);
    expect(item.timeline.fps, 25);
    expect(item.timeline.extra['custom'], 'keep');
    expect(item.timeline.clips.single.effectiveSourceOutSeconds, .4);
    await repository.saveLesson(item);
    await repository.reloadLesson(item);
    expect(item.courseDuration, .4);
    item.timeline
      ..durationSeconds = 17
      ..canvasWidth = 900
      ..canvasHeight = 1600
      ..fps = 24;
    item.timeline.clips.single.trimLeftBy(.15);
    await repository.saveLesson(item);
    final updated = StudioRepository(root.path, probe: _SampleProbe(.35));
    final edited = (await updated.loadLessons()).single;
    expect(edited.courseDuration, 17);
    expect(edited.timeline.canvasWidth, 900);
    expect(edited.timeline.canvasHeight, 1600);
    expect(edited.timeline.fps, 24);
    final clip = edited.timeline.clips.single;
    expect(clip.sourceInSeconds, .15);
    expect(clip.effectiveSourceOutSeconds, .35);
    expect(clip.durationSeconds, closeTo(.2, 1e-8));
    edited.timeline.clips.clear();
    await updated.saveLesson(edited);
    await updated.reloadLesson(edited);
    expect(edited.timeline.clips, isEmpty);
  });

  test(
    'a single-frame source is never padded to the preferred minimum trim',
    () async {
      await write('manifest.json', '{"lessons":[{"slug":"demo"}]}');
      await write('videos/demo.mp4', 'sample');
      final repository = StudioRepository(root.path, probe: _SampleProbe(.04));
      final item = (await repository.loadLessons()).single;
      final clip = item.timeline.clips.single;
      clip.trimRightBy(-1);
      clip.trimLeftBy(1);
      expect(clip.sourceDurationSeconds, .04);
      expect(clip.sourceOutSeconds, .04);
      expect(clip.durationSeconds, .04);
      await repository.saveLesson(item);
      await repository.reloadLesson(item);
      expect(item.courseDuration, .04);
      expect(item.timeline.clips.single.endSeconds, .04);
    },
  );

  final hasProbe = _available('ffprobe');
  final sample = File('data/palantir-bootcamp-videos/test-lesson8.mp4');
  test(
    'lesson eight sample is 8 seconds, 2560x1396 and 30 fps',
    () async {
      final info = await MediaProbe().inspect(sample.path);
      expect(info, isNotNull);
      expect(info!.durationSeconds, 8);
      expect(info.width, 2560);
      expect(info.height, 1396);
      expect(info.fps, 30);
      expect(info.hasAudio, isTrue);
    },
    skip: hasProbe && sample.existsSync()
        ? false
        : 'Requires FFprobe and bundled lesson eight',
  );

  test(
    'probe handles fractional rates, audio-only files and cache invalidation',
    () async {
      final video = File(p.join(root.path, 'fractional clip.mp4'));
      final audio = File(p.join(root.path, 'audio.wav'));
      final generated = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'color=black:s=64x48:r=30000/1001:d=0.4',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=8000:cl=mono:d=0.25',
        '-map',
        '0:v',
        '-c:v',
        'mpeg4',
        video.path,
        '-map',
        '1:a',
        '-c:a',
        'pcm_s16le',
        audio.path,
      ]);
      expect(generated.exitCode, 0, reason: '${generated.stderr}');
      final probe = MediaProbe();
      final infos = await Future.wait([
        probe.inspect(video.path),
        probe.inspect(video.path),
      ]);
      final original = infos.first!;
      expect(infos.last, same(original));
      expect(original.fps, closeTo(30000 / 1001, 1e-8));
      expect(original.hasAudio, isFalse);
      final sound = (await probe.inspect(audio.path))!;
      expect(sound.hasAudio, isTrue);
      expect(sound.durationSeconds, closeTo(0.25, 0.001));
      expect([sound.width, sound.height, sound.fps], [0, 0, 0]);
      await video.setLastModified(
        (await video.lastModified()).add(const Duration(seconds: 3)),
      );
      expect(await probe.inspect(video.path), isNot(same(original)));
      await video.writeAsString('replaced');
      expect(await probe.inspect(video.path), isNull);
    },
    skip: hasProbe && _available('ffmpeg')
        ? false
        : 'Requires FFmpeg and FFprobe',
  );
}

String _srt(String text) => '1\n00:00:01,000 --> 00:00:04,000\n$text\n';

bool _available(String tool) {
  try {
    return Process.runSync(tool, ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

class _SampleProbe extends MediaProbe {
  _SampleProbe(this.duration);
  final double duration;

  @override
  Future<MediaInfo?> inspect(String path) async =>
      MediaInfo(durationSeconds: duration, width: 320, height: 180, fps: 25);
}

final class _CountDirectory extends IOOverrides {
  _CountDirectory(this.target);

  final String target;
  int count = 0;

  @override
  Directory createDirectory(String path) {
    if (path == target) count++;
    return super.createDirectory(path);
  }
}
