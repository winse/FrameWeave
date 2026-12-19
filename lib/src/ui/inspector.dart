part of 'timeline_editor.dart';

extension _EditorInspector on _TimelineEditorState {
  Widget _inspectorPanel() => Container(
    padding: const EdgeInsets.fromLTRB(14, 15, 14, 12),
    decoration: const BoxDecoration(
      color: Color(0xff151c27),
      border: Border(left: BorderSide(color: Color(0xff283242))),
    ),
    child: ListView(
      children: [
        const Text(
          '素材库',
          style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white70),
        ),
        const SizedBox(height: 8),
        ...widget.lesson.timelineAssets.map(
          (asset) => Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: OutlinedButton.icon(
              key: ValueKey('asset-button-${asset.id}'),
              onPressed:
                  (!asset.exists &&
                      asset.kind != BootcampTimelineAssetKind.text)
                  ? null
                  : () => _addAsset(asset),
              icon: Icon(assetIcon(asset.kind), size: 15),
              label: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  asset.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
        ),
        const Divider(height: 22),
        if (widget.selectedScene != null) ...[
          _sceneInspector(widget.selectedScene!),
          const Divider(height: 22),
        ],
        if (project.annotations.isNotEmpty) ...[
          const Text(
            '标注列表',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: Colors.white70,
            ),
          ),
          const SizedBox(height: 5),
          ...project.annotations.map(
            (annotation) => Material(
              color: Colors.transparent,
              child: ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                selected: annotation == _selectedAnnotation,
                selectedTileColor: const Color(0xff2a3346),
                leading: Icon(
                  Icons.crop_free,
                  size: 17,
                  color: annotation == _selectedAnnotation
                      ? const Color(0xffffc76f)
                      : Colors.white54,
                ),
                title: Text(
                  annotation.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  '${formatTime(annotation.startSeconds)} – ${formatTime(annotation.endSeconds)}',
                  style: const TextStyle(fontSize: 11, color: Colors.white54),
                ),
                onTap: () {
                  _selectAnnotation(annotation);
                  if (!_isAnnotationVisible(annotation)) {
                    unawaited(_seek(annotation.startSeconds));
                  }
                },
              ),
            ),
          ),
          const Divider(height: 22),
        ],
        if (_selectedClip != null) _clipInspector(),
        if (_selectedAnnotation != null) _annotationInspector(),
        if (_selectedClip == null && _selectedAnnotation == null)
          const Text(
            '选择时间线中的 clip，或在预览中框选标注。',
            style: TextStyle(color: Colors.white54, height: 1.4),
          ),
      ],
    ),
  );

  Widget _clipInspector() {
    final clip = _selectedClip!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Clip · ${clip.label}',
          style: const TextStyle(fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        _Readout(
          label: '时间',
          value:
              '${formatTime(clip.startSeconds)} – ${formatTime(clip.endSeconds)}',
        ),
        _Readout(
          label: '源入点',
          value: '${clip.sourceInSeconds.toStringAsFixed(2)} s',
        ),
        _Readout(
          label: '源出点',
          value: '${clip.effectiveSourceOutSeconds.toStringAsFixed(2)} s',
        ),
        _Readout(
          label: '时长',
          value: '${clip.durationSeconds.toStringAsFixed(2)} s',
        ),
        const SizedBox(height: 8),
        const Text(
          '拖动两侧裁剪，拖动中间移动。Ctrl + 点击多选。',
          style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.35),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: clip.locked ? null : _removeClip,
            icon: const Icon(Icons.delete_outline, size: 16),
            label: const Text('删除 clip'),
          ),
        ),
      ],
    );
  }

  Widget _annotationInspector() => Column(
    key: const ValueKey('annotation-inspector'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('标注编辑', style: TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 9),
      TextField(
        key: const ValueKey('annotation-label-field'),
        controller: _labelController,
        decoration: const InputDecoration(labelText: '标签'),
      ),
      const SizedBox(height: 7),
      TextField(
        key: const ValueKey('annotation-note-field'),
        controller: _noteController,
        maxLines: 2,
        decoration: const InputDecoration(labelText: '说明'),
      ),
      const SizedBox(height: 9),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('annotation-start-field'),
              controller: _startController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '开始 (s)'),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              key: const ValueKey('annotation-end-field'),
              controller: _endController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '结束 (s)'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('annotation-x-field'),
              controller: _xController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'X'),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              key: const ValueKey('annotation-y-field'),
              controller: _yController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: 'Y'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      Row(
        children: [
          Expanded(
            child: TextField(
              key: const ValueKey('annotation-width-field'),
              controller: _widthController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '宽度'),
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              key: const ValueKey('annotation-height-field'),
              controller: _heightController,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(labelText: '高度'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 9),
      TextField(
        key: const ValueKey('annotation-instruction-field'),
        controller: _instructionController,
        maxLines: 2,
        decoration: const InputDecoration(labelText: '给 AI 的优化指令'),
      ),
      if (_annotationError != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Semantics(
            liveRegion: true,
            child: Text(
              _annotationError!,
              key: const ValueKey('annotation-validation-error'),
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: FilledButton(
              key: const ValueKey('apply-annotation-button'),
              onPressed: _applyAnnotation,
              child: const Text('应用修改'),
            ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: '删除标注',
            onPressed: _deleteAnnotation,
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      const SizedBox(height: 6),
      SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: () => _applyAnnotation(request: true),
          icon: const Icon(Icons.auto_awesome, size: 16),
          label: Text(
            _selectedAnnotation!.aiStatus == '已生成请求'
                ? '再次生成 AI 请求'
                : '生成 AI 请求',
          ),
        ),
      ),
    ],
  );

  Widget _sceneInspector(StudioScene scene) => Column(
    key: ValueKey('scene-inspector-${scene.id}'),
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          const Icon(
            Icons.account_tree_outlined,
            size: 17,
            color: Color(0xffffc76f),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              '场景 ${scene.number.toString().padLeft(2, '0')} · ${scene.title}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      const SizedBox(height: 7),
      _Readout(
        label: '范围',
        value:
            '${formatTime(scene.startSeconds)} – ${formatTime(scene.endSeconds)}',
      ),
      if (scene.objective.isNotEmpty) ...[
        const SizedBox(height: 7),
        const Text('目标', style: TextStyle(color: Colors.white54, fontSize: 11)),
        const SizedBox(height: 3),
        Text(
          scene.objective,
          style: const TextStyle(fontSize: 12, height: 1.35),
        ),
      ],
      if (scene.visualAnchor.isNotEmpty) ...[
        const SizedBox(height: 7),
        const Text(
          '视觉锚点',
          style: TextStyle(color: Colors.white54, fontSize: 11),
        ),
        const SizedBox(height: 3),
        Text(
          scene.visualAnchor,
          style: const TextStyle(fontSize: 12, height: 1.35),
        ),
      ],
      if (scene.subtitleHighlights.isNotEmpty) ...[
        const SizedBox(height: 7),
        const Text(
          '字幕锚点',
          style: TextStyle(color: Colors.white54, fontSize: 11),
        ),
        const SizedBox(height: 3),
        ...scene.subtitleHighlights
            .take(3)
            .map(
              (line) => Padding(
                padding: const EdgeInsets.only(bottom: 2),
                child: Text(
                  '• $line',
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ),
            ),
      ],
      const SizedBox(height: 7),
      Row(
        children: [
          Icon(
            scene.reviewIssueCount == 0
                ? Icons.check_circle_outline
                : Icons.warning_amber_rounded,
            size: 15,
            color: scene.reviewIssueCount == 0
                ? const Color(0xff7fd6a7)
                : const Color(0xffffc76f),
          ),
          const SizedBox(width: 6),
          Text(
            scene.reviewIssueCount == 0
                ? '暂无场景审核问题'
                : '审核问题 ${scene.reviewIssueCount} 项 · ${scene.reviewStatus.isEmpty ? '待查看' : scene.reviewStatus}',
            style: const TextStyle(color: Colors.white60, fontSize: 11),
          ),
        ],
      ),
    ],
  );
}

class _Readout extends StatelessWidget {
  const _Readout({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 58,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
        ),
        Expanded(child: Text(value, style: const TextStyle(fontSize: 12))),
      ],
    ),
  );
}
