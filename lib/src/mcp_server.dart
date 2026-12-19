import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'change_summary.dart';
import 'edit_plans.dart';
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
    : _prefix = legacyToolNames ? _legacyPrefix : _toolPrefix;

  static const _toolPrefix = 'frameweave_';
  static const _legacyPrefix = 'bootcamp_';
  final String _prefix;

  // Advertise only one namespace per host. Both spellings share validation,
  // operation IDs, review records and persistence through the same dispatcher.
  late final _advertisedTools = _prefix == _toolPrefix
      ? _toolDefinitions
      : [
          for (final tool in _toolDefinitions)
            {
              ...tool,
              'name': (tool['name'] as String).replaceFirst(
                _toolPrefix,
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
        request = _asMap(decoded);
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
    final method = _asString(request['method']);
    final id = request['id'];
    final params = _asMap(request['params']);

    if (method.isEmpty) {
      return _errorResponse(id, -32600, 'Request method is required');
    }
    if (method.startsWith('notifications/')) return null;

    try {
      switch (method) {
        case 'initialize':
          final requestedVersion = _asString(params['protocolVersion']);
          final negotiatedVersion =
              supportedProtocolVersions.contains(requestedVersion)
              ? requestedVersion
              : protocolVersion;
          return _successResponse(id, {
            'protocolVersion': negotiatedVersion,
            'capabilities': {'tools': {}},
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
      final requested = _asString(params['name']);
      final name = requested.startsWith(_legacyPrefix)
          ? requested.replaceFirst(_legacyPrefix, _toolPrefix)
          : requested;
      final tool = _toolDefinitions.firstWhere(
        (tool) => tool['name'] == name,
        orElse: () => throw ArgumentError('Unknown MCP tool $name'),
      );
      final arguments = params.containsKey('arguments')
          ? params['arguments']
          : const <String, dynamic>{};
      if (arguments is! Map) throw ArgumentError('arguments must be an object');
      _validateFields(arguments, tool['inputSchema'] as Map, 'arguments');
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
    final query = _asString(arguments['query']).toLowerCase();
    final limit = math.max(1, _asInt(arguments['limit'], fallback: 100));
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
    final includeAssets = _asBool(arguments['include_assets'], fallback: true);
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
    final query = _asString(arguments['query']).toLowerCase();
    final kind = _asString(arguments['kind']).toLowerCase();
    final existingOnly = _asBool(arguments['existing_only'], fallback: true);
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
    final query = _asString(arguments['query']).trim();
    if (query.isEmpty) throw ArgumentError('query must not be empty');
    final caseSensitive = _asBool(arguments['case_sensitive']);
    final limit = math.max(1, _asInt(arguments['limit'], fallback: 20));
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
    final query = _asString(arguments['query']).trim();
    if (query.isEmpty) throw ArgumentError('query must not be empty');
    final limit = math.max(1, _asInt(arguments['limit'], fallback: 10));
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
            ? math.max(0, cues[index - 1].startSeconds)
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
          ? (arguments['operations'] as List).map(_asMap).toList()
          : [
              {
                'type': name.substring(_toolPrefix.length),
                for (final entry in arguments.entries)
                  if (!_editOptions.contains(entry.key)) entry.key: entry.value,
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
      'operations': replayed ? const [] : plan.results,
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
    if (_asBool(arguments['set_baseline'])) {
      _baselines[lesson.stem] = jsonDecode(jsonEncode(current));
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
        () =>
            jsonDecode(jsonEncode(lesson.timeline.toJson()))
                as Map<String, dynamic>,
      );
    }
    return lessons;
  }

  Future<StudioLesson> _requireLesson(Object? selector) async {
    final lessons = await _ensureLessons();
    final text = _asString(selector);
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
    'capabilities': {'tools': {}},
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

  static String _asString(Object? value, {String fallback = ''}) =>
      value is String && value.trim().isNotEmpty ? value : fallback;

  static int _asInt(Object? value, {int fallback = 0}) =>
      value is num ? value.toInt() : int.tryParse('$value') ?? fallback;

  static double? _optionalDouble(Object? value) {
    if (value == null) return null;
    return value is num ? value.toDouble() : double.tryParse('$value');
  }

  static bool _asBool(Object? value, {bool fallback = false}) =>
      value is bool ? value : fallback;

  List<Map<String, dynamic>> _sceneCandidates(
    StudioLesson lesson,
    Set<String> tokens,
  ) {
    if (tokens.isEmpty) return const [];
    final scenes = _asList(lesson.metadataExtras['scriptScenes']);
    final alignment = _asMap(lesson.metadataExtras['alignmentReview']);
    final alignmentScenes = {
      for (final item in _asList(alignment['scenes']))
        if (_asString(_asMap(item)['sceneId']).isNotEmpty)
          _asString(_asMap(item)['sceneId']): _asMap(item),
    };
    final candidates = <Map<String, dynamic>>[];
    for (final item in scenes) {
      final scene = _asMap(item);
      final sceneId = _asString(scene['id']);
      if (sceneId.isEmpty) continue;
      final timing = alignmentScenes[sceneId] ?? const <String, dynamic>{};
      final context = [
        _asString(scene['title']),
        _asString(scene['objective']),
        _asString(scene['visualAnchor']),
        _asString(scene['narration']),
        _asString(scene['description']),
      ].where((value) => value.isNotEmpty).join(' · ');
      final score = _semanticScore(context, tokens);
      if (score <= 0) continue;
      final start = _optionalDouble(timing['startSeconds']);
      final end = _optionalDouble(timing['endSeconds']);
      if (start == null || end == null || end <= start) continue;
      final title = _asString(scene['title'], fallback: sceneId);
      candidates.add({
        'start_seconds': start,
        'end_seconds': end,
        'score': score,
        'text': context,
        'source_path': lesson.metadataPath,
        'cue_sequences': const [],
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

  static Map<String, dynamic> _asMap(Object? value) {
    if (value is! Map) return <String, dynamic>{};
    return <String, dynamic>{
      for (final entry in value.entries)
        if (entry.key is String) entry.key as String: entry.value,
    };
  }

  static List<Object?> _asList(Object? value) =>
      value is List ? List<Object?>.from(value) : const [];

  // Validate the fields advertised by tools/list before accessing the session.
  // The only nested inputs are the six operation variants, never another plan.
  static void _validateFields(Map input, Map schema, String path) {
    final properties = schema['properties'] as Map;
    for (final key in schema['required'] as List? ?? const []) {
      if (!input.containsKey(key)) {
        throw ArgumentError('$path.$key is required');
      }
    }
    final alternatives = schema['anyOf'] as List?;
    if (alternatives != null &&
        !alternatives.any(
          (rule) => (rule['required'] as List).every(input.containsKey),
        )) {
      throw ArgumentError('$path needs at least one edit field');
    }
    for (final entry in input.entries) {
      final key = '$path.${entry.key}';
      final field = properties[entry.key] as Map?;
      if (field == null) throw ArgumentError('Unknown field $key');
      final value = entry.value;
      final type = field['type'];
      bool accepts(String name) =>
          type == name || type is List && type.contains(name);
      final valid = switch (value) {
        bool() => accepts('boolean'),
        String() =>
          accepts('string') &&
              (field['pattern'] == null ||
                  RegExp(field['pattern']).hasMatch(value)) &&
              (field['maxLength'] == null ||
                  value.runes.length <= field['maxLength']) &&
              (field['enum'] == null ||
                  (field['enum'] as List).contains(value)),
        num() =>
          value.isFinite &&
              (accepts('number') ||
                  accepts('integer') && value.toInt() == value) &&
              (field['minimum'] == null || value >= field['minimum']) &&
              (field['exclusiveMinimum'] == null ||
                  value > field['exclusiveMinimum']) &&
              (field['maximum'] == null || value <= field['maximum']),
        List() => accepts('array') && value.length >= field['minItems'],
        _ => false,
      };
      if (!valid) throw ArgumentError('Invalid $key (expected $type)');
      if (value is List) {
        final variants = field['items']['oneOf'] as List;
        for (final (index, operation) in value.indexed) {
          if (operation is! Map) {
            throw ArgumentError('$key[$index] must be an object');
          }
          final variant = variants.firstWhere(
            (item) => item['properties']['type']['const'] == operation['type'],
            orElse: () => throw ArgumentError('Invalid $key[$index].type'),
          );
          _validateFields(operation, variant, '$key[$index]');
        }
      }
    }
  }

  static const _editOptions = {
    'lesson',
    'dry_run',
    'save',
    'operation_id',
    'submit_for_review',
  };
  static const _nonblank = {'type': 'string', 'minLength': 1, 'pattern': r'\S'};
  static const _positive = {'type': 'number', 'exclusiveMinimum': 0};
  static const _startTime = {'type': 'number', 'minimum': 0};
  static const _unit = {'type': 'number', 'minimum': 0, 'maximum': 1};
  static const _size = {'type': 'number', 'minimum': .01, 'maximum': 1};
  static const _overlaySize = {'type': 'number', 'minimum': .05, 'maximum': 1};
  static const _annotationFields = {
    'annotation_id': _nonblank,
    'start_seconds': _startTime,
    'end_seconds': _positive,
    'x': _unit,
    'y': _unit,
    'width': _size,
    'height': _size,
    'label': _nonblank,
    'note': {'type': 'string'},
    'ai_instruction': {'type': 'string'},
    'ai_status': _nonblank,
  };
  static final List<Map<String, dynamic>> _toolDefinitions = _schemas();

  static List<Map<String, dynamic>> _schemas() {
    final tools = (jsonDecode(jsonEncode(_templates)) as List)
        .cast<Map<String, dynamic>>();
    final variants = <Map<String, dynamic>>[];
    for (final tool in tools) {
      final schema = tool['inputSchema'] as Map<String, dynamic>;
      final properties = schema['properties'] as Map;
      schema['additionalProperties'] = false;
      if (properties.containsKey('lesson')) {
        properties['lesson'] = {
          ..._nonblank,
          'type': ['string', 'integer'],
          'description': 'Lesson number, slug, title or stem',
        };
      }
      if (!properties.containsKey('save')) continue;
      final type = (tool['name'] as String).substring(_toolPrefix.length);
      final batch = type == 'apply_edit_plan';
      if (batch) {
        properties['operations']['items'] = {'oneOf': variants};
      } else {
        if (type == 'trim_clip' || type == 'update_annotation') {
          final fields = type == 'trim_clip'
              ? ['start_seconds', 'end_seconds', 'left_by', 'right_by']
              : _annotationFields.keys.where((key) => key != 'annotation_id');
          schema['anyOf'] = [
            for (final key in fields)
              {
                'required': [key],
              },
          ];
        }
        // Strip the entire transaction envelope before adding its flags below.
        variants.add({
          ...schema,
          'required': [
            'type',
            ...(schema['required'] as List).where((k) => k != 'lesson'),
          ],
          'properties': {
            'type': {'type': 'string', 'const': type},
            for (final entry in properties.entries)
              if (!_editOptions.contains(entry.key)) entry.key: entry.value,
          },
        });
      }
      properties['operation_id'] = {..._nonblank, 'maxLength': 200};
      properties['dry_run'] = {'type': 'boolean', 'default': batch};
      properties['submit_for_review'] = {
        'type': 'boolean',
        'default': false,
        'description': 'Explicitly hand a dry run to the desktop for review.',
      };
      // JSON Schema defaults are annotations. A missing dry_run means preview
      // for a batch, but staging for a single operation.
      schema['if'] = {
        if (!batch) 'required': ['dry_run'],
        'properties': {
          'dry_run': {'const': true},
        },
      };
      schema['then'] = {
        'properties': {
          'save': {'const': false},
        },
      };
      schema['else'] = {
        'properties': {
          'submit_for_review': {'const': false},
        },
      };
    }
    return tools;
  }

  static const List<Map<String, dynamic>> _templates = [
    {
      'name': 'frameweave_list_edit_plans',
      'description':
          'List proposals handed to the desktop reviewer for this lesson.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {'lesson': {}},
      },
    },
    {
      'name': 'frameweave_list_lessons',
      'description':
          'List course lessons and their timeline summaries. Start here when '
          'the user refers to a lesson by title or number.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'query': {'type': 'string'},
          'limit': {'type': 'integer', 'minimum': 1},
        },
      },
    },
    {
      'name': 'frameweave_get_course_timeline',
      'description':
          'Read the course timeline, assets, annotations and AI requests '
          'before proposing an edit.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {
          'lesson': {},
          'include_assets': {'type': 'boolean'},
        },
      },
    },
    {
      'name': 'frameweave_find_assets',
      'description':
          'Find usable course assets by kind or natural-language query.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {
          'lesson': {},
          'kind': {
            'type': 'string',
            'enum': ['video', 'image', 'audio', 'text', 'subtitle'],
          },
          'query': {'type': 'string'},
          'existing_only': {'type': 'boolean'},
        },
      },
    },
    {
      'name': 'frameweave_search_transcript',
      'description':
          'Search lesson subtitles and return matching time-coded transcript '
          'cues with nearby context. Exact phrase matching falls back to '
          'multi-word and Chinese token overlap.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'query'],
        'properties': {
          'lesson': {},
          'query': _nonblank,
          'limit': {'type': 'integer', 'minimum': 1, 'default': 20},
          'case_sensitive': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_locate_course_content',
      'description':
          'Locate likely course moments from a natural-language request using '
          'subtitle context and scene metadata. Results are heuristic and '
          'should be previewed.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'query'],
        'properties': {
          'lesson': {},
          'query': _nonblank,
          'limit': {'type': 'integer', 'minimum': 1, 'default': 10},
        },
      },
    },
    {
      'name': 'frameweave_apply_edit_plan',
      'description':
          'Apply a semantic multi-step course edit. Use dry_run=true first '
          'to preview the resulting timeline, then use dry_run=false and '
          'save=true to commit it.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'oneOf': [
          {
            'required': ['operations'],
          },
          {
            'required': ['plan_id'],
          },
        ],
        'not': {
          'required': ['plan_id', 'operation_id'],
        },
        'properties': {
          'lesson': {},
          'operations': {'type': 'array', 'minItems': 1},
          'plan_id': _nonblank,
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_trim_clip',
      'description':
          'Trim or reposition one clip while preserving source in/out bounds.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'clip_id'],
        'properties': {
          'lesson': {},
          'clip_id': _nonblank,
          'start_seconds': _startTime,
          'end_seconds': _positive,
          'left_by': {'type': 'number'},
          'right_by': {'type': 'number'},
          'minimum_duration': _positive,
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_add_image_overlay',
      'description':
          'Add an image asset as a positioned overlay on the course timeline.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'asset_id', 'start_seconds', 'duration_seconds'],
        'properties': {
          'lesson': {},
          'asset_id': _nonblank,
          'clip_id': _nonblank,
          'start_seconds': _startTime,
          'duration_seconds': {
            'type': 'number',
            'minimum': FrameWeaveTimelineClip.minimumDuration,
          },
          'x': _unit,
          'y': _unit,
          'width': _overlaySize,
          'height': _overlaySize,
          'opacity': _unit,
          'z_index': {'type': 'integer'},
          'label': _nonblank,
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_create_annotation',
      'description':
          'Create a time-bounded normalized region for review or AI guidance.',
      'inputSchema': {
        'type': 'object',
        'required': [
          'lesson',
          'start_seconds',
          'end_seconds',
          'x',
          'y',
          'width',
          'height',
        ],
        'properties': {
          'lesson': {},
          ..._annotationFields,
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_update_annotation',
      'description':
          'Edit annotation text, time range, normalized region or AI status.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'annotation_id'],
        'properties': {
          'lesson': {},
          ..._annotationFields,
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_delete_annotation',
      'description': 'Delete an annotation. Linked AI requests are retained unless cascade=true.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'annotation_id'],
        'properties': {
          'lesson': {},
          'annotation_id': _nonblank,
          'cascade': {'type': 'boolean', 'default': false},
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_create_ai_request',
      'description':
          'Turn an annotation into a durable AI optimization request in the '
          'course outbox.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson', 'annotation_id', 'instruction'],
        'properties': {
          'lesson': {},
          'annotation_id': _nonblank,
          'instruction': _nonblank,
          'status': _nonblank,
          'annotation_status': _nonblank,
          'request_id': _nonblank,
          'save': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_save_timeline',
      'description': 'Persist the current AI edit session to course metadata.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {'lesson': {}},
      },
    },
    {
      'name': 'frameweave_reload_timeline',
      'description':
          'Reload the persisted course timeline so the AI session and desktop '
          'editor share the same saved state.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {
          'lesson': {},
          'discard_changes': {'type': 'boolean', 'default': false},
        },
      },
    },
    {
      'name': 'frameweave_start_preview_render',
      'description':
          'Start an asynchronous local ffmpeg preview render for a lesson or '
          'time range. Poll the returned task id.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {
          'lesson': {},
          'start_seconds': _startTime,
          'end_seconds': _positive,
          'plan_id': _nonblank,
          'include_annotations': {'type': 'boolean'},
          'burn_subtitles': {'type': 'boolean'},
          'output_path': {
            ..._nonblank,
            'description': 'New MP4 file within video-studio/previews, never overwrites existing files',
          },
        },
      },
    },
    {
      'name': 'frameweave_get_render_task',
      'description': 'Read the status of a preview render task.',
      'inputSchema': {
        'type': 'object',
        'required': ['task_id'],
        'properties': {
          'task_id': {
            'type': 'string',
            'minLength': 1,
            'pattern': r'^[a-zA-Z0-9_-]+$',
          },
        },
      },
    },
    {
      'name': 'frameweave_list_render_tasks',
      'description': 'List preview render tasks, optionally for one lesson.',
      'inputSchema': {
        'type': 'object',
        'properties': {'lesson': {}},
      },
    },
    {
      'name': 'frameweave_cancel_render_task',
      'description': 'Cancel a running preview render task.',
      'inputSchema': {
        'type': 'object',
        'required': ['task_id'],
        'properties': {
          'task_id': {
            'type': 'string',
            'minLength': 1,
            'pattern': r'^[a-zA-Z0-9_-]+$',
          },
        },
      },
    },
    {
      'name': 'frameweave_get_change_summary',
      'description':
          'Summarize timeline changes against the MCP session baseline for '
          'human review and approval.',
      'inputSchema': {
        'type': 'object',
        'required': ['lesson'],
        'properties': {
          'lesson': {},
          'set_baseline': {
            'type': 'boolean',
            'description':
                'Set the current timeline as the comparison baseline',
          },
        },
      },
    },
  ];
}
