import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:path/path.dart' as p;

import 'course_structure.dart';
import 'json_utils.dart';
import 'media_probe.dart';
import 'repository.dart';
import 'timeline_models.dart';
import 'workspace_paths.dart';
import 'workspace_store.dart';

part 'render_composition.dart';
part 'render_files.dart';

class PreviewRenderTask {
  PreviewRenderTask({
    required this.id,
    required this.lesson,
    required this.outputPath,
    required this.status,
    required this.createdAt,
    this.startSeconds,
    this.endSeconds,
    this.includeAnnotations = false,
    this.burnSubtitles = false,
    this.ownerPid,
    this.startedAt,
    this.completedAt,
    this.error,
    this.processId,
    this.progress,
  });

  final String id;
  final String lesson;
  final String outputPath;
  String status;
  final String createdAt;
  final double? startSeconds;
  final double? endSeconds;
  final bool includeAnnotations;
  final bool burnSubtitles;
  final int? ownerPid;
  String? startedAt;
  String? completedAt;
  String? error;
  int? processId;
  double? progress;

  bool get _active => status == 'queued' || status == 'running';

  factory PreviewRenderTask.fromJson(Map<String, dynamic> json) {
    final rawProgress = (json['progress'] as num?)?.toDouble();
    return PreviewRenderTask(
      id: asTrimmedString(json['id']),
      lesson: asTrimmedString(json['lesson']),
      outputPath: asTrimmedString(json['output_path']),
      status: asTrimmedString(json['status'], fallback: 'failed'),
      createdAt: asTrimmedString(json['created_at']),
      startSeconds: (json['start_seconds'] as num?)?.toDouble(),
      endSeconds: (json['end_seconds'] as num?)?.toDouble(),
      includeAnnotations: json['include_annotations'] == true,
      burnSubtitles: json['burn_subtitles'] == true,
      ownerPid: (json['owner_pid'] as num?)?.toInt(),
      startedAt: asNullableTrimmedString(json['started_at']),
      completedAt: asNullableTrimmedString(json['completed_at']),
      error: asNullableTrimmedString(json['error']),
      processId: json['process_id'] is num
          ? (json['process_id'] as num).toInt()
          : null,
      progress: rawProgress != null && rawProgress.isFinite
          ? rawProgress.clamp(0.0, 1.0)
          : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'lesson': lesson,
    'output_path': outputPath,
    'status': status,
    'created_at': createdAt,
    if (startSeconds != null) 'start_seconds': startSeconds,
    if (endSeconds != null) 'end_seconds': endSeconds,
    'include_annotations': includeAnnotations,
    'burn_subtitles': burnSubtitles,
    if (ownerPid != null) 'owner_pid': ownerPid,
    if (startedAt != null) 'started_at': startedAt,
    if (completedAt != null) 'completed_at': completedAt,
    if (error != null) 'error': error,
    if (processId != null) 'process_id': processId,
    if (progress != null) 'progress': progress,
  };
}

class PreviewRenderService {
  PreviewRenderService(this.rootPath, {this._probe, this.maxConcurrent = 2})
    : assert(maxConcurrent >= 1);

  final String rootPath;
  final MediaProbe? _probe;
  final int maxConcurrent;
  late final _files = _RenderFiles(rootPath);
  final Map<String, _RenderJob> _jobs = {};
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();
  int _runningCount = 0;

  List<String> get activeLocalIds => [
    for (final job in _jobs.values)
      if (job.task._active) job.task.id,
  ];

  Future<PreviewRenderTask> createTask(
    StudioLesson lesson, {
    double? startSeconds,
    double? endSeconds,
    String? outputPath,
    bool includeAnnotations = false,
    bool burnSubtitles = false,
    FrameWeaveTimelineProject? timeline,
  }) async {
    // Capture the editor state before the first await, including review drafts
    // that have never been applied to lesson.timeline.
    final project = (timeline ?? lesson.timeline).copy();
    final cues = burnSubtitles
        ? List<StudioSubtitleCue>.of(lesson.subtitles)
        : const <StudioSubtitleCue>[];
    final start = startSeconds ?? 0.0;
    final end = endSeconds ?? project.durationSeconds;
    if (!start.isFinite || start < 0) {
      throw ArgumentError('start_seconds must be finite and >= 0');
    }
    if (!end.isFinite || end <= start) {
      throw ArgumentError(
        'end_seconds must be finite and greater than start_seconds',
      );
    }
    if (!project.durationSeconds.isFinite || end > project.durationSeconds) {
      throw ArgumentError(
        'end_seconds exceeds the project duration (${project.durationSeconds}s)',
      );
    }

    final id =
        'preview-${DateTime.now().microsecondsSinceEpoch}-$pid-${_nonce()}';
    final task = PreviewRenderTask(
      id: id,
      lesson: lesson.slug,
      outputPath: _files.prepareOutput(id, outputPath),
      status: 'queued',
      createdAt: _now(),
      ownerPid: pid,
      startSeconds: start,
      endSeconds: end,
      includeAnnotations: includeAnnotations,
      burnSubtitles: burnSubtitles,
      progress: 0.0,
    );
    final job = _RenderJob(task, _files);
    final owner = await _files.tryClaim(id);
    if (owner == null) throw StateError('Render task already exists: $id');
    try {
      await _files.save(task);
    } catch (_) {
      await _files.release(id, owner);
      rethrow;
    }
    _jobs[id] = job;
    job.finished = _run(job, owner, project, cues);
    return task;
  }

  Future<PreviewRenderTask?> task(String id) async {
    return _jobs[id]?.task ?? await _files.load(id);
  }

  Future<List<PreviewRenderTask>> list({String? lesson}) async {
    final tasks = <PreviewRenderTask>[];
    await for (final id in _files.ids()) {
      final current = await task(id);
      if (current != null && (lesson == null || current.lesson == lesson)) {
        tasks.add(current);
      }
    }
    tasks.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return tasks;
  }

  Future<PreviewRenderTask?> waitFor(
    String id, {
    Duration timeout = const Duration(minutes: 2),
  }) async {
    final job = _jobs[id];
    if (job != null) {
      await job.finished.timeout(timeout, onTimeout: () {});
      return job.task;
    }
    final clock = Stopwatch()..start();
    while (true) {
      final current = await task(id);
      if (current == null || !current._active || clock.elapsed >= timeout) {
        return current;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Future<void> cancel(String id) async {
    final job = _jobs[id];
    if (job != null) {
      job.cancel();
      await job.finished;
      return;
    }
    // Another instance owns the process. Never kill a PID read from disk.
    if ((await task(id))?._active != true) return;
    final request = _files.cancelRequest(id);
    try {
      await request.create(exclusive: true);
    } on FileSystemException {
      // A concurrent request is fine, a link or directory is not.
      if (await FileSystemEntity.type(request.path, followLinks: false) !=
          FileSystemEntityType.file) {
        rethrow;
      }
    }
    final result = await waitFor(id, timeout: const Duration(seconds: 5));
    if (result?._active != true) await _removeIfPresent(request);
  }

  bool _tryAcquireSlotSync(_RenderJob job) {
    job.checkCancelled();
    if (_runningCount < maxConcurrent) {
      _runningCount++;
      return true;
    }
    return false;
  }

  Future<void> _waitForSlot(_RenderJob job) async {
    job.checkCancelled();
    final waiter = Completer<void>();
    job._slotWaiter = waiter;
    _waiters.addLast(waiter);
    final monitor = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (job._request.existsSync()) job.cancel();
    });
    try {
      await waiter.future;
    } finally {
      monitor.cancel();
      job._slotWaiter = null;
    }
  }

  void _releaseSlot() {
    while (_waiters.isNotEmpty) {
      final next = _waiters.removeFirst();
      if (!next.isCompleted) {
        next.complete();
        return;
      }
    }
    _runningCount = math.max(0, _runningCount - 1);
  }

  Future<void> _run(
    _RenderJob job,
    RandomAccessFile owner,
    FrameWeaveTimelineProject project,
    List<StudioSubtitleCue> cues,
  ) async {
    final task = job.task;
    // Both createTask() and local polling expose this live task. Keep the
    // outcome private until the terminal record is flushed and the lease closed.
    final outcome = PreviewRenderTask.fromJson(task.toJson());
    Directory? scratch;
    var acquiredSlot = false;
    try {
      if (_tryAcquireSlotSync(job)) {
        acquiredSlot = true;
      } else {
        await _waitForSlot(job);
        acquiredSlot = true;
      }
      job.checkCancelled();
      final startedAt = _now();
      task
        ..status = 'running'
        ..startedAt = startedAt;
      outcome
        ..status = 'running'
        ..startedAt = startedAt;
      await _files.save(task);
      job.checkCancelled();
      scratch = await Directory(_files.previews).createTemp('.${task.id}-');
      // Record only the randomly generated basename on the locked handle. A
      // later observer can remove unpublished scripts after a preparation crash.
      await owner.writeString(p.basename(scratch.path));
      final composition = _Composition(job, project, scratch, probe: _probe);
      await composition.render(cues);
      job.checkCancelled();
      _files.publish(composition.output, task.outputPath);
      outcome
        ..status = 'completed'
        ..progress = 1.0;
    } on _RenderCancelled {
      outcome.status = 'cancelled';
    } catch (error) {
      outcome.status = 'failed';
      outcome.error = '$error';
    } finally {
      if (acquiredSlot) _releaseSlot();
      if (scratch != null) await _removeIfPresent(scratch);
      outcome.completedAt = _now();
      if (outcome.status != 'completed') {
        outcome.progress = task.progress;
      }
      try {
        await _files
            .save(outcome)
            .whenComplete(() => _files.release(task.id, owner));
        _jobs.remove(task.id);
      } on FileSystemException catch (error) {
        // Keep this terminal result queryable even if its disk is unavailable.
        outcome.status = 'failed';
        outcome.error = 'Could not save render status: $error';
      }
      task
        ..processId = null
        ..completedAt = outcome.completedAt
        ..error = outcome.error
        ..progress = outcome.progress
        ..status = outcome.status;
    }
  }
}

class _RenderCancelled implements Exception {}

class _RenderJob {
  _RenderJob(this.task, this.files);

  final PreviewRenderTask task;
  final _RenderFiles files;
  late final Future<void> finished;
  late final _request = files.cancelRequest(task.id);
  Completer<void>? _slotWaiter;
  Process? _process;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    final waiter = _slotWaiter;
    if (waiter != null && !waiter.isCompleted) {
      waiter.completeError(_RenderCancelled());
    }
    _process?.kill();
  }

  void checkCancelled() {
    if (_cancelled || _request.existsSync()) throw _RenderCancelled();
  }

  Future<String> run(
    String tool,
    List<String> arguments, {
    required Directory scratch,
    double? totalSeconds,
  }) async {
    checkCancelled();
    final encoding = tool == 'ffmpeg';
    final process = await Process.start(
      WorkspacePaths.requireMediaExecutable(tool),
      arguments,
      workingDirectory: scratch.path,
    );
    _process = process;
    const decoder = Utf8Decoder(allowMalformed: true);
    var initialPidSaved = false;
    final Future<String> stdout;
    if (encoding && totalSeconds != null && totalSeconds > 0) {
      var lastSavedProgress = task.progress ?? 0.0;
      var lastSavedAt = DateTime.now();
      Future<void>? pendingProgressSave;
      stdout = () async {
        try {
          await for (final line
              in process.stdout
                  .transform(decoder)
                  .transform(const LineSplitter())) {
            int? micros;
            if (line.startsWith('out_time_us=')) {
              micros = int.tryParse(
                line.substring('out_time_us='.length).trim(),
              );
            } else if (line.startsWith('out_time_ms=')) {
              micros = int.tryParse(
                line.substring('out_time_ms='.length).trim(),
              );
            }
            if (micros != null && micros >= 0) {
              final ratio = (micros / (totalSeconds * 1000000.0)).clamp(
                0.0,
                0.99,
              );
              if (ratio > (task.progress ?? 0.0)) {
                task.progress = ratio;
                final now = DateTime.now();
                if (initialPidSaved &&
                    pendingProgressSave == null &&
                    !_cancelled &&
                    task.processId != null &&
                    ratio - lastSavedProgress >= 0.02 &&
                    now.difference(lastSavedAt) >=
                        const Duration(milliseconds: 500)) {
                  lastSavedProgress = ratio;
                  lastSavedAt = now;
                  late final Future<void> currentSave;
                  currentSave = files
                      .save(task)
                      .catchError((Object _) {
                        // Best-effort live progress checkpointing.
                      })
                      .whenComplete(() {
                        if (identical(pendingProgressSave, currentSave)) {
                          pendingProgressSave = null;
                        }
                      });
                  pendingProgressSave = currentSave;
                }
              }
            }
          }
        } finally {
          if (pendingProgressSave != null) {
            await pendingProgressSave;
          }
        }
        return '';
      }();
    } else {
      stdout = process.stdout.transform(decoder).join();
    }
    final stderr = process.stderr.transform(decoder).fold<String>('', (a, b) {
      final message = a + b;
      return message.length <= 4096
          ? message
          : message.substring(message.length - 4096);
    });
    final monitor = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (_request.existsSync()) cancel();
    });
    var timedOut = false;
    final timeout = Timer(
      encoding ? const Duration(hours: 1) : const Duration(seconds: 15),
      () {
        timedOut = true;
        process.kill();
      },
    );
    try {
      if (_cancelled) process.kill();
      if (encoding) {
        task.processId = process.pid;
        try {
          await files.save(task);
          initialPidSaved = true;
        } catch (_) {
          process.kill();
          await process.exitCode;
          rethrow;
        }
      }
      final code = await process.exitCode;
      final output = await stdout;
      final error = (await stderr).trim();
      checkCancelled();
      if (timedOut) throw StateError('$tool timed out.');
      if (code != 0) throw StateError('$tool exited with code $code. $error');
      return output;
    } finally {
      timeout.cancel();
      monitor.cancel();
      _process = null;
      task.processId = null;
    }
  }
}

String _now() => DateTime.now().toUtc().toIso8601String();
String _nonce() => math.Random.secure().nextInt(1 << 32).toRadixString(16);
