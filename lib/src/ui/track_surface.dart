part of 'timeline_tracks.dart';

const _rulerHeight = 21.0;
const _sceneHeight = 21.0;
const _trackTop = _rulerHeight + _sceneHeight;
const _visibleRows = 5;
const _labelWidth = 168.0;
const _gutter = 8.0;
const _colors = {
  FrameWeaveTimelineTrackKind.video: Color(0xff315785),
  FrameWeaveTimelineTrackKind.image: Color(0xff5c4888),
  FrameWeaveTimelineTrackKind.text: Color(0xff81542c),
  FrameWeaveTimelineTrackKind.subtitle: Color(0xff465095),
  FrameWeaveTimelineTrackKind.audio: Color(0xff21625b),
};

typedef _TrackRow = ({
  FrameWeaveTimelineTrack track,
  List<Widget> active,
  List<Widget> other,
});

extension _TrackSurface on TimelineTracksState {
  Widget _trackSurface(double width, double rowHeight) {
    // Build only the visible time interval plus a small overscan. Each vertical
    // list item contains both its fixed label and its horizontally panned clips.
    final from = (_left - 72) / _scale;
    final to = (_left + _view + 72) / _scale;
    final scenes = <Widget>[];
    final rows = <_TrackRow>[
      for (final track in _project.tracks)
        (track: track, active: <Widget>[], other: <Widget>[]),
    ];
    final slots = <FrameWeaveTimelineTrackKind, List<_TrackRow>>{};
    for (final row in rows) {
      (slots[row.track.kind] ??= []).add(row);
    }
    for (final index in _indices) {
      final lesson = widget.lessons[index];
      final offset = _offset(index);
      if (offset > to) break;
      if (offset + lesson.timeline.durationSeconds < from) continue;
      for (final scene in lesson.courseStructure.scenes) {
        if (offset + scene.endSeconds < from ||
            offset + scene.startSeconds > to ||
            scene.durationSeconds <= 0) {
          continue;
        }
        scenes.add(_sceneTile(index, offset, scene));
      }
      // Neighbouring lessons own distinct IDs. Project their nth layer of each
      // kind onto the nth active row, folding overflow onto the last such row.
      final current = index == widget.lessonIndex;
      final ordinal = <FrameWeaveTimelineTrackKind, int>{};
      final rowFor = <String, _TrackRow>{};
      for (final track in lesson.timeline.tracks) {
        final matches = slots[track.kind]!;
        final n = ordinal[track.kind] ?? 0;
        rowFor[track.id] = matches[math.min(n, matches.length - 1)];
        ordinal[track.kind] = n + 1;
      }
      for (final item in lesson.timeline.clips) {
        final clip = current ? _drag?.preview[item.id] ?? item : item;
        if (offset + clip.endSeconds < from ||
            offset + clip.startSeconds > to) {
          continue;
        }
        final track = lesson.timeline.trackFor(clip);
        final row = rowFor[track.id]!;
        final tiles = current ? row.active : row.other;
        tiles.add(_clipTile(index, offset, clip, current, track));
      }
    }
    return Stack(
      children: [
        Positioned(
          key: ObjectKey(_project),
          left: 0,
          top: 0,
          width: _labelWidth,
          height: _trackTop,
          child: Row(
            children: [
              const SizedBox(width: 8),
              Expanded(child: _addTrackMenu()),
              const SizedBox(
                width: 46,
                child: DefaultTextStyle(
                  style: TextStyle(fontSize: 11, color: Colors.white70),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceAround,
                    children: [Text('时间'), Text('场景')],
                  ),
                ),
              ),
            ],
          ),
        ),
        // The ruler and scene strip own the shared horizontal scroll position.
        // Its scrollbar stays below the rows, even when the layer list scrolls.
        Positioned.fill(
          left: _labelWidth,
          right: _gutter,
          child: _timeStrip(width, scenes),
        ),
        Positioned.fill(
          top: _trackTop,
          bottom: _gutter,
          child: _layerList(rows, rowHeight),
        ),
        Positioned.fill(
          left: _labelWidth,
          right: _gutter,
          bottom: _gutter,
          child: IgnorePointer(
            child: Stack(
              children: [
                ListenableBuilder(
                  listenable: Listenable.merge([
                    widget.playback,
                    widget.playback.positionListenable,
                  ]),
                  builder: (_, _) => Positioned(
                    key: const ValueKey('timeline-playhead'),
                    top: 0,
                    bottom: 0,
                    left: _head.clamp(0.0, width - 2) - _left,
                    width: 2,
                    child: const ColoredBox(color: Color(0xffffba57)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _timeStrip(double width, List<Widget> scenes) => Scrollbar(
    controller: _scroll,
    thumbVisibility: true,
    thickness: 6,
    child: SingleChildScrollView(
      key: const ValueKey('timeline-scroll'),
      controller: _scroll,
      scrollDirection: Axis.horizontal,
      child: SizedBox(
        width: width,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (e) => _seekAt(e.localPosition.dx),
          child: Stack(
            children: [
              Positioned(
                left: 0,
                top: 0,
                right: 0,
                height: _rulerHeight,
                child: CustomPaint(
                  key: const ValueKey('timeline-ruler'),
                  painter: _TimeMarks(_scale, _left, _view),
                ),
              ),
              ...scenes,
            ],
          ),
        ),
      ),
    ),
  );

  Widget _layerList(List<_TrackRow> rows, double rowHeight) => Listener(
    onPointerSignal: _panRows,
    child: GestureDetector(
      onHorizontalDragUpdate: (d) => _jump(_left - d.delta.dx),
      child: Scrollbar(
        key: const ValueKey('timeline-track-scroll'),
        controller: _trackScroll,
        thumbVisibility: true,
        thickness: 6,
        child: Padding(
          key: PageStorageKey(widget.lesson),
          padding: const EdgeInsets.only(right: _gutter),
          child: ReorderableList(
            // Undo, reload and lesson changes invalidate in-flight drags.
            key: ObjectKey(_project),
            proxyDecorator: (child, _, _) =>
                Material(elevation: 6, child: child),
            controller: _trackScroll,
            itemCount: rows.length,
            itemExtent: rowHeight,
            onReorderItem: (from, to) => _moveTrack(rows[from].track, to),
            itemBuilder: (_, i) => _trackRow(rows[i], i),
          ),
        ),
      ),
    ),
  );

  Widget _trackRow(_TrackRow row, int index) {
    final track = row.track;
    final selected = track.id == widget.selectedTrackId;
    void menu(TapUpDetails event) =>
        _showTrackMenu(event.globalPosition, track);
    return Row(
      key: ValueKey('timeline-track-row-${track.id}'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onSecondaryTapUp: menu,
          child: _trackLabel(track, index, selected),
        ),
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(
                bottom: 1,
                child: GestureDetector(
                  onSecondaryTapUp: menu,
                  onTapUp: (e) {
                    widget.onSelectTrack(track.id);
                    _seekAt(e.localPosition.dx + _left);
                  },
                  child: ColoredBox(
                    color: selected
                        ? const Color(0xff25354a)
                        : const Color(0xff1c2633),
                  ),
                ),
              ),
              ...row.other,
              // An active 18 px handle can span a whole neighbouring lesson.
              ...row.active,
              ?_assetTarget(track),
            ],
          ),
        ),
      ],
    );
  }

  bool _acceptsAsset(
    FrameWeaveTimelineTrack track,
    FrameWeaveTimelineAsset asset,
  ) {
    if (!_editableTrack(track) ||
        track.hidden ||
        asset.trackKind != track.kind) {
      return false;
    }
    final inline =
        asset.kind == FrameWeaveTimelineAssetKind.text ||
        asset.kind == FrameWeaveTimelineAssetKind.subtitle;
    return widget.lesson.assets.any(
      (item) =>
          item.id == asset.id &&
          item.kind == asset.kind &&
          item.path == asset.path &&
          (inline || (asset.exists && item.exists)),
    );
  }

  Widget? _assetTarget(FrameWeaveTimelineTrack track) {
    if (widget.onDropAsset == null || !_canEdit || track.hidden) return null;
    // Flutter checks onWillAccept only on entry. Restrict the hit region itself
    // so crossing a lesson boundary in the same row also leaves the target.
    final origin = _base * _scale - _left;
    final start = math.max(0.0, origin);
    final end = math.min(_view, origin + _project.durationSeconds * _scale);
    if (end <= start) return null;
    return Positioned(
      key: ObjectKey(track),
      top: 0,
      bottom: 1,
      left: start,
      width: end - start,
      child: Builder(
        builder: (context) {
          // pointerDragAnchorStrategy makes details.offset the global pointer.
          RenderBox box() => context.findRenderObject()! as RenderBox;
          return DragTarget<FrameWeaveTimelineAsset>(
            onWillAcceptWithDetails: (d) => _acceptsAsset(track, d.data),
            onMove: (d) => _dropX.value = box().globalToLocal(d.offset).dx,
            onAcceptWithDetails: (d) {
              if (!_acceptsAsset(track, d.data)) return;
              final target = box();
              final local = target.globalToLocal(d.offset);
              if (!target.size.contains(local)) return;
              final seconds = (local.dx + start - origin) / _scale;
              if (seconds >= 0 && seconds < _project.durationSeconds) {
                widget.onDropAsset?.call(d.data, track, seconds);
              }
            },
            builder: (_, candidates, _) => IgnorePointer(
              child: candidates.isEmpty
                  ? const SizedBox.expand()
                  : ColoredBox(
                      color: const Color(0x33ffc76f),
                      child: ValueListenableBuilder<double>(
                        valueListenable: _dropX,
                        builder: (_, x, _) => Stack(
                          children: [
                            Positioned(
                              key: const ValueKey('timeline-drop-marker'),
                              left: x,
                              width: 2,
                              top: 0,
                              bottom: 0,
                              child: const ColoredBox(color: Color(0xffffc76f)),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          );
        },
      ),
    );
  }

  void _panRows(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final shift =
        event.kind == PointerDeviceKind.mouse &&
        HardwareKeyboard.instance.isShiftPressed;
    final delta = shift ? event.scrollDelta.dy : event.scrollDelta.dx;
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (mounted && _scroll.hasClients) _scroll.position.pointerScroll(delta);
    });
  }

  Widget _sceneTile(int index, double offset, StudioScene scene) {
    final active = index == widget.lessonIndex && widget.scene?.id == scene.id;
    final width = math.max(1.0, scene.durationSeconds * _scale);
    return Positioned(
      left: (offset + scene.startSeconds) * _scale,
      width: width,
      top: _rulerHeight,
      height: _sceneHeight - 2,
      child: Semantics(
        key: ValueKey('timeline-scene-$index-${scene.id}'),
        selected: active,
        label: scene.title,
        button: true,
        child: Tooltip(
          message:
              '${widget.lessons[index].title} · ${scene.title}  ${timecode(scene.startSeconds)}',
          child: GestureDetector(
            onTap: () {
              if (widget.onScene != null) {
                widget.onScene!(index, scene.id);
              } else {
                _seek(index, scene.startSeconds);
              }
            },
            child: Container(
              color: active ? const Color(0xff80572b) : const Color(0xff30415d),
              margin: const EdgeInsets.only(right: 1),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              alignment: Alignment.centerLeft,
              child: width < 16
                  ? null
                  : Text(
                      '${scene.number}  ${scene.title}',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: const TextStyle(fontSize: 11),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _clipTile(
    int index,
    double offset,
    FrameWeaveTimelineClip clip,
    bool current,
    FrameWeaveTimelineTrack track,
  ) {
    final selected = current && widget.selectedIds.contains(clip.id);
    final width = math.max(current ? 18.0 : 2.0, clip.durationSeconds * _scale);
    // Keep the enlarged hit area inside the scrollable timeline without
    // extending the ruler or changing the time-to-pixel scale.
    final left = math.min(
      (offset + clip.startSeconds) * _scale,
      math.max(0.0, _duration * _scale - width),
    );
    // Never let the two handles consume the middle of a small clip.
    final edge = math.min(16.0, width * .22);
    final hidden = clip.hidden || track.hidden;
    final muted =
        track.kind.hasSound &&
        widget.lessons[index].timeline.audioGainFor(clip) == 0;
    final dim =
        hidden || (muted && track.kind == FrameWeaveTimelineTrackKind.audio);
    final status = hidden
        ? '隐藏 · '
        : muted
        ? '静音 · '
        : '';
    final label = '${clip.locked ? '🔒 ' : ''}$status${clip.label}';
    Widget handle(bool left) => Positioned(
      key: ValueKey('timeline-clip-${left ? 'left' : 'right'}-${clip.id}'),
      top: 0,
      bottom: 0,
      left: left ? 0 : null,
      right: left ? null : 0,
      width: edge,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: ColoredBox(color: selected ? Colors.white30 : Colors.white12),
      ),
    );
    final tile = Container(
      decoration: BoxDecoration(
        color: _colors[track.kind]!.withValues(
          alpha: dim
              ? .25
              : current
              ? 1
              : .55,
        ),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: selected ? const Color(0xffffc76f) : Colors.white12,
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (width >= 32)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: current ? edge + 3 : 4),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: current && !dim ? Colors.white : Colors.white54,
                    fontSize: 11,
                  ),
                ),
              ),
            ),
          if (current && !clip.locked) ...[handle(true), handle(false)],
        ],
      ),
    );
    return Positioned(
      key: ValueKey(
        current
            ? 'timeline-clip-${clip.id}'
            : 'timeline-course-clip-$index-${clip.id}',
      ),
      left: left - _left,
      top: 3,
      bottom: 3,
      width: width,
      child: Tooltip(
        message:
            '$label  ${timecode(clip.startSeconds)} – ${timecode(clip.endSeconds)}',
        child: current
            ? MouseRegion(
                cursor: clip.locked
                    ? SystemMouseCursors.click
                    : SystemMouseCursors.move,
                child: RawGestureDetector(
                  // A tile owns the drag from the first pixel; the scrollbar and
                  // empty track area remain available to pan the course.
                  gestures: {
                    EagerGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          EagerGestureRecognizer
                        >(
                          () => EagerGestureRecognizer(
                            allowedButtonsFilter: (buttons) =>
                                buttons == kPrimaryButton,
                          ),
                          (_) {},
                        ),
                    TapGestureRecognizer:
                        GestureRecognizerFactoryWithHandlers<
                          TapGestureRecognizer
                        >(
                          TapGestureRecognizer.new,
                          (tap) =>
                              tap.onSecondaryTapUp = (e) =>
                                  _clipMenu(e.globalPosition, clip),
                        ),
                  },
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    onPointerDown: (e) => _begin(e, clip, width, edge),
                    onPointerMove: _move,
                    onPointerUp: _end,
                    onPointerCancel: _end,
                    child: tile,
                  ),
                ),
              )
            : GestureDetector(
                onTap: () => _seek(index, clip.startSeconds),
                child: tile,
              ),
      ),
    );
  }
}

class _TimeMarks extends CustomPainter {
  const _TimeMarks(this.scale, this.left, this.viewport);
  final double scale;
  final double left;
  final double viewport;

  @override
  void paint(Canvas canvas, Size size) {
    final target = 86 / scale;
    final unit = math
        .pow(10, (math.log(target) / math.ln10).floor())
        .toDouble();
    final step =
        [1, 2, 5, 10].firstWhere((step) => step * unit >= target) * unit;
    final spacing = step * scale;
    final first = math.max(0, (left / spacing).floor());
    final last = ((left + viewport) / spacing).ceil();
    final pen = Paint()..color = const Color(0xff596678);
    for (var i = first; i <= last; i++) {
      final x = i * spacing;
      if (x > size.width) break;
      for (var j = 0; j < 5; j++) {
        final at = x + j * spacing / 5;
        if (at <= size.width) {
          canvas.drawLine(
            Offset(at, j == 0 ? 5 : 19),
            Offset(at, size.height),
            pen,
          );
        }
      }
      final text = TextPainter(
        text: TextSpan(
          text: step < 1 ? timecode(i * step) : formatTime(i * step),
          style: const TextStyle(color: Color(0xffc3cedf), fontSize: 10),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      text.paint(canvas, Offset(x + 4, 1));
      text.dispose();
    }
  }

  @override
  bool shouldRepaint(_TimeMarks oldDelegate) =>
      scale != oldDelegate.scale ||
      left != oldDelegate.left ||
      viewport != oldDelegate.viewport;
}
