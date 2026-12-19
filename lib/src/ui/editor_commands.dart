part of 'timeline_editor.dart';

/// Shell commands are resolved by the shell; selection-dependent operations
/// remain owned by the mounted editor (including a standalone editor).
abstract class TimelineCommandState extends State<TimelineEditor> {
  List<StudioCommand> get commands;
}

extension _EditorCommands on _TimelineEditorState {
  List<StudioCommand> _commands() {
    if (widget.suspended || widget.previewFullscreen) return const [];
    final tracks = _trackKey.currentState;
    final history = widget.lesson.history;
    final clips = project.clips
        .where((c) => _selectedIds.contains(c.id))
        .toList();
    final select = clips.isEmpty ? '请先选中片段' : null;
    final edit = select ?? (clips.every((c) => c.locked) ? '选中的片段已锁定' : null);
    final video =
        clips.length == 1 &&
        clips.single.kind == FrameWeaveTimelineAssetKind.video &&
        clips.single.path.isNotEmpty;
    final readOnly = widget.lesson.readOnly ? '本课只读' : null;
    return [
      StudioCommand(
        'play',
        '播放',
        _playback.playing ? '暂停播放' : '开始播放',
        _playback.toggle,
        shortcut: const SingleActivator(
          LogicalKeyboardKey.space,
          includeRepeats: false,
        ),
      ),
      StudioCommand(
        'previous-frame',
        '播放',
        '上一帧',
        () => _playback.step(-1),
        shortcut: const SingleActivator(LogicalKeyboardKey.comma),
      ),
      StudioCommand(
        'next-frame',
        '播放',
        '下一帧',
        () => _playback.step(1),
        shortcut: const SingleActivator(LogicalKeyboardKey.period),
      ),
      StudioCommand(
        'subtitles',
        '检索',
        '检索字幕',
        _searchSubtitles,
        shortcut: const SingleActivator(
          LogicalKeyboardKey.keyF,
          control: true,
          includeRepeats: false,
        ),
      ),
      StudioCommand(
        'undo',
        '剪辑',
        '撤销 ${history.undoLabel ?? ''}',
        _undo,
        shortcut: const SingleActivator(LogicalKeyboardKey.keyZ, control: true),
        disabledReason:
            readOnly ?? (history.undoLabel == null ? '没有可撤销的操作' : null),
      ),
      StudioCommand(
        'redo',
        '剪辑',
        '重做 ${history.redoLabel ?? ''}',
        () => _undo(redo: true),
        shortcut: const SingleActivator(LogicalKeyboardKey.keyY, control: true),
        alternate: const SingleActivator(
          LogicalKeyboardKey.keyZ,
          control: true,
          shift: true,
        ),
        disabledReason:
            readOnly ?? (history.redoLabel == null ? '没有可重做的操作' : null),
      ),
      StudioCommand(
        'duplicate',
        '剪辑',
        '复制片段',
        () => tracks?.duplicateSelection(),
        shortcut: const SingleActivator(
          LogicalKeyboardKey.keyD,
          control: true,
          includeRepeats: false,
        ),
        disabledReason: readOnly ?? edit,
      ),
      StudioCommand(
        'lock',
        '剪辑',
        '锁定 / 解锁片段',
        () => tracks?.toggleSelectionLock(),
        shortcut: const SingleActivator(
          LogicalKeyboardKey.keyL,
          control: true,
          includeRepeats: false,
        ),
        disabledReason: readOnly ?? select,
      ),
      StudioCommand(
        'visibility',
        '剪辑',
        '隐藏 / 显示片段',
        () => tracks?.toggleSelectionVisibility(),
        shortcut: const SingleActivator(
          LogicalKeyboardKey.keyH,
          control: true,
          includeRepeats: false,
        ),
        disabledReason: readOnly ?? edit,
      ),
      StudioCommand(
        'delete',
        '剪辑',
        '删除未锁定片段',
        _removeClip,
        shortcut: const SingleActivator(
          LogicalKeyboardKey.delete,
          includeRepeats: false,
        ),
        disabledReason: readOnly ?? edit,
      ),
      StudioCommand(
        'detach',
        '剪辑',
        '分离原声 / 定位原声',
        () => _detachAudio(clips.single),
        disabledReason: readOnly ?? (!video ? '请选中一个视频片段' : edit),
      ),
      for (final kind in FrameWeaveTimelineAssetKind.values)
        StudioCommand(
          'asset-${kind.name}',
          '素材',
          switch (kind) {
            FrameWeaveTimelineAssetKind.audio => '导入音频',
            FrameWeaveTimelineAssetKind.video => '导入视频（含原声）',
            FrameWeaveTimelineAssetKind.image => '导入图片',
            FrameWeaveTimelineAssetKind.text => '新建文字片段',
            FrameWeaveTimelineAssetKind.subtitle => '新建字幕片段',
          },
          () => _createMedia(kind),
          disabledReason: readOnly,
        ),
      for (final kind in FrameWeaveTimelineTrackKind.values)
        StudioCommand('layer-${kind.name}', '图层', '新建${kind.label}图层', () {
          if (!_layout.visible(StudioPane.tracks)) {
            _layout.toggle(StudioPane.tracks);
          }
          tracks?.addLayer(kind);
        }, disabledReason: readOnly),
      StudioCommand('zoom-in', '时间线', '放大时间线', () => tracks?.zoomIn()),
      StudioCommand('zoom-out', '时间线', '缩小时间线', () => tracks?.zoomOut()),
      StudioCommand('zoom-fit', '时间线', '显示全部时间线', () => tracks?.zoomFit()),
      if (widget.onTogglePreviewFullscreen case final toggle?)
        StudioCommand('preview', '播放', '全屏预览', toggle),
    ];
  }
}
