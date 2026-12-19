part of 'timeline_tracks.dart';

enum _TrackAction { up, down, rename, receive, remove }

IconData _trackIcon(FrameWeaveTimelineTrackKind kind) =>
    assetIcon(FrameWeaveTimelineAssetKind.values.byName(kind.name));

Widget _menuLabel(IconData icon, String label) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Icon(icon, size: 17),
    const SizedBox(width: 10),
    Flexible(child: Text(label, style: const TextStyle(fontSize: 13))),
  ],
);

extension _TrackControls on TimelineTracksState {
  Future<T?> _showAt<T>(Offset point, List<PopupMenuEntry<T>> items) {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    return showMenu<T>(
      context: context,
      position: RelativeRect.fromSize(
        overlay.globalToLocal(point) & Size.zero,
        overlay.size,
      ),
      popUpAnimationStyle: AnimationStyle.noAnimation,
      items: items,
    );
  }

  List<_ClipAction> _clipActions(List<FrameWeaveTimelineClip> selected) {
    final editable = selected.where((c) => !c.locked);
    final canEdit = _canEdit && editable.isNotEmpty;
    final lock = selected.isEmpty || editable.isNotEmpty;
    final hide = editable.isEmpty || editable.any((c) => !c.hidden);
    return [
      (
        id: 'copy',
        icon: Icons.copy_all,
        label: '复制所选片段',
        run: canEdit ? duplicateSelection : null,
      ),
      (
        id: 'delete',
        icon: Icons.delete_outline,
        label: '删除未锁定片段',
        run: canEdit ? widget.onRemove : null,
      ),
      (
        id: 'lock',
        icon: lock ? Icons.lock_outline : Icons.lock_open,
        label: lock ? '锁定片段' : '解锁片段',
        run: _canEdit && selected.isNotEmpty ? toggleSelectionLock : null,
      ),
      (
        id: 'hide',
        icon: hide ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        label: hide ? '隐藏片段' : '显示片段',
        run: canEdit ? toggleSelectionVisibility : null,
      ),
    ];
  }

  Future<void> _clipMenu(Offset point, FrameWeaveTimelineClip clip) async {
    final project = _project;
    if (_drag != null || !project.clips.contains(clip)) return;
    final selected = widget.selectedIds.contains(clip.id) ? _selected : [clip];
    if (!widget.selectedIds.contains(clip.id)) widget.onSelect({clip.id});
    final actions = _clipActions(selected);
    final id = await _showAt<String>(point, [
      for (final action in actions)
        PopupMenuItem(
          key: ValueKey('timeline-clip-menu-${action.id}'),
          value: action.id,
          enabled: action.run != null,
          height: 38,
          child: _menuLabel(action.icon, action.label),
        ),
    ]);
    // A lesson switch, undo or selection change invalidates the menu, even
    // if the replacement project happens to use the same clip IDs.
    if (id == null ||
        !_canEdit ||
        project != _project ||
        !listEquals(selected, _selected)) {
      return;
    }
    final live = _clipActions(selected).firstWhere((a) => a.id == id);
    if (live.label == actions.firstWhere((a) => a.id == id).label) {
      live.run?.call();
    }
  }

  void _followSelectedRow(double height, double viewport) {
    final project = _project;
    final id = widget.selectedTrackId;
    // The same selected video can move down when its soundtrack is inserted
    // above it. Follow that change, but leave manual scrolling alone otherwise.
    final row = (
      track: id,
      clip: widget.selectedIds.lastOrNull,
      index: id == null ? -1 : project.tracks.indexWhere((t) => t.id == id),
      height: height,
      viewport: viewport,
    );
    if (row == _selectedRow) return;
    _selectedRow = row;
    if (row.index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          project != _project ||
          row != _selectedRow ||
          !_trackScroll.hasClients) {
        return;
      }
      final position = _trackScroll.position;
      if (!position.hasContentDimensions) return;
      final top = row.index * height;
      final offset = position.pixels.clamp(
        top + height - position.viewportDimension,
        top,
      );
      if ((offset - position.pixels).abs() > .01) {
        _trackScroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
      }
    });
  }

  bool _editableTrack(FrameWeaveTimelineTrack track) =>
      _canEdit && _project.tracks.contains(track);

  void _moveTrack(FrameWeaveTimelineTrack track, int target) {
    if (!_editableTrack(track) ||
        target < 0 ||
        target >= _project.tracks.length ||
        _project.tracks[target] == track) {
      return;
    }
    _change(
      '调整图层顺序',
      () => TimelineEdits.moveTrack(_project, track.id, target),
    );
    widget.onSelectTrack(track.id);
  }

  Future<void> _renameTrack(FrameWeaveTimelineTrack track) async {
    var draft = track.label;
    final name = await showDialog<String>(
      context: context,
      builder: (dialog) {
        void submit() {
          if (draft.trim().isNotEmpty) Navigator.pop(dialog, draft.trim());
        }

        return AlertDialog(
          title: const Text('重命名图层'),
          content: TextFormField(
            key: const ValueKey('timeline-track-name'),
            autofocus: true,
            initialValue: draft,
            decoration: const InputDecoration(labelText: '图层名称'),
            autovalidateMode: AutovalidateMode.onUserInteraction,
            validator: (v) => v == null || v.trim().isEmpty ? '请输入图层名称' : null,
            onChanged: (v) => draft = v,
            onFieldSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('取消'),
            ),
            FilledButton(onPressed: submit, child: const Text('确定')),
          ],
        );
      },
    );
    if (!mounted || !_editableTrack(track)) return;
    Focus.of(context).requestFocus();
    if (name == null || name == track.label) return;
    _change('重命名图层', () => track.label = name);
  }

  String? _removeBlocker(FrameWeaveTimelineTrack track) {
    if (!_project.tracks.any((t) => t != track && t.kind == track.kind)) {
      return '至少保留一个${track.kind.label}图层';
    }
    if (_project.clips.any((c) => _project.trackFor(c) == track)) {
      return '请先移走或删除层内片段';
    }
    return null;
  }

  List<FrameWeaveTimelineClip> _movableTo(FrameWeaveTimelineTrack track) =>
      _selected
          .where(
            (c) =>
                !c.locked &&
                c.trackKind == track.kind &&
                _project.trackFor(c) != track,
          )
          .toList();

  void _trackAction(FrameWeaveTimelineTrack track, _TrackAction action) {
    if (!_editableTrack(track)) return;
    final index = _project.tracks.indexOf(track);
    switch (action) {
      case _TrackAction.up:
        _moveTrack(track, index - 1);
      case _TrackAction.down:
        _moveTrack(track, index + 1);
      case _TrackAction.rename:
        _renameTrack(track);
      case _TrackAction.receive:
        final clips = _movableTo(track);
        if (clips.isEmpty) return;
        _change(
          '移动片段到图层',
          () => TimelineEdits.moveToTrack(_project, clips, track.id),
        );
        widget.onSelectTrack(track.id);
      case _TrackAction.remove:
        if (_removeBlocker(track) != null) return;
        _change('删除图层', () => TimelineEdits.removeTrack(_project, track.id));
        if (widget.selectedTrackId == track.id) {
          widget.onSelectTrack(
            _project.tracks.firstWhere((t) => t.kind == track.kind).id,
          );
        }
    }
  }

  // Dismiss both menus immediately: an outgoing modal barrier can otherwise
  // leave the changing list's off-screen accessibility nodes out of date.
  Widget _addTrackMenu() => PopupMenuButton<FrameWeaveTimelineTrackKind>(
    key: const ValueKey('timeline-add-track'),
    popUpAnimationStyle: AnimationStyle.noAnimation,
    tooltip: '新建图层',
    enabled: _canEdit,
    onSelected: addLayer,
    itemBuilder: (_) => [
      for (final kind in FrameWeaveTimelineTrackKind.values)
        PopupMenuItem(
          key: ValueKey('timeline-add-track-${kind.name}'),
          value: kind,
          height: 38,
          child: _menuLabel(_trackIcon(kind), '${kind.label}图层'),
        ),
    ],
    child: Container(
      height: 30,
      decoration: BoxDecoration(
        color: const Color(0xff30415d),
        borderRadius: BorderRadius.circular(6),
      ),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.add, size: 17),
          SizedBox(width: 3),
          Text(
            '新建图层',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
          ),
          Icon(Icons.arrow_drop_down, size: 17),
        ],
      ),
    ),
  );

  Widget _trackMenu(FrameWeaveTimelineTrack track, int index) =>
      PopupMenuButton<_TrackAction>(
        key: ValueKey('timeline-track-menu-${track.id}'),
        popUpAnimationStyle: AnimationStyle.noAnimation,
        tooltip: '图层选项 · ${track.label}',
        enabled: _canEdit,
        onSelected: (action) => _trackAction(track, action),
        itemBuilder: (_) => _trackItems(track, index),
        child: const SizedBox(
          width: 24,
          child: Icon(Icons.more_vert, size: 17),
        ),
      );

  Future<void> _showTrackMenu(
    Offset point,
    FrameWeaveTimelineTrack track,
  ) async {
    if (!_editableTrack(track)) return;
    final action = await _showAt(
      point,
      _trackItems(track, _project.tracks.indexOf(track)),
    );
    if (action != null) _trackAction(track, action);
  }

  List<PopupMenuEntry<_TrackAction>> _trackItems(
    FrameWeaveTimelineTrack track,
    int index,
  ) {
    final blocker = _removeBlocker(track);
    final movable = _movableTo(track).length;
    PopupMenuItem<_TrackAction> item(
      _TrackAction action,
      IconData icon,
      String label, {
      bool enabled = true,
    }) => PopupMenuItem(
      key: ValueKey('timeline-track-${action.name}-${track.id}'),
      value: action,
      enabled: enabled,
      height: 38,
      child: _menuLabel(icon, label),
    );
    return [
      item(_TrackAction.up, Icons.arrow_upward, '上移图层', enabled: index > 0),
      item(
        _TrackAction.down,
        Icons.arrow_downward,
        '下移图层',
        enabled: index < _project.tracks.length - 1,
      ),
      item(_TrackAction.rename, Icons.edit_outlined, '重命名图层'),
      if (widget.selectedIds.isNotEmpty)
        item(
          _TrackAction.receive,
          Icons.drive_file_move_outline,
          movable == 0 ? '无可移入的同类片段' : '移入所选${track.kind.label}片段 ($movable)',
          enabled: movable > 0,
        ),
      item(
        _TrackAction.remove,
        Icons.delete_outline,
        blocker ?? '删除空图层',
        enabled: blocker == null,
      ),
    ];
  }

  Widget _trackLabel(FrameWeaveTimelineTrack track, int index, bool selected) {
    Widget toggle(
      String name,
      String action,
      IconData icon,
      bool active,
      VoidCallback edit,
    ) => SizedBox(
      width: 24,
      child: IconButton(
        key: ValueKey('timeline-track-$name-${track.id}'),
        tooltip: '$action · ${track.label}',
        iconSize: 16,
        color: active ? const Color(0xffffc76f) : Colors.white70,
        padding: EdgeInsets.zero,
        onPressed: widget.lesson.readOnly
            ? null
            : () {
                if (_editableTrack(track)) _change(action, edit);
              },
        icon: Icon(icon),
      ),
    );
    return SizedBox(
      width: _labelWidth,
      child: Material(
        color: selected ? const Color(0xff354868) : const Color(0xff1a2330),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ReorderableDragStartListener(
              key: ValueKey('timeline-track-drag-${track.id}'),
              enabled: !widget.lesson.readOnly,
              index: index,
              child: const Tooltip(
                message: '上下拖动调整图层顺序',
                child: MouseRegion(
                  cursor: SystemMouseCursors.grab,
                  child: SizedBox(
                    width: 22,
                    child: Icon(
                      Icons.drag_indicator,
                      size: 17,
                      color: Colors.white54,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Semantics(
                key: ValueKey('timeline-track-${track.id}'),
                selected: selected,
                button: true,
                child: Tooltip(
                  message:
                      '${track.kind.label}图层 · ${track.label}\n点击选中，新增同类素材会放入此层',
                  child: InkWell(
                    onTap: () => widget.onSelectTrack(track.id),
                    child: Row(
                      children: [
                        Icon(
                          _trackIcon(track.kind),
                          size: 16,
                          color: selected
                              ? const Color(0xffffc76f)
                              : Colors.white70,
                        ),
                        const SizedBox(width: 4),
                        Expanded(
                          child: Text(
                            track.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: track.hidden
                                  ? Colors.white54
                                  : Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (track.kind.hasSound)
              toggle(
                'mute',
                track.muted ? '取消图层静音' : '静音图层',
                track.muted
                    ? Icons.volume_off_outlined
                    : Icons.volume_up_outlined,
                track.muted,
                () => track.muted = !track.muted,
              ),
            toggle(
              'visibility',
              track.hidden ? '显示图层' : '隐藏图层',
              track.hidden
                  ? Icons.visibility_off_outlined
                  : Icons.visibility_outlined,
              track.hidden,
              () => track.hidden = !track.hidden,
            ),
            _trackMenu(track, index),
          ],
        ),
      ),
    );
  }
}
