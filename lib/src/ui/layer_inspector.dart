part of 'timeline_editor.dart';

extension _LayerInspector on _TimelineEditorState {
  Widget _libraryHeader() => Row(
    children: [
      const Expanded(
        child: Text(
          '素材库',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white70),
        ),
      ),
      TextButton.icon(
        key: const ValueKey('import-audio'),
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
        ),
        onPressed: () => _importMedia(FrameWeaveTimelineAssetKind.audio),
        icon: const Icon(Icons.library_music_outlined, size: 16),
        label: const Text('导入音频'),
      ),
      PopupMenuButton<FrameWeaveTimelineAssetKind>(
        key: const ValueKey('add-media'),
        tooltip: '导入视频、图片或新建文字、字幕',
        icon: const Icon(Icons.add, size: 20),
        popUpAnimationStyle: AnimationStyle.noAnimation,
        onSelected: _createMedia,
        itemBuilder: (_) => [
          for (final entry in const {
            FrameWeaveTimelineAssetKind.video: '导入视频（含原声）',
            FrameWeaveTimelineAssetKind.image: '导入图片',
            FrameWeaveTimelineAssetKind.text: '新建文字',
            FrameWeaveTimelineAssetKind.subtitle: '新建字幕',
          }.entries)
            PopupMenuItem(
              key: ValueKey('add-media-${entry.key.name}'),
              value: entry.key,
              child: Row(
                children: [
                  Icon(assetIcon(entry.key), size: 18),
                  const SizedBox(width: 10),
                  Text(entry.value),
                ],
              ),
            ),
        ],
      ),
    ],
  );

  void _editProperty(String label, VoidCallback update) {
    if (!_canEdit(_editVersion)) return;
    final before = project.copy();
    update();
    _clipChange(label, before);
  }

  Widget _trackInspector(FrameWeaveTimelineTrack track) => _section(
    'track',
    Text(
      '目标图层 · ${track.label}${track.hidden ? '（已隐藏）' : ''}',
      key: const ValueKey('target-track'),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, color: Color(0xffaebdff)),
    ),
    [
      if (track.kind.hasSound)
        _VolumeControl(
          key: ObjectKey(track),
          layer: true,
          muted: track.muted,
          volume: track.volume,
          onMute: () => _editProperty('图层静音', () => track.muted = !track.muted),
          onVolume: (gain) =>
              _editProperty('调整图层音量', () => track.volume = gain),
        ),
      if (track.kind == FrameWeaveTimelineTrackKind.text ||
          track.kind == FrameWeaveTimelineTrackKind.subtitle)
        TextButton.icon(
          key: const ValueKey('create-caption'),
          onPressed: () => _editCaption(
            FrameWeaveTimelineAssetKind.values.byName(track.kind.name),
          ),
          icon: const Icon(Icons.add, size: 15),
          label: Text('新建${track.kind.label}片段'),
        ),
    ],
  );

  Widget _clipControls(FrameWeaveTimelineClip clip) {
    final tracks = project.tracks
        .where((t) => t.kind == clip.trackKind)
        .toList();
    final assigned = project.trackFor(clip);
    final selected = project.clips
        .where((c) => _selectedIds.contains(c.id))
        .toList();
    final canMove = selected.every((c) => !c.locked && c.kind == clip.kind);
    final video = clip.kind == FrameWeaveTimelineAssetKind.video;
    final separated =
        video &&
        clip.muted &&
        TimelineEdits.alignedSound(project, clip) != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (tracks.length > 1)
          DropdownButton<String>(
            key: const ValueKey('clip-track'),
            value: assigned.id,
            isExpanded: true,
            items: [
              for (final t in tracks)
                DropdownMenuItem(
                  value: t.id,
                  child: Text(
                    '所在图层 · ${t.label}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
            ],
            onChanged: !canMove
                ? null
                : (id) {
                    if (id == null ||
                        !mounted ||
                        !project.tracks.contains(assigned) ||
                        selected.every((c) => project.trackFor(c).id == id)) {
                      return;
                    }
                    _editProperty('移动片段到图层', () {
                      TimelineEdits.moveToTrack(project, selected, id);
                      _selectedTrackId = id;
                    });
                  },
          ),
        if (clip.trackKind.hasSound)
          _VolumeControl(
            key: ObjectKey(clip),
            layer: false,
            muted: clip.muted,
            volume: clip.volume,
            onMute: clip.locked
                ? null
                : () => _editProperty('片段静音', () => clip.muted = !clip.muted),
            onVolume: clip.locked
                ? null
                : (gain) => _editProperty('调整片段音量', () => clip.volume = gain),
          ),
        if (video)
          OutlinedButton.icon(
            key: const ValueKey('detach-audio'),
            icon: const Icon(Icons.graphic_eq, size: 16),
            label: Text(separated ? '定位已分离的原声' : '分离原声'),
            onPressed: clip.locked || clip.path.isEmpty
                ? null
                : () => _detachAudio(clip),
          ),
        if (clip.kind == FrameWeaveTimelineAssetKind.text ||
            clip.kind == FrameWeaveTimelineAssetKind.subtitle)
          OutlinedButton.icon(
            key: const ValueKey('edit-caption'),
            icon: const Icon(Icons.edit_outlined, size: 16),
            label: Text('编辑${clip.trackKind.label}'),
            onPressed: clip.locked ? null : () => _editCaption(clip.kind, clip),
          ),
      ],
    );
  }

  Future<void> _editCaption(
    FrameWeaveTimelineAssetKind kind, [
    FrameWeaveTimelineClip? clip,
  ]) async {
    final version = _editVersion;
    final name = kind == FrameWeaveTimelineAssetKind.subtitle ? '字幕' : '文字';
    var text = clip?.text ?? clip?.label ?? '';
    final value = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text('${clip == null ? '新建' : '编辑'}$name'),
        content: TextFormField(
          key: const ValueKey('caption-input'),
          autofocus: true,
          minLines: 2,
          maxLines: 5,
          initialValue: text,
          decoration: InputDecoration(hintText: '输入$name内容'),
          onChanged: (v) => text = v,
          autovalidateMode: AutovalidateMode.onUserInteraction,
          validator: (v) => v == null || v.trim().isEmpty ? '请输入$name内容' : null,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              if (text.trim().isNotEmpty) Navigator.pop(dialog, text.trim());
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (!_canEdit(version) || value == null) return;
    if (clip == null) {
      await _addAsset(
        FrameWeaveTimelineAsset(
          id: '${kind.name}-${widget.lesson.slug}',
          label: value,
          kind: kind,
          path: '',
          exists: true,
        ),
      );
    } else if (!clip.locked &&
        project.clips.contains(clip) &&
        value != (clip.text ?? clip.label)) {
      _editProperty('编辑$name', () {
        clip.text = value;
        clip.label = value.split('\n').first;
      });
    }
  }
}

// Keep pointer updates local. One completed slider gesture is one history edit.
class _VolumeControl extends StatefulWidget {
  const _VolumeControl({
    super.key,
    required this.layer,
    required this.muted,
    required this.volume,
    required this.onMute,
    required this.onVolume,
  });
  final bool layer;
  final bool muted;
  final double volume;
  final VoidCallback? onMute;
  final ValueChanged<double>? onVolume;

  @override
  State<_VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends State<_VolumeControl> {
  double? _pending;

  @override
  Widget build(BuildContext context) {
    final scope = widget.layer ? 'layer' : 'clip';
    final label = widget.layer ? '图层' : '片段';
    final gain = _pending ?? widget.volume;
    final percent = '${(gain * 100).round()}%';
    return Row(
      children: [
        IconButton(
          key: ValueKey('$scope-mute'),
          tooltip: widget.muted ? '取消$label静音' : '$label静音',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 30, height: 34),
          onPressed: widget.onMute,
          icon: Icon(
            widget.muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
            color: widget.muted ? const Color(0xffffc76f) : null,
            size: 18,
          ),
        ),
        Text('$label音量', style: const TextStyle(fontSize: 11)),
        Expanded(
          child: Slider(
            key: ValueKey('$scope-volume'),
            value: gain,
            divisions: 100,
            label: percent,
            // Keep the end stops inside the slider's pointer hit area.
            onChanged: widget.onVolume == null
                ? null
                : (v) => setState(() => _pending = v),
            onChangeEnd: (value) {
              setState(() => _pending = null);
              if (widget.volume != value) widget.onVolume?.call(value);
            },
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(
            percent,
            textAlign: TextAlign.right,
            style: const TextStyle(
              fontSize: 11,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
