import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../course_structure.dart';
import '../render_tasks.dart';
import '../repository.dart';
import '../timeline_models.dart';
import 'common.dart';
import 'studio_notice.dart';

class RenderDialog extends StatefulWidget {
  const RenderDialog({
    required this.workspaceContext,
    required this.service,
    required this.lesson,
    required this.enablePreview,
    this.setFullscreen,
    this.scene,
    this.start,
    this.end,
    this.candidate,
    super.key,
  });
  final BuildContext workspaceContext;
  final PreviewRenderService service;
  final StudioLesson lesson;
  final bool enablePreview;
  final Future<void> Function(bool)? setFullscreen;
  final StudioScene? scene;
  final double? start;
  final double? end;
  final FrameWeaveTimelineProject? candidate;

  @override
  State<RenderDialog> createState() => _RenderDialogState();
}

class _RenderDialogState extends State<RenderDialog> {
  final _from = TextEditingController();
  final _to = TextEditingController();
  bool _subtitles = false;
  bool _annotations = false;
  bool _busy = false;
  Timer? _poll;
  int _generation = 0;
  String? _error;
  List<PreviewRenderTask> _tasks = const [];
  double get _duration =>
      (widget.candidate ?? widget.lesson.timeline).durationSeconds;

  @override
  void initState() {
    super.initState();
    _range(widget.start ?? 0, widget.end ?? _duration);
    unawaited(_refresh());
  }

  void _range(double start, double end) {
    _from.text = start.toString();
    _to.text = end.clamp(0.0, _duration).toString();
  }

  @override
  void dispose() {
    _poll?.cancel();
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  static bool _active(PreviewRenderTask task) =>
      task.status == 'running' || task.status == 'queued';

  Future<void> _refresh() async {
    final generation = ++_generation;
    _poll?.cancel();
    try {
      final tasks = await widget.service.list(lesson: widget.lesson.slug);
      if (!mounted || generation != _generation) return;
      setState(() => _tasks = tasks);
      if (tasks.any(_active)) {
        _poll = Timer(const Duration(milliseconds: 500), _refresh);
      }
    } catch (error) {
      if (mounted && generation == _generation) {
        setState(() => _error = '$error');
      }
    }
  }

  Future<void> _run({String? cancel}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (cancel != null) {
        await widget.service.cancel(cancel);
      } else {
        final start = double.tryParse(_from.text);
        final end = double.tryParse(_to.text);
        if (start == null ||
            end == null ||
            !start.isFinite ||
            !end.isFinite ||
            start < 0 ||
            end <= start ||
            end > _duration) {
          throw FormatException('范围应满足 0 ≤ 起点 < 终点 ≤ $_duration 秒。');
        }
        final workspace = widget.workspaceContext;
        final service = widget.service;
        final label =
            '第 ${widget.lesson.number} 课${widget.candidate == null ? '' : '候选'}预览';
        final task = await service.createTask(
          widget.lesson,
          startSeconds: start,
          endSeconds: end,
          burnSubtitles: _subtitles,
          includeAnnotations: _annotations,
          timeline: widget.candidate,
        );
        if (workspace.mounted) {
          StudioNotice.show(workspace, '$label已开始渲染');
          unawaited(_notifyResult(workspace, service, task.id, label));
        }
      }
      if (mounted) await _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // Only track tasks launched here, independently of the dialog's list polling.
  static Future<void> _notifyResult(
    BuildContext workspace,
    PreviewRenderService service,
    String id,
    String label,
  ) async {
    PreviewRenderTask? task;
    try {
      do {
        // waitFor can time out with an active task on a long render.
        task = await service.waitFor(id);
      } while (workspace.mounted && task != null && _active(task));
    } catch (_) {
      task = null;
    }
    if (!workspace.mounted) return;
    final (message, error) = switch (task?.status) {
      'completed' => ('渲染完成', false),
      'cancelled' => ('渲染已取消', false),
      'failed' => ('渲染失败，请查看渲染记录', true),
      _ => ('状态未知，请查看渲染记录', true),
    };
    StudioNotice.show(workspace, '$label$message', error: error);
  }

  Future<void> _watch(String path) async {
    try {
      final root = await Directory(widget.service.rootPath)
          .resolveSymbolicLinks();
      final resolved = await File(path).resolveSymbolicLinks();
      if (!p.isWithin(p.join(root, 'video-studio', 'previews'), resolved) ||
          p.extension(resolved).toLowerCase() != '.mp4') {
        throw StateError('仅允许查看本工作区内的 MP4 预览。');
      }
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) =>
            _RenderedVideo(path: resolved, setFullscreen: widget.setFullscreen),
      );
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  Widget _task(PreviewRenderTask task) {
    final progress = task.progress;
    final pct = task.status == 'running' && progress != null && progress > 0
        ? ' (${(progress * 100).round()}%)'
        : '';
    final status = switch (task.status) {
      'running' => '渲染中$pct',
      'queued' => '排队中',
      'failed' => '失败',
      'completed' => '已完成',
      'cancelled' => '已取消',
      _ => task.status,
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(
        '$status   ${timecode(task.startSeconds ?? 0)} – ${timecode(task.endSeconds ?? _duration)}'
        '${task.burnSubtitles ? ' · 字幕' : ''}${task.includeAnnotations ? ' · 标注' : ''}',
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (task.status == 'running' && progress != null && progress > 0)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 4),
              child: LinearProgressIndicator(value: progress),
            ),
          SelectableText(
            task.error ?? task.outputPath,
            style: TextStyle(
              fontSize: 12,
              color: task.error == null ? Colors.white60 : Colors.orange,
            ),
          ),
        ],
      ),
      trailing: _active(task)
          ? TextButton(
              onPressed: _busy ? null : () => _run(cancel: task.id),
              child: const Text('取消任务'),
            )
          : task.status == 'completed' && widget.enablePreview
          ? IconButton(
              tooltip: '播放预览',
              onPressed: () => _watch(task.outputPath),
              icon: const Icon(Icons.play_circle_outline),
            )
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scene = widget.scene;
    final activeTasks = _tasks.where(_active).toList();
    final runningWithProgress = activeTasks
        .where((t) => t.status == 'running' && (t.progress ?? 0) > 0)
        .toList();
    final aggregateProgress = runningWithProgress.isEmpty
        ? null
        : runningWithProgress.map((t) => t.progress!).reduce((a, b) => a + b) /
              runningWithProgress.length;
    return AlertDialog(
      title: Text(widget.candidate == null ? '渲染本课预览' : '渲染候选 · 不改动本课'),
      content: SizedBox(
        width: 680,
        height: 430,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    key: const ValueKey('render-start'),
                    controller: _from,
                    decoration: const InputDecoration(labelText: '起点（秒）'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    key: const ValueKey('render-end'),
                    controller: _to,
                    decoration: const InputDecoration(labelText: '终点（秒）'),
                  ),
                ),
                TextButton(
                  onPressed: () => _range(0, _duration),
                  child: const Text('全课'),
                ),
                if (scene != null)
                  TextButton(
                    onPressed: () =>
                        _range(scene.startSeconds, scene.endSeconds),
                    child: const Text('当前场景'),
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    value: _subtitles,
                    onChanged: (value) => setState(() => _subtitles = value!),
                    title: const Text('烧录字幕层和外挂字幕'),
                  ),
                ),
                Expanded(
                  child: CheckboxListTile(
                    value: _annotations,
                    onChanged: (value) => setState(() => _annotations = value!),
                    title: const Text('叠加审核标注'),
                  ),
                ),
              ],
            ),
            if (_error != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 84),
                child: SingleChildScrollView(
                  child: SelectableText(
                    _error!,
                    style: const TextStyle(color: Colors.orange),
                  ),
                ),
              ),
            Row(
              children: [
                const Expanded(child: Text('本课渲染记录 · 关闭面板后任务继续')),
                IconButton(
                  tooltip: '刷新任务',
                  onPressed: _refresh,
                  icon: const Icon(Icons.refresh),
                ),
              ],
            ),
            if (activeTasks.isNotEmpty)
              LinearProgressIndicator(value: aggregateProgress),
            Expanded(
              child: ListView.separated(
                itemCount: _tasks.length,
                itemBuilder: (_, index) => _task(_tasks[index]),
                separatorBuilder: (_, _) => const Divider(),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: _busy ? null : () => _run(),
          child: const Text('开始渲染'),
        ),
      ],
    );
  }
}

class _RenderedVideo extends StatefulWidget {
  const _RenderedVideo({required this.path, required this.setFullscreen});
  final String path;
  final Future<void> Function(bool)? setFullscreen;
  @override
  State<_RenderedVideo> createState() => _RenderedVideoState();
}

class _RenderedVideoState extends State<_RenderedVideo> {
  final _player = Player();
  late final _controller = VideoController(_player);

  @override
  void initState() {
    super.initState();
    unawaited(_player.open(Media(widget.path)));
  }

  @override
  void dispose() {
    unawaited(_player.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Dialog(
    child: SizedBox(
      width: 920,
      height: 560,
      child: Column(
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: CloseButton(onPressed: () => Navigator.pop(context)),
          ),
          Expanded(
            child: Video(
              controller: _controller,
              // Let media_kit manage the video route, not the window placement.
              onEnterFullscreen: () async => widget.setFullscreen?.call(true),
              onExitFullscreen: () async => widget.setFullscreen?.call(false),
            ),
          ),
        ],
      ),
    ),
  );
}
