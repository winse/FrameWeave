import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:frameweave_studio/src/edit_commands.dart';
import 'package:frameweave_studio/src/render_tasks.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

typedef _Kind = FrameWeaveTimelineTrackKind;

void main() {
  late Directory root;
  late StudioLesson lesson;
  late PreviewRenderService service;
  late FrameWeaveTimelineProject project;
  late FrameWeaveTimelineTrack video;
  late FrameWeaveTimelineTrack audio;

  FrameWeaveTimelineClip add(FrameWeaveTimelineTrack track, String path) {
    final clip = FrameWeaveTimelineClip(
      id: 'clip-${project.clips.length}',
      assetId: p.basename(path),
      label: p.basename(path),
      kind: FrameWeaveTimelineAssetKind.values.byName(track.kind.name),
      trackId: track.id,
      path: path,
      startSeconds: 0,
      durationSeconds: 1,
    );
    TimelineEdits.addClip(project, clip);
    return clip;
  }

  Future<PreviewRenderTask> render({bool failed = false}) async {
    final task = await service.createTask(lesson);
    await service.waitFor(task.id, timeout: const Duration(seconds: 15));
    expect(task.status, failed ? 'failed' : 'completed', reason: task.error);
    return task;
  }

  group('real FFmpeg track composition', () {
    setUpAll(() async {
      root = await Directory.systemTemp.createTemp('studio-layers-');
      await _source(p.join(root.path, 'red.mp4'), color: 'red');
      await _source(p.join(root.path, 'blue.mp4'), color: 'blue', right: true);
      await _source(p.join(root.path, 'music.wav'), right: true);
    });
    tearDownAll(() => root.delete(recursive: true));

    setUp(() {
      service = PreviewRenderService(root.path);
      project = FrameWeaveTimelineProject.empty()
        ..durationSeconds = 1
        ..canvasWidth = 64
        ..canvasHeight = 48
        ..fps = 10;
      video = project.tracks.singleWhere((track) => track.kind == _Kind.video);
      audio = project.tracks.singleWhere((track) => track.kind == _Kind.audio);
      lesson = StudioLesson(
        number: 1,
        slug: 'layers',
        title: 'Layers',
        videoPath: p.join(root.path, 'red.mp4'),
        audioPath: p.join(root.path, 'music.wav'),
        metadataPath: p.join(root.path, 'lesson.json'),
        metadataExtras: {},
        assets: [],
        timeline: project,
      );
    });

    test(
      'video order and both soundtracks are frozen at render start',
      () async {
        final blue = TimelineEdits.addTrack(project, _Kind.video);
        add(video, lesson.videoPath);
        video.volume = 0.5;
        add(blue, p.join(root.path, 'blue.mp4')).volume = 0.25;
        TimelineEdits.moveTrack(project, video.id, 0);
        final pending = render();
        TimelineEdits.moveTrack(project, blue.id, 0);
        video.muted = true;

        final before = await pending;
        expect(await _pixel(before.outputPath), [
          greaterThan(220),
          lessThan(30),
          lessThan(30),
        ]);
        await _expectGains(before.outputPath, left: 0.5, right: 0.25);
        final after = await render();
        expect(await _pixel(after.outputPath), [
          lessThan(30),
          lessThan(30),
          greaterThan(220),
        ]);
        await _expectGains(after.outputPath, left: 0, right: 0.25);
      },
    );

    test('detached MP4 sound mixes once with a second audio track', () async {
      add(video, lesson.videoPath).muted = true;
      audio.volume = 0.5;
      add(audio, lesson.videoPath).volume = 0.5;
      final music = TimelineEdits.addTrack(project, _Kind.audio);
      add(music, lesson.audioPath).volume = 0.75;
      final missing = add(music, 'missing.wav')..muted = true;

      final mixed = await render();
      expect((await _pixel(mixed.outputPath)).first, greaterThan(220));
      await _expectGains(mixed.outputPath, left: 0.25, right: 0.75);
      missing.muted = false;
      expect((await render(failed: true)).error, contains('missing.wav'));
    });

    test(
      'audio-only MP4 stays black; muted and hidden tracks do not count',
      () async {
        add(audio, lesson.videoPath);
        final music = TimelineEdits.addTrack(project, _Kind.audio)
          ..muted = true;
        add(music, lesson.audioPath);

        final solo = await render();
        expect(await _pixel(solo.outputPath), everyElement(lessThan(20)));
        await _expectGains(solo.outputPath, left: 1, right: 0);
        audio.hidden = true;
        final hidden = await render(failed: true);
        expect(File(hidden.outputPath).existsSync(), isFalse);
      },
    );
  }, skip: _toolsAvailable() ? false : 'Requires ffmpeg and ffprobe on PATH.');
}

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

// Put each source in a different channel so the rendered PCM gives two
// independent gain measurements, even when both layers play simultaneously.
const _peak = 0.2;

Future<void> _source(String path, {String? color, bool right = false}) async {
  final tone = '$_peak*sin(2*PI*440*t)';
  final stereo = right ? '0|$tone' : '$tone|0';
  await _ffmpeg([
    if (color != null) ...[
      '-f',
      'lavfi',
      '-i',
      'color=$color:s=64x48:r=10:d=1',
    ],
    '-f',
    'lavfi',
    '-i',
    'aevalsrc=$stereo:s=48000:d=1',
    if (color != null) ...['-c:v', 'libx264', '-c:a', 'aac'],
    path,
  ]);
}

Future<List<int>> _pixel(String path) async {
  final frame = await _ffmpeg([
    '-i',
    path,
    '-ss',
    '0.4',
    '-map',
    '0:v:0',
    '-frames:v',
    '1',
    '-pix_fmt',
    'rgb24',
    '-f',
    'rawvideo',
    'pipe:1',
  ]);
  return frame.sublist(0, 3);
}

Future<void> _expectGains(
  String path, {
  required double left,
  required double right,
}) async {
  final pcm = await _ffmpeg([
    '-i',
    path,
    '-ss',
    '0.25',
    '-t',
    '0.5',
    '-map',
    '0:a:0',
    '-ac',
    '2',
    '-ar',
    '48000',
    '-f',
    'f32le',
    'pipe:1',
  ]);
  final samples = ByteData.sublistView(pcm);
  final count = pcm.length ~/ 8;
  expect(count, 24000);
  for (final (channel, gain) in [left, right].indexed) {
    var energy = 0.0;
    for (var i = 0; i < count; i++) {
      final sample = samples.getFloat32(i * 8 + channel * 4, Endian.little);
      energy += sample * sample;
    }
    final rms = math.sqrt(energy / count);
    expect(
      rms / (_peak / math.sqrt2),
      closeTo(gain, 0.04),
      reason: 'channel $channel',
    );
  }
}
