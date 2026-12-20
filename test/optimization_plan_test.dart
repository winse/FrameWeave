import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import 'package:frameweave_studio/src/edit_commands.dart';
import 'package:frameweave_studio/src/edit_plans.dart';
import 'package:frameweave_studio/src/json_utils.dart';
import 'package:frameweave_studio/src/mcp_server.dart';
import 'package:frameweave_studio/src/playback_controller.dart';
import 'package:frameweave_studio/src/playback_media.dart';
import 'package:frameweave_studio/src/render_tasks.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/workspace_dialogs.dart';
import 'package:frameweave_studio/src/workspace_paths.dart';

class _FakeTexture extends Fake implements VideoController {}

class _PooledFakeMedia implements LayerPlaybackMedia {
  final texture = _FakeTexture();
  final cues = <(String, Duration, Duration)>[];
  bool audioOnly = false;
  double gain = 1.0;
  int plays = 0;
  int pauses = 0;
  int disposals = 0;
  ValueChanged<Duration>? onPosition;
  VoidCallback? onCompleted;

  @override
  VideoController? get videoController => audioOnly ? null : texture;

  @override
  Future<void> configure({
    required bool audioOnly,
    required double gain,
  }) async {
    this.audioOnly = audioOnly;
    this.gain = gain;
  }

  @override
  Future<void> cue(
    String path,
    Duration start,
    Duration end,
    ValueChanged<String> onError,
  ) async {
    cues.add((path, start, end));
  }

  @override
  Future<void> play(
    ValueChanged<Duration> onPosition,
    VoidCallback onCompleted,
  ) async {
    plays++;
    this.onPosition = onPosition;
    this.onCompleted = onCompleted;
  }

  @override
  Future<void> pause() async {
    pauses++;
    onPosition = null;
    onCompleted = null;
  }

  @override
  Future<void> dispose() async {
    disposals++;
    await pause();
  }
}

void main() {
  group('Phase 1 · WorkspacePaths & json_utils', () {
    test(
      'cleanLegacyMojibake cleans titles while string readers stay exact',
      () {
        const raw = 'Lesson 01 鈥?Intro â€” Part 1';
        expect(asTrimmedString(raw), raw);
        expect(cleanLegacyMojibake(raw), 'Lesson 01 — Intro — Part 1');
      },
    );

    test(
      'WorkspacePaths handles legacy prefix, external and cross-drive paths',
      () async {
        final root = await Directory.systemTemp.createTemp('fw-paths-root-');
        final external = await Directory.systemTemp.createTemp('fw-paths-ext-');
        addTearDown(() async {
          if (await root.exists()) await root.delete(recursive: true);
          if (await external.exists()) await external.delete(recursive: true);
        });

        final insideFile = File(p.join(root.path, 'assets', 'slide.png'));
        await insideFile.create(recursive: true);
        final externalFile = File(p.join(external.path, 'external-cut.mp4'));
        await externalFile.writeAsBytes(const [1, 2, 3]);

        expect(
          WorkspacePaths.stripLegacyArtifactPrefix(
            r'D:\build\artifacts\palantir-bootcamp-videos\videos\01.mp4',
          ),
          'videos/01.mp4',
        );
        expect(
          WorkspacePaths.resolveAssetPath(
            root.path,
            'artifacts/palantir-bootcamp-videos/assets/slide.png',
            'fallback.png',
          ),
          p.normalize(insideFile.path),
        );
        expect(
          WorkspacePaths.resolveMediaSource(root.path, externalFile.path),
          p.normalize(externalFile.path),
        );
        expect(
          WorkspacePaths.isCrossPlatformAbsolute(r'E:\media\clip.mp4'),
          isTrue,
        );
        expect(
          WorkspacePaths.stableAssetKey(root.path, insideFile.path),
          'assets/slide.png',
        );
        final externalKey = WorkspacePaths.stableAssetKey(
          root.path,
          externalFile.path,
        );
        expect(externalKey, isNot(startsWith('..')));
        expect(externalKey.endsWith('external-cut.mp4'), isTrue);
      },
    );

    test(
      'portable media executable discovery prioritizes env and app folders',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'fw-ffmpeg-discovery-',
        );
        addTearDown(() => dir.delete(recursive: true));

        final exeName = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
        final envDir = Directory(p.join(dir.path, 'env-ffmpeg'));
        final appBinDir = Directory(p.join(dir.path, 'app', 'bin'));
        final pathDir = Directory(p.join(dir.path, 'sys-path'));
        for (final folder in [envDir, appBinDir, pathDir]) {
          await folder.create(recursive: true);
          await File(p.join(folder.path, exeName)).writeAsString('stub');
        }

        expect(
          WorkspacePaths.tryResolveMediaExecutable(
            'ffmpeg',
            environment: {
              'FRAMEWEAVE_FFMPEG_DIR': envDir.path,
              'PATH': pathDir.path,
            },
            executableDir: p.join(dir.path, 'app'),
            workingDir: dir.path,
          ),
          p.normalize(p.join(envDir.path, exeName)),
        );

        expect(
          WorkspacePaths.tryResolveMediaExecutable(
            'ffmpeg',
            environment: {'PATH': pathDir.path},
            executableDir: p.join(dir.path, 'app'),
            workingDir: dir.path,
          ),
          p.normalize(p.join(appBinDir.path, exeName)),
        );
      },
    );
  });

  group('Phase 2 · ReviewQueue corrupt isolation & bounded receipts', () {
    test(
      'corrupt review sidecars do not block valid plans in ReviewQueue or MCP',
      () async {
        final root = await Directory.systemTemp.createTemp('fw-phase2-');
        addTearDown(() => root.delete(recursive: true));

        await File(p.join(root.path, 'manifest.json')).writeAsString(
          '{"lessons":[{"slug":"demo","number":1,"title":"Demo"}]}',
        );
        final meta = File(
          p.join(root.path, 'video-studio', 'metadata', '01-demo.json'),
        );
        await meta.parent.create(recursive: true);
        await meta.writeAsString('{"timeline":{"durationSeconds":12}}');
        final repository = StudioRepository(root.path);
        final mcp = FrameWeaveMcpServer(StudioRepository(root.path));

        final lesson = (await repository.loadLessons()).single;
        final queue = ReviewQueue(repository);
        final validPlan = EditPlan.preview(lesson, [
          {
            'type': 'create_annotation',
            'annotation_id': 'a1',
            'start_seconds': 1,
            'end_seconds': 3,
            'x': 0.1,
            'y': 0.1,
            'width': 0.3,
            'height': 0.3,
          },
        ], operationId: 'valid-op');
        await queue.submit(lesson, validPlan);

        final planDir = Directory(
          p.join(root.path, 'video-studio', 'edit-plans', lesson.stem),
        );
        await File(p.join(planDir.path, 'broken-syntax.json'))
            .writeAsString('{not-json');
        await File(
          p.join(planDir.path, 'tampered.json'),
        ).writeAsString('{"lesson":"01-demo","candidate":{},"plan_id":"bad"}');

        final entries = await queue.entries(lesson);
        expect(entries, hasLength(1));
        expect(entries.single.plan.operationId, 'valid-op');
        expect(lesson.reviewReadErrors, hasLength(2));

        final mcpReply = await mcp.handleRequest({
          'jsonrpc': '2.0',
          'id': 1,
          'method': 'tools/call',
          'params': {
            'name': 'frameweave_list_edit_plans',
            'arguments': {'lesson': 1},
          },
        });
        final payload =
            (mcpReply!['result'] as Map<String, dynamic>)['structuredContent']
                as Map<String, dynamic>;
        expect(payload['plans'], hasLength(1));
        expect(payload['corrupt_files'], hasLength(2));
      },
    );

    testWidgets(
      'chooseReview dialog displays corrupt file warning banner without blocking selection',
      (tester) async {
        final lesson = StudioLesson(
          number: 1,
          slug: 'demo',
          title: 'Demo',
          videoPath: '',
          audioPath: '',
          metadataPath: '',
          metadataExtras: const {},
          assets: const [],
          timeline: FrameWeaveTimelineProject.empty()..durationSeconds = 12,
        );
        final validPlan = EditPlan.preview(lesson, [
          {
            'type': 'create_annotation',
            'annotation_id': 'a1',
            'start_seconds': 1,
            'end_seconds': 3,
            'x': 0.1,
            'y': 0.1,
            'width': 0.3,
            'height': 0.3,
          },
        ], operationId: 'valid-op');
        final entries = [
          ReviewEntry(validPlan, 'pending', '2026-12-19T00:00:00Z'),
        ];

        ReviewEntry? picked;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    picked = await chooseReview(
                      context,
                      entries,
                      readErrors: const [
                        'broken-syntax.json：FormatException',
                        'tampered.json：送审计划内容已改变',
                      ],
                    );
                  },
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open'));
        await tester.pumpAndSettle();
        expect(find.textContaining('以下送审文件无法读取'), findsOneWidget);
        expect(find.textContaining('broken-syntax.json'), findsOneWidget);
        await tester.tap(find.text('valid-op'));
        await tester.pumpAndSettle();
        expect(picked?.plan.id, validPlan.id);
      },
    );

    test(
      'studioOperationReceipts caps stored entries at maxOperationReceipts',
      () {
        final lesson = StudioLesson(
          number: 1,
          slug: 'demo',
          title: 'Demo',
          videoPath: '',
          audioPath: '',
          metadataPath: '',
          metadataExtras: const {},
          assets: const [],
          timeline: FrameWeaveTimelineProject.empty()..durationSeconds = 12,
        );
        for (var i = 0; i < maxOperationReceipts + 15; i++) {
          final plan = EditPlan.preview(lesson, [
            {
              'type': 'create_annotation',
              'annotation_id': 'ann-$i',
              'start_seconds': 0,
              'end_seconds': 1,
              'x': 0.1,
              'y': 0.1,
              'width': 0.2,
              'height': 0.2,
            },
          ], operationId: 'op-$i');
          lesson.timeline = plan.candidate;
        }
        final receipts =
            lesson.timeline.extra['studioOperationReceipts']
                as Map<String, dynamic>;
        expect(receipts.length, maxOperationReceipts);
        expect(receipts.containsKey('op-0'), isFalse);
        expect(receipts.containsKey('op-14'), isFalse);
        expect(receipts.containsKey('op-15'), isTrue);
        expect(receipts.containsKey('op-${maxOperationReceipts + 14}'), isTrue);
      },
    );
  });

  group('Phase 3 · MCP v3 multitrack editing tools', () {
    late Directory root;
    late FrameWeaveMcpServer mcp;

    Future<Map<String, dynamic>> callTool(
      String name,
      Map<String, dynamic> args, {
      bool expectError = false,
    }) async {
      final response = await mcp.handleRequest({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {
          'name': name,
          'arguments': {'lesson': 1, ...args},
        },
      });
      final result = response!['result'] as Map<String, dynamic>;
      expect(
        result['isError'] == true,
        expectError,
        reason: '${result['content']}',
      );
      return Map<String, dynamic>.from(result['structuredContent'] as Map);
    }

    setUp(() async {
      root = await Directory.systemTemp.createTemp('fw-phase3-');
      await File(p.join(root.path, 'manifest.json')).writeAsString(
        '{"lessons":[{"slug":"multi","number":1,"title":"Multitrack"}]}',
      );
      final assetsDir = Directory(p.join(root.path, 'assets'));
      await assetsDir.create(recursive: true);
      await File(p.join(assetsDir.path, 'badge.png')).writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
        ),
      );
      final meta = File(
        p.join(root.path, 'video-studio', 'metadata', '01-multi.json'),
      );
      await meta.parent.create(recursive: true);
      await meta.writeAsString(
        jsonEncode({
          'timeline': {
            'schemaVersion': 3,
            'durationSeconds': 10,
            'tracks': [
              {'id': 'layer-text-1', 'kind': 'text', 'label': '文字'},
              {'id': 'layer-subtitle-1', 'kind': 'subtitle', 'label': '字幕'},
              {'id': 'layer-image-1', 'kind': 'image', 'label': '图片'},
              {'id': 'layer-image-2', 'kind': 'image', 'label': '图片 2'},
              {'id': 'layer-video-1', 'kind': 'video', 'label': '视频'},
              {'id': 'layer-audio-1', 'kind': 'audio', 'label': '音频'},
            ],
            'clips': [
              {
                'id': 'vid-1',
                'assetId': 'video-multi',
                'label': 'Main Video',
                'path': 'videos/multi.mp4',
                'kind': 'video',
                'trackId': 'layer-video-1',
                'startSeconds': 0,
                'durationSeconds': 10,
                'volume': 1.0,
                'muted': false,
              },
            ],
          },
        }),
      );
      mcp = FrameWeaveMcpServer(StudioRepository(root.path));
    });

    tearDown(() => root.delete(recursive: true));

    test('add_text_clip, add_image_overlay track targeting, set_mix_volume, and move_clips_to_track work standalone and in batch plans', () async {
      final assets = await callTool('frameweave_find_assets', {
        'kind': 'image',
      });
      final imageId =
          ((assets['assets'] as List<Object?>).single
                  as Map<Object?, Object?>)['id']!
              as String;

      final t1 = await callTool('frameweave_add_text_clip', {
        'clip_id': 'card-1',
        'text': '章节标题一',
        'start_seconds': 1,
        'duration_seconds': 4,
      });
      final t2 = await callTool('frameweave_add_text_clip', {
        'clip_id': 'card-2',
        'text': '叠加副标题',
        'start_seconds': 2,
        'duration_seconds': 3,
      });
      expect((t1['clip'] as Map)['trackId'], 'layer-text-1');
      final secondTextTrack = (t2['clip'] as Map)['trackId'] as String;
      expect(secondTextTrack, isNot('layer-text-1'));

      final sub = await callTool('frameweave_add_text_clip', {
        'clip_id': 'sub-1',
        'kind': 'subtitle',
        'text': '底部讲解字幕',
        'start_seconds': 0.5,
        'duration_seconds': 2.5,
      });
      expect((sub['clip'] as Map)['trackId'], 'layer-subtitle-1');

      await callTool('frameweave_add_image_overlay', {
        'clip_id': 'img-1',
        'asset_id': imageId,
        'track_id': 'layer-image-1',
        'start_seconds': 1,
        'duration_seconds': 2,
      });
      final moved = await callTool('frameweave_move_clips_to_track', {
        'clip_ids': ['img-1'],
        'target_track_id': 'layer-image-2',
      });
      expect(moved['target_track_id'], 'layer-image-2');
      expect(
        ((moved['clips'] as List).single as Map)['trackId'],
        'layer-image-2',
      );

      final badMove = await callTool('frameweave_move_clips_to_track', {
        'clip_ids': ['img-1'],
        'target_track_id': 'layer-text-1',
      }, expectError: true);
      expect(badMove['code'], 'invalid_arguments');

      await callTool('frameweave_set_mix_volume', {
        'track_id': 'layer-video-1',
        'volume': 0.5,
      });
      await callTool('frameweave_set_mix_volume', {
        'clip_id': 'vid-1',
        'volume': 0.4,
        'save': true,
      });

      await callTool('frameweave_set_mix_volume', {
        'track_id': 'layer-video-1',
        'clip_id': 'vid-1',
        'volume': 0.5,
      }, expectError: true);
      await callTool('frameweave_set_mix_volume', {
        'track_id': 'layer-text-1',
        'volume': 0.5,
      }, expectError: true);

      final planPreview = await callTool('frameweave_apply_edit_plan', {
        'operations': [
          {
            'type': 'add_text_clip',
            'clip_id': 'batch-card',
            'text': '批量新增提示',
            'start_seconds': 6,
            'duration_seconds': 2,
          },
          {
            'type': 'set_mix_volume',
            'clip_id': 'vid-1',
            'muted': false,
            'volume': 0.8,
          },
        ],
      });
      final afterClips =
          (planPreview['after'] as Map)['clips'] as List<Object?>;
      final vidSummary =
          afterClips.firstWhere((c) => (c as Map)['id'] == 'vid-1')!
              as Map<Object?, Object?>;
      expect(vidSummary['audio_gain'], closeTo(0.4, 1e-6));

      await callTool('frameweave_apply_edit_plan', {
        'plan_id': planPreview['plan_id'],
        'dry_run': false,
        'save': true,
      });

      final reloaded = (await StudioRepository(root.path).loadLessons()).single;
      expect(reloaded.timeline.clips.any((c) => c.id == 'batch-card'), isTrue);
      expect(
        reloaded.timeline.audioGainFor(reloaded.timeline.clips.first),
        closeTo(0.4, 1e-6),
      );
    });
  });

  group('Phase 4 · Render queue concurrency, progress & PlaybackController warm pool', () {
    test('PreviewRenderService enforces maxConcurrent queue, cancels queued tasks, and reports real FFmpeg progress', () async {
      if (WorkspacePaths.tryResolveMediaExecutable('ffmpeg') == null) {
        return;
      }
      final root = await Directory.systemTemp.createTemp('fw-phase4-render-');
      addTearDown(() => root.delete(recursive: true));

      await File(p.join(root.path, 'manifest.json')).writeAsString(
        '{"lessons":[{"slug":"render","number":1,"title":"Render"}]}',
      );
      final meta = File(
        p.join(root.path, 'video-studio', 'metadata', '01-render.json'),
      );
      await meta.parent.create(recursive: true);
      await meta.writeAsString(
        jsonEncode({
          'timeline': {
            'schemaVersion': 3,
            'durationSeconds': 1.5,
            'canvasWidth': 320,
            'canvasHeight': 180,
            'fps': 12,
            'tracks': [
              {'id': 'layer-text-1', 'kind': 'text', 'label': '文字'},
            ],
            'clips': [
              {
                'id': 'txt-1',
                'assetId': '',
                'label': 'Hello',
                'text': 'FrameWeave Queue Test',
                'path': '',
                'kind': 'text',
                'trackId': 'layer-text-1',
                'startSeconds': 0,
                'durationSeconds': 1.5,
              },
            ],
          },
        }),
      );

      final repo = StudioRepository(root.path);
      final lesson = (await repo.loadLessons()).single;
      final service = PreviewRenderService(
        root.path,
        probe: repo.probe,
        maxConcurrent: 1,
      );

      final first = await service.createTask(lesson);
      final second = await service.createTask(lesson);
      final third = await service.createTask(lesson);

      expect(third.status, 'queued');
      await service.cancel(third.id);
      expect((await service.task(third.id))?.status, 'cancelled');

      final firstDone = await service.waitFor(first.id);
      final secondDone = await service.waitFor(second.id);
      expect(firstDone?.status, 'completed');
      expect(firstDone?.progress, 1.0);
      expect(File(firstDone!.outputPath).existsSync(), isTrue);
      expect(secondDone?.status, 'completed');
      expect(secondDone?.progress, 1.0);
      expect(File(secondDone!.outputPath).existsSync(), isTrue);
    });

    testWidgets(
      'PlaybackController pools healthy idle decoders across gaps and isolates tick notifications to positionListenable',
      (tester) async {
        final project = FrameWeaveTimelineProject.empty()
          ..durationSeconds = 10
          ..fps = 25;
        TimelineEdits.addTrack(project, FrameWeaveTimelineTrackKind.video);
        final videoTracks = project.tracks
            .where((t) => t.kind == FrameWeaveTimelineTrackKind.video)
            .toList();
        project.clips.addAll([
          FrameWeaveTimelineClip(
            id: 'v1',
            assetId: 'v1',
            label: 'v1',
            path: 'a.mp4',
            kind: FrameWeaveTimelineAssetKind.video,
            trackId: videoTracks.first.id,
            startSeconds: 0,
            durationSeconds: 2,
          ),
          FrameWeaveTimelineClip(
            id: 'v2',
            assetId: 'v2',
            label: 'v2',
            path: 'b.mp4',
            kind: FrameWeaveTimelineAssetKind.video,
            trackId: videoTracks.last.id,
            startSeconds: 0,
            durationSeconds: 2,
          ),
          FrameWeaveTimelineClip(
            id: 'v3',
            assetId: 'v3',
            label: 'v3',
            path: 'a.mp4',
            kind: FrameWeaveTimelineAssetKind.video,
            trackId: videoTracks.first.id,
            startSeconds: 4,
            durationSeconds: 4,
          ),
          FrameWeaveTimelineClip(
            id: 'card',
            assetId: '',
            label: 'Card',
            text: 'Overlay',
            path: '',
            kind: FrameWeaveTimelineAssetKind.text,
            startSeconds: 5,
            durationSeconds: 2,
          ),
        ]);

        final created = <_PooledFakeMedia>[];
        final controller = PlaybackController(
          project: () => project,
          enablePreview: true,
          initialPosition: 0,
          maxIdleVideoDecoders: 1,
          createMedia: () {
            final m = _PooledFakeMedia();
            created.add(m);
            return m;
          },
        );
        addTearDown(controller.dispose);

        await controller.initialize();
        expect(created, hasLength(2));
        expect(controller.liveDecoderCount, 2);

        await controller.seek(3.0);
        await tester.pump();
        expect(controller.liveDecoderCount, 1);
        expect(created.where((m) => m.disposals == 1), hasLength(1));

        await controller.seek(4.2);
        expect(created, hasLength(2));
        expect(controller.liveDecoderCount, 1);

        await controller.toggle();
        var structuralRebuilds = 0;
        var playheadTicks = 0;
        controller.addListener(() => structuralRebuilds++);
        controller.positionListenable.addListener(() => playheadTicks++);

        final activeMedia = created.singleWhere((m) => m.disposals == 0);
        // v3 starts at timeline t=4.0 with sourceIn=0.0, so source 500ms -> t=4.5, 800ms -> t=4.8
        activeMedia.onPosition!(const Duration(milliseconds: 500));
        activeMedia.onPosition!(const Duration(milliseconds: 800));
        expect(playheadTicks, 2);
        expect(structuralRebuilds, 0);

        // source 1100ms -> timeline t=5.1 crosses text overlay startSeconds=5.0!
        activeMedia.onPosition!(const Duration(milliseconds: 1100));
        expect(playheadTicks, 3);
        expect(structuralRebuilds, 1);
      },
    );
  });
}
