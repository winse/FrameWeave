import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'change_summary.dart';
import 'edit_plans.dart';
import 'json_utils.dart';
import 'mcp_schemas.dart';
import 'render_tasks.dart';
import 'repository.dart';
import 'studio_identity.dart';
import 'timeline_models.dart';

/// A small, dependency-free MCP server for AI-assisted course editing.
///
/// The server intentionally works on the persisted course workspace instead
/// of the Flutter widget tree. This lets an MCP host run beside the desktop
/// editor, make a safe edit plan, commit it, and let the editor reload it.
class FrameWeaveMcpServer {
  FrameWeaveMcpServer(this.repository, {bool legacyToolNames = false})
    : _prefix = legacyToolNames ? mcpLegacyToolPrefix : mcpToolPrefix;

  final String _prefix;

  // Advertise only one namespace per host. Both spellings share validation,
  // operation IDs, review records and persistence through the same dispatcher.
  late final _advertisedTools = _prefix == mcpToolPrefix
      ? mcpToolDefinitions
      : [
          for (final tool in mcpToolDefinitions)
            {
              ...tool,
              'name': (tool['name'] as String).replaceFirst(
                mcpToolPrefix,
                _prefix,
              ),
            },
        ];

  String get _instructions =>
      'Read ${_prefix}get_course_timeline before editing. Single edits stage by '
      'default. Preview ${_prefix}apply_edit_plan, then pass the returned '
      'plan_id with submit_for_review=true for desktop review OR '
      'dry_run=false and save=true to commit an authorized, unsubmitted plan.';
  static const protocolVersion = '2025-11-25';
  static const modernProtocolVersion = '2026-07-28';
  static const supportedProtocolVersions = [
    modernProtocolVersion,
    protocolVersion,
  ];

  final StudioRepository repository;
  late final _reviews = ReviewQueue(repository);
  final _plans = <String, EditPlan>{};
  late final PreviewRenderService _renderService = PreviewRenderService(
    repository.rootPath,
    probe: repository.probe,
  );
  List<StudioLesson>? _lessons;
  final Map<String, Map<String, dynamic>> _baselines = {};

  Future<void> serveStdio({Stream<List<int>>? input, IOSink? output}) async {
    final lines = (input ?? stdin)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    final sink = output ?? stdout;
    await for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;

      Map<String, dynamic> request;
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is! Map) {
          throw const FormatException('MCP request must be a JSON object');
        }
        request = asJsonMap(decoded);
      } catch (error) {
        await _writeResponse(
          sink,
          _errorResponse(null, -32700, 'Invalid JSON request', '$error'),
        );
        continue;
      }

      final response = await handleRequest(request);
      if (response != null) await _writeResponse(sink, response);
    }
  }

  Future<Map<String, dynamic>?> handleRequest(
    Map<String, dynamic> request,
  ) async {
    final method = asNonBlankString(request['method']);
    final id = request['id'];
    final params = asJsonMap(request['params']);

    if (method.isEmpty) {
      return _errorResponse(id, -32600, 'Request method is required');
    }
    if (method.startsWith('notifications/')) return null;

    try {
      switch (method) {
        case 'initialize':
          final requestedVersion = asNonBlankString(params['protocolVersion']);
          final negotiatedVersion =
              supportedProtocolVersions.contains(requestedVersion)
              ? requestedVersion
              : protocolVersion;
          return _successResponse(id, {
            'protocolVersion': negotiatedVersion,
            'capabilities': {'tools': <String, dynamic>{}},
            'serverInfo': _serverInfo,
            'instructions': _instructions,
          });
        case 'server/discover':
          return _successResponse(id, _discoverResult());
        case 'ping':
          return _successResponse(id, <String, dynamic>{});
        case 'tools/list':
          return _successResponse(id, {'tools': _advertisedTools});
        case 'tools/call':
          return _successResponse(id, await _callTool(params));
        default:
          return _errorResponse(id, -32601, 'Method not found', method);
      }
    } catch (error, stackTrace) {
      return _errorResponse(
        id,
        -32000,
        error.toString(),
        stackTrace.toString(),
      );
    }
  }

  Future<Map<String, dynamic>> _callTool(Map<String, dynamic> params) async {
    try {
      final requested = asNonBlankString(params['name']);
      final name = requested.startsWith(mcpLegacyToolPrefix)
          ? requested.replaceFirst(mcpLegacyToolPrefix, mcpToolPrefix)
          : requested;
      final tool = mcpToolDefinitions.firstWhere(
        (tool) => tool['name'] == name,
        orElse: () => throw ArgumentError('Unknown MCP tool $name'),
      );
      final arguments = params.containsKey('arguments')
          ? params['arguments']
          : const <String, dynamic>{};
      if (arguments is! Map) throw ArgumentError('arguments must be an object');
      validateMcpFields(
        arguments,
        tool['inputSchema'] as Map<Object?, Object?>,
        'arguments',
      );
      final result = await _dispatchTool(
        name,
        Map<String, dynamic>.from(arguments),
      );
      return _toolResult(result);
    } on ArgumentError catch (error) {
      return _toolResult({
        'error': error.toString(),
        'code': 'invalid_arguments',
      }, isError: true);
    } on RevisionConflict catch (error) {
      return _toolResult({
        'error': error.toString(),
        'code': 'revision_conflict',
        'expected_revision': error.expected,
        'actual_revision': error.actual,
      }, isError: true);
    } catch (error) {
      return _toolResult({'error': error.toString()}, isError: true);
    }
  }

  Future<Map<String, dynamic>> _dispatchTool(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    switch (name) {
      case 'frameweave_list_lessons':
        return _listLessons(arguments);
      case 'frameweave_get_course_timeline':
        return _getCourseTimeline(arguments);
      case 'frameweave_find_assets':
        return _findAssets(arguments);
      case 'frameweave_search_transcript':
        return _searchTranscript(arguments);
      case 'frameweave_locate_course_content':
        return _locateCourseContent(arguments);
      case 'frameweave_list_edit_plans':
        return _listEditPlans(arguments);
      case 'frameweave_apply_edit_plan':
      case 'frameweave_trim_clip':
      case 'frameweave_add_image_overlay':
      case 'frameweave_add_text_clip':
      case 'frameweave_set_mix_volume':
      case 'frameweave_move_clips_to_track':
      case 'frameweave_create_annotation':
      case 'frameweave_update_annotation':
      case 'frameweave_delete_annotation':
      case 'frameweave_create_ai_request':
        return _edit(name, arguments);
      case 'frameweave_save_timeline':
        return _saveTimeline(arguments);
      case 'frameweave_reload_timeline':
        return _reloadTimeline(arguments);
      case 'frameweave_start_preview_render':
        return _startPreviewRender(arguments);
      case 'frameweave_get_render_task':
        return _getRenderTask(arguments);
      case 'frameweave_list_render_tasks':
        return _listRenderTasks(arguments);
      case 'frameweave_cancel_render_task':
        return _cancelRenderTask(arguments);
      case 'frameweave_get_change_summary':
        return _getChangeSummary(arguments);
      default:
        throw ArgumentError('Unknown MCP tool $name');
    }
  }

  Future<Map<String, dynamic>> _listLessons(
    Map<String, dynamic> arguments,
  ) async {
    final lessons = await _ensureLessons();
    final query = asNonBlankString(arguments['query']).toLowerCase();
    final limit = math.max(1, asInt(arguments['limit'], fallback: 100));
    final filtered = lessons
        .where((lesson) {
          if (query.isEmpty) return true;
          return '${lesson.number} ${lesson.slug} ${lesson.title}'
              .toLowerCase()
              .contains(query);
        })
        .take(limit);

    return {
      'workspace': repository.rootPath,
      'lessons': filtered.map(_lessonSummary).toList(),
    };
  }

  Future<Map<String, dynamic>> _getCourseTimeline(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    final includeAssets = asBool(arguments['include_assets'], fallback: true);
    return {
      'lesson': _lessonSummary(lesson),
      'timeline': lesson.timeline.toJson(),
      if (includeAssets) 'assets': lesson.assets.map(_assetJson).toList(),
      'editing_guidance': {
        'layers':
            'tracks are topmost first. Match clips by trackId, not kind. '
            'Audio clips may use a video file. Hidden or muted sources have '
            'zero gain; otherwise multiply track and clip volume (default 1).',
        'clip_trim':
            'Use ${_prefix}trim_clip or an edit plan. Times are seconds on the '
            'course timeline.',
        'multitrack':
            'Use ${_prefix}add_text_clip, ${_prefix}add_image_overlay, '
            '${_prefix}set_mix_volume and ${_prefix}move_clips_to_track to '
            'target specific layers or allocate free tracks.',
        'annotation':
            'Use normalized x, y, width and height values between 0 and 1.',
        'commit': _instructions,
      },
    };
  }

  Future<Map<String, dynamic>> _findAssets(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    final query = asNonBlankString(arguments['query']).toLowerCase();
    final kind = asNonBlankString(arguments['kind']).toLowerCase();
    final existingOnly = asBool(arguments['existing_only'], fallback: true);
    final assets = lesson.assets.where((asset) {
      if (existingOnly && !asset.exists) return false;
      if (kind.isNotEmpty && asset.kind.name != kind) return false;
      if (query.isEmpty) return true;
      return '${asset.id} ${asset.label} ${asset.path}'.toLowerCase().contains(
        query,
      );
    });
    return {
      'lesson': _lessonSummary(lesson),
      'assets': assets.map(_assetJson).toList(),
    };
  }

  Future<Map<String, dynamic>> _searchTranscript(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    final query = asTrimmedString(arguments['query']);
    if (query.isEmpty) throw ArgumentError('query must not be empty');
    final caseSensitive = asBool(arguments['case_sensitive']);
    final limit = math.max(1, asInt(arguments['limit'], fallback: 20));
    final cues = await repository.transcripts.cuesFor(lesson);
    final normalizedQuery = caseSensitive ? query : query.toLowerCase();
    final matches = <Map<String, dynamic>>[];
    for (var index = 0; index < cues.length; index++) {
      final cue = cues[index];
      final haystack = caseSensitive ? cue.text : cue.text.toLowerCase();
      if (!haystack.contains(normalizedQuery)) continue;
      final before = index == 0 ? null : cues[index - 1];
      final after = index + 1 >= cues.length ? null : cues[index + 1];
      matches.add(
        cue.toJson(
          before: before,
          after: after,
          score: _textScore(cue.text, query, caseSensitive),
        ),
      );
      if (matches.length >= limit) break;
    }
    var matchMode = 'exact';
    if (matches.isEmpty && !caseSensitive) {
      final tokens = _tokens(query);
      final scored = <Map<String, dynamic>>[];
      for (var index = 0; index < cues.length; index++) {
        final cue = cues[index];
        final before = index == 0 ? null : cues[index - 1];
        final after = index + 1 >= cues.length ? null : cues[index + 1];
        final context = [
          if (before != null) before.text,
          cue.text,
          if (after != null) after.text,
        ].join(' ');
        final score = _semanticScore(context, tokens);
        if (score < 0.5) continue;
        scored.add(cue.toJson(before: before, after: after, score: score));
      }
      scored.sort(
        (a, b) => (b['score'] as double).compareTo(a['score'] as double),
      );
      matches.addAll(scored.take(limit));
      if (matches.isNotEmpty) matchMode = 'token-overlap';
    }
    if (matches.isEmpty) matchMode = 'none';
    return {
      'lesson': _lessonSummary(lesson),
      'query': query,
      'subtitle_files': await repository.transcripts.subtitleFilesFor(lesson),
      'matches': matches,
      'match_count': matches.length,
      'match_mode': matchMode,
    };
  }

  Future<Map<String, dynamic>> _locateCourseContent(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    final query = asTrimmedString(arguments['query']);
    if (query.isEmpty) throw ArgumentError('query must not be empty');
    final limit = math.max(1, asInt(arguments['limit'], fallback: 10));
    final cues = await repository.transcripts.cuesFor(lesson);
    final tokens = _tokens(query);
    final candidates = <Map<String, dynamic>>[];
    for (var index = 0; index < cues.length; index++) {
      final cue = cues[index];
      final context = [
        if (index > 0) cues[index - 1].text,
        cue.text,
        if (index + 1 < cues.length) cues[index + 1].text,
      ].join(' ');
      final score = _semanticScore(context, tokens);
      if (score <= 0) continue;
      candidates.add({
        'start_seconds': index > 0
            ? math.max(0.0, cues[index - 1].startSeconds)
            : cue.startSeconds,
        'end_seconds': index + 1 < cues.length
            ? cues[index + 1].endSeconds
            : cue.endSeconds,
        'score': score,
        'text': context,
        'source_path': cue.sourcePath,
        'cue_sequences': [
          if (index > 0) cues[index - 1].sequence,
          cue.sequence,
          if (index + 1 < cues.length) cues[index + 1].sequence,
        ],
        'suggested_annotation': {
          'label': '课程片段 · $query',
          'note': '由 MCP 根据字幕上下文定位，需在预览中确认。',
        },
      });
    }
    candidates.addAll(_sceneCandidates(lesson, tokens));
    candidates.sort(
      (a, b) => (b['score'] as double).compareTo(a['score'] as double),
    );
    return {
      'lesson': _lessonSummary(lesson),
      'query': query,
      'method':
          candidates.any(
            (candidate) => candidate['evidence_kind'] == 'scene-metadata',
          )
          ? 'subtitle-token-overlap+scene-metadata'
          : 'subtitle-token-overlap',
      'candidates': candidates.take(limit).toList(),
      'confidence': candidates.isEmpty ? 'none' : 'heuristic',
      'note': '定位结果来自字幕词项重叠，提交编辑前应由 AI 或人工检查预览。',
    };
  }

  Future<Map<String, dynamic>> _listEditPlans(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    // A desktop approval is only final on disk. Do not reload the editing
    // session (or invalidate its drafts and plans) just to poll the queue.
    final disk = await repository.store.read(File(lesson.metadataPath));
    final entries = await _reviews.entries(lesson, persisted: disk);
    return {
      'lesson': _lessonSummary(lesson),
      'disk_revision': disk.revision,
      'session_stale': disk.revision != lesson.baseRevision,
      if (lesson.reviewReadErrors.isNotEmpty)
        'corrupt_files': List<String>.unmodifiable(lesson.reviewReadErrors),
      'plans': [
        for (final entry in entries)
          {
            'plan_id': entry.plan.id,
            'operation_id': entry.plan.operationId,
            'status': entry.status,
            'created_at': entry.createdAt,
            'base_revision': entry.plan.baseRevision,
          },
      ],
    };
  }

  Future<Map<String, dynamic>> _edit(
    String name,
    Map<String, dynamic> arguments,
  ) async {
    final batch = name == 'frameweave_apply_edit_plan';
    final dryRun = arguments['dry_run'] as bool? ?? batch;
    final save = arguments['save'] == true;
    final submit = arguments['submit_for_review'] == true;
    if (dryRun && save) throw ArgumentError('预演不能同时保存，提交须指定 dry_run=false');
    if (submit && !dryRun) throw ArgumentError('送审必须为预演');
    final planId = arguments['plan_id'] as String?;
    if (batch && (planId != null) == arguments.containsKey('operations')) {
      throw ArgumentError('请提供且仅提供 operations 或 plan_id');
    }
    if (planId != null && arguments.containsKey('operation_id')) {
      throw ArgumentError('按 plan_id 提交时不能替换操作');
    }
    final lesson = await _requireLesson(arguments['lesson']);
    final revision = lesson.baseRevision;
    final before = batch ? _timelineSummary(lesson) : null;
    final EditPlan plan;
    if (planId != null) {
      plan = _plans[planId] ?? (throw StateError('计划已失效，请重新预演'));
      if (!plan.appliedTo(lesson)) plan.checkBase(lesson);
    } else {
      final operations = batch
          ? (arguments['operations'] as List<Object?>).map(asJsonMap).toList()
          : [
              {
                'type': name.substring(mcpToolPrefix.length),
                for (final entry in arguments.entries)
                  if (!mcpEditOptions.contains(entry.key))
                    entry.key: entry.value,
              },
            ];
      final preview = EditPlan.preview(
        lesson,
        operations,
        operationId: arguments['operation_id'] as String?,
      );
      // A retry may promote an untouched staged edit. Recover its frozen
      // candidate rather than treating the current session as that edit.
      plan = preview.replayed
          ? _plans.values.lastWhere(
              (cached) =>
                  !cached.replayed &&
                  cached.lesson == preview.lesson &&
                  cached.operationId == preview.operationId &&
                  cached.operationHash == preview.operationHash,
              orElse: () => preview,
            )
          : preview;
    }
    final replayed = plan.appliedTo(lesson);
    final diff = replayed
        ? TimelineChangeSummary.compare(const {}, const {})
        : plan.diff(lesson);
    if (dryRun) {
      if (submit) await _reviews.submit(lesson, plan);
    } else {
      if (!replayed && await _reviews.submitted(lesson, plan)) {
        throw StateError('送审计划只能在桌面端处理');
      }
      await plan.apply(repository, lesson, save: save);
    }
    _plans[plan.id] = plan;
    if (_plans.length > 32) _plans.remove(_plans.keys.first);
    return {
      'lesson': _lessonSummary(lesson),
      'dry_run': dryRun,
      'saved':
          !dryRun && save && revision != lesson.baseRevision && !lesson.dirty,
      'plan_id': plan.id,
      'operation_id': plan.operationId,
      'submitted': submit,
      'replayed': replayed,
      'operations': replayed ? const <Map<String, dynamic>>[] : plan.results,
      'changes': diff,
      if (batch) ...{
        'before': before,
        'after': replayed
            ? before
            : _timelineSummary(lesson, project: plan.candidate),
      },
      if (!batch && !replayed) ...plan.results.single,
    };
  }

  Future<Map<String, dynamic>> _saveTimeline(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    await repository.saveLesson(lesson, source: 'mcp');
    return {'lesson': _lessonSummary(lesson), 'saved': true};
  }

  Future<Map<String, dynamic>> _reloadTimeline(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    if (lesson.dirty && arguments['discard_changes'] != true) {
      throw StateError('有尚未提交的编辑，请先保存或明确 discard_changes=true');
    }
    await repository.reloadLesson(lesson);
    return {
      'lesson': _lessonSummary(lesson),
      'timeline': lesson.timeline.toJson(),
      'reloaded': true,
    };
  }

  Future<Map<String, dynamic>> _startPreviewRender(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    final id = arguments['plan_id'] as String?;
    final plan = id == null
        ? null
        : _plans[id] ?? (throw StateError('计划已失效，请重新预演'));
    if (plan != null) plan.checkBase(lesson);
    final task = await _renderService.createTask(
      lesson,
      timeline: plan?.candidate,
      includeAnnotations: arguments['include_annotations'] == true,
      burnSubtitles: arguments['burn_subtitles'] == true,
      startSeconds: (arguments['start_seconds'] as num?)?.toDouble(),
      endSeconds: (arguments['end_seconds'] as num?)?.toDouble(),
      outputPath: arguments['output_path'] as String?,
    );
    return {
      'lesson': _lessonSummary(lesson),
      'task': task.toJson(),
      'poll_with': '${_prefix}get_render_task',
    };
  }

  Future<Map<String, dynamic>> _getRenderTask(
    Map<String, dynamic> arguments,
  ) async {
    final id = arguments['task_id'] as String;
    final task = await _renderService.task(id);
    if (task == null) throw StateError('Render task not found: $id');
    return {'task': task.toJson()};
  }

  Future<Map<String, dynamic>> _listRenderTasks(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = arguments.containsKey('lesson')
        ? await _requireLesson(arguments['lesson'])
        : null;
    final tasks = await _renderService.list(lesson: lesson?.slug);
    return {'tasks': tasks.map((task) => task.toJson()).toList()};
  }

  Future<Map<String, dynamic>> _cancelRenderTask(
    Map<String, dynamic> arguments,
  ) async {
    final id = arguments['task_id'] as String;
    await _renderService.cancel(id);
    final task = await _renderService.task(id);
    if (task == null) throw StateError('Render task not found: $id');
    return {'task': task.toJson(), 'cancelled': task.status == 'cancelled'};
  }

  Future<Map<String, dynamic>> _getChangeSummary(
    Map<String, dynamic> arguments,
  ) async {
    final lesson = await _requireLesson(arguments['lesson']);
    final baseline = _baselines[lesson.stem];
    final current = lesson.timeline.toJson();
    final summary = TimelineChangeSummary.compare(baseline, current);
    if (asBool(arguments['set_baseline'])) {
      _baselines[lesson.stem] = cloneJsonMap(current);
    }
    return {
      'lesson': _lessonSummary(lesson),
      'baseline_available': baseline != null,
      ...summary,
    };
  }

  Future<List<StudioLesson>> _ensureLessons() async {
    final lessons = _lessons ??= await repository.loadLessons();
    for (final lesson in lessons) {
      _baselines.putIfAbsent(
        lesson.stem,
        () => cloneJsonMap(lesson.timeline.toJson()),
      );
    }
    return lessons;
  }

  Future<StudioLesson> _requireLesson(Object? selector) async {
    final lessons = await _ensureLessons();
    final text = asNonBlankString(selector);
    final number = selector is num ? selector.toInt() : int.tryParse(text);
    for (final lesson in lessons) {
      if (number != null && lesson.number == number) return lesson;
      if (text.isNotEmpty &&
          (lesson.slug == text ||
              lesson.title == text ||
              lesson.stem == text)) {
        return lesson;
      }
    }
    throw StateError('Lesson not found: ${selector ?? '(missing)'}');
  }

  Map<String, dynamic> _lessonSummary(StudioLesson lesson) => {
    'number': lesson.number,
    'slug': lesson.slug,
    'title': lesson.title,
    'metadata_path': lesson.metadataPath,
    'video_path': lesson.videoPath,
    'audio_path': lesson.audioPath,
    'duration_seconds': lesson.hasDuration
        ? lesson.timeline.durationSeconds
        : null,
    'base_revision': lesson.baseRevision,
    'revision': lesson.revision,
    'read_only': lesson.readOnly,
    if (lesson.readOnly) 'read_error': lesson.readError,
    'track_count': lesson.timeline.tracks.length,
    'clip_count': lesson.timeline.clips.length,
    'annotation_count': lesson.timeline.annotations.length,
    'ai_request_count': lesson.timeline.aiRequests.length,
    'dirty': lesson.dirty,
  };

  Map<String, dynamic> _assetJson(StudioAsset asset) => {
    'id': asset.id,
    'label': asset.label,
    'path': asset.path,
    'kind': asset.kind.name,
    'exists': asset.exists,
  };

  Map<String, dynamic> _timelineSummary(
    StudioLesson lesson, {
    FrameWeaveTimelineProject? project,
  }) {
    final timeline = project ?? lesson.timeline;
    return {
      'duration_seconds': timeline.durationSeconds,
      'tracks': timeline.tracks.map((track) => track.toJson()).toList(),
      'clips': timeline.clips
          .map(
            (clip) => {
              'id': clip.id,
              'kind': clip.kind.name,
              'track': clip.trackKind.name,
              'track_id': timeline.trackFor(clip).id,
              'hidden': clip.hidden,
              if (clip.trackKind.hasSound) ...{
                'muted': clip.muted,
                'volume': clip.volume,
                'audio_gain': timeline.audioGainFor(clip),
              },
              if (clip.text != null) 'text': clip.text,
              'start_seconds': clip.startSeconds,
              'duration_seconds': clip.durationSeconds,
              'source_in_seconds': clip.sourceInSeconds,
              'source_out_seconds': clip.effectiveSourceOutSeconds,
            },
          )
          .toList(),
      'annotations': timeline.annotations
          .map(
            (annotation) => {
              'id': annotation.id,
              'label': annotation.label,
              'start_seconds': annotation.startSeconds,
              'end_seconds': annotation.endSeconds,
              'x': annotation.x,
              'y': annotation.y,
              'width': annotation.width,
              'height': annotation.height,
            },
          )
          .toList(),
      'ai_request_count': timeline.aiRequests.length,
      'selected_annotation_id': timeline.selectedAnnotationId,
    };
  }

  Map<String, dynamic> _toolResult(
    Map<String, dynamic> value, {
    bool isError = false,
  }) => {
    'resultType': 'complete',
    'content': [
      {'type': 'text', 'text': jsonEncode(value)},
    ],
    'structuredContent': value,
    '_meta': _serverMeta,
    if (isError) 'isError': true,
  };

  Map<String, dynamic> _discoverResult() => {
    'supportedVersions': supportedProtocolVersions,
    'capabilities': {'tools': <String, dynamic>{}},
    'instructions': _instructions,
    'resultType': 'complete',
    '_meta': _serverMeta,
  };

  static const _serverInfo = {
    'name': StudioIdentity.server,
    'title': StudioIdentity.title,
    'version': '0.1.0',
  };
  static const _serverMeta = {
    'io.modelcontextprotocol/serverInfo': _serverInfo,
  };

  static Map<String, dynamic> _successResponse(
    Object? id,
    Map<String, dynamic> result,
  ) => {'jsonrpc': '2.0', 'id': id, 'result': result};

  static Map<String, dynamic> _errorResponse(
    Object? id,
    int code,
    String message, [
    String? data,
  ]) => {
    'jsonrpc': '2.0',
    'id': id,
    'error': {'code': code, 'message': message, 'data': ?data},
  };

  static Future<void> _writeResponse(
    IOSink sink,
    Map<String, dynamic> value,
  ) async {
    sink.writeln(jsonEncode(value));
    await sink.flush();
  }

  List<Map<String, dynamic>> _sceneCandidates(
    StudioLesson lesson,
    Set<String> tokens,
  ) {
    if (tokens.isEmpty) return const [];
    final scenes = asJsonList(lesson.metadataExtras['scriptScenes']);
    final alignment = asJsonMap(lesson.metadataExtras['alignmentReview']);
    final alignmentScenes = {
      for (final item in asJsonList(alignment['scenes']))
        if (asNonBlankString(asJsonMap(item)['sceneId']).isNotEmpty)
          asNonBlankString(asJsonMap(item)['sceneId']): asJsonMap(item),
    };
    final candidates = <Map<String, dynamic>>[];
    for (final item in scenes) {
      final scene = asJsonMap(item);
      final sceneId = asNonBlankString(scene['id']);
      if (sceneId.isEmpty) continue;
      final timing = alignmentScenes[sceneId] ?? const <String, dynamic>{};
      final context = [
        asNonBlankString(scene['title']),
        asNonBlankString(scene['objective']),
        asNonBlankString(scene['visualAnchor']),
        asNonBlankString(scene['narration']),
        asNonBlankString(scene['description']),
      ].where((value) => value.isNotEmpty).join(' · ');
      final score = _semanticScore(context, tokens);
      if (score <= 0) continue;
      final start = asOptionalDouble(timing['startSeconds']);
      final end = asOptionalDouble(timing['endSeconds']);
      if (start == null || end == null || end <= start) continue;
      final title = asNonBlankString(scene['title'], fallback: sceneId);
      candidates.add({
        'start_seconds': start,
        'end_seconds': end,
        'score': score,
        'text': context,
        'source_path': lesson.metadataPath,
        'cue_sequences': const <int>[],
        'scene_id': sceneId,
        'scene_title': title,
        'evidence_kind': 'scene-metadata',
        'suggested_annotation': {
          'label': '课程场景 · $title',
          'note': '由 MCP 根据课程场景元数据定位，需在预览中确认。',
        },
      });
    }
    return candidates;
  }

  static Set<String> _tokens(String value) {
    final tokens = <String>{};
    final normalized = value.toLowerCase();
    for (final match in RegExp(
      r'[a-z0-9]+',
      caseSensitive: false,
    ).allMatches(normalized)) {
      final token = match.group(0)!;
      if (token.length >= 2) tokens.add(token);
    }
    for (final match in RegExp(r'[\u4e00-\u9fff]+').allMatches(normalized)) {
      final run = match.group(0)!;
      if (run.length < 2) {
        tokens.add(run);
        continue;
      }
      tokens.add(run);
      for (var index = 0; index + 1 < run.length; index++) {
        tokens.add(run.substring(index, index + 2));
      }
    }
    return tokens;
  }

  static double _semanticScore(String text, Set<String> tokens) {
    if (tokens.isEmpty) return 0;
    final normalized = text.toLowerCase();
    final matched = tokens.where(normalized.contains).length;
    return matched / tokens.length;
  }

  static double _textScore(String text, String query, bool caseSensitive) {
    final value = caseSensitive ? text : text.toLowerCase();
    final needle = caseSensitive ? query : query.toLowerCase();
    if (value == needle) return 1;
    if (value.startsWith(needle)) return 0.9;
    return 0.75;
  }
}
