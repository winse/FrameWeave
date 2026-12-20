import 'dart:convert';
import 'dart:io';

import 'package:frameweave_studio/src/change_summary.dart';
import 'package:frameweave_studio/src/edit_commands.dart';
import 'package:frameweave_studio/src/mcp_server.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _audio = FrameWeaveTimelineAssetKind.audio;
const _video = FrameWeaveTimelineAssetKind.video;
const _sound = FrameWeaveTimelineTrackKind.audio;

FrameWeaveTimelineClip _clip(
  String id, {
  FrameWeaveTimelineAssetKind kind = _audio,
  double start = 2,
}) => FrameWeaveTimelineClip(
  id: id,
  assetId: id,
  label: id,
  path: 'original.mp4',
  kind: kind,
  startSeconds: start,
  durationSeconds: 4,
  sourceInSeconds: 1.5,
  sourceOutSeconds: 5.5,
  sourceDurationSeconds: 12,
);

void main() {
  test(
    'migrate interleaved z levels, then preserve authoritative row order',
    () {
      final old = {
        'clips': [
          {'id': 'back', 'kind': 'image', 'zIndex': -5},
          {'id': 'front', 'kind': 'image', 'zIndex': 8},
          {'id': 'film', 'kind': 'video'},
        ],
      };
      final project = FrameWeaveTimelineProject.fromJson(old);
      Iterable<String> paint(FrameWeaveTimelineProject p) =>
          p.layersWhere((_) => true).map((c) => c.id);
      expect(paint(project), ['back', 'film', 'front']);
      expect(
        project.tracks.where(
          (t) => t.kind == FrameWeaveTimelineTrackKind.image,
        ),
        hasLength(2),
      );
      expect(
        project.toJson(),
        FrameWeaveTimelineProject.fromJson(old).toJson(),
      );
      final before = project.toJson();
      final back = project.trackFor(project.clips.first);
      TimelineEdits.moveTrack(project, back.id, 0);
      project.normalize();
      expect(paint(project), ['film', 'front', 'back']);
      final saved = project.toJson();
      final changes = TimelineChangeSummary.compare(before, saved);
      expect(changes['change_count'], 1);
      expect(changes['changes'].single['field'], 'order');
      final restored = FrameWeaveTimelineProject.fromJson(saved);
      expect(restored.toJson(), saved);
      expect(paint(restored), paint(project));
      restored.tracks.first.hidden = true;
      expect(paint(restored), ['film', 'front']);
      expect(restored.visibleClips.map((c) => c.id), isNot(contains('back')));
    },
  );

  test('copy and save keep empty rows and detach nested extension fields', () {
    final project = FrameWeaveTimelineProject.empty();
    TimelineEdits.addClip(project, _clip('a'));
    final before = project.toJson();
    final extra = TimelineEdits.addTrack(project, _sound)
      ..label = '备用旁白'
      ..hidden = true
      ..muted = true
      ..volume = .35;
    extra.extra['fx'] = {
      'chain': ['distortion'],
    };
    project.clips.single.extra['custom'] = [
      {'name': 'test'},
    ];
    final snap = project.toJson();
    final copy = project.copy();
    final diff = TimelineChangeSummary.compare(before, snap);
    expect(diff['change_count'], 1);
    expect(diff['changes'].single['type'], 'added');
    extra.extra['fx']['chain'][0] = 'echo';
    project.clips.single.extra['custom'][0]['name'] = 'edited';
    extra.label = 'renamed';
    expect(copy.toJson(), snap);
    expect(FrameWeaveTimelineProject.fromJson(snap).toJson(), snap);
    TimelineEdits.removeTrack(project, extra.id);
    final changes = TimelineChangeSummary.compare(snap, project.toJson());
    expect(changes['change_count'], 1);
    expect(changes['changes'].single['type'], 'removed');
  });

  test(
    'moves validate every clip first and never delete occupied or last rows',
    () {
      final p = FrameWeaveTimelineProject.empty();
      final a = _clip('a'), b = _clip('b'), v = _clip('v', kind: _video);
      for (final c in [a, b, v]) {
        TimelineEdits.addClip(p, c);
      }
      final original = p.trackFor(a);
      final target = TimelineEdits.addTrack(p, _sound);
      final snapshot = p.toJson();
      expect(
        () => TimelineEdits.moveTrack(p, target.id, p.tracks.length),
        throwsRangeError,
      );
      expect(() => TimelineEdits.moveTrack(p, 'invalid', 0), throwsStateError);
      expect(
        () => TimelineEdits.moveToTrack(p, [a, v], target.id),
        throwsArgumentError,
      );
      expect(
        () => TimelineEdits.moveToTrack(p, [a, b.copy()], target.id),
        throwsStateError,
      );
      b.locked = true;
      expect(
        () => TimelineEdits.moveToTrack(p, [a, b], target.id),
        throwsStateError,
      );
      b.locked = false;
      expect(() => TimelineEdits.removeTrack(p, original.id), throwsStateError);
      expect(p.toJson(), snapshot);
      TimelineEdits.moveToTrack(p, [a, b], target.id);
      expect([a.trackId, b.trackId], everyElement(target.id));
      TimelineEdits.removeTrack(p, original.id);
      expect(
        () => TimelineEdits.removeTrack(
          p,
          p.tracks
              .firstWhere((t) => t.kind == FrameWeaveTimelineTrackKind.text)
              .id,
        ),
        throwsStateError,
      );
      expect(p.clips, [a, b, v]);
    },
  );

  test(
    'automatic placement honors half-open ranges and explicit destinations',
    () {
      final p = FrameWeaveTimelineProject.empty();
      FrameWeaveTimelineClip insert(String id, double start, [String? track]) {
        final c = _clip(id, start: start)..trackId = track;
        TimelineEdits.addClip(p, c, findFreeTrack: true);
        return c;
      }

      final original = insert('music', 0);
      expect(insert('next', 4).trackId, original.trackId);
      final overlapping = insert('overlap', 1);
      expect(overlapping.trackId, isNot(original.trackId));
      expect(insert('manual', 2, original.trackId).trackId, original.trackId);
      p.trackFor(overlapping).muted = true;
      p.trackFor(original).hidden = true;
      final fresh = insert('fresh', 10);
      expect(p.audioGainFor(fresh), 1);
      expect(p.tracks.where((t) => t.kind == _sound), hasLength(3));
    },
  );

  test('sound levels, mute and row membership are part of a review', () {
    final p = FrameWeaveTimelineProject.empty();
    final clip = _clip('voice');
    TimelineEdits.addClip(p, clip);
    final row = TimelineEdits.addTrack(p, _sound);
    final before = p.toJson();
    TimelineEdits.moveToTrack(p, [clip], row.id);
    row.volume = .5;
    clip.volume = .2;
    expect(p.audioGainFor(clip), closeTo(.1, 1e-7));
    row.hidden = true;
    expect(p.audioGainFor(clip), 0);
    row.hidden = false;
    row.muted = true;
    expect(p.audioGainFor(clip), 0);
    row.muted = false;
    clip.hidden = true;
    expect(p.audioGainFor(clip), 0);
    clip.hidden = false;
    clip.muted = true;
    expect(p.audioGainFor(clip), 0);
    final review = TimelineChangeSummary.compare(before, p.toJson());
    expect(review['by_target'], {'clip': 1, 'track': 1});
    expect(
      review['changes'].first['fields'],
      containsAll(['trackId', 'volume', 'muted']),
    );
    expect(review['review_items'], hasLength(1));
  });

  test(
    'detach keeps source alignment even with less than 100 ms of audio left',
    () {
      final p = FrameWeaveTimelineProject.empty();
      final v = _clip('video', kind: _video)..volume = .4;
      TimelineEdits.addClip(p, v);
      p.trackFor(v).volume = .5;
      FrameWeaveTimelineClip split(String id) => TimelineEdits.detachAudio(
        p,
        v,
        id: id,
        assetId: 'sound',
        audioDurationSeconds: 1.54,
      );
      final a = split('a');
      expect(v.muted, isTrue);
      expect(p.audioGainFor(v), 0);
      expect(p.audioGainFor(a), closeTo(.2, 1e-6));
      expect(a.path, v.path);
      expect(a.trackKind, _sound);
      expect(split('duplicate'), same(a));
      expect(p.clips, hasLength(2));
      final saved = FrameWeaveTimelineProject.fromJson(p.toJson());
      final sound = saved.clips.last;
      expect(sound.startSeconds, v.startSeconds);
      expect(sound.sourceInSeconds, 1.5);
      expect(sound.sourceOutSeconds, closeTo(1.54, 1e-6));
      expect(sound.durationSeconds, closeTo(.04, 1e-6));
      expect(v.durationSeconds, 4);
    },
  );

  test('a rejected split leaves the original video and sound intact', () {
    final p = FrameWeaveTimelineProject.empty();
    final video = _clip('v', kind: _video);
    TimelineEdits.addClip(p, video);
    final before = p.toJson();
    void split(double length, [String? target]) => TimelineEdits.detachAudio(
      p,
      video,
      id: 'new',
      assetId: 'sound',
      audioDurationSeconds: length,
      trackId: target,
    );
    expect(() => split(1.5), throwsStateError);
    expect(() => split(12, video.trackId), throwsFormatException);
    video.locked = true;
    expect(() => split(12), throwsStateError);
    video.locked = false;
    expect(p.toJson(), before);
    expect(p.audioGainFor(video), 1);
  });

  group('stored layer identities', () {
    late Directory root;
    late File metadata;
    late StudioRepository repo;
    setUp(() async {
      root = await Directory.systemTemp.createTemp('frameweave-layer-model-');
      await File(p.join(root.path, 'manifest.json'))
          .writeAsString('{"lessons":[{"number":1,"slug":"demo"}]}');
      metadata = File(
        p.join(root.path, 'video-studio', 'metadata', '01-demo.json'),
      );
      await metadata.parent.create(recursive: true);
      repo = StudioRepository(root.path);
    });
    tearDown(() => root.delete(recursive: true));

    test('corrupt stacks and incompatible membership stay read-only', () async {
      const t = {'id': 'voice', 'kind': 'audio'};
      for (final timeline in [
        {'tracks': 'voice'},
        {
          'tracks': [t, t],
        },
        {
          'tracks': [null],
        },
        {
          'tracks': [
            {...t, 'kind': 'unknown'},
          ],
        },
        {
          'tracks': [
            {...t, 'id': ' '},
          ],
        },
        {
          'tracks': [
            {...t, 'volume': 1.1},
          ],
        },
        {
          'clips': [
            {'kind': 'audio', 'volume': -.1},
          ],
        },
        {
          'tracks': [t],
          'clips': [
            {'kind': 'audio', 'trackId': 'missing'},
          ],
        },
        {
          'tracks': [t],
          'clips': [
            {'kind': 'video', 'trackId': 'voice'},
          ],
        },
      ]) {
        final raw = jsonEncode({'timeline': timeline});
        await metadata.writeAsString(raw);
        final lesson = (await repo.loadLessons()).single;
        expect(lesson.readOnly, isTrue, reason: raw);
        await expectLater(repo.saveLesson(lesson), throwsStateError);
        expect(await metadata.readAsString(), raw);
      }
    });

    test(
      'draft recovery, undo, reload and MCP preview agree on the mix',
      () async {
        await metadata.writeAsString(
          '{"tracks":"external field","timeline":{"durationSeconds":15}}',
        );
        final lesson = (await repo.loadLessons()).single;
        final project = lesson.timeline;
        final before = project.copy();
        final voice = TimelineEdits.addTrack(project, _sound)
          ..volume = .5
          ..label = '解说';
        TimelineEdits.moveTrack(project, voice.id, 0);
        TimelineEdits.addTrack(project, FrameWeaveTimelineTrackKind.video)
          ..hidden = true
          ..muted = true;
        final audio = _clip('cut')
          ..trackId = voice.id
          ..volume = .4
          ..path = p.join(root.path, 'imports', 'mix.wav');
        TimelineEdits.addClip(project, audio);
        lesson.recordEdit('混音', before);
        final saved = project.toJson();
        await repo.saveDraft(lesson);
        final other = StudioRepository(root.path);
        final fresh = (await other.loadLessons()).single;
        final draft = (await other.drafts(fresh)).single;
        other.recoverDraft(fresh, draft);
        expect(fresh.timeline.toJson(), saved);
        expect(fresh.restoreEdit(), isTrue);
        expect(fresh.timeline.toJson(), before.toJson());
        expect(fresh.restoreEdit(redo: true), isTrue);
        await other.saveLesson(fresh);
        await repo.reloadLesson(lesson);
        expect(lesson.timeline.toJson(), saved);
        expect(lesson.metadataExtras['tracks'], 'external field');
        final bytes = await metadata.readAsBytes();
        final server = FrameWeaveMcpServer(StudioRepository(root.path));
        Future<Map<String, dynamic>> call(
          String name, [
          Map<String, dynamic> args = const {},
        ]) async {
          final reply = await server.handleRequest({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': {
              'name': 'frameweave_$name',
              'arguments': {'lesson': 1, ...args},
            },
          });
          final result = reply!['result'];
          expect(
            result['isError'],
            isNot(true),
            reason: '${result['content']}',
          );
          return Map<String, dynamic>.from(result['structuredContent'] as Map);
        }

        final read = await call('get_course_timeline');
        expect(read['lesson']['track_count'], 7);
        expect(read['timeline'], saved);
        final preview = await call('apply_edit_plan', {
          'operations': [
            {'type': 'trim_clip', 'clip_id': 'cut', 'left_by': .25},
          ],
        });
        expect(preview['dry_run'], true);
        for (final key in ['before', 'after']) {
          final timeline = preview[key];
          expect(timeline['tracks'], saved['tracks']);
          final c = timeline['clips'].single;
          expect(c['track_id'], voice.id);
          expect(c['audio_gain'], closeTo(.2, 1e-6));
          expect(c['start_seconds'], key == 'before' ? 2.0 : 2.25);
        }
        expect((await call('get_course_timeline'))['timeline'], saved);
        expect(await metadata.readAsBytes(), bytes);
      },
    );
  });
}
