part of 'timeline_editor.dart';

extension _MediaEditor on _TimelineEditorState {
  // A pending picker or probe must not edit a replaced, undone or closed lesson.
  bool _canEdit(int version) =>
      mounted &&
      version == _editVersion &&
      !widget.suspended &&
      !widget.previewFullscreen &&
      !widget.lesson.readOnly;

  void _notice(String message) =>
      StudioNotice.show(context, message, error: true);

  void _createMedia(FrameWeaveTimelineAssetKind kind) {
    if (!_canEdit(_editVersion)) return;
    if (kind == FrameWeaveTimelineAssetKind.text ||
        kind == FrameWeaveTimelineAssetKind.subtitle) {
      _editCaption(kind);
    } else {
      _importMedia(kind);
    }
  }

  StudioAsset _fileAsset(
    FrameWeaveTimelineAssetKind kind,
    String path, {
    String? label,
  }) {
    // The picture and original sound can legitimately reference the same file.
    final known = widget.lesson.assets
        .where((asset) => asset.kind == kind && p.equals(asset.path, path))
        .firstOrNull;
    return StudioAsset(
      id:
          known?.id ??
          'import-${kind.name}-${DateTime.now().microsecondsSinceEpoch}',
      label: known?.label ?? label ?? p.basename(path),
      kind: kind,
      path: path,
      exists: true,
    );
  }

  void _rememberAsset(StudioAsset asset) {
    final lesson = widget.lesson;
    final found = lesson.assets.indexWhere((a) => a.id == asset.id);
    if (found == -1) {
      lesson.assets = [...lesson.assets, asset];
    } else if (!lesson.assets[found].exists) {
      lesson.assets = [...lesson.assets]..[found] = asset;
    }
  }

  Future<void> _importMedia(FrameWeaveTimelineAssetKind kind) async {
    final version = _editVersion;
    await _playback.pause();
    if (!_canEdit(version)) return;
    final extensions = StudioAsset.extensionsFor(kind);
    try {
      final path = await const MethodChannel(StudioIdentity.windowChannel)
          .invokeMethod<String>(
            'pickMedia',
            extensions.map((ext) => '*$ext').join(';'),
          );
      if (!_canEdit(version) || path == null || path.isEmpty) return;
      if (!extensions.contains(p.extension(path).toLowerCase())) {
        _notice(
          '请选择支持的${FrameWeaveTimelineTrackKind.values.byName(kind.name).label}文件。',
        );
        return;
      }
      final file = _fileAsset(kind, path);
      await _addAsset(file.toTimelineAsset(), imported: file);
    } on PlatformException catch (error) {
      if (_canEdit(version)) _notice('打开文件选择器失败：${error.message}');
    } on MissingPluginException {
      if (_canEdit(version)) _notice('请使用新版 Windows 桌面程序导入素材。');
    }
  }

  Future<void> _addAsset(
    FrameWeaveTimelineAsset asset, {
    StudioAsset? imported,
    FrameWeaveTimelineTrack? dropTrack,
    double? dropTime,
  }) async {
    final version = _editVersion;
    if (!_canEdit(version)) return;
    final target = dropTrack ?? _selectedTrack;
    final position = dropTime ?? _playhead;
    final isAudio = asset.kind == FrameWeaveTimelineAssetKind.audio;
    final isVideo = asset.kind == FrameWeaveTimelineAssetKind.video;
    final subtitle = asset.kind == FrameWeaveTimelineAssetKind.subtitle;
    final title = asset.kind == FrameWeaveTimelineAssetKind.text;
    final info = asset.trackKind.hasSound
        ? await _probe.inspect(asset.path)
        : null;
    if (!_canEdit(version)) return;
    if (dropTrack != null &&
        (dropTrack.hidden ||
            dropTrack.kind != asset.trackKind ||
            !project.tracks.contains(dropTrack) ||
            !position.isFinite ||
            position < 0 ||
            position >= project.durationSeconds ||
            !widget.lesson.assets.any(
              (item) =>
                  item.id == asset.id &&
                  item.path == asset.path &&
                  item.kind == asset.kind &&
                  (item.exists || title || subtitle),
            ))) {
      return;
    }
    if (info != null && isAudio && !info.hasAudio) {
      _notice('文件中没有可用的音频流。');
      return;
    }
    if (info != null && isVideo && (info.width <= 0 || info.height <= 0)) {
      _notice('文件中没有可用的视频画面。');
      return;
    }
    final seconds = isAudio
        ? info?.audioDurationSeconds ?? info?.durationSeconds
        : info?.durationSeconds;
    final length = seconds != null && seconds > 0 ? seconds : null;
    if (imported != null && asset.trackKind.hasSound && length == null) {
      _notice('无法读取媒体时长。请检查文件和 ffprobe。');
      return;
    }
    final before = project.copy();
    final firstMedia = !widget.lesson.hasDuration && length != null;
    if (firstMedia) {
      project.durationSeconds = length;
      if (isVideo && info != null) {
        project.canvasWidth = info.width;
        project.canvasHeight = info.height;
        if (info.fps > 0) project.fps = info.fps;
      }
    }
    // Trim the tail of a long source, not its insertion point.
    final start = firstMedia
        ? 0.0
        : position
              .clamp(
                0.0,
                math.max(
                  0.0,
                  project.durationSeconds -
                      FrameWeaveTimelineClip.minimumDuration,
                ),
              )
              .toDouble();
    final duration = math.min(
      project.durationSeconds - start,
      length ??
          (subtitle
              ? 3.0
              : title
              ? 5.0
              : 8.0),
    );
    final clip = FrameWeaveTimelineClip(
      id: 'clip-${DateTime.now().microsecondsSinceEpoch}',
      assetId: asset.id,
      label: asset.label,
      path: asset.path,
      kind: asset.kind,
      trackId: target?.kind == asset.trackKind ? target!.id : null,
      startSeconds: start,
      durationSeconds: duration,
      sourceDurationSeconds: length,
      sourceOutSeconds: length == null ? null : duration,
      text: title || subtitle ? asset.label : null,
      x: title || subtitle ? .05 : 0,
      y: subtitle
          ? .76
          : title
          ? .36
          : 0,
      width: title || subtitle ? .9 : 1,
      height: subtitle
          ? .2
          : title
          ? .28
          : 1,
    );
    TimelineEdits.addClip(project, clip, findFreeTrack: true);
    if (imported != null) _rememberAsset(imported);
    if (isVideo && info != null && info.hasAudio) {
      _splitSound(clip, info, target);
    }
    _selectIds({clip.id});
    _changed('添加素材', before);
    if (mounted && imported != null) {
      StudioNotice.show(context, '已导入 ${imported.label}');
    }
    // The old blank canvas may have been scrubbed past the entire new source.
    if (firstMedia) {
      await _seek(0);
    } else {
      await _playback.refresh();
    }
  }

  FrameWeaveTimelineClip _splitSound(
    FrameWeaveTimelineClip video,
    MediaInfo info,
    FrameWeaveTimelineTrack? target,
  ) {
    final asset = _fileAsset(
      FrameWeaveTimelineAssetKind.audio,
      video.path,
      label: '原声 · ${video.label}',
    );
    final length = info.audioDurationSeconds ?? info.durationSeconds;
    final sound = TimelineEdits.detachAudio(
      project,
      video,
      id: 'sound-${DateTime.now().microsecondsSinceEpoch}',
      assetId: asset.id,
      audioDurationSeconds: length > 0 ? length : null,
      trackId: target?.kind == FrameWeaveTimelineTrackKind.audio
          ? target!.id
          : null,
    );
    _rememberAsset(asset);
    return sound;
  }

  Future<void> _detachAudio(FrameWeaveTimelineClip video) async {
    if (video.locked) return;
    final aligned = TimelineEdits.alignedSound(project, video);
    if (aligned != null && video.muted) {
      _selectIds({aligned.id});
      return;
    }
    final version = _editVersion;
    final target = _selectedTrack;
    final path = video.path;
    final info = await _probe.inspect(path);
    if (!_canEdit(version) ||
        video.locked ||
        video.path != path ||
        !project.clips.contains(video) ||
        video != _selectedClip) {
      return;
    }
    if (info == null || !info.hasAudio) {
      _notice(info == null ? '无法读取原声。请检查源文件和 ffprobe。' : '视频中没有音频流。');
      return;
    }
    final before = project.copy();
    try {
      final sound = _splitSound(video, info, target);
      _selectIds({sound.id});
      _clipChange('分离原声', before);
    } on StateError catch (error) {
      _notice(error.message);
    }
  }
}
