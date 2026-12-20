import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../clip_drag.dart';
import '../course_structure.dart';
import '../edit_commands.dart';
import '../playback_controller.dart';
import '../repository.dart';
import '../timeline_models.dart';
import 'common.dart';

part 'track_controls.dart';
part 'track_surface.dart';

class TimelineTracks extends StatefulWidget {
  const TimelineTracks({
    required this.lesson,
    required this.lessons,
    required this.lessonIndex,
    required this.offsets,
    required this.duration,
    required this.scene,
    required this.playback,
    required this.selectedIds,
    required this.onSelect,
    required this.onSelectTrack,
    this.selectedTrackId,
    required this.onEdit,
    required this.onRemove,
    required this.onUndo,
    required this.onRedo,
    this.onLessonTimeSelected,
    this.onDropAsset,
    this.onScene,
    this.onRender,
    super.key,
  });

  final StudioLesson lesson;
  final List<StudioLesson> lessons;
  final int lessonIndex;
  final List<double> offsets;
  final double duration;
  final StudioScene? scene;
  final PlaybackController playback;
  final Set<String> selectedIds;
  final ValueChanged<Set<String>> onSelect;
  final String? selectedTrackId;
  final ValueChanged<String> onSelectTrack;
  final void Function(String, FrameWeaveTimelineProject) onEdit;
  final void Function(int, double)? onLessonTimeSelected;
  final void Function(
    FrameWeaveTimelineAsset asset,
    FrameWeaveTimelineTrack track,
    double seconds,
  )?
  onDropAsset;
  final void Function(int, String)? onScene;
  final VoidCallback onRemove;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final void Function(double, double)? onRender;

  @override
  TimelineTracksState createState() => TimelineTracksState();
}

typedef _ClipAction = ({
  String id,
  String label,
  IconData icon,
  VoidCallback? run,
});

class TimelineTracksState extends State<TimelineTracks> {
  final _dropX = ValueNotifier(0.0);
  final _scroll = ScrollController();
  final _trackScroll = ScrollController();
  ({String? track, String? clip, int index, double height, double viewport})?
  _selectedRow;
  double? _zoom;
  double _view = 0;
  double _scale = 1;
  bool _snap = false;
  ClipDrag? _drag;
  int? _pointer;
  double _origin = 0;
  double _startScroll = 0;
  bool _collapseOnTap = false;

  FrameWeaveTimelineProject get _project => widget.lesson.timeline;
  bool get _canEdit => mounted && !widget.lesson.readOnly && _drag == null;
  bool get _local => widget.lessons.length == 1 || !widget.lesson.hasDuration;
  double get _duration => _local ? _project.durationSeconds : widget.duration;
  double _offset(int index) => _local ? 0 : widget.offsets[index];
  double get _base => _offset(widget.lessonIndex);
  double get _left => _scroll.hasClients
      ? _scroll.offset.clamp(0.0, math.max(0.0, _duration * _scale + 2 - _view))
      : 0;
  double get _head => (_base + widget.playback.position) * _scale;
  double get _fit => (_view - 2) / math.max(0.001, _duration);
  List<FrameWeaveTimelineClip> get _selected => _project.clips
      .where((clip) => widget.selectedIds.contains(clip.id))
      .toList();
  Iterable<int> get _indices sync* {
    if (_local) {
      yield widget.lessonIndex;
    } else {
      for (var i = 0; i < widget.lessons.length; i++) {
        if (widget.lessons[i].courseDuration > 0) yield i;
      }
    }
  }

  @override
  void initState() {
    super.initState();
    widget.playback.positionListenable.addListener(_revealPosition);
    _revealAfterLayout();
  }

  @override
  void didUpdateWidget(covariant TimelineTracks oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playback != oldWidget.playback) {
      oldWidget.playback.positionListenable.removeListener(_revealPosition);
      widget.playback.positionListenable.addListener(_revealPosition);
      if (widget.lesson.hasDuration != oldWidget.lesson.hasDuration) {
        _zoom = null;
      }
    }
    if (_drag?.project != _project) _drag = null;
    if (widget.playback != oldWidget.playback ||
        widget.duration != oldWidget.duration) {
      _revealAfterLayout();
    }
  }

  @override
  void dispose() {
    widget.playback.positionListenable.removeListener(_revealPosition);
    _scroll.dispose();
    _trackScroll.dispose();
    _dropX.dispose();
    super.dispose();
  }

  void _revealAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _revealPosition(showContext: true),
    );
  }

  void _revealPosition({bool showContext = false}) {
    if (!mounted ||
        !_scroll.hasClients ||
        !_scroll.position.hasContentDimensions ||
        _drag != null) {
      return;
    }
    // On a lesson switch or resize, show more than the first few pixels of
    // the active clips. Normal playback still pans only at the viewport edge.
    final margin = showContext ? _view * .2 : 1.0;
    if (_head < _left || _head > _left + _view - margin) {
      _jump(_head - _view * .25);
    }
  }

  void _jump(double position) {
    if (!mounted || !_scroll.hasClients) return;
    _scroll.jumpTo(position.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  void zoomIn() => _zoomTo(_scale * 1.6);
  void zoomOut() => _zoomTo(_scale / 1.6);
  void zoomFit() => _zoomTo(_fit, start: 0);

  void _zoomTo(double zoom, {double? start}) {
    if (!mounted || _view <= 2 || _drag != null) return;
    // Keep the playhead at the same screen pixel. If it is outside the
    // viewport, zoom around the current viewport centre instead.
    final anchor = _head >= _left && _head <= _left + _view
        ? _head - _left
        : _view / 2;
    final time = (_left + anchor) / _scale;
    final next = zoom.clamp(_fit, math.max(600.0, _fit)).toDouble();
    setState(() => _zoom = next);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _jump(start == null ? time * next - anchor : start * next);
    });
  }

  void _seek(int index, double seconds) {
    if (index == widget.lessonIndex) {
      widget.playback.seek(seconds);
    } else {
      widget.onLessonTimeSelected?.call(index, seconds);
    }
  }

  void _seekAt(double pixels) {
    final seconds = (pixels / _scale).clamp(0.0, _duration);
    for (final i in _indices) {
      final local = seconds - _offset(i);
      final end = widget.lessons[i].timeline.durationSeconds;
      if (local >= 0 &&
          (local < end || (seconds == _duration && local <= end + 1e-8))) {
        _seek(i, local);
        return;
      }
    }
  }

  void _begin(
    PointerDownEvent event,
    FrameWeaveTimelineClip clip,
    double width,
    double edge,
  ) {
    if (event.buttons != kPrimaryButton || _drag != null) return;
    final ids = {...widget.selectedIds};
    final multi = HardwareKeyboard.instance.isControlPressed;
    _collapseOnTap = !multi && ids.length > 1 && ids.contains(clip.id);
    if (multi && !ids.add(clip.id)) {
      ids.remove(clip.id);
      widget.onSelect(ids);
      return;
    }
    if (!multi && !ids.contains(clip.id)) {
      ids
        ..clear()
        ..add(clip.id);
    }
    widget.onSelect(ids);
    if (clip.locked || !_canEdit) return;
    final x = event.localPosition.dx;
    final mode = x < edge
        ? ClipHandle.left
        : x > width - edge
        ? ClipHandle.right
        : ClipHandle.body;
    _pointer = event.pointer;
    _origin = event.position.dx;
    _startScroll = _left;
    _drag = ClipDrag(_project, ids, clip.id, mode);
  }

  Iterable<double> _snapTargets() sync* {
    yield 0;
    yield _project.durationSeconds;
    yield widget.playback.position;
    for (final scene in widget.lesson.courseStructure.scenes) {
      yield scene.startSeconds;
      yield scene.endSeconds;
    }
    for (final clip in _project.clips) {
      if (widget.selectedIds.contains(clip.id)) continue;
      yield clip.startSeconds;
      yield clip.endSeconds;
    }
  }

  void _move(PointerMoveEvent event) {
    final drag = _drag;
    if (drag == null || event.pointer != _pointer) return;
    final delta = (event.position.dx - _origin + _left - _startScroll) / _scale;
    setState(
      () => drag.update(
        delta,
        targets: _snapTargets(),
        tolerance: _snap ? math.min(1.0, 6 / _scale) : 0,
      ),
    );
  }

  void _end(PointerEvent event) {
    final drag = _drag;
    if (drag == null || event.pointer != _pointer) return;
    setState(() => _drag = null);
    if (event is PointerCancelEvent || !_canEdit || drag.project != _project) {
      return;
    }
    final before = drag.commit();
    if (before != null) {
      widget.onEdit(drag.handle == ClipHandle.body ? '移动片段' : '裁剪片段', before);
    } else if (_collapseOnTap) {
      widget.onSelect({drag.anchor});
    }
  }

  T _change<T>(String label, T Function() edit) {
    final before = _project.copy();
    final result = edit();
    widget.onEdit(label, before);
    return result;
  }

  void addLayer(FrameWeaveTimelineTrackKind kind) {
    if (!_canEdit) return;
    final added = _change('新建图层', () => TimelineEdits.addTrack(_project, kind));
    widget.onSelectTrack(added.id);
  }

  void toggleSelectionLock() {
    if (!_canEdit) return;
    final clips = _selected;
    if (clips.isEmpty) return;
    final lock = clips.any((c) => !c.locked);
    _change(lock ? '锁定片段' : '解锁片段', () {
      for (final clip in clips) {
        clip.locked = lock;
      }
    });
  }

  void toggleSelectionVisibility() {
    if (!_canEdit) return;
    final clips = _selected.where((c) => !c.locked).toList();
    if (clips.isEmpty) return;
    final hide = clips.any((c) => !c.hidden);
    _change(hide ? '隐藏片段' : '显示片段', () {
      for (final clip in clips) {
        clip.hidden = hide;
      }
    });
  }

  void duplicateSelection() {
    if (!_canEdit) return;
    final clips = _selected.where((c) => !c.locked).toList();
    if (clips.isEmpty) return;
    _change('复制片段', () {
      final stamp = DateTime.now().microsecondsSinceEpoch;
      final ids = <String>{};
      final start = clips.map((c) => c.startSeconds).reduce(math.min);
      final end = clips.map((c) => c.endSeconds).reduce(math.max);
      final step = math.min(end - start, _project.durationSeconds - end);
      for (final clip in clips) {
        final copy = clip.copy()..id = 'copy-$stamp-${ids.length}';
        TimelineEdits.move(
          copy,
          clip.startSeconds + step,
          _project.durationSeconds,
        );
        TimelineEdits.addClip(_project, copy);
        ids.add(copy.id);
      }
      widget.onSelect(ids);
    });
  }

  void _render() {
    final clips = _selected;
    widget.onRender!(
      clips.isNotEmpty
          ? clips.map((c) => c.startSeconds).reduce(math.min)
          : widget.scene?.startSeconds ?? 0,
      clips.isNotEmpty
          ? clips.map((c) => c.endSeconds).reduce(math.max)
          : widget.scene?.endSeconds ?? _project.durationSeconds,
    );
  }

  Widget _toolbar() {
    final selected = _selected;
    final history = widget.lesson.history;
    final scene = widget.scene;
    Widget button(
      String id,
      IconData icon,
      String label,
      VoidCallback? action, {
      bool active = false,
    }) => IconButton(
      key: ValueKey('timeline-$id'),
      tooltip: label,
      color: active ? const Color(0xffffc76f) : null,
      onPressed: action,
      icon: Icon(icon, size: 18),
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
      padding: EdgeInsets.zero,
    );
    return SizedBox(
      height: 40,
      child: Row(
        children: [
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _local && !widget.lesson.hasDuration
                  ? '空白时间线'
                  : '时间线  ${formatTime(_duration)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
          ),
          button(
            'undo',
            Icons.undo,
            '撤销 ${history.undoLabel ?? ''} (Ctrl+Z)',
            history.undoLabel == null ? null : widget.onUndo,
          ),
          button(
            'redo',
            Icons.redo,
            '重做 ${history.redoLabel ?? ''} (Ctrl+Y)',
            history.redoLabel == null ? null : widget.onRedo,
          ),
          const VerticalDivider(indent: 10, endIndent: 10),
          for (final action in _clipActions(selected))
            button(action.id, action.icon, action.label, action.run),
          button(
            'snap',
            Icons.align_horizontal_left,
            _snap ? '关闭吸附' : '开启吸附',
            () => setState(() => _snap = !_snap),
            active: _snap,
          ),
          const VerticalDivider(indent: 10, endIndent: 10),
          button('zoom-out', Icons.remove, '缩小', zoomOut),
          button('zoom-fit', Icons.fit_screen_outlined, '显示全部', zoomFit),
          button('zoom-in', Icons.add, '放大', zoomIn),
          button(
            'zoom-scene',
            Icons.center_focus_strong,
            '聚焦当前场景',
            scene == null || scene.durationSeconds <= 0
                ? null
                : () => _zoomTo(
                    (_view - 2) / scene.durationSeconds,
                    start: _base + scene.startSeconds,
                  ),
          ),
          if (widget.onRender != null)
            button(
              'render',
              Icons.movie_creation_outlined,
              selected.isNotEmpty
                  ? '渲染选区'
                  : scene == null
                  ? '渲染全课'
                  : '渲染当前场景',
              _render,
            ),
          const SizedBox(width: 8),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xff131b26),
    child: Column(
      children: [
        _toolbar(),
        Expanded(child: LayoutBuilder(builder: _rows)),
      ],
    ),
  );

  Widget _rows(BuildContext context, BoxConstraints bounds) {
    // Expanding the timeline should expose more tracks, not just taller clips.
    final viewport = bounds.maxHeight - _trackTop - _gutter;
    final rowHeight = math.min(40.4, viewport / _visibleRows);
    _followSelectedRow(rowHeight, viewport);
    final view = bounds.maxWidth - _labelWidth - _gutter;
    if (_view != 0 && _view != view) _revealAfterLayout();
    _view = view;
    _scale = math.max(
      _fit,
      _zoom ??
          (_duration > 90 ? math.max(1280, _view * 1.35) / _duration : _fit),
    );
    final width = math.max(_view, _scale * _duration + 2);
    return TapRegion(
      // Reclaim shortcuts after the inspector's tap-outside handler releases
      // the active text field. This includes layer controls and drag handles.
      onTapInside: (_) => Focus.of(context).requestFocus(),
      child: ScrollConfiguration(
        behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
        child: ListenableBuilder(
          listenable: _scroll,
          builder: (_, _) => _trackSurface(width, rowHeight),
        ),
      ),
    );
  }
}
