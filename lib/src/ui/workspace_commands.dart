part of 'workspace.dart';

extension _WorkspaceCommands on _StudioShellState {
  List<StudioCommand> _workspaceCommands() {
    final lesson = _current;
    final unavailable = _busy
        ? '工作台正在处理其他操作'
        : lesson == null
        ? '尚未打开课程'
        : lesson.readOnly
        ? '本课只读'
        : null;
    return [
      if (!_previewFullscreen && lesson != null) ...[
        StudioCommand(
          'palette',
          '工作台',
          '打开命令面板',
          _openCommands,
          shortcut: const SingleActivator(
            LogicalKeyboardKey.keyK,
            control: true,
            includeRepeats: false,
          ),
        ),
        StudioCommand(
          'help',
          '工作台',
          '快捷键帮助',
          () => _openCommands(help: true),
          shortcut: const SingleActivator(
            LogicalKeyboardKey.f1,
            includeRepeats: false,
          ),
        ),
        StudioCommand(
          'save',
          '课程',
          '保存时间线',
          () => _perform(_save),
          shortcut: const SingleActivator(
            LogicalKeyboardKey.keyS,
            control: true,
            includeRepeats: false,
          ),
          disabledReason: unavailable ?? (!lesson.dirty ? '没有未保存的修改' : null),
        ),
        StudioCommand(
          'render',
          '课程',
          '渲染预览与任务',
          () => _perform(_render),
          disabledReason: unavailable,
        ),
        StudioCommand(
          'history',
          '课程',
          '草稿与历史版本',
          () => _perform(_snapshots),
          disabledReason: unavailable,
        ),
        StudioCommand(
          'review',
          '课程',
          '审核 MCP 计划',
          () => _perform(_review),
          disabledReason: unavailable,
        ),
        StudioCommand('reload', '课程', '重新加载时间线', () => _perform(_reload)),
        for (final pane in StudioPane.values)
          if (pane == StudioPane.courses || _editorKey.currentState != null)
            StudioCommand(
              'panel-${pane.name}',
              '布局',
              '${_layout.visible(pane) ? '隐藏' : '显示'}${pane.label}',
              () => _layout.toggle(pane),
            ),
        if (_editorKey.currentState != null) ...[
          StudioCommand('swap', '布局', '交换左右停靠位置', _layout.swapSides),
          StudioCommand('flip', '布局', '切换时间线上下停靠', _layout.flipTimeline),
          for (final preset in StudioPreset.values)
            StudioCommand(
              'preset-${preset.name}',
              '布局',
              '${preset.label}工作区',
              () => _layout.applyPreset(preset),
            ),
        ],
        StudioCommand('reset-layout', '布局', '恢复默认布局', _layout.reset),
      ],
      if (widget.setFullscreen != null)
        StudioCommand(
          'fullscreen',
          '工作台',
          _fullscreen ? '退出全屏' : '全屏工作台',
          _toggleFullscreen,
          shortcut: const SingleActivator(
            LogicalKeyboardKey.f11,
            includeRepeats: false,
          ),
          alternate: _fullscreen
              ? const SingleActivator(
                  LogicalKeyboardKey.escape,
                  includeRepeats: false,
                )
              : null,
        ),
    ];
  }

  List<StudioCommand> _allCommands() => [
    ..._workspaceCommands(),
    ...?_editorKey.currentState?.commands,
  ];

  Future<void> _openCommands({bool help = false}) async {
    if (_busy ||
        _previewFullscreen ||
        ModalRoute.of(context)?.isCurrent == false) {
      return;
    }
    final lesson = _current;
    final editor = _editorKey.currentState;
    final entries = _allCommands()
        .where((command) => command.id != (help ? 'help' : 'palette'))
        .toList();
    final id = await showDialog<String>(
      context: context,
      builder: (_) => CommandPalette(commands: entries, help: help),
    );
    if (!mounted ||
        id == null ||
        _busy ||
        _previewFullscreen ||
        lesson != _current ||
        editor != _editorKey.currentState) {
      return;
    }
    // A palette can outlive a selection, playback state or scene transition.
    final live = _allCommands().where((entry) => entry.id == id).firstOrNull;
    if (live != null && live.enabled) live.run();
  }
}
