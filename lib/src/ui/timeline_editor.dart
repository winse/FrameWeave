import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:path/path.dart' as p;

import '../course_structure.dart';
import '../edit_commands.dart';
import '../media_probe.dart';
import '../playback_controller.dart';
import '../repository.dart';
import '../studio_identity.dart';
import '../timeline_models.dart';
import 'asset_browser.dart';
import 'command_palette.dart';
import 'common.dart';
import 'studio_notice.dart';
import 'resizable_split_view.dart';
import 'studio_layout.dart';
import 'subtitle_browser.dart';
import 'timeline_tracks.dart';

part 'editor_commands.dart';
part 'preview.dart';
part 'inspector.dart';
part 'annotation_editor.dart';
part 'media_editor.dart';
part 'layer_inspector.dart';

enum _AnnotationDragMode { move, resize }

class TimelineEditor extends StatefulWidget {
  const TimelineEditor({
    required this.lesson,
    required this.onChanged,
    this.enablePreview = true,
    this.mediaProbe,
    this.layout,
    this.previewFullscreen = false,
    this.onTogglePreviewFullscreen,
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
  final MediaProbe? mediaProbe;
  final StudioLayout? layout;
  final bool previewFullscreen;
  final VoidCallback? onTogglePreviewFullscreen;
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

class _TimelineEditorState extends TimelineCommandState {
  final _trackKey = GlobalKey<TimelineTracksState>();
  final _collapsed = <String>{};
  StudioLayout get _layout => widget.layout ?? _standaloneLayout;
  @override
  List<StudioCommand> get commands =>
      _activePointers.isEmpty ? _commands() : const [];
  FrameWeaveAnnotationRegion? _selectedAnnotation;
  String? _annotationError;
  final _annotationErrorAnchor = GlobalKey();
  bool _drawAnnotation = false;
  Rect? _draftAnnotation;
  Offset? _drawStart;
  FrameWeaveAnnotationRegion? _draggedAnnotation;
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

  FrameWeaveTimelineProject get project => widget.lesson.timeline;

  late final _probe = widget.mediaProbe ?? MediaProbe();
  final _inspectorScroll = ScrollController();
  final _standaloneLayout = StudioLayout();
  int _editVersion = 0;
  late PlaybackController _playback;
  final _activePointers = <int>{};
  final Set<String> _selectedIds = {};
  String? _selectedTrackId;
  FrameWeaveTimelineTrack? get _selectedTrack =>
      project.tracks.where((track) => track.id == _selectedTrackId).firstOrNull;
  FrameWeaveTimelineClip? get _selectedClip =>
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
    _playback.positionListenable.addListener(_positionChanged);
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
    if ((!oldWidget.suspended && widget.suspended) ||
        (!oldWidget.previewFullscreen && widget.previewFullscreen)) {
      _editVersion++;
    }
    if ((!oldWidget.previewFullscreen && widget.previewFullscreen) ||
        (!oldWidget.suspended && widget.suspended) ||
        oldWidget.lesson != widget.lesson) {
      // Drag avatars can survive a change of lesson or an offstage source.
      for (final pointer in _activePointers) {
        WidgetsBinding.instance.cancelPointer(pointer);
      }
    }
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
    _inspectorScroll.dispose();
    _standaloneLayout.dispose();
    _playback.dispose();
    super.dispose();
  }

  Future<void> _seek(double seconds) => _playback.seek(seconds);

  void _restoreSelection() {
    _editVersion++;
    _endAnnotationGesture();
    _selectedIds.clear();
    _selectedTrackId = null;
    _selectedAnnotation = project.annotations
        .where((a) => a.id == project.selectedAnnotationId)
        .firstOrNull;
    if (_selectedAnnotation != null) {
      _syncAnnotationFields(_selectedAnnotation!);
    }
  }

  void _changed(String label, FrameWeaveTimelineProject before) {
    _editVersion++;
    project.normalize();
    _selectedTrackId = _selectedTrack?.id;
    widget.lesson.recordEdit(label, before);
    widget.onChanged();
    if (mounted) setState(() {});
  }

  void _clipChange(String label, FrameWeaveTimelineProject before) {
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

  void _showInspectorTop() {
    if (_inspectorScroll.hasClients && _inspectorScroll.offset != 0) {
      _inspectorScroll.jumpTo(0);
    }
  }

  void _selectTrack(String id) {
    _showInspectorTop();
    setState(() {
      if (id != _selectedTrackId) _collapsed.remove('track');
      _selectedTrackId = id;
    });
  }

  void _selectIds(Set<String> ids) => setState(() {
    _showInspectorTop();
    if (ids.isNotEmpty && !_selectedIds.contains(ids.last)) {
      _collapsed.remove('clip');
    }
    _selectedIds
      ..clear()
      ..addAll(ids);
    if (ids.isNotEmpty) {
      final active = project.clips.where((c) => c.id == ids.last).firstOrNull;
      if (active != null) _selectedTrackId = project.trackFor(active).id;
    }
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

  Future<void> _searchSubtitles() async {
    await _playback.pause();
    if (!mounted || widget.previewFullscreen) return;
    final target = await showDialog<double>(
      context: context,
      builder: (_) =>
          SubtitleBrowser(lesson: widget.lesson, position: _playhead),
    );
    if (mounted && target != null) await _seek(target);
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
      key: _trackKey,
      onDropAsset: (asset, track, seconds) =>
          _addAsset(asset, dropTrack: track, dropTime: seconds),
      lesson: widget.lesson,
      lessons: lessons,
      lessonIndex: index,
      offsets: offsets,
      duration: duration,
      scene: widget.selectedScene,
      playback: _playback,
      selectedIds: _selectedIds,
      selectedTrackId: _selectedTrack?.id,
      onSelectTrack: _selectTrack,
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
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (_, event) {
        if (event is KeyUpEvent ||
            StudioCommand.editingText ||
            ModalRoute.isCurrentOf(context) == false) {
          return KeyEventResult.ignored;
        }
        return StudioCommand.handle(event, commands);
      },
      child: Listener(
        onPointerDown: (event) => _activePointers.add(event.pointer),
        onPointerUp: (event) => _activePointers.remove(event.pointer),
        onPointerCancel: (event) => _activePointers.remove(event.pointer),
        child: _editor(),
      ),
    );
  }

  Widget _editor() {
    final layout = _layout;
    return ResizableSplitView(
      layout: layout,
      pane: StudioPane.tracks,
      axis: Axis.vertical,
      fullscreen: widget.previewFullscreen,
      defaultSize: (height) => (height / 2).clamp(200.0, 292.0),
      minSize: 200,
      minMainSize: 140,
      // Tracks request the nearest Focus on tap, not Visibility's ExcludeFocus.
      side: Focus(skipTraversal: true, child: _tracks()),
      main: ResizableSplitView(
        layout: layout,
        pane: StudioPane.inspector,
        fullscreen: widget.previewFullscreen,
        defaultSize: (width) => (width - 500).clamp(220.0, 320.0),
        minSize: 220,
        maxSize: 600,
        minMainSize: 380,
        // EditableText gets first refusal on Delete and Ctrl+Z.
        side: DefaultTextEditingShortcuts(child: _inspectorPanel()),
        main: LayoutBuilder(
          builder: (_, bounds) {
            final compact = bounds.maxHeight < 270 || bounds.maxWidth < 500;
            return ListenableBuilder(
              listenable: _playback,
              builder: (_, _) => _previewPanel(compact: compact),
            );
          },
        ),
      ),
    );
  }
}
