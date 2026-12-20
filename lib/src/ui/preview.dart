part of 'timeline_editor.dart';

extension _EditorPreview on _TimelineEditorState {
  Widget _layerContent(FrameWeaveTimelineClip clip, VideoController? video) {
    if (clip.kind == FrameWeaveTimelineAssetKind.video) {
      return Video(controller: video!, controls: null, fit: BoxFit.fill);
    }
    if (clip.kind == FrameWeaveTimelineAssetKind.image) {
      return Image.file(
        File(clip.path),
        fit: BoxFit.fill,
        errorBuilder: (_, _, _) => const ColoredBox(
          color: Color(0xff283242),
          child: Icon(Icons.broken_image_outlined),
        ),
      );
    }
    return Container(
      alignment: Alignment.center,
      color: Colors.black54,
      padding: const EdgeInsets.all(8),
      child: Text(
        clip.text ?? clip.label,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _previewPanel({required bool compact}) {
    final fullscreen = widget.previewFullscreen;
    final drawing = _drawAnnotation && !fullscreen;
    final videos = <FrameWeaveTimelineClip, VideoController>{};
    final overlays = project.layersWhere((clip) {
      if (clip.kind == FrameWeaveTimelineAssetKind.video) {
        final controller = _playback.videoControllerFor(clip);
        if (controller == null) return false;
        videos[clip] = controller;
        return true;
      }
      return clip.isVisibleAt(_playhead) &&
          (clip.kind == FrameWeaveTimelineAssetKind.text ||
              clip.kind == FrameWeaveTimelineAssetKind.subtitle ||
              (clip.kind == FrameWeaveTimelineAssetKind.image &&
                  clip.path.isNotEmpty));
    });
    final panel = Container(
      padding: fullscreen
          ? EdgeInsets.zero
          : compact
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4)
          : const EdgeInsets.fromLTRB(18, 15, 18, 10),
      color: fullscreen ? Colors.black : const Color(0xff0d1117),
      child: Column(
        children: [
          // The scene is also shown in the rail, inspector and tracks.
          if (!fullscreen && !compact && widget.selectedScene != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: const Color(0xff172338),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xff304d77)),
              ),
              child: Row(
                children: [
                  Text(
                    'SCENE ${widget.selectedScene!.number.toString().padLeft(2, '0')}',
                    style: const TextStyle(
                      color: Color(0xffffc76f),
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: .8,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.selectedScene!.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '${formatTime(widget.selectedScene!.startSeconds)} – ${formatTime(widget.selectedScene!.endSeconds)}',
                    style: const TextStyle(
                      color: Colors.white60,
                      fontSize: 11,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          if (!fullscreen)
            ValueListenableBuilder<double>(
              valueListenable: _playback.positionListenable,
              builder: (_, position, _) {
                final subtitle = widget.lesson.subtitleAt(position);
                if (subtitle == null) return const SizedBox.shrink();
                return Container(
                  key: const ValueKey('active-subtitle-cue'),
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: compact ? 3 : 7,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xff201d35),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: const Color(0xff5c4e8e)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.closed_caption_outlined,
                        size: 16,
                        color: Color(0xffc2a7ff),
                      ),
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          subtitle.text,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, height: 1.25),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          Expanded(
            // Keep the video subtree mounted when the headers or controls change.
            key: const ValueKey('preview-viewport'),
            child: Center(
              child: AspectRatio(
                aspectRatio: project.canvasWidth / project.canvasHeight,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final size = Size(
                      constraints.maxWidth,
                      constraints.maxHeight,
                    );
                    final canvas = Stack(
                      key: const ValueKey('preview-canvas-stack'),
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: fullscreen
                              ? Colors.black
                              : const Color(0xff05070a),
                        ),
                        if (overlays.isEmpty)
                          Center(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text(
                                _playback.error ??
                                    (_playback.audioReady
                                        ? (_playback.playing
                                              ? '正在播放音频'
                                              : '音频已就绪')
                                        : widget.lesson.hasDuration
                                        ? '当前时间没有视频画面'
                                        : '时长未知 · 添加素材开始编辑'),
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: _playback.error != null
                                      ? Colors.orange
                                      : Colors.white38,
                                ),
                              ),
                            ),
                          ),
                        for (final clip in overlays)
                          Positioned(
                            key: ValueKey(
                              'preview-${clip.kind.name}-${clip.id}',
                            ),
                            left: clip.x * size.width,
                            top: clip.y * size.height,
                            width: clip.width * size.width,
                            height: clip.height * size.height,
                            child: IgnorePointer(
                              child: Opacity(
                                opacity: clip.opacity,
                                child: _layerContent(clip, videos[clip]),
                              ),
                            ),
                          ),
                        if (overlays.isNotEmpty && _playback.error != null)
                          Align(
                            alignment: Alignment.topCenter,
                            child: ColoredBox(
                              color: Colors.black87,
                              child: Text(
                                _playback.error!,
                                style: const TextStyle(color: Colors.orange),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ...project.annotations
                            .where(
                              (annotation) => annotation.isVisibleAt(_playhead),
                            )
                            .map(
                              (annotation) => Positioned.fromRect(
                                rect: _annotationRect(annotation, size),
                                child: IgnorePointer(
                                  ignoring: fullscreen || drawing,
                                  child: Listener(
                                    key: ValueKey(
                                      'annotation-box-${annotation.id}',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onPointerDown: (event) =>
                                        _beginAnnotationPointerGesture(
                                          annotation,
                                          event,
                                          size,
                                        ),
                                    onPointerMove: (event) =>
                                        _updateAnnotationPointer(event, size),
                                    onPointerUp: _endAnnotationPointerGesture,
                                    onPointerCancel: _cancelAnnotationGesture,
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () =>
                                          _selectAnnotation(annotation),
                                      child: MouseRegion(
                                        cursor: SystemMouseCursors.move,
                                        child: Stack(
                                          fit: StackFit.expand,
                                          children: [
                                            DecoratedBox(
                                              decoration: BoxDecoration(
                                                border: Border.all(
                                                  color:
                                                      annotation ==
                                                          _selectedAnnotation
                                                      ? const Color(0xffffc76f)
                                                      : const Color(0xffff6e8a),
                                                  width:
                                                      annotation ==
                                                          _selectedAnnotation
                                                      ? 3
                                                      : 2,
                                                ),
                                                color: const Color(0xffff6e8a)
                                                    .withValues(alpha: .08),
                                              ),
                                            ),
                                            Align(
                                              alignment: Alignment.topLeft,
                                              child: Container(
                                                color:
                                                    annotation ==
                                                        _selectedAnnotation
                                                    ? const Color(0xffffc76f)
                                                    : const Color(0xffff6e8a),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal: 5,
                                                      vertical: 2,
                                                    ),
                                                child: Text(
                                                  annotation.label,
                                                  style: const TextStyle(
                                                    fontSize: 10,
                                                    color: Colors.black,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (!fullscreen)
                                              Positioned(
                                                right: 0,
                                                bottom: 0,
                                                width: 16,
                                                height: 16,
                                                child: MouseRegion(
                                                  cursor: SystemMouseCursors
                                                      .resizeDownRight,
                                                  child: SizedBox.expand(
                                                    key: ValueKey(
                                                      'annotation-resize-${annotation.id}',
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        if (drawing && _draftAnnotation == null)
                          const Align(
                            alignment: Alignment.topCenter,
                            child: ColoredBox(
                              color: Colors.black87,
                              child: Padding(
                                padding: EdgeInsets.all(8),
                                child: Text('拖拽框选标注区域'),
                              ),
                            ),
                          ),
                        if (drawing && _draftAnnotation != null)
                          Positioned(
                            left: _draftAnnotation!.left * size.width,
                            top: _draftAnnotation!.top * size.height,
                            width: _draftAnnotation!.width * size.width,
                            height: _draftAnnotation!.height * size.height,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: const Color(0xffffc76f),
                                  width: 2,
                                ),
                                color: const Color(0xffffc76f)
                                    .withValues(alpha: .12),
                              ),
                            ),
                          ),
                        if (drawing)
                          Listener(
                            key: const ValueKey('annotation-draw-overlay'),
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (event) =>
                                _startDraw(event.localPosition, size),
                            onPointerMove: (event) =>
                                _updateDraw(event.localPosition, size),
                            onPointerUp: (_) => _finishDraw(),
                            onPointerCancel: (_) => _setDrawAnnotation(false),
                          ),
                      ],
                    );
                    return KeyedSubtree(
                      key: const ValueKey('preview-canvas'),
                      child: canvas,
                    );
                  },
                ),
              ),
            ),
          ),
          if (!fullscreen) ...[
            SizedBox(height: compact ? 4 : 8),
            _transport(compact: compact),
          ],
        ],
      ),
    );
    return Stack(
      fit: StackFit.expand,
      children: [panel, if (fullscreen) _fullscreenOverlay()],
    );
  }

  Widget _fullscreenOverlay() => Positioned(
    left: 16,
    right: 16,
    bottom: 16,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ValueListenableBuilder<double>(
          valueListenable: _playback.positionListenable,
          builder: (_, position, _) {
            final subtitle = widget.lesson.subtitleAt(position);
            if (subtitle == null) return const SizedBox.shrink();
            return Container(
              key: const ValueKey('active-subtitle-cue'),
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black87,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                subtitle.text,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  height: 1.3,
                ),
              ),
            );
          },
        ),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: Material(
            color: Colors.black.withValues(alpha: .7),
            borderRadius: BorderRadius.circular(12),
            child: _transport(),
          ),
        ),
      ],
    ),
  );

  Widget _transport({bool compact = false}) {
    final fullscreen = widget.previewFullscreen;
    final scene = widget.selectedScene;
    final drawLabel = _drawAnnotation ? '取消框选' : '框选标注';
    void toggleDraw() => _setDrawAnnotation(!_drawAnnotation);
    final totalLabel = widget.lesson.hasDuration
        ? timecode(project.durationSeconds)
        : '时长未知';
    return SizedBox(
      height: fullscreen ? 48 : 38,
      child: Row(
        children: [
          if (!fullscreen)
            IconButton(
              tooltip: '上一帧',
              onPressed: () => _playback.step(-1),
              icon: const Icon(Icons.skip_previous_rounded),
            ),
          IconButton(
            tooltip: _playback.playing ? '暂停' : '播放',
            color: fullscreen ? Colors.white : null,
            onPressed: _playback.toggle,
            icon: Icon(
              _playback.playing
                  ? Icons.pause_rounded
                  : Icons.play_arrow_rounded,
            ),
          ),
          if (!fullscreen)
            IconButton(
              tooltip: '下一帧',
              onPressed: () => _playback.step(1),
              icon: const Icon(Icons.skip_next_rounded),
            ),
          if (!fullscreen && scene != null)
            IconButton(
              tooltip: '循环当前场景',
              color: _playback.looping ? const Color(0xffffc76f) : null,
              onPressed: () => _playback.looping
                  ? _playback.setLoop(null, null)
                  : _playback.setLoop(scene.startSeconds, scene.endSeconds),
              icon: const Icon(Icons.repeat_one_rounded, size: 18),
            ),
          Expanded(
            child: ValueListenableBuilder<double>(
              valueListenable: _playback.positionListenable,
              builder: (_, position, _) => FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  '${timecode(position)} / $totalLabel',
                  style: TextStyle(
                    color: fullscreen ? Colors.white : null,
                    fontSize: 13,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
          if (fullscreen)
            Expanded(
              flex: 2,
              child: ValueListenableBuilder<double>(
                valueListenable: _playback.positionListenable,
                builder: (_, position, _) => Slider(
                  key: const ValueKey('preview-seek'),
                  max: project.durationSeconds,
                  value: position.clamp(0.0, project.durationSeconds),
                  onChanged: _seek,
                  semanticFormatterCallback: timecode,
                  activeColor: const Color(0xffaebdff),
                  inactiveColor: Colors.white30,
                ),
              ),
            )
          else ...[
            IconButton(
              tooltip: '检索字幕',
              onPressed: _searchSubtitles,
              icon: const Icon(Icons.manage_search_rounded),
            ),
            if (compact)
              IconButton(
                key: const ValueKey('draw-annotation-button'),
                tooltip: drawLabel,
                onPressed: toggleDraw,
                icon: Icon(
                  _drawAnnotation ? Icons.close : Icons.crop_free,
                  size: 18,
                ),
              )
            else
              OutlinedButton.icon(
                key: const ValueKey('draw-annotation-button'),
                onPressed: toggleDraw,
                icon: const Icon(Icons.crop_free, size: 16),
                label: Text(drawLabel),
              ),
          ],
          if (widget.onTogglePreviewFullscreen != null)
            IconButton(
              key: const ValueKey('preview-fullscreen'),
              tooltip: fullscreen ? '退出全屏预览' : '全屏预览',
              color: fullscreen ? Colors.white : null,
              onPressed: widget.onTogglePreviewFullscreen,
              icon: Icon(
                fullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
              ),
            ),
        ],
      ),
    );
  }
}
