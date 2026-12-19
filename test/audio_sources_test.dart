import 'dart:convert';
import 'dart:io';

import 'package:frameweave_studio/src/media_probe.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _video = FrameWeaveTimelineAssetKind.video;
const _audio = FrameWeaveTimelineAssetKind.audio;
const _recording = MediaInfo(
  durationSeconds: 8,
  width: 320,
  height: 180,
  fps: 25,
  hasAudio: true,
  audioDurationSeconds: 6.5,
);
const _voice = MediaInfo(durationSeconds: 3.25, hasAudio: true);

void main() {
  late Directory root;
  late _Probe probe;
  late StudioRepository repository;

  Future<File> write(String path, [Object? data]) async {
    final file = File(p.normalize(p.join(root.path, path)));
    await file.parent.create(recursive: true);
    if (data is MediaInfo) probe.files[file.path] = data;
    return file.writeAsString(
      data == null || data is MediaInfo ? 'media' : jsonEncode(data),
    );
  }

  Future<File> manifest(List<Map<String, dynamic>> lessons) =>
      write('manifest.json', {'lessons': lessons});
  Future<File> metadata(Map<String, dynamic> fields) =>
      write('video-studio/metadata/01-demo.json', fields);
  Future<StudioLesson> load() async => (await repository.loadLessons()).single;
  FrameWeaveTimelineClip clip(
    StudioLesson lesson,
    FrameWeaveTimelineAssetKind kind,
  ) => lesson.timeline.clips.singleWhere((item) => item.kind == kind);

  setUp(() async {
    root = await Directory.systemTemp.createTemp('frameweave-audio-');
    probe = _Probe();
    repository = StudioRepository(root.path, probe: probe);
    await manifest([
      {'slug': 'demo'},
    ]);
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'a preview with no external MP3 gets an editable original soundtrack',
    () async {
      final source = await write(
        'video-studio/evidence/review/take.mp4',
        _recording,
      );
      final document = await metadata({
        'latestPreview': {
          'videoPath': r'evidence\review\take.mp4',
          'audioPath': 'missing.mp3',
        },
        'alignmentReview': {
          'audioPath': 'missing.mp3',
          'previewDurationSeconds': 12,
        },
        'timeline': {'custom': 'keep'},
      });
      final previous = await document.readAsString();
      final item = await load();
      expect(item.courseDuration, 12);
      expect(item.timeline.extra['custom'], 'keep');
      expect(item.timeline.canvasWidth, 320);
      expect(item.timeline.clips, hasLength(2));
      final video = clip(item, _video);
      final audio = clip(item, _audio);
      expect(video.muted, isTrue);
      expect(video.durationSeconds, 8);
      expect(audio.muted, isFalse);
      expect(audio.volume, 1);
      expect(audio.durationSeconds, 6.5);
      expect(audio.sourceDurationSeconds, 6.5);
      expect(audio.sourceOutSeconds, 6.5);
      expect(audio.trackId, isNotNull);
      expect(audio.trackId, isNot(video.trackId));
      expect([
        item.videoPath,
        item.audioPath,
        video.path,
        audio.path,
      ], everyElement(source.path));
      final asset = item.timelineAssets.singleWhere(
        (item) => item.kind == _audio,
      );
      expect(asset.id, audio.assetId);
      expect(asset.label, '视频原声');
      expect(asset.exists, isTrue);
      expect(probe.calls, [source.path]);
      expect(item.dirty, isFalse);
      expect(await document.readAsString(), previous);
      expect(
        await root.list(recursive: true).where((file) => file is File).length,
        3,
      );
    },
  );

  test(
    'narration priority is preview, review, manifest, stem, slug, embedded',
    () async {
      await manifest([
        {
          'slug': 'demo',
          'audioPath':
              r'C:\old\artifacts\palantir-bootcamp-videos\audio\voice.mp3',
        },
      ]);
      final video = await write('videos/demo.mp4', _recording);
      final choices = [
        await write('video-studio/evidence/approved.WAV', _voice),
        await write('audio/aligned.m4a', _voice),
        await write('audio/voice.mp3', _voice),
        await write('audio/01-demo.FLAC', _voice),
        await write('audio/demo.ogg', _voice),
      ];
      await metadata({
        'latestPreview': {'audio_path': r'evidence\approved.WAV'},
        'alignmentReview': {'audioPath': 'audio/aligned.m4a'},
        'timeline': {'durationSeconds': 2},
      });
      final item = await load();
      for (final choice in choices) {
        expect(item.audioPath, choice.path);
        expect(item.courseDuration, 2);
        expect(clip(item, _video).muted, isTrue);
        final audio = clip(item, _audio);
        expect(audio.label, '旁白音频');
        expect(audio.path, choice.path);
        expect(audio.durationSeconds, 2);
        expect(audio.sourceOutSeconds, 2);
        expect(audio.sourceDurationSeconds, 3.25);
        final sounds = item.assets.where(
          (asset) => asset.kind == _audio && asset.exists,
        );
        expect(
          {for (final asset in sounds) asset.label: asset.path},
          {'旁白音频': choice.path, '视频原声': video.path},
        );
        await choice.delete();
        await repository.reloadLesson(item);
      }
      expect(clip(item, _audio).path, video.path);
      expect(clip(item, _audio).sourceDurationSeconds, 6.5);
    },
  );

  test(
    'unreadable or silent candidates do not replace verified sound',
    () async {
      final video = await write('videos/demo.mp4', _recording);
      await write('audio/01-demo.wav');
      await write(
        'tracks/silent.mp4',
        const MediaInfo(durationSeconds: 4, width: 640, height: 360),
      );
      await metadata({
        'latestPreview': {'audioPath': 'videos/demo.mp4'},
        'alignmentReview': {'audioPath': 'tracks/silent.mp4'},
      });
      final item = await load();
      expect(clip(item, _audio).path, video.path);
      expect(item.assets.where((asset) => asset.kind == _audio), hasLength(1));
    },
  );

  test(
    'audio-only lessons use audio length without padding or phantom video',
    () async {
      await manifest([
        {'slug': 'demo'},
        {'slug': 'other', 'durationSeconds': 15},
      ]);
      await write('tracks/unreadable.wav');
      await metadata({
        'latestPreview': {'audioPath': 'tracks/unreadable.wav'},
      });
      await write('audio/01-demo.WaV', _voice);
      await write('audio/other.aac', _voice);
      final lessons = await repository.loadLessons();
      expect(lessons.first.courseDuration, 3.25);
      expect(lessons.last.courseDuration, 15);
      for (final item in lessons) {
        final only = item.timeline.clips.single;
        expect(only.kind, _audio);
        expect(only.muted, isFalse);
        expect(only.durationSeconds, 3.25);
        expect(
          item.assets.where((asset) => asset.exists).single.path,
          only.path,
        );
      }
    },
  );

  test(
    'unavailable FFprobe does not invent source or project lengths',
    () async {
      await manifest([
        {'slug': 'demo'},
        {'slug': 'other', 'durationSeconds': 9},
      ]);
      await write('audio/demo.mp3');
      await write('videos/other.mp4');
      await write('audio/other.m4a');
      final lessons = await StudioRepository(
        root.path,
        probe: MediaProbe(executable: p.join(root.path, 'missing-ffprobe')),
      ).loadLessons();
      expect(lessons.first.hasDuration, isFalse);
      expect(lessons.first.timeline.clips, isEmpty);
      expect(lessons.last.timeline.clips, hasLength(2));
      expect(clip(lessons.last, _video).muted, isTrue);
      for (final item in lessons.last.timeline.clips) {
        expect(item.durationSeconds, 9);
        expect(item.sourceDurationSeconds, isNull);
        expect(item.sourceOutSeconds, isNull);
      }
    },
  );

  test('saved mix, cuts and deletions win when sources change', () async {
    final video = await write('videos/demo.mp4', _recording);
    final item = await load();
    clip(item, _video).muted = false;
    clip(item, _audio)
      ..volume = .4
      ..muted = true
      ..trimLeftBy(1);
    await repository.saveLesson(item);
    final voice = await write('audio/demo.mp3', _voice);
    probe.files[video.path] = const MediaInfo(
      durationSeconds: 8,
      hasAudio: true,
      audioDurationSeconds: 2.5,
    );
    final reopened = await load();
    expect(reopened.audioPath, voice.path);
    expect(clip(reopened, _video).muted, isFalse);
    final audio = clip(reopened, _audio);
    expect(audio.path, video.path);
    expect(audio.muted, isTrue);
    expect(audio.volume, .4);
    expect(audio.sourceInSeconds, 1);
    expect(audio.sourceDurationSeconds, 2.5);
    expect(audio.sourceOutSeconds, 2.5);
    expect(audio.durationSeconds, 1.5);
    reopened.timeline.clips.remove(audio);
    await repository.saveLesson(reopened);
    await repository.reloadLesson(reopened);
    expect(reopened.timeline.clips.single.kind, _video);
    expect(reopened.timeline.clips.single.muted, isFalse);
    reopened.timeline.clips.clear();
    await repository.saveLesson(reopened);
    await repository.reloadLesson(reopened);
    expect(reopened.timeline.clips, isEmpty);
    final backup = (await repository.versions(reopened)).first;
    expect(
      (await repository.versionTimeline(reopened, backup)).clips.single.kind,
      _video,
    );
    expect(reopened.timeline.clips, isEmpty);
  });

  test('library discovers reusable media and imports but not other narrations or nested files', () async {
    await manifest([
      {
        'slug': 'demo',
        'videoPath': 'assets/demo.mp4',
        'audioPath': 'assets/voice.mp3',
      },
      {'slug': 'other', 'audioPath': 'audio/private.mp3'},
    ]);
    final video = await write(
      'assets/demo.mp4',
      const MediaInfo(durationSeconds: 5, width: 640, height: 360),
    );
    final voice = await write('assets/voice.mp3', _voice);
    final image = await write('assets/cover.png');
    final shared = [
      image,
      await write('audio/music.mp3'),
      await write('assets/sound.ogg'),
      await write('video-studio/assets/sound.ogg'),
      await write('assets/take.MOV'),
      await write('video-studio/assets/take.mkv'),
    ];
    for (final path in [
      'audio/private.mp3',
      'audio/02-other.wav',
      'audio/other.mp3',
      'audio/02-other-v2.wav',
      'audio/77-not-in-manifest.mp3',
    ]) {
      await write(path, _voice);
    }
    await write('assets/deep/ignored.mp3');
    await write('video-studio/evidence/unused.mp4');
    await write('unrelated.mp4');
    final importedAudio = await write('imports/clip.wav', _voice);
    final importedVideo = await write('imports/clip.mp4', _recording);
    await metadata({
      'timeline': {
        'durationSeconds': 20,
        'clips': [
          {
            'id': 'one',
            'assetId': 'picked',
            'path': 'imports/clip.wav',
            'kind': 'audio',
          },
          {
            'id': 'two',
            'assetId': 'video-demo',
            'path': 'imports/clip.mp4',
            'kind': 'video',
          },
          {'id': 'three', 'path': 'imports/clip.wav', 'kind': 'audio'},
        ],
      },
    });
    final lessons = await repository.loadLessons();
    final item = lessons.first;
    final ids = {for (final asset in item.assets) asset.path: asset.id};
    expect(
      item.assets.map((asset) => asset.id).toSet(),
      hasLength(item.assets.length),
    );
    expect(
      item.assets.where((asset) => asset.exists).map((asset) => asset.path),
      unorderedEquals(
        [
          video,
          voice,
          ...shared,
          importedAudio,
          importedVideo,
        ].map((file) => file.path),
      ),
    );
    expect(ids[image.path], 'image-2');
    expect(ids[importedAudio.path], 'picked');
    expect(
      lessons.last.assets.map((asset) => asset.path),
      isNot(contains(voice.path)),
    );
    expect(probe.calls, isNot(contains(shared.last.path)));
    final added = await write('assets/aaa.flac');
    await repository.reloadLesson(item);
    expect(
      item.assets.singleWhere((asset) => asset.path == added.path).kind,
      _audio,
    );
    for (final asset in item.assets.where(
      (asset) => asset.path != added.path,
    )) {
      expect(asset.id, ids[asset.path]);
    }
  });

  test(
    'FFprobe uses the audio stream length rather than the video duration',
    () async {
      final source = File(p.join(root.path, 'short sound.mov'));
      final process = await Process.run('ffmpeg', [
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'color=black:s=64x48:r=25:d=2',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=8000:cl=mono:d=0.625',
        '-c:v',
        'mpeg4',
        '-c:a',
        'pcm_s16le',
        source.path,
      ]);
      expect(process.exitCode, 0, reason: '${process.stderr}');
      await manifest([
        {'slug': 'demo', 'videoPath': p.basename(source.path)},
      ]);
      final repo = StudioRepository(root.path);
      final info = await repo.probe.inspect(source.path);
      expect(info?.hasAudio, isTrue);
      expect(info?.durationSeconds, 2);
      expect(info?.audioDurationSeconds, closeTo(.625, .001));
      final item = (await repo.loadLessons()).single;
      expect(clip(item, _video).durationSeconds, 2);
      expect(clip(item, _audio).durationSeconds, closeTo(.625, .001));
    },
    skip: _available('ffmpeg') && _available('ffprobe')
        ? false
        : 'Requires FFmpeg and FFprobe',
  );
}

class _Probe extends MediaProbe {
  final files = <String, MediaInfo>{};
  final calls = <String>[];

  @override
  Future<MediaInfo?> inspect(String path) async {
    calls.add(path);
    return files[path];
  }
}

bool _available(String tool) {
  try {
    return Process.runSync(tool, ['-version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}
