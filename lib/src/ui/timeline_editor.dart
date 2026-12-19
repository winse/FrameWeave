import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../course_structure.dart';
import '../edit_commands.dart';
import '../media_probe.dart';
import '../playback_controller.dart';
import '../repository.dart';
import '../timeline_models.dart';
import 'common.dart';
import 'subtitle_browser.dart';
import 'timeline_tracks.dart';

part 'preview.dart';
part 'inspector.dart';
part 'annotation_editor.dart';

enum _AnnotationDragMode { move, resize }

class TimelineEditor extends StatefulWidget {
  const TimelineEditor({
    required this.lesson,
    required this.onChanged,
    this.enablePreview = true,
    this.playhead = 0,
    this.selectedScene,
    this.onPlayheadChanged,
    this.courseLessons = const [],
    this.courseOffsets = const [],
    this.selectedLessonIndex = 0,
    this.courseDurationSeconds,
    this.onCourseSceneSelected,
    this.onLessonTimeSelected,
    this.onEnded,
    this.autoPlay = false,
    this.suspended = false,
    this.seekRevision = 0,
    this.onRender,
    super.key,
  });

  final StudioLesson lesson;
  final VoidCallback onChanged;
  final bool enablePreview;
  final double playhead;
  final StudioScene? selectedScene;
  final ValueChanged<double>? onPlayheadChanged;
  final List<StudioLesson> courseLessons;
  final List<double> courseOffsets;
  final int selectedLessonIndex;
  final double? courseDurationSeconds;
  final void Function(int lessonIndex, String sceneId)? onCourseSceneSelected;

  final void Function(int, double)? onLessonTimeSelected;
  final VoidCallback? onEnded;
  final bool autoPlay;
  final bool suspended;
  final int seekRevision;
  final void Function(double start, double end)? onRender;

  @override
  State<TimelineEditor> createState() => _TimelineEditorState();
}

class _TimelineEditorState extends State<TimelineEditor> {
  BootcampAnnotationRegion? _selectedAnnotation;
  String? _annotationError;
  bool _drawAnnotation = false;
  Rect? _draftAnnotation;
  Offset? _drawStart;
  BootcampAnnotationRegion? _draggedAnnotation;
  _AnnotationDragMode? _annotationDragMode;
  Offset? _annotationGestureStartGlobal;
  int? _annotationPointer;
  final _labelController = TextEditingController();
  final _noteController = TextEditingController();
  final _startController = TextEditingController();
  final _endController = TextEditingController();
  final _xController = TextEditingController();
  final _yController = TextEditingController();
  final _widthController = TextEditingController();
  final _heightController = TextEditingController();
  final _instructionController = TextEditingController();

  BootcampTimelineProject get project => widget.lesson.timeline;

  final _probe = MediaProbe();
  late PlaybackController _playback;
  final Set<String> _selectedIds = {};
  BootcampTimelineClip? get _selectedClip =>
      project.clips.where((c) => _selectedIds.contains(c.id)).firstOrNull;
  double get _playhead => _playback.position;
  double _lastPosition = -1;
  void _redraw(VoidCallback fn) => setState(fn);

  @override
  void initState() {
    super.initState();
    _restoreSelection();
    _startControllerPlayback();
  }

  void _startControllerPlayback() {
    _playback = PlaybackController(
      project: () => project,
      enablePreview: widget.enablePreview,
      initialPosition: widget.playhead,
      onEnded: widget.onEnded,
    );
    _lastPosition = _playback.position;
    _playback.addListener(_positionChanged);
    final controller = _playback;
    unawaited(
      controller.initialize().then((_) {
        if (mounted &&
            controller == _playback &&
            widget.autoPlay &&
            !widget.suspended &&
            !controller.playing) {
          unawaited(controller.toggle());
        }
      }),
    );
  }

  void _positionChanged() {
    if (!mounted || _playhead == _lastPosition) return;
    _lastPosition = _playhead;
    widget.onPlayheadChanged?.call(_playhead);
  }

  @override
  void didUpdateWidget(covariant TimelineEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.lesson != widget.lesson ||
        oldWidget.enablePreview != widget.enablePreview) {
      _playback.dispose();
      _drawAnnotation = false;
      _draftAnnotation = null;
      _drawStart = null;
      _restoreSelection();
      _startControllerPlayback();
      return;
    }
    final controller = _playback;
    if (!oldWidget.suspended && widget.suspended) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controller == _playback && widget.suspended) {
          unawaited(controller.pause());
        }
      });
    }
    if ((oldWidget.seekRevision != widget.seekRevision ||
            (oldWidget.playhead - widget.playhead).abs() > 0.0001) &&
        (widget.playhead - _playhead).abs() > 0.0001) {
      final target = widget.playhead;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controller == _playback && widget.playhead == target) {
          if (controller.looping) controller.setLoop(null, null);
          unawaited(_seek(target));
        }
      });
    }
  }

  @override
  void dispose() {
    for (final controller in [
      _labelController,
      _noteController,
      _startController,
      _endController,
      _xController,
      _yController,
      _widthController,
      _heightController,
      _instructionController,
    ]) {
      controller.dispose();
    }
    _playback.dispose();
    super.dispose();
  }

  Future<void> _seek(double seconds) => _playback.seek(seconds);

  void _restoreSelection() {
    _endAnnotationGesture();
    _selectedIds.clear();
    _selectedAnnotation = project.annotations
        .where((a) => a.id == project.selectedAnnotationId)
        .firstOrNull;
    if (_selectedAnnotation != null) {
      _syncAnnotationFields(_selectedAnnotation!);
    }
  }

  void _changed(String label, BootcampTimelineProject before) {
    project.normalize();
    widget.lesson.recordEdit(label, before);
    widget.onChanged();
    if (mounted) setState(() {});
  }

  void _clipChange(String label, BootcampTimelineProject before) {
    _changed(label, before);
    unawaited(_playback.refresh());
  }

  void _undo({bool redo = false}) {
    if (!widget.lesson.restoreEdit(redo: redo)) return;
    _restoreSelection();
    widget.onChanged();
    setState(() {});
    unawaited(_playback.refresh());
  }

  void _selectIds(Set<String> ids) => setState(() {
    _selectedIds
      ..clear()
      ..addAll(ids);
    _selectedAnnotation = null;
  });

  void _removeClip() {
    final selected = project.clips
        .where((c) => _selectedIds.contains(c.id) && !c.locked)
        .toList();
    if (selected.isEmpty) return;
    final before = project.copy();
    project.clips.removeWhere(selected.contains);
    _selectedIds.clear();
    _clipChange('删除片段', before);
  }

  Future<void> _addAsset(BootcampTimelineAsset asset) async {
    final current = widget.lesson;
    final isMedia =
        asset.kind == BootcampTimelineAssetKind.video ||
        asset.kind == BootcampTimelineAssetKind.audio;
    final source = isMedia ? await _probe.inspect(asset.path) : null;
    if (!mounted ||
        current != widget.lesson ||
        widget.suspended ||
        current.readOnly) {
      return;
    }
    final length = source != null && source.durationSeconds > 0
        ? source.durationSeconds
        : null;
    final before = project.copy();
    if (!current.hasDuration && length != null) {
      project.durationSeconds = length;
      if (source != null && source.width > 0 && source.height > 0) {
        project.canvasWidth = source.width;
        project.canvasHeight = source.height;
        if (source.fps > 0) project.fps = source.fps;
      }
    }
    final duration = math.min(
      project.durationSeconds,
      length ?? (asset.kind == BootcampTimelineAssetKind.text ? 5.0 : 8.0),
    );
    final start = _playhead
        .clamp(0, math.max(0, project.durationSeconds - duration))
        .toDouble();
    final clip = BootcampTimelineClip(
      id: 'clip-${DateTime.now().microsecondsSinceEpoch}',
      assetId: asset.id,
      label: asset.label,
      path: asset.path,
      kind: asset.kind,
      startSeconds: start,
      durationSeconds: duration,
      sourceDurationSeconds: length,
      sourceOutSeconds: length == null ? null : duration,
      text: asset.kind == BootcampTimelineAssetKind.text ? asset.label : null,
      zIndex: isMedia ? 0 : 1,
    );
    TimelineEdits.addClip(project, clip);
    _selectIds({clip.id});
    _clipChange('添加素材', before);
  }

  Future<void> _searchSubtitles() async {
    await _playback.pause();
    if (!mounted) return;
    final target = await showDialog<double>(
      context: context,
      builder: (_) =>
          SubtitleBrowser(lesson: widget.lesson, position: _playhead),
    );
    if (mounted && target != null) await _seek(target);
  }

  void _shortcut(VoidCallback action) {
    if (FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<EditableText>() ==
        null) {
      action();
    }
  }

  Widget _tracks() {
    var lessons = widget.courseLessons;
    var index = widget.selectedLessonIndex;
    if (index < 0 ||
        index >= lessons.length ||
        lessons[index] != widget.lesson) {
      index = lessons.indexOf(widget.lesson);
      if (index < 0) {
        lessons = [widget.lesson];
        index = 0;
      }
    }
    var offsets = widget.courseOffsets;
    var duration = widget.courseDurationSeconds ?? 0.0;
    if (offsets.length != lessons.length ||
        offsets.any((offset) => !offset.isFinite || offset < 0) ||
        !duration.isFinite ||
        duration <= 0) {
      // Standalone editors may only supply lessons. Derive a consistent pair,
      // excluding the editing space reserved for lessons of unknown duration.
      offsets = [];
      duration = 0;
      for (final lesson in lessons) {
        offsets.add(duration);
        duration += lesson.courseDuration;
      }
    }
    return TimelineTracks(
      lesson: widget.lesson,
      lessons: lessons,
      lessonIndex: index,
      offsets: offsets,
      duration: duration,
      scene: widget.selectedScene,
      playback: _playback,
      selectedIds: _selectedIds,
      onSelect: _selectIds,
      onEdit: _clipChange,
      onLessonTimeSelected: widget.onLessonTimeSelected,
      onScene: widget.onCourseSceneSelected,
      onRemove: _removeClip,
      onUndo: () => _undo(),
      onRedo: () => _undo(redo: true),
      onRender: widget.onRender,
    );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.keyZ, control: true): () =>
          _shortcut(() => _undo()),
      const SingleActivator(LogicalKeyboardKey.keyY, control: true): () =>
          _shortcut(() => _undo(redo: true)),
      const SingleActivator(
        LogicalKeyboardKey.keyZ,
        control: true,
        shift: true,
      ): () =>
          _shortcut(() => _undo(redo: true)),
      const SingleActivator(LogicalKeyboardKey.keyF, control: true):
          _searchSubtitles,
      const SingleActivator(LogicalKeyboardKey.delete): () =>
          _shortcut(_removeClip),
    },
    child: Focus(
      autofocus: true,
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: ListenableBuilder(
                    listenable: _playback,
                    builder: (_, _) => _previewPanel(),
                  ),
                ),
                SizedBox(
                  width: 320,
                  // EditableText gets first refusal on Delete and Ctrl+Z.
                  child: DefaultTextEditingShortcuts(child: _inspectorPanel()),
                ),
              ],
            ),
          ),
          SizedBox(height: 292, child: _tracks()),
        ],
      ),
    ),
  );
}
