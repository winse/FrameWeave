part of 'timeline_tracks.dart';

const _rulerHeight = 24.0;
const _sceneHeight = 24.0;
const _rowHeight = 39.0;
const _trackTop = _rulerHeight + _sceneHeight;
const _labels = ['视频', '图片', '文字', '字幕', '音频'];
const _colors = [
  Color(0xff315785),
  Color(0xff5c4888),
  Color(0xff81542c),
  Color(0xff465095),
  Color(0xff21625b),
];

class _TrackLabels extends StatelessWidget {
  const _TrackLabels();

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 74,
    child: Column(
      children: [
        for (final label in ['时间', '场景', ..._labels])
          Container(
            height: label == '时间' || label == '场景' ? _sceneHeight : _rowHeight,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xff293341))),
            ),
            child: Text(
              label,
              style: const TextStyle(color: Colors.white70, fontSize: 12),
            ),
          ),
      ],
    ),
  );
}

extension _TrackSurface on _TimelineTracksState {
  Widget _trackSurface(double width) {
    // Build only the visible time interval plus a small overscan. The ruler,
    // scenes, clips and cursor all live inside the same scrollable coordinate space.
    final from = (_left - 72) / _scale;
    final to = (_left + _view + 72) / _scale;
    final items = <Widget>[];
    final activeClips = <Widget>[];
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
        items.add(_sceneTile(index, offset, scene));
      }
      final current = index == widget.lessonIndex;
      final tiles = current ? activeClips : items;
      for (final item in lesson.timeline.clips) {
        final clip = current ? _drag?.preview[item.id] ?? item : item;
        if (offset + clip.endSeconds < from ||
            offset + clip.startSeconds > to) {
          continue;
        }
        tiles.add(_clipTile(index, offset, clip, current));
      }
    }
    return Stack(
      children: [
        Positioned.fill(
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
                for (final kind in BootcampTimelineTrackKind.values)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: _trackTop + kind.index * _rowHeight,
                    height: _rowHeight - 1,
                    child: const ColoredBox(color: Color(0xff1c2633)),
                  ),
              ],
            ),
          ),
        ),
        ...items,
        // A whole lesson can be narrower than the active 18 px hit target.
        ...activeClips,
        ListenableBuilder(
          listenable: widget.playback,
          builder: (_, _) => Positioned(
            key: const ValueKey('timeline-playhead'),
            top: 0,
            bottom: 8,
            left: _head.clamp(0.0, width - 2),
            width: 2,
            child: const IgnorePointer(
              child: ColoredBox(color: Color(0xffffba57)),
            ),
          ),
        ),
      ],
    );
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
    BootcampTimelineClip clip,
    bool current,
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
    final layer = clip.trackKind.index;
    final label =
        '${clip.locked ? '🔒 ' : ''}${clip.hidden ? '隐藏 · ' : ''}${clip.label}';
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
        color: _colors[layer].withValues(
          alpha: clip.hidden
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
                    color: current && !clip.hidden
                        ? Colors.white
                        : Colors.white54,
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
      left: left,
      top: _trackTop + _rowHeight * layer + 3,
      width: width,
      height: _rowHeight - 6,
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
                        >(EagerGestureRecognizer.new, (_) {}),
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
