import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show nullptr;
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:frameweave_studio/src/course_structure.dart';
import 'package:frameweave_studio/src/render_tasks.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:win32/win32.dart' as win32;

typedef _Kind = FrameWeaveTimelineAssetKind;
const _width = 160;
const _height = 96;

void main() {
  late Directory root;
  late StudioLesson lesson;
  late PreviewRenderService service;
  late Directory previews;
  late Directory records;

  setUp(() async {
    root = await Directory.systemTemp.createTemp("studio 预览 ' ");
    previews = Directory(p.join(root.path, 'video-studio', 'previews'));
    records = Directory(p.join(root.path, 'video-studio', 'render-tasks'));
    service = PreviewRenderService(root.path);
    lesson = StudioLesson(
      number: 1,
      slug: 'demo',
      title: 'Demo',
      videoPath: p.join(root.path, 'source.mp4'),
      audioPath: p.join(root.path, 'sound.wav'),
      metadataPath: p.join(root.path, 'lesson.json'),
      metadataExtras: {},
      assets: [],
      timeline: FrameWeaveTimelineProject.empty()
        ..canvasWidth = _width
        ..canvasHeight = _height
        ..durationSeconds = 5
        ..fps = 10,
    );
    addTearDown(() => root.delete(recursive: true));
  });

  test(
    'invalid ranges and unsafe or occupied output paths are rejected',
    () async {
      for (final (start, end) in [
        (-1.0, 1.0),
        (1.0, 1.0),
        (2.0, 1.0),
        (0.0, 5.01),
        (double.nan, 2.0),
        (0.0, double.infinity),
      ]) {
        await expectLater(
          service.createTask(lesson, startSeconds: start, endSeconds: end),
          throwsArgumentError,
        );
      }
      previews.createSync(recursive: true);
      final existing = File(p.join(previews.path, 'existing.mp4'))
        ..writeAsStringSync('original');
      for (final path in [
        lesson.videoPath,
        'video-studio/previews/../escape.mp4',
        'video-studio/previews/stream.mp4:extra.mp4',
        'video-studio/previews/not-video.txt',
        existing.path,
      ]) {
        await expectLater(
          service.createTask(lesson, outputPath: path),
          throwsArgumentError,
        );
      }
      expect(existing.readAsStringSync(), 'original');
      expect(await service.list(), isEmpty);
      expect(await service.task('../unknown'), isNull);
    },
  );

  test(
    'a linked output directory cannot redirect writes outside previews',
    () async {
      previews.createSync(recursive: true);
      final target = Directory(p.join(root.path, 'outside'))..createSync();
      final link = Link(p.join(previews.path, 'link'))..createSync(target.path);
      await expectLater(
        service.createTask(
          lesson,
          outputPath: p.join(link.path, 'sub', 'x.mp4'),
        ),
        throwsArgumentError,
      );
      expect(target.listSync(), isEmpty);
    },
  );

  if (Platform.isWindows) {
    test(
      'a Windows status reader delays replacement without losing the record',
      () async {
        records.createSync(recursive: true);
        final file = File(p.join(records.path, 'busy.json'));
        const original = '{"id":"busy","lesson":"demo","status":"running"}';
        // Allow concurrent reads but deny replacement, just like a polling client.
        int openReader() => using(
          (arena) => win32.CreateFile(
            file.path.toNativeUtf16(allocator: arena),
            win32.GENERIC_READ,
            win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE,
            nullptr,
            win32.OPEN_EXISTING,
            win32.FILE_ATTRIBUTE_NORMAL,
            0,
          ),
        );

        file.writeAsStringSync(original);
        final reader = openReader();
        expect(reader, isNot(win32.INVALID_HANDLE_VALUE));
        final release = Timer(
          const Duration(milliseconds: 45),
          () => win32.CloseHandle(reader),
        );
        try {
          final recovered = await service.task('busy');
          expect(recovered?.error, contains('MCP server restarted'));
          expect(jsonDecode(file.readAsStringSync())['status'], 'failed');
        } finally {
          if (release.isActive) {
            release.cancel();
            win32.CloseHandle(reader);
          }
        }

        file.writeAsStringSync(original);
        final held = openReader();
        expect(held, isNot(win32.INVALID_HANDLE_VALUE));
        try {
          await expectLater(
            service.task('busy'),
            throwsA(isA<FileSystemException>()),
          );
          expect(file.readAsStringSync(), original);
          expect(records.listSync().map((e) => e.path), [file.path]);
        } finally {
          win32.CloseHandle(held);
        }
      },
    );
  }

  test(
    'only lost owners fail on reload, including legacy running records',
    () async {
      records.createSync(recursive: true);
      for (final name in ['legacy', 'orphan', 'forged']) {
        File(p.join(records.path, '$name.json')).writeAsStringSync(
          jsonEncode({
            'id': name == 'forged' ? '../unsafe' : name,
            'lesson': lesson.slug,
            'output_path': lesson.videoPath,
            'status': name == 'orphan' ? 'queued' : 'running',
            'created_at': '2026-01-01T00:00:00Z',
            'process_id': 1234,
            if (name == 'orphan') 'owner_pid': 2147483647,
          }),
        );
      }
      File(p.join(records.path, 'orphan.owner')).createSync();
      File(p.join(records.path, 'broken.json')).writeAsStringSync('{');
      final tasks = await service.list(lesson: 'demo');
      expect(tasks, hasLength(2));
      for (final task in tasks) {
        expect(task.status, 'failed');
        expect(task.processId, isNull);
        expect(task.completedAt, isNotNull);
        expect(
          task.error,
          contains(
            task.id == 'legacy' ? 'MCP server restarted' : 'owner stopped',
          ),
        );
        expect(
          (await PreviewRenderService(root.path).task(task.id))?.status,
          'failed',
        );
      }
    },
  );

  test('lost owners release only their own abandoned filter scripts', () async {
    records.createSync(recursive: true);
    previews.createSync(recursive: true);
    for (final id in ['prepared', 'encoding', 'other', 'untrusted']) {
      final scratch = previews.createTempSync('.$id-');
      File(p.join(scratch.path, 'text-0.txt')).writeAsStringSync('review');
      File(p.join(scratch.path, 'graph.txt')).writeAsStringSync('graph');
      if (id == 'other') File(p.join(scratch.path, 'mine.mp4')).createSync();
      File(p.join(records.path, '$id.json')).writeAsStringSync(
        jsonEncode({
          'id': id,
          'lesson': 'demo',
          'status': 'running',
          'owner_pid': 123,
          if (id == 'encoding') 'process_id': 321,
        }),
      );
      File(p.join(records.path, '$id.owner')).writeAsStringSync(
        id == 'untrusted'
            ? '../${p.basename(scratch.path)}'
            : p.basename(scratch.path),
      );
      expect((await service.task(id))?.status, 'failed');
      if (id == 'prepared') {
        expect(scratch.existsSync(), isFalse);
      } else {
        expect(
          File(p.join(scratch.path, 'text-0.txt')).readAsStringSync(),
          'review',
        );
      }
    }
  });

  test(
    'an empty timeline and missing media fail without a preview fallback',
    () async {
      final empty = await service.createTask(lesson);
      final result = await service.waitFor(empty.id);
      expect(result?.status, 'failed');
      expect(result?.error, contains('video'));
      File(lesson.videoPath).writeAsStringSync('not the edited clip');
      lesson.timeline.clips.add(_clip(_Kind.video, 'lost.mp4'));
      final missing = await service.createTask(lesson, endSeconds: 1);
      final failed = await service.waitFor(missing.id);
      expect(failed?.status, 'failed');
      expect(failed?.error, contains('lost.mp4'));
      expect(previews.listSync(), isEmpty);
    },
  );

  test('polling cannot see a terminal task before its record and cleanup', () async {
    lesson.timeline.clips.add(_clip(_Kind.video, 'missing.mp4'));
    final task = await service.createTask(lesson);
    addTearDown(() => service.cancel(task.id));
    // MCP polls task(), not waitFor(). Check the very first terminal response,
    // before another event-loop turn can hide an unfinished write or open lease.
    final elapsed = Stopwatch()..start();
    late PreviewRenderTask observed;
    do {
      await Future<void>.delayed(Duration.zero);
      observed = (await service.task(task.id))!;
    } while (const {'queued', 'running'}.contains(observed.status) &&
        elapsed.elapsed < const Duration(seconds: 5));

    expect(observed.status, 'failed');
    expect(observed.completedAt, isNotNull);
    expect(previews.listSync(), isEmpty);
    expect(records.listSync().map((entry) => p.basename(entry.path)), [
      '${task.id}.json',
    ]);
    final record = File(p.join(records.path, '${task.id}.json'));
    expect(jsonDecode(record.readAsStringSync()), observed.toJson());
    expect(task.toJson(), observed.toJson());
  });

  test('immediate cancellation is terminal and leaves no output', () async {
    lesson.timeline.clips.add(_clip(_Kind.video, 'never-open.mp4'));
    final task = await service.createTask(lesson);
    await service.cancel(task.id);
    expect((await service.waitFor(task.id))?.status, 'cancelled');
    expect(
      (await PreviewRenderService(root.path).task(task.id))?.status,
      'cancelled',
    );
    expect(previews.listSync(), isEmpty);
  });

  group(
    'real FFmpeg previews',
    () {
      test('frozen review timeline renders the image only inside its rectangle and interval', () async {
        await _video(lesson.videoPath);
        final red = p.join(root.path, 'red.png');
        await _ffmpeg([
          '-f',
          'lavfi',
          '-i',
          'color=red:s=32x16',
          '-frames:v',
          '1',
          red,
        ]);
        final overlay = _clip(_Kind.image, 'red.png', start: 1, duration: 0.6)
          ..x = 0.25
          ..y = 0.25
          ..width = 0.5
          ..height = 0.5
          ..zIndex = 2;
        final draft = lesson.timeline.copy()
          ..clips.addAll([
            overlay,
            overlay.copy()
              ..id = 'half'
              ..startSeconds = 1.8
              ..durationSeconds = 0.3
              ..opacity = 0.5,
            _clip(_Kind.video, lesson.videoPath),
            _clip(_Kind.image, 'red.png')
              ..id = 'behind'
              ..zIndex = -1,
            _clip(_Kind.video, 'missing-hidden.mp4')..hidden = true,
            _clip(_Kind.image, 'outside-selection.png', start: 3, duration: 1),
          ]);
        final observer = PreviewRenderService(root.path);
        expect(await observer.list(), isEmpty);
        final pending = service.createTask(
          lesson,
          timeline: draft,
          startSeconds: 0.5,
          endSeconds: 2.5,
          outputPath: 'video-studio/previews/cuts/review.mp4',
        );
        overlay.path = 'mutated.png';
        draft.clips.clear();
        final task = await pending;
        final seen = await observer.task(task.id);
        expect(seen?.ownerPid, pid);
        expect(seen?.status, isNot('failed'));
        final done = await observer.waitFor(task.id);
        expect(done?.status, 'completed', reason: done?.error);
        expect(done?.startSeconds, 0.5);
        expect(done?.endSeconds, 2.5);
        expect(done?.processId, isNull);
        expect(done?.outputPath, p.join(previews.path, 'cuts', 'review.mp4'));
        expect((await observer.list()).single.id, task.id);
        final metadata = await _probe(task.outputPath);
        expect(
          double.parse(metadata['format']['duration'] as String),
          closeTo(2, 0.02),
        );
        final stream = (metadata['streams'] as List).single;
        expect(stream['width'], _width);
        expect(stream['height'], _height);
        expect(stream['avg_frame_rate'], '10/1');
        final frames = await _frames(task.outputPath);
        expect(frames.length, 20 * _width * _height * 3);
        _black(frames, 4);
        _red(frames, 5);
        _red(frames, 10);
        _black(frames, 11);
        expect(_pixel(frames, 14).first, closeTo(127, 12));
        _black(frames, 16);
        _black(frames, 7, x: 8);
        expect(previews.listSync().map((entry) => p.basename(entry.path)), [
          'cuts',
        ]);
      });

      test('source in-points, cuts, gaps and mixed delayed audio survive a partial render', () async {
        await _video(lesson.videoPath, splitColorsAndTone: true);
        await _ffmpeg([
          '-f',
          'lavfi',
          '-i',
          "aevalsrc='if(lt(t,0.5),0,0.25*sin(2*PI*880*t))':s=48000:d=2",
          lesson.audioPath,
        ]);
        lesson.timeline.clips.addAll([
          _clip(_Kind.video, 'source.mp4', start: 1, duration: 1.5)
            ..sourceInSeconds = 0.5,
          _clip(_Kind.video, 'source.mp4', start: 2.5, duration: 1)
            ..id = 'second'
            ..sourceOutSeconds = 0.5,
          _clip(_Kind.audio, 'sound.wav', start: 2.5, duration: 1)
            ..sourceInSeconds = 0.5,
        ]);
        final pending = service.createTask(
          lesson,
          startSeconds: 1.2,
          endSeconds: 4.2,
        );
        lesson.timeline.clips.first.sourceInSeconds = 0;
        final task = await pending;
        await _completed(service, task);
        final metadata = await _probe(task.outputPath);
        expect(
          double.parse(metadata['format']['duration'] as String),
          closeTo(3, 0.05),
        );
        final frames = await _frames(task.outputPath);
        _red(frames, 0);
        _red(frames, 2);
        _blue(frames, 3);
        _blue(frames, 12);
        _red(frames, 13);
        _black(frames, 18);
        _black(frames, 28);
        final samples = await _ffmpeg([
          '-i',
          task.outputPath,
          '-map',
          '0:a:0',
          '-ac',
          '1',
          '-ar',
          '48000',
          '-f',
          's16le',
          'pipe:1',
        ]);
        expect(_amplitude(samples, 0.5, 440), greaterThan(0.05));
        expect(_amplitude(samples, 0.5, 880), lessThan(0.01));
        expect(_amplitude(samples, 1.4, 440), greaterThan(0.05));
        expect(_amplitude(samples, 1.4, 880), greaterThan(0.05));
        expect(_amplitude(samples, 2.0, 440), lessThan(0.01));
        expect(_amplitude(samples, 2.0, 880), greaterThan(0.05));
        expect(_amplitude(samples, 2.6, 880), lessThan(0.01));
        final gap = await service.createTask(lesson, startSeconds: 4);
        await _completed(service, gap);
        _black(await _frames(gap.outputPath), 0);
        expect(gap.outputPath, isNot(task.outputPath));
      });

      test(
        'text is literal, while subtitles and review borders are opt-in',
        () async {
          lesson.timeline.durationSeconds = 2;
          lesson.timeline.clips.addAll([
            _clip(_Kind.text, '', start: 0.1, duration: 0.3)
              ..text = "标题: 'quoted'; [v1] 100% %{pts}\n中文 \\hello",
            _clip(_Kind.subtitle, '', start: 0.5, duration: 0.3)
              ..text = 'Track',
          ]);
          lesson.subtitles = [
            const StudioSubtitleCue(
              id: 'cue',
              index: 1,
              startSeconds: 0.9,
              endSeconds: 1.2,
              text: 'Lesson cue',
            ),
          ];
          lesson.timeline.annotations.add(
            FrameWeaveAnnotationRegion(
              id: 'region',
              startSeconds: 1.3,
              endSeconds: 1.7,
              x: 0.25,
              y: 0.25,
              width: 0.5,
              height: 0.5,
              label: '检查',
            ),
          );
          final plain = await service.createTask(lesson);
          await _completed(service, plain);
          final normal = await _frames(plain.outputPath);
          expect(_brightPixels(normal, 2), greaterThan(10));
          for (final frame in [6, 10, 14]) {
            expect(_brightPixels(normal, frame), 0);
          }
          final pending = service.createTask(
            lesson,
            burnSubtitles: true,
            includeAnnotations: true,
          );
          lesson.subtitles.clear();
          lesson.timeline.annotations.clear();
          final task = await pending;
          await _completed(service, task);
          final review = await _frames(task.outputPath);
          for (final frame in [2, 6, 10, 14]) {
            expect(
              _brightPixels(review, frame),
              greaterThan(10),
              reason: 'frame $frame',
            );
          }
          expect(_pixel(review, 14, x: 40).first, greaterThan(150));
          expect(_brightPixels(review, 18), 0);
          expect((await service.task(task.id))?.burnSubtitles, isTrue);
          expect((await service.task(task.id))?.includeAnnotations, isTrue);
        },
      );

      test(
        'bad source ranges and undecodable files fail rather than hiding edits',
        () async {
          await _video(lesson.videoPath);
          final clip = _clip(_Kind.video, lesson.videoPath, duration: 1)
            ..sourceInSeconds = 10;
          lesson.timeline.clips.add(clip);
          final invalid = await service.createTask(lesson);
          expect((await service.waitFor(invalid.id))?.status, 'failed');
          expect(invalid.error, contains('Source range'));
          clip.sourceInSeconds = 0;
          final corrupt = File(p.join(root.path, 'bad.png'))
            ..writeAsBytesSync([1, 2, 3]);
          lesson.timeline.clips.add(_clip(_Kind.image, corrupt.path));
          final broken = await service.createTask(lesson);
          expect((await service.waitFor(broken.id))?.status, 'failed');
          expect(broken.error, contains('ffmpeg'));
          expect(previews.listSync(), isEmpty);
        },
      );

      test('an output taken during a render is never replaced', () async {
        lesson.timeline.clips.add(_clip(_Kind.text, '')..text = 'Preview');
        final task = await service.createTask(lesson, endSeconds: 1);
        final occupied = File(task.outputPath)..writeAsStringSync('original');
        expect((await service.waitFor(task.id))?.status, 'failed');
        expect(task.error, contains('already exists'));
        expect(occupied.readAsStringSync(), 'original');
        expect(previews.listSync().length, 1);
      });

      test(
        'a second instance can observe and cancel the live encoder',
        () async {
          lesson.timeline
            ..canvasWidth = 640
            ..canvasHeight = 360
            ..fps = 30
            ..durationSeconds = 120
            ..clips.add(_clip(_Kind.text, '', duration: 120)..text = 'Cancel');
          final task = await service.createTask(lesson);
          addTearDown(() => service.cancel(task.id));
          final observer = PreviewRenderService(root.path);
          final deadline = Stopwatch()..start();
          while (task.processId == null &&
              task.status == 'running' &&
              deadline.elapsed < const Duration(seconds: 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          expect(task.processId, isNotNull, reason: task.error);
          final active = (await observer.list()).single;
          expect(active.status, 'running');
          expect(active.ownerPid, pid);
          await observer.cancel(task.id);
          final cancelled = await service.waitFor(task.id);
          expect(cancelled?.status, 'cancelled');
          expect(cancelled?.processId, isNull);
          expect((await observer.waitFor(task.id))?.status, 'cancelled');
          expect(previews.listSync(), isEmpty);
          expect(records.listSync().map((item) => p.extension(item.path)), [
            '.json',
          ]);
        },
      );
    },
    skip: _toolsAvailable()
        ? false
        : 'Real previews require ffmpeg and ffprobe on PATH.',
  );
}

FrameWeaveTimelineClip _clip(
  _Kind kind,
  String path, {
  double start = 0,
  double duration = 3,
}) => FrameWeaveTimelineClip(
  id: kind.name,
  assetId: 'asset-${kind.name}',
  label: kind.name,
  path: path,
  kind: kind,
  startSeconds: start,
  durationSeconds: duration,
);

bool _toolsAvailable() {
  try {
    return [
      'ffmpeg',
      'ffprobe',
    ].every((tool) => Process.runSync(tool, ['-version']).exitCode == 0);
  } on ProcessException {
    return false;
  }
}

Future<void> _completed(
  PreviewRenderService service,
  PreviewRenderTask task,
) async {
  final result = await service.waitFor(
    task.id,
    timeout: const Duration(seconds: 15),
  );
  expect(result?.status, 'completed', reason: result?.error);
  expect(File(task.outputPath).lengthSync(), greaterThan(0));
}

Future<Uint8List> _ffmpeg(List<String> args) async {
  final result = await Process.run('ffmpeg', [
    '-v',
    'error',
    '-nostdin',
    ...args,
  ], stdoutEncoding: null);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return result.stdout as Uint8List;
}

Future<void> _video(String path, {bool splitColorsAndTone = false}) async {
  await _ffmpeg([
    '-f',
    'lavfi',
    '-i',
    splitColorsAndTone
        ? "color=red:s=96x54:r=10:d=3,drawbox=c=blue:t=fill:enable='gte(t,1)'"
        : 'color=black:s=96x54:r=10:d=3',
    if (splitColorsAndTone) ...[
      '-f',
      'lavfi',
      '-i',
      'sine=frequency=440:sample_rate=48000:d=3',
      '-c:a',
      'aac',
    ],
    '-c:v',
    'libx264',
    '-pix_fmt',
    'yuv420p',
    path,
  ]);
}

Future<Map<String, dynamic>> _probe(String path) async {
  final result = await Process.run('ffprobe', [
    '-v',
    'error',
    '-show_streams',
    '-show_format',
    '-of',
    'json',
    path,
  ]);
  expect(result.exitCode, 0, reason: '${result.stderr}');
  return jsonDecode(result.stdout as String) as Map<String, dynamic>;
}

Future<Uint8List> _frames(String path) => _ffmpeg([
  '-i',
  path,
  '-map',
  '0:v:0',
  '-pix_fmt',
  'rgb24',
  '-f',
  'rawvideo',
  'pipe:1',
]);

List<int> _pixel(Uint8List frames, int frame, {int x = _width ~/ 2}) {
  final offset = ((frame * _height + _height ~/ 2) * _width + x) * 3;
  return frames.sublist(offset, offset + 3);
}

void _black(Uint8List frames, int frame, {int x = _width ~/ 2}) => expect(
  _pixel(frames, frame, x: x),
  everyElement(lessThan(20)),
  reason: 'frame $frame',
);
void _red(Uint8List frames, int frame) => expect(_pixel(frames, frame), [
  greaterThan(220),
  lessThan(35),
  lessThan(35),
], reason: 'frame $frame');
void _blue(Uint8List frames, int frame) => expect(_pixel(frames, frame), [
  lessThan(35),
  lessThan(35),
  greaterThan(220),
], reason: 'frame $frame');

int _brightPixels(Uint8List frames, int frame) {
  const bytes = _width * _height * 3;
  var count = 0;
  for (var offset = frame * bytes; offset < (frame + 1) * bytes; offset += 3) {
    if (frames[offset] > 100) count++;
  }
  return count;
}

// Measure each generated tone independently, rather than checking only that
// an AAC stream exists (a silent or incorrectly delayed stream would pass).
double _amplitude(Uint8List pcm, double seconds, int frequency) {
  final samples = ByteData.sublistView(pcm);
  final start = (seconds * 48000).round();
  const count = 4800;
  var real = 0.0;
  var imaginary = 0.0;
  for (var i = 0; i < count; i++) {
    final value = samples.getInt16(2 * (start + i), Endian.little) / 32768;
    final phase = i * 2 * math.pi * frequency / 48000;
    real += value * math.cos(phase);
    imaginary += value * math.sin(phase);
  }
  return 2 * math.sqrt(real * real + imaginary * imaginary) / count;
}
