part of 'workspace.dart';

class StudioLogoMark extends StatelessWidget {
  const StudioLogoMark({this.size = 22, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: CustomPaint(painter: _StudioLogoPainter()),
  );
}

class _StudioLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final radius = Radius.circular(size.width * .22);
    final background = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xff6e7cff), Color(0xff8e5bce)],
      ).createShader(rect);
    canvas.drawRRect(RRect.fromRectAndRadius(rect, radius), background);

    final line = Paint()
      ..color = Colors.white.withValues(alpha: .82)
      ..strokeWidth = size.width * .09
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final fill = Paint()..color = Colors.white.withValues(alpha: .94);
    final left = size.width * .25;
    final center = size.width * .5;
    final right = size.width * .75;
    final top = size.height * .26;
    final bottom = size.height * .74;
    canvas.drawLine(Offset(left, top), Offset(center, center), line);
    canvas.drawLine(Offset(center, center), Offset(right, top), line);
    canvas.drawLine(Offset(center, center), Offset(right, bottom), line);
    canvas.drawCircle(Offset(left, top), size.width * .11, fill);
    canvas.drawCircle(Offset(center, center), size.width * .12, fill);
    canvas.drawCircle(Offset(right, top), size.width * .11, fill);
    canvas.drawCircle(Offset(right, bottom), size.width * .11, fill);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _PerspectiveBar extends StatelessWidget {
  const _PerspectiveBar({
    required this.lesson,
    required this.view,
    required this.notice,
    required this.onViewChanged,
  });

  final StudioLesson lesson;
  final StudioView view;
  final String? notice;
  final ValueChanged<StudioView> onViewChanged;

  @override
  Widget build(BuildContext context) => Container(
    height: 58,
    padding: const EdgeInsets.symmetric(horizontal: 18),
    decoration: const BoxDecoration(
      border: Border(bottom: BorderSide(color: Color(0xff283242))),
    ),
    child: Row(
      children: [
        Expanded(
          flex: 3,
          child: Text(
            lesson.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
        ),
        const SizedBox(width: 16),
        _ViewButton(
          label: '模块',
          icon: Icons.dashboard_customize_outlined,
          selected: view == StudioView.modules,
          onPressed: () => onViewChanged(StudioView.modules),
        ),
        const SizedBox(width: 6),
        _ViewButton(
          label: '课程 + 时间',
          icon: Icons.view_timeline_outlined,
          selected: view == StudioView.timeline,
          onPressed: () => onViewChanged(StudioView.timeline),
        ),
        const SizedBox(width: 16),
        Expanded(
          flex: 2,
          child: Tooltip(
            message: notice ?? '',
            child: Text(
              notice ?? '',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: const TextStyle(color: Colors.white54, fontSize: 12),
            ),
          ),
        ),
      ],
    ),
  );
}

class _ViewButton extends StatelessWidget {
  const _ViewButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: onPressed,
    icon: Icon(icon, size: 16),
    label: Text(label),
    style: TextButton.styleFrom(
      foregroundColor: selected ? Colors.white : Colors.white60,
      backgroundColor: selected ? const Color(0xff354361) : Colors.transparent,
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
    ),
  );
}

class _LessonRail extends StatelessWidget {
  const _LessonRail({
    required this.lessons,
    required this.selected,
    required this.selectedSceneId,
    required this.onSelected,
    required this.onSceneSelected,
  });

  final List<StudioLesson> lessons;
  final int selected;
  final String? selectedSceneId;
  final ValueChanged<int> onSelected;
  final ValueChanged<String> onSceneSelected;

  @override
  Widget build(BuildContext context) => Container(
    width: 280,
    decoration: const BoxDecoration(
      color: Color(0xff141a23),
      border: Border(right: BorderSide(color: Color(0xff283242))),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 12, 10),
          child: Text(
            '课程',
            style: TextStyle(
              color: Colors.white70,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: lessons.length,
            itemBuilder: (context, index) {
              final lesson = lessons[index];
              final isSelected = index == selected;
              final structure = isSelected ? lesson.courseStructure : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    onTap: () => onSelected(index),
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                      color: isSelected
                          ? const Color(0xff283552)
                          : Colors.transparent,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 27,
                            child: Text(
                              lesson.number.toString().padLeft(2, '0'),
                              style: TextStyle(
                                color: isSelected
                                    ? const Color(0xffb8c3ff)
                                    : Colors.white38,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: Text(
                              lesson.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: isSelected
                                    ? Colors.white
                                    : Colors.white70,
                                fontSize: 12.5,
                                height: 1.25,
                              ),
                            ),
                          ),
                          if (lesson.readOnly)
                            const Tooltip(
                              message: '课程文件只读',
                              child: Icon(
                                Icons.lock_outline,
                                size: 14,
                                color: Colors.orange,
                              ),
                            )
                          else if (!lesson.hasDuration)
                            const Tooltip(
                              message: '时长未知，不计入总时长',
                              child: Icon(
                                Icons.timer_off_outlined,
                                size: 14,
                                color: Colors.white38,
                              ),
                            ),
                          if (lesson.dirty)
                            const Padding(
                              padding: EdgeInsets.only(left: 5, top: 3),
                              child: Icon(
                                Icons.circle,
                                size: 6,
                                color: Color(0xffffc76f),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (structure != null && structure.scenes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(17, 5, 8, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            '场景',
                            style: TextStyle(
                              color: Colors.white38,
                              fontSize: 10,
                              letterSpacing: .5,
                            ),
                          ),
                          const SizedBox(height: 4),
                          ...structure.parts.map(
                            (part) => _PartSceneGroup(
                              part: part,
                              scenes: structure.scenes
                                  .where(
                                    (scene) => part.sceneIds.contains(scene.id),
                                  )
                                  .toList(),
                              selectedSceneId: selectedSceneId,
                              onSceneSelected: onSceneSelected,
                            ),
                          ),
                          if (structure.parts.isEmpty)
                            ...structure.scenes.map(
                              (scene) => _SceneNavTile(
                                scene: scene,
                                selected: scene.id == selectedSceneId,
                                onTap: () => onSceneSelected(scene.id),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );
}

class _PartSceneGroup extends StatelessWidget {
  const _PartSceneGroup({
    required this.part,
    required this.scenes,
    required this.selectedSceneId,
    required this.onSceneSelected,
  });

  final StudioPart part;
  final List<StudioScene> scenes;
  final String? selectedSceneId;
  final ValueChanged<String> onSceneSelected;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.only(top: 7, bottom: 3),
        child: Text(
          'Part ${part.number} · ${part.title}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xff9cadff),
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      ...scenes.map(
        (scene) => _SceneNavTile(
          scene: scene,
          selected: scene.id == selectedSceneId,
          onTap: () => onSceneSelected(scene.id),
        ),
      ),
    ],
  );
}

class _SceneNavTile extends StatelessWidget {
  const _SceneNavTile({
    required this.scene,
    required this.selected,
    required this.onTap,
  });

  final StudioScene scene;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    key: ValueKey('scene-nav-${scene.id}'),
    onTap: onTap,
    child: Container(
      padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
      margin: const EdgeInsets.only(bottom: 2),
      decoration: BoxDecoration(
        color: selected ? const Color(0xff354361) : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            scene.number.toString().padLeft(2, '0'),
            style: TextStyle(
              color: selected ? const Color(0xffffc76f) : Colors.white38,
              fontSize: 10,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  scene.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? Colors.white : Colors.white70,
                    fontSize: 11,
                    height: 1.2,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${formatTime(scene.startSeconds)} – ${formatTime(scene.endSeconds)}',
                  style: const TextStyle(color: Colors.white38, fontSize: 9.5),
                ),
              ],
            ),
          ),
          if (scene.reviewIssueCount > 0)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 1),
              child: Icon(
                Icons.warning_amber_rounded,
                size: 13,
                color: scene.reviewStatus == 'approved'
                    ? Colors.white38
                    : const Color(0xffffc76f),
              ),
            ),
        ],
      ),
    ),
  );
}

class _ModulesView extends StatelessWidget {
  const _ModulesView({required this.lesson});

  final StudioLesson lesson;

  @override
  Widget build(BuildContext context) {
    final present = lesson.assets.where((asset) => asset.exists).length;
    final preview = lesson.metadataExtras['latestPreview'] is Map
        ? Map<String, dynamic>.from(
            lesson.metadataExtras['latestPreview'] as Map,
          )
        : const <String, dynamic>{};
    final visualVersion =
        lesson.metadataExtras['visualVersion']?.toString() ?? '未建立';
    final scriptVersion =
        lesson.metadataExtras['scriptVersion']?.toString() ?? '未建立';
    final subtitleMode = preview['mode']?.toString() ?? '未记录';
    final previewPath = preview['videoPath']?.toString() ?? '未记录';
    final subtitlePath = preview['subtitlePath']?.toString() ?? '未记录';
    return SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            lesson.title,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Text(
            '素材 $present/${lesson.assets.length} · 时间线 ${lesson.timeline.clips.length} 个 clip · 标注 ${lesson.timeline.annotations.length} 个',
            style: const TextStyle(color: Colors.white54),
          ),
          const SizedBox(height: 22),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xff142437),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xff31577f)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '当前 PPT 对齐预览',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 18,
                  runSpacing: 6,
                  children: [
                    Text('脚本 $scriptVersion'),
                    Text('PPT $visualVersion'),
                    Text('字幕 $subtitleMode'),
                    const Text('状态 需要人工复核'),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  '视频：$previewPath',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
                const SizedBox(height: 4),
                Text(
                  '外挂字幕：$subtitlePath',
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: lesson.assets
                .map((asset) => _AssetCard(asset: asset))
                .toList(),
          ),
        ],
      ),
    );
  }
}

class _AssetCard extends StatelessWidget {
  const _AssetCard({required this.asset});

  final StudioAsset asset;

  @override
  Widget build(BuildContext context) => Container(
    width: 270,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: const Color(0xff1b2330),
      borderRadius: BorderRadius.circular(10),
      border: Border.all(color: const Color(0xff2a3749)),
    ),
    child: Row(
      children: [
        Icon(
          assetIcon(asset.kind),
          color: asset.exists ? const Color(0xff9cadff) : Colors.white30,
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(asset.label, maxLines: 1, overflow: TextOverflow.ellipsis),
              const SizedBox(height: 4),
              Text(
                asset.exists ? '已找到' : '缺失',
                style: TextStyle(
                  color: asset.exists
                      ? const Color(0xff7fd6a7)
                      : Colors.white38,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _ErrorPanel extends StatelessWidget {
  const _ErrorPanel({required this.error, required this.onRetry});

  final String error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Container(
      width: 650,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: const Color(0xff241c22),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.error_outline, color: Color(0xffff9c9c), size: 30),
          const SizedBox(height: 12),
          Text(error, textAlign: TextAlign.center),
          const SizedBox(height: 18),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('重新加载'),
          ),
        ],
      ),
    ),
  );
}
