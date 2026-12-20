import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:frameweave_studio/src/mcp_server.dart';
import 'package:frameweave_studio/src/repository.dart';

void main() {
  late Directory root;
  late FrameWeaveMcpServer server;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('frameweave-mcp-');
    await _writeFixture(root);
    server = FrameWeaveMcpServer(StudioRepository(root.path));
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test(
    'implements MCP initialize and exposes semantic editing tools',
    () async {
      final initialize = await server.handleRequest({
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'initialize',
        'params': <String, dynamic>{},
      });
      expect(initialize?['result'], isA<Map<Object?, Object?>>());
      final result = Map<String, dynamic>.from(initialize!['result'] as Map);
      expect(result['protocolVersion'], FrameWeaveMcpServer.protocolVersion);
      expect(result['serverInfo']['name'], 'frameweave-studio');
      expect(result['serverInfo']['title'], 'FrameWeave Studio');
      expect(result['instructions'], contains('frameweave_apply_edit_plan'));
      expect(
        result['capabilities'],
        containsPair('tools', isA<Map<Object?, Object?>>()),
      );

      final toolsResponse = await server.handleRequest({
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/list',
      });
      final toolsResult = Map<String, dynamic>.from(
        (toolsResponse!['result'] as Map),
      );
      final tools = (toolsResult['tools'] as List)
          .map((value) => Map<String, dynamic>.from(value as Map))
          .map((value) => value['name'])
          .toSet();
      expect(
        tools,
        containsAll([
          'frameweave_get_course_timeline',
          'frameweave_apply_edit_plan',
          'frameweave_trim_clip',
          'frameweave_create_annotation',
          'frameweave_create_ai_request',
        ]),
      );
    },
  );

  test(
    'legacy and current MCP tools share schemas and editing sessions',
    () async {
      final legacy = FrameWeaveMcpServer(
        StudioRepository(root.path),
        legacyToolNames: true,
      );
      Future<Map<String, dynamic>> schemas(
        FrameWeaveMcpServer instance,
        String prefix,
      ) async {
        final reply = await instance.handleRequest({
          'id': 1,
          'method': 'tools/list',
        });
        final tools = reply!['result']['tools'] as List;
        expect(tools, hasLength(23));
        for (final tool in tools) {
          expect(tool['name'], startsWith(prefix));
        }
        return {
          for (final t in tools)
            (t['name'] as String).substring(prefix.length): t['inputSchema'],
        };
      }

      expect(
        await schemas(legacy, 'bootcamp_'),
        await schemas(server, 'frameweave_'),
      );
      final oldHelp = await legacy.handleRequest({
        'id': 2,
        'method': 'initialize',
      });
      expect(
        oldHelp!['result']['instructions'],
        contains('bootcamp_apply_edit_plan'),
      );
      final arguments = {
        'lesson': 1,
        'annotation_id': 'compat',
        'label': 'compat',
        'start_seconds': 0,
        'end_seconds': 1,
        'x': 0.1,
        'y': 0.2,
        'width': 0.3,
        'height': 0.4,
      };
      await _callTool(server, 'bootcamp_create_annotation', arguments);
      final timeline = await _callTool(
        server,
        'frameweave_get_course_timeline',
        {'lesson': 1},
      );
      expect(
        timeline['timeline']['annotations'],
        contains(containsPair('id', 'compat')),
      );
    },
  );

  test('supports modern MCP server discovery', () async {
    final response = await server.handleRequest({
      'jsonrpc': '2.0',
      'id': 'discover',
      'method': 'server/discover',
      'params': <String, dynamic>{},
    });
    final result = Map<String, dynamic>.from(response!['result'] as Map);
    expect(
      result['supportedVersions'],
      contains(FrameWeaveMcpServer.modernProtocolVersion),
    );
    expect(result['resultType'], 'complete');
    expect(
      result['_meta']['io.modelcontextprotocol/serverInfo']['name'],
      'frameweave-studio',
    );
  });

  test('negotiates a supported modern protocol version', () async {
    final response = await server.handleRequest({
      'jsonrpc': '2.0',
      'id': 'initialize-modern',
      'method': 'initialize',
      'params': {'protocolVersion': FrameWeaveMcpServer.modernProtocolVersion},
    });
    final result = Map<String, dynamic>.from(response!['result'] as Map);
    expect(
      result['protocolVersion'],
      FrameWeaveMcpServer.modernProtocolVersion,
    );
  });

  test('AI can preview an edit plan before committing it', () async {
    final preview = await _callTool(server, 'frameweave_apply_edit_plan', {
      'lesson': 1,
      'operations': [
        {
          'type': 'trim_clip',
          'clip_id': 'clip-1',
          'start_seconds': 2,
          'end_seconds': 6,
        },
      ],
      'dry_run': true,
    });
    expect(preview['dry_run'], isTrue);
    expect(preview['saved'], isFalse);
    expect(preview['after']['clips'].single['start_seconds'], 2);

    final original = await _readMetadata(root);
    final originalClip = (original['timeline']['clips'] as List).single;
    expect(originalClip['startSeconds'], 0);
    expect(originalClip['durationSeconds'], 10);

    final commit = await _callTool(server, 'frameweave_apply_edit_plan', {
      'lesson': 'demo',
      'operations': [
        {
          'type': 'trim_clip',
          'clip_id': 'clip-1',
          'start_seconds': 2,
          'end_seconds': 6,
        },
      ],
      'dry_run': false,
      'save': true,
    });
    expect(commit['dry_run'], isFalse);
    expect(commit['saved'], isTrue);

    final reloaded = (await StudioRepository(root.path).loadLessons()).single;
    expect(reloaded.timeline.clips.single.startSeconds, 2);
    expect(reloaded.timeline.clips.single.durationSeconds, 4);
    expect(reloaded.timeline.clips.single.sourceInSeconds, 2);
    expect(reloaded.timeline.clips.single.effectiveSourceOutSeconds, 6);
  });

  test(
    'AI can add an image, annotate it and create an optimization request',
    () async {
      final assets = await _callTool(server, 'frameweave_find_assets', {
        'lesson': 1,
        'kind': 'image',
      });
      expect(assets['assets'], hasLength(1));
      expect(assets['assets'].single['id'], 'image-2');

      final plan = await _callTool(server, 'frameweave_apply_edit_plan', {
        'lesson': 1,
        'operations': [
          {
            'type': 'add_image_overlay',
            'asset_id': 'image-2',
            'clip_id': 'cover-overlay',
            'start_seconds': 3,
            'duration_seconds': 5,
            'x': 0.2,
            'y': 0.25,
            'width': 0.5,
            'height': 0.3,
          },
          {
            'type': 'create_annotation',
            'annotation_id': 'annotation-ai',
            'start_seconds': 3,
            'end_seconds': 8,
            'x': 0.2,
            'y': 0.25,
            'width': 0.5,
            'height': 0.3,
            'label': '重点区域',
          },
          {
            'type': 'create_ai_request',
            'annotation_id': 'annotation-ai',
            'instruction': '保留标题层级，提升按钮对比度',
          },
        ],
        'dry_run': false,
        'save': true,
      });
      expect(plan['saved'], isTrue);
      expect(plan['after']['clips'], hasLength(2));
      expect(plan['after']['annotations'], hasLength(1));
      expect(plan['after']['ai_request_count'], 1);

      final reloaded = (await StudioRepository(root.path).loadLessons()).single;
      expect(
        reloaded.timeline.clips.any((clip) => clip.id == 'cover-overlay'),
        isTrue,
      );
      expect(reloaded.timeline.selectedAnnotationId, 'annotation-ai');
      expect(reloaded.timeline.aiRequests.single.instruction, '保留标题层级，提升按钮对比度');
    },
  );

  test(
    'AI can search subtitles and locate a natural-language course moment',
    () async {
      final search = await _callTool(server, 'frameweave_search_transcript', {
        'lesson': 1,
        'query': 'button',
      });
      expect(search['match_count'], 1);
      expect(search['matches'].single['start_seconds'], 12.5);
      expect(search['matches'].single['context_before'], contains('Open'));
      expect(search['matches'].single['context_after'], contains('Save'));

      final location = await _callTool(
        server,
        'frameweave_locate_course_content',
        {'lesson': 'demo', 'query': 'open button save'},
      );
      expect(location['confidence'], 'heuristic');
      expect(location['candidates'], isNotEmpty);
      expect(location['candidates'].first['start_seconds'], 10.0);
      expect(location['candidates'].first['end_seconds'], 17.5);
    },
  );

  test(
    'falls back to token overlap for multi-word transcript searches',
    () async {
      final search = await _callTool(server, 'frameweave_search_transcript', {
        'lesson': 1,
        'query': 'Open button',
      });
      expect(search['match_mode'], 'token-overlap');
      expect(search['match_count'], greaterThan(0));
      expect(
        (search['matches'] as List).any(
          (match) => (match['text'] as String).contains('Open'),
        ),
        isTrue,
      );
    },
  );

  test('loads persisted render task history after an MCP restart', () async {
    final directory = Directory(
      p.join(root.path, 'video-studio', 'render-tasks'),
    )..createSync(recursive: true);
    await File(p.join(directory.path, 'preview-persisted.json')).writeAsString(
      jsonEncode({
        'id': 'preview-persisted',
        'lesson': 'demo',
        'output_path': p.join(root.path, 'preview.mp4'),
        'status': 'running',
        'created_at': '2026-12-18T00:00:00Z',
        'process_id': 1234,
      }),
    );

    final tasks = await _callTool(server, 'frameweave_list_render_tasks', {});
    expect(tasks['tasks'], hasLength(1));
    expect(tasks['tasks'].single['id'], 'preview-persisted');
    expect(tasks['tasks'].single['status'], 'failed');
    expect(tasks['tasks'].single['error'], contains('MCP server restarted'));
  });

  test(
    'AI can inspect change summaries and preview render task status',
    () async {
      final baseline = await _callTool(
        server,
        'frameweave_get_change_summary',
        {'lesson': 1},
      );
      expect(baseline['baseline_available'], isTrue);
      expect(baseline['change_count'], 0);

      await _callTool(server, 'frameweave_apply_edit_plan', {
        'lesson': 1,
        'operations': [
          {
            'type': 'trim_clip',
            'clip_id': 'clip-1',
            'start_seconds': 1,
            'end_seconds': 8,
          },
        ],
        'dry_run': false,
        'save': false,
      });
      final changed = await _callTool(server, 'frameweave_get_change_summary', {
        'lesson': 1,
      });
      expect(changed['change_count'], greaterThan(0));
      expect(changed['headline'], contains('项'));

      final render = await _callTool(
        server,
        'frameweave_start_preview_render',
        {'lesson': 1, 'start_seconds': 0, 'end_seconds': 2},
      );
      final taskId = render['task']['id'] as String;
      // This fixture intentionally has no demo.mp4; never accept a successful
      // preview of a different source or an unfinished task here.
      final deadline = DateTime.now().add(const Duration(seconds: 10));
      late Map<String, dynamic> task;
      do {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        task = await _callTool(server, 'frameweave_get_render_task', {
          'task_id': taskId,
        });
      } while (const {'queued', 'running'}.contains(task['task']['status']) &&
          DateTime.now().isBefore(deadline));
      expect(task['task']['status'], 'failed');
      expect(task['task']['error'], isNotEmpty);
    },
  );
}

Future<Map<String, dynamic>> _callTool(
  FrameWeaveMcpServer server,
  String name,
  Map<String, dynamic> arguments,
) async {
  final response = await server.handleRequest({
    'jsonrpc': '2.0',
    'id': DateTime.now().microsecondsSinceEpoch,
    'method': 'tools/call',
    'params': {'name': name, 'arguments': arguments},
  });
  final result = Map<String, dynamic>.from(response!['result'] as Map);
  expect(result['isError'], isNot(true));
  return Map<String, dynamic>.from(result['structuredContent'] as Map);
}

Future<void> _writeFixture(Directory root) async {
  final assets = Directory(p.join(root.path, 'assets'))..createSync();
  File(p.join(assets.path, 'cover.png')).writeAsBytesSync(const [0, 1, 2]);
  final subtitles = Directory(p.join(root.path, 'subtitles'))..createSync();
  await File(p.join(subtitles.path, '01-demo.srt')).writeAsString('''1
00:00:10,000 --> 00:00:12,000
Open the course

2
00:00:12,500 --> 00:00:14,500
Click the button

3
00:00:15,000 --> 00:00:17,500
Save the result
''');
  File(p.join(root.path, 'manifest.json')).writeAsStringSync(
    jsonEncode({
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
  final metadataFile = File(
    p.join(root.path, 'video-studio', 'metadata', '01-demo.json'),
  )..createSync(recursive: true);
  final metadataJson = const JsonEncoder.withIndent('  ').convert({
    'schemaVersion': 3,
    'lessonNumber': 1,
    'slug': 'demo',
    'timeline': {
      'schemaVersion': 3,
      'durationSeconds': 20,
      'canvasWidth': 1920,
      'canvasHeight': 1080,
      'fps': 30,
      'clips': [
        {
          'id': 'clip-1',
          'assetId': 'video-demo',
          'label': '窗口录制',
          'path': 'assets/demo.mp4',
          'kind': 'video',
          'startSeconds': 0,
          'durationSeconds': 10,
          'sourceInSeconds': 0,
          'sourceOutSeconds': 10,
          'sourceDurationSeconds': 20,
        },
      ],
      'annotations': <Map<String, dynamic>>[],
      'aiRequests': <Map<String, dynamic>>[],
    },
    'scriptScenes': [
      {
        'id': 'scene-01',
        'title': 'Open the course button',
        'objective': 'Open the course and inspect the button',
      },
    ],
    'alignmentReview': {
      'scenes': [
        {'sceneId': 'scene-01', 'startSeconds': 10, 'endSeconds': 17.5},
      ],
    },
  });
  await metadataFile.writeAsString('$metadataJson\n');
}

Future<Map<String, dynamic>> _readMetadata(Directory root) async {
  final file = File(
    p.join(root.path, 'video-studio', 'metadata', '01-demo.json'),
  );
  return Map<String, dynamic>.from(
    jsonDecode(await file.readAsString()) as Map,
  );
}
