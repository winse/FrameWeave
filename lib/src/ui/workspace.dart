import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:bitsdojo_window/bitsdojo_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../change_summary.dart';
import '../course_structure.dart';
import '../edit_plans.dart';
import '../render_tasks.dart';
import '../repository.dart';
import '../studio_identity.dart';
import '../timeline_models.dart';
import 'command_palette.dart';
import 'common.dart';
import 'studio_notice.dart';
import 'render_dialog.dart';
import 'resizable_split_view.dart';
import 'studio_layout.dart';
import 'timeline_editor.dart';
import 'workspace_dialogs.dart';

part 'navigation.dart';
part 'workspace_commands.dart';

enum StudioView { modules, timeline }

class StudioShell extends StatefulWidget {
  const StudioShell({
    this.repository,
    this.enablePreview = true,
    this.windowControls = true,
    this.setFullscreen,
    this.layoutFile,
    super.key,
  });
  final File? layoutFile;
  final StudioRepository? repository;
  final bool enablePreview;
  final bool windowControls;
  final Future<void> Function(bool)? setFullscreen;

  @override
  State<StudioShell> createState() => _StudioShellState();
}

class _StudioShellState extends State<StudioShell> {
  late final _repository =
      widget.repository ?? StudioRepository(StudioRepository.resolveRoot());
  late final _layout = StudioLayout(widget.layoutFile);
  late final _reviews = ReviewQueue(_repository);
  late final _renders = PreviewRenderService(
    _repository.rootPath,
    probe: _repository.probe,
  );
  late final AppLifecycleListener _lifecycle;
  final _timers = <StudioLesson, Timer>{};
  final _offered = <StudioLesson>{};
  List<StudioLesson> _lessons = const [];
  StudioView _view = StudioView.timeline;
  int _index = 0;
  var _editorKey = GlobalKey<TimelineCommandState>();
  int _seekRevision = 0;
  double _time = 0;
  StudioScene? _scene;
  String? _notice;
  String? _error;
  bool _busy = false;
  bool _allowExit = false;
  bool _continuous = true;
  bool _autoPlay = false;
  bool _workspaceFullscreen = false;
  bool _previewFullscreen = false;
  bool _switchingFullscreen = false;
  bool get _fullscreen => _workspaceFullscreen || _previewFullscreen;
  StudioLesson? get _current => _lessons.isEmpty ? null : _lessons[_index];

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onExitRequested: _requestExit);
    unawaited(_load());
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _layout.dispose();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    super.dispose();
  }

  Future<bool> _requestFullscreen(bool fullscreen) async {
    final request = widget.setFullscreen;
    if (request == null) return false;
    try {
      await request(fullscreen);
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('切换全屏失败：$error')));
      }
      return false;
    }
  }

  // A preview opened from a fullscreen workspace only changes the layout.
  // Keep the original Windows placement until the outer mode exits.
  Future<void> _changeMode({
    required bool workspace,
    bool preview = false,
  }) async {
    if (_switchingFullscreen) return;
    _switchingFullscreen = true;
    try {
      final fullscreen = workspace || preview;
      if (fullscreen != _fullscreen && !await _requestFullscreen(fullscreen)) {
        return;
      }
      if (!mounted) return;
      setState(() {
        _workspaceFullscreen = workspace;
        _previewFullscreen = preview;
      });
    } finally {
      _switchingFullscreen = false;
    }
  }

  void _toggleFullscreen() {
    if (_previewFullscreen) {
      _togglePreview();
    } else {
      _changeMode(workspace: !_workspaceFullscreen);
    }
  }

  void _togglePreview() => _changeMode(
    workspace: _workspaceFullscreen,
    preview: !_previewFullscreen,
  );

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final lessons = await _repository.loadLessons();
      if (!mounted) return;
      if (lessons.isEmpty) throw StateError('manifest.json 没有可用课程。');
      setState(() {
        _lessons = lessons;
        _scene = lessons.first.sceneAt(0);
      });
      unawaited(_offerDrafts(lessons.first));
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    }
  }

  void _select(
    int index,
    double time, {
    bool play = false,
    bool timeline = true,
  }) {
    if (_busy) return;
    final lesson = _lessons[index];
    setState(() {
      if (timeline) _view = StudioView.timeline;
      _index = index;
      _autoPlay = play;
      _time = time.clamp(0.0, lesson.timeline.durationSeconds);
      _scene = lesson.sceneAt(_time);
      _seekRevision++;
      _notice = null;
    });
    unawaited(_offerDrafts(lesson));
  }

  void _selectScene(int index, String id) {
    final scene = _lessons[index].sceneById(id);
    if (scene != null) _select(index, scene.startSeconds);
  }

  void _position(StudioLesson lesson, double seconds) {
    if (!mounted || lesson != _current) return;
    _time = seconds;
    // The preview and cursor listen directly to the controller. Only a scene
    // boundary needs to invalidate the workspace navigation and inspector.
    if (_scene?.contains(seconds) == true) return;
    final scene = lesson.sceneAt(seconds);
    if (scene != _scene) setState(() => _scene = scene);
  }

  Future<void> _next(StudioLesson previous) async {
    if (!_continuous || _busy || previous != _current) return;
    final revision = _seekRevision;
    for (var i = _index + 1; i < _lessons.length; i++) {
      final next = _lessons[i];
      if (next.readOnly || !next.hasDuration) continue;
      for (final clip in next.timeline.visibleClips) {
        final playable =
            clip.kind == FrameWeaveTimelineAssetKind.video ||
            (clip.kind == FrameWeaveTimelineAssetKind.audio &&
                next.timeline.audioGainFor(clip) > 0);
        if (!playable || clip.path.isEmpty || !await File(clip.path).exists()) {
          continue;
        }
        if (mounted &&
            revision == _seekRevision &&
            _current == previous &&
            _continuous &&
            _view == StudioView.timeline &&
            _time >= previous.timeline.durationSeconds) {
          _select(i, 0, play: true);
        }
        return;
      }
    }
  }

  void _changed(StudioLesson lesson) {
    _scheduleDraft(lesson);
    if (mounted) setState(() => _notice = null);
  }

  void _scheduleDraft(StudioLesson lesson) {
    _timers.remove(lesson)?.cancel();
    _timers[lesson] = Timer(const Duration(milliseconds: 650), () async {
      _timers.remove(lesson);
      try {
        if (lesson.dirty) {
          await _repository.saveDraft(lesson);
        } else {
          await _repository.discardDraft(lesson);
        }
      } catch (error) {
        if (mounted) {
          setState(() => _notice = '第 ${lesson.number} 课自动草稿失败：$error');
        }
      }
    });
  }

  Future<void> _perform(Future<void> Function(StudioLesson) action) async {
    final lesson = _current;
    if (lesson == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action(lesson);
    } catch (error) {
      if (mounted) await showWorkspaceError(context, error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _resetEditor(StudioLesson lesson, String notice) {
    if (!mounted || lesson != _current) return;
    setState(() {
      _time = _time.clamp(0.0, lesson.timeline.durationSeconds);
      _scene = lesson.sceneAt(_time);
      _autoPlay = false;
      _editorKey = GlobalKey<TimelineCommandState>();
      _notice = notice;
    });
  }

  Future<void> _clearDraft(StudioLesson lesson) async {
    _timers.remove(lesson)?.cancel();
    try {
      await _repository.discardDraft(lesson);
    } catch (error) {
      // A cleanup failure is not a failed metadata commit.
      if (mounted) setState(() => _notice = '自动草稿未能清理：$error');
    }
  }

  Future<bool> _save(StudioLesson lesson) async {
    if (!lesson.dirty) return true;
    try {
      await _repository.saveLesson(lesson);
    } on RevisionConflict {
      await _conflict(lesson);
      return false;
    }
    if (lesson.dirty) {
      _scheduleDraft(lesson);
      return false;
    }
    if (mounted) {
      setState(() => _notice = '第 ${lesson.number} 课已保存 · v${lesson.revision}');
      StudioNotice.show(context, '时间线已保存 · v${lesson.revision}');
    }
    await _clearDraft(lesson);
    return true;
  }

  Future<void> _conflict(StudioLesson lesson) async {
    await _repository.saveDraft(lesson);
    final file = File(lesson.metadataPath);
    if (!await file.exists()) throw StateError('正式文件被外部删除。本地编辑已保留为草稿，未重新创建文件。');
    final disk = await _repository.versionTimeline(lesson, file);
    if (!mounted) return;
    final choice = await compareChanges(
      context,
      title: '保存冲突 · ${lesson.title}',
      explanation: '磁盘内容已改变。下方比较磁盘版本 → 当前本地编辑；未覆盖正式文件。',
      summary: TimelineChangeSummary.compare(
        disk.toJson(),
        lesson.timeline.toJson(),
      ),
      close: '保留本地草稿',
      reject: '放弃本地并重载',
    );
    if (choice == DiffChoice.reject) await _reloadFromDisk(lesson);
  }

  Future<void> _reload(StudioLesson lesson) async {
    if (lesson.dirty) {
      final choice = await askUnsaved(context, [lesson], exiting: false);
      if (choice == null) return;
      if (choice == UnsavedChoice.save && !await _save(lesson)) return;
    }
    await _reloadFromDisk(lesson);
  }

  Future<void> _reloadFromDisk(StudioLesson lesson) async {
    await _repository.reloadLesson(lesson);
    _resetEditor(lesson, '已从磁盘重新加载');
    await _clearDraft(lesson);
  }

  Future<AppExitResponse> _requestExit() async {
    if (_allowExit) return AppExitResponse.exit;
    if (_busy) return AppExitResponse.cancel;
    setState(() => _busy = true);
    try {
      final dirty = _lessons.where((l) => l.dirty).toList();
      final renders = _renders.activeLocalIds;
      if (renders.isNotEmpty) {
        final stop = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('本窗口还有 ${renders.length} 个渲染任务'),
            content: const Text('退出将取消这些任务，不影响其他窗口或 MCP 的任务。'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('继续渲染'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('退出时取消任务'),
              ),
            ],
          ),
        );
        if (!mounted || stop != true) return AppExitResponse.cancel;
      }
      final choice = dirty.isEmpty
          ? null
          : await askUnsaved(context, dirty, exiting: true);
      if (dirty.isNotEmpty && choice == null) return AppExitResponse.cancel;
      if (choice == UnsavedChoice.save) {
        for (final lesson in dirty) {
          if (!await _save(lesson)) return AppExitResponse.cancel;
        }
      }
      for (final id in renders) {
        await _renders.cancel(id);
      }
      if (choice == UnsavedChoice.discard) {
        for (final lesson in dirty) {
          await _clearDraft(lesson);
        }
      }
      await _layout.saved;
      _allowExit = true;
      return AppExitResponse.exit;
    } catch (error) {
      if (mounted) await showWorkspaceError(context, error);
      return AppExitResponse.cancel;
    } finally {
      if (mounted && !_allowExit) setState(() => _busy = false);
    }
  }

  Future<void> _offerDrafts(StudioLesson lesson) async {
    if (lesson.readOnly || lesson.dirty || _offered.contains(lesson)) return;
    try {
      final drafts = await _repository.drafts(lesson);
      if (!mounted ||
          lesson != _current ||
          _busy ||
          lesson.dirty ||
          !_offered.add(lesson)) {
        return;
      }
      final matches = drafts
          .where((draft) => draft.baseRevision == lesson.baseRevision)
          .toList();
      if (matches.isNotEmpty) {
        await _perform((l) => _snapshots(l, recovery: matches));
      } else if (lesson.draftReadErrors.isNotEmpty) {
        setState(() => _notice = '有草稿无法读取，详情见草稿与历史版本');
      } else if (drafts.isNotEmpty) {
        setState(() => _notice = '发现过期草稿，可在历史版本中比较');
      }
    } catch (error) {
      if (mounted) setState(() => _notice = '草稿读取失败：$error');
    }
  }

  Future<void> _snapshots(
    StudioLesson lesson, {
    List<StudioDraft>? recovery,
  }) async {
    final drafts = recovery ?? await _repository.drafts(lesson);
    final versions = recovery == null
        ? await _repository.versions(lesson)
        : <File>[];
    if (!mounted) return;
    final choice = await chooseSnapshot(
      context,
      lesson,
      drafts,
      versions,
      recovering: recovery != null,
    );
    if (!mounted || choice == null) return;
    final draft = choice is StudioDraft ? choice : null;
    final candidate =
        draft?.timeline ??
        await _repository.versionTimeline(lesson, choice as File);
    final stale = draft != null && draft.baseRevision != lesson.baseRevision;
    if (!mounted) return;
    final result = await compareChanges(
      context,
      title: draft == null ? '查看历史版本' : '查看自动草稿',
      explanation: stale
          ? '草稿基线不匹配，仅供比较。'
          : lesson.dirty
          ? '请先保存或明确放弃本地修改。'
          : '恢复后仍需手动保存；可撤销。',
      summary: TimelineChangeSummary.compare(
        lesson.timeline.toJson(),
        candidate.toJson(),
      ),
      accept: stale || lesson.dirty ? null : '恢复为草稿',
      reject: draft == null || lesson.dirty ? null : '放弃此草稿',
    );
    if (result == DiffChoice.reject && draft != null) {
      await _repository.discardDraft(lesson, draft);
    } else if (result == DiffChoice.accept) {
      final actual = await _repository.store.revision(
        File(lesson.metadataPath),
      );
      if (actual != lesson.baseRevision) {
        throw RevisionConflict(lesson.baseRevision, actual);
      }
      if (draft != null) {
        _repository.recoverDraft(lesson, draft);
      } else {
        lesson.replaceTimeline(candidate, '恢复历史版本');
      }
      _resetEditor(lesson, '已恢复为草稿，尚未保存');
      await _repository.saveDraft(lesson);
    }
  }

  Future<void> _review(StudioLesson lesson) async {
    final entries = await _reviews.entries(lesson);
    if (!mounted) return;
    final entry = await chooseReview(
      context,
      entries,
      readErrors: lesson.reviewReadErrors,
    );
    if (!mounted || entry == null) return;
    final plan = entry.plan;
    final pending = entry.status == 'pending';
    final choice = await compareChanges(
      context,
      title: '审核 · ${plan.operationId}',
      explanation: lesson.dirty
          ? '当前有未保存的修改，不能用计划覆盖。'
          : pending
          ? '采用后仅修改本地草稿，可继续编辑或撤销。'
          : '该计划已处理或基线已改变，仅供查看。',
      summary: plan.diff(lesson),
      accept: pending && !lesson.dirty ? '采用为草稿' : null,
      reject: pending ? '拒绝计划' : null,
      preview: () => _render(lesson, candidate: plan.candidate),
    );
    if (choice == null) return;
    final accept = choice == DiffChoice.accept;
    await _reviews.decide(lesson, plan, accept: accept);
    if (accept) {
      _resetEditor(lesson, '已采用为草稿，尚未保存');
      await _repository.saveDraft(lesson);
    } else if (mounted) {
      setState(() => _notice = '已拒绝计划');
    }
  }

  Future<void> _render(
    StudioLesson lesson, {
    double? start,
    double? end,
    FrameWeaveTimelineProject? candidate,
  }) => showDialog<void>(
    context: context,
    builder: (_) => RenderDialog(
      workspaceContext: context,
      lesson: lesson,
      service: _renders,
      enablePreview: widget.enablePreview,
      setFullscreen: _fullscreen ? null : _requestFullscreen,
      scene: _scene,
      start: start,
      end: end,
      candidate: candidate,
    ),
  );

  Widget _body(StudioLesson lesson) {
    if (lesson.readOnly) {
      return _ErrorPanel(
        error:
            '课程只读 · ${lesson.readError}\n${lesson.metadataPath}\n请保留原件，在独立副本中恢复。',
        onRetry: () => _perform(_reload),
      );
    }
    if (_view == StudioView.modules) return _ModulesView(lesson: lesson);
    var duration = 0.0;
    final offsets = <double>[];
    for (final item in _lessons) {
      offsets.add(duration);
      duration += item.courseDuration;
    }
    return TimelineEditor(
      key: _editorKey,
      lesson: lesson,
      enablePreview: widget.enablePreview,
      mediaProbe: _repository.probe,
      layout: _layout,
      previewFullscreen: _previewFullscreen,
      onTogglePreviewFullscreen: widget.setFullscreen == null
          ? null
          : _togglePreview,
      autoPlay: _autoPlay,
      suspended: _busy,
      onChanged: () => _changed(lesson),
      playhead: _time,
      seekRevision: _seekRevision,
      selectedScene: _scene,
      onPlayheadChanged: (time) => _position(lesson, time),
      courseLessons: _lessons,
      courseOffsets: offsets,
      courseDurationSeconds: duration,
      selectedLessonIndex: _index,
      onCourseSceneSelected: _selectScene,
      onLessonTimeSelected: _select,
      onEnded: () => _next(lesson),
      onRender: (start, end) =>
          _perform((l) => _render(l, start: start, end: end)),
    );
  }

  Widget _fullscreenButton() => IconButton(
    key: const ValueKey('workspace-fullscreen'),
    tooltip: _fullscreen ? '退出全屏 (Esc)' : '全屏 (F11)',
    onPressed: _toggleFullscreen,
    icon: Icon(_fullscreen ? Icons.fullscreen_exit : Icons.fullscreen),
  );

  Widget _title(StudioLesson? lesson) {
    if (_fullscreen) {
      // There is no perspective bar during startup or after a load error.
      if (lesson == null || _error != null) {
        return Align(
          alignment: Alignment.centerRight,
          child: _fullscreenButton(),
        );
      }
      return const SizedBox.shrink();
    }
    final dirty = lesson?.dirty ?? false;
    final title = Row(
      children: [
        const SizedBox(width: 16),
        const StudioLogoMark(size: 20),
        const SizedBox(width: 9),
        const Flexible(
          child: Text(
            StudioIdentity.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        const SizedBox(width: 12),
        if (lesson != null)
          Text(
            'v${lesson.revision} · ${lesson.readOnly
                ? '只读'
                : dirty
                ? '未保存修改'
                : '已同步'}',
            style: TextStyle(
              color: dirty ? const Color(0xffffc76f) : Colors.white54,
              fontSize: 12,
            ),
          ),
      ],
    );
    final colors = WindowButtonColors(
      iconNormal: Colors.white70,
      iconMouseOver: Colors.white,
      iconMouseDown: Colors.white,
      mouseOver: const Color(0xff2b3648),
      mouseDown: const Color(0xff35445a),
    );
    return SizedBox(
      height: 42,
      child: Row(
        children: [
          Expanded(
            child: widget.windowControls ? MoveWindow(child: title) : title,
          ),
          _actions(lesson),
          if (widget.windowControls) ...[
            MinimizeWindowButton(colors: colors),
            Builder(
              builder: (context) {
                // Also refresh after a title double-click or a Windows shortcut.
                MediaQuery.sizeOf(context);
                final maximized = appWindow.isMaximized;
                return Tooltip(
                  message: maximized ? '还原' : '最大化',
                  child: maximized
                      ? RestoreWindowButton(colors: colors)
                      : MaximizeWindowButton(colors: colors),
                );
              },
            ),
            CloseWindowButton(
              onPressed: () async {
                if (await _requestExit() == AppExitResponse.exit) {
                  appWindow.close();
                }
              },
              colors: WindowButtonColors(
                iconNormal: Colors.white70,
                iconMouseOver: Colors.white,
                iconMouseDown: Colors.white,
                mouseOver: const Color(0xffc74646),
                mouseDown: const Color(0xff9d3434),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _actions(StudioLesson? lesson) {
    final enabled = !_busy && lesson != null && !lesson.readOnly;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (lesson != null)
          IconButton(
            key: const ValueKey('workspace-commands'),
            tooltip: '命令面板 (Ctrl+K)',
            onPressed: _busy ? null : _openCommands,
            icon: const Icon(Icons.keyboard_command_key, size: 18),
          ),
        if (lesson != null)
          StudioLayoutMenu(
            layout: _layout,
            editing: _view == StudioView.timeline && !lesson.readOnly,
          ),
        IconButton(
          tooltip: _continuous ? '关闭跨课连播' : '开启跨课连播',
          color: _continuous ? const Color(0xffaebdff) : null,
          onPressed: enabled
              ? () => setState(() => _continuous = !_continuous)
              : null,
          icon: const Icon(Icons.playlist_play, size: 20),
        ),
        IconButton(
          tooltip: '审核 MCP 计划',
          onPressed: enabled ? () => _perform(_review) : null,
          icon: const Icon(Icons.rate_review_outlined, size: 18),
        ),
        IconButton(
          tooltip: '渲染预览与任务',
          onPressed: enabled ? () => _perform(_render) : null,
          icon: const Icon(Icons.movie_creation_outlined, size: 18),
        ),
        IconButton(
          tooltip: '草稿与历史版本',
          onPressed: enabled ? () => _perform(_snapshots) : null,
          icon: const Icon(Icons.history, size: 19),
        ),
        IconButton(
          tooltip: '重新加载时间线',
          onPressed: lesson != null && !_busy ? () => _perform(_reload) : null,
          icon: const Icon(Icons.refresh_rounded, size: 18),
        ),
        IconButton(
          tooltip: '保存时间线',
          onPressed: enabled && lesson.dirty ? () => _perform(_save) : null,
          icon: const Icon(Icons.save_outlined, size: 18),
        ),
        if (widget.setFullscreen != null) _fullscreenButton(),
      ],
    );
  }

  Widget _workspace(StudioLesson lesson) => AbsorbPointer(
    absorbing: _busy,
    child: ExcludeFocus(
      excluding: _busy,
      child: ResizableSplitView(
        layout: _layout,
        pane: StudioPane.courses,
        leading: true,
        fullscreen: _previewFullscreen,
        defaultSize: (width) => (width - 820).clamp(160.0, 280.0),
        minSize: 160,
        maxSize: 520,
        minMainSize: 600,
        side: _LessonRail(
          lessons: _lessons,
          selected: _index,
          selectedSceneId: _scene?.id,
          onSelected: (i) => _select(i, 0, timeline: false),
          onSceneSelected: _selectScene,
        ),
        main: Column(
          children: [
            Visibility(
              visible: !_previewFullscreen,
              child: _PerspectiveBar(
                lesson: lesson,
                view: _view,
                notice: _notice,
                actions: _workspaceFullscreen
                    ? IconButtonTheme(
                        data: IconButtonThemeData(
                          style: IconButton.styleFrom(
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            minimumSize: const Size.square(30),
                            fixedSize: const Size.square(30),
                            padding: EdgeInsets.zero,
                          ),
                        ),
                        child: _actions(lesson),
                      )
                    : null,
                onViewChanged: (view) => setState(() {
                  _view = view;
                  _autoPlay = false;
                }),
              ),
            ),
            Expanded(child: _body(lesson)),
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final lesson = _current;
    return FocusScope(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent || ModalRoute.isCurrentOf(context) == false) {
          return KeyEventResult.ignored;
        }
        final result = StudioCommand.handle(event, _workspaceCommands());
        if (result == KeyEventResult.handled ||
            _busy ||
            StudioCommand.editingText ||
            FocusManager.instance.primaryFocus?.context
                    ?.findAncestorWidgetOfExactType<TimelineEditor>() !=
                null) {
          return result;
        }
        return StudioCommand.handle(
          event,
          _editorKey.currentState?.commands ?? const [],
        );
      },
      child: Scaffold(
        body: Column(
          children: [
            _title(lesson),
            if (_error != null)
              Expanded(
                child: _ErrorPanel(error: _error!, onRetry: _load),
              )
            else if (lesson == null)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else
              Expanded(child: _workspace(lesson)),
          ],
        ),
      ),
    );
  }
}
