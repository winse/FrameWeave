import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../studio_identity.dart';
import '../workspace_store.dart';

enum StudioPane {
  courses('课程栏', Icons.view_sidebar_outlined),
  inspector('素材与属性', Icons.tune),
  tracks('时间线面板', Icons.view_timeline_outlined);

  const StudioPane(this.label, this.icon);
  final String label;
  final IconData icon;
}

enum InspectorTab { combined, assets, properties }

enum StudioPreset {
  editing('剪辑', Icons.movie_edit),
  subtitles('字幕', Icons.subtitles_outlined),
  audio('音频', Icons.graphic_eq),
  review('审核', Icons.rate_review_outlined);

  const StudioPreset(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// Only explicit layout choices are saved. A small screen or fullscreen preview
/// can temporarily override them without changing the next window's layout.
class StudioLayout extends ChangeNotifier {
  StudioLayout([this.file]) {
    var source = file;
    if (source == null) return;
    try {
      // Read the previous profile on first use. Writes always target `file`.
      if (p.basename(source.path) == 'layout.json' &&
          p.basename(source.parent.path) == StudioIdentity.profile &&
          !source.existsSync()) {
        source = File(
          p.join(
            source.parent.parent.path,
            'BootcampVideoStudio',
            'layout.json',
          ),
        );
      }
      final data = jsonDecode(source.readAsStringSync());
      if (data is! Map) return;
      _sidesSwapped = data['sidesSwapped'] == true;
      _timelineOnTop = data['timelineOnTop'] == true;
      _inspectorTab = InspectorTab.values.firstWhere(
        (tab) => tab.name == data['inspectorTab'],
        orElse: () => InspectorTab.combined,
      );
      for (final pane in StudioPane.values) {
        final settings = data[pane.name];
        if (settings is! Map) continue;
        final size = settings['size'];
        if (size is num && size.isFinite && size > 0) {
          _sizes[pane] = size.toDouble();
        }
        if (settings['hidden'] == true) _hidden.add(pane);
      }
    } on FileSystemException {
      // First launch or inaccessible local profile: use the responsive layout.
    } on FormatException {
      // A damaged preference must not prevent opening the editor.
    }
  }

  static File? get localFile {
    final folder = Platform.environment['LOCALAPPDATA'];
    if (folder == null || folder.isEmpty) return null;
    return File(p.join(folder, StudioIdentity.profile, 'layout.json'));
  }

  final File? file;
  final _sizes = <StudioPane, double>{};
  final _hidden = <StudioPane>{};
  Future<void> _pending = Future.value();
  Future<void> get saved => _pending;

  bool _sidesSwapped = false;
  bool _timelineOnTop = false;
  InspectorTab _inspectorTab = InspectorTab.combined;

  bool get sidesSwapped => _sidesSwapped;
  bool get timelineOnTop => _timelineOnTop;
  InspectorTab get inspectorTab => _inspectorTab;
  double? size(StudioPane pane) => _sizes[pane];
  bool visible(StudioPane pane) => !_hidden.contains(pane);

  void swapSides() {
    _sidesSwapped = !_sidesSwapped;
    _changed();
  }

  void flipTimeline() {
    _timelineOnTop = !_timelineOnTop;
    _changed();
  }

  void selectTab(InspectorTab tab) {
    if (_inspectorTab == tab) return;
    _inspectorTab = tab;
    _changed();
  }

  void resize(StudioPane pane, double? size) {
    if (size == _sizes[pane]) return;
    if (size == null) {
      _sizes.remove(pane);
    } else {
      _sizes[pane] = size;
    }
    _changed();
  }

  void toggle(StudioPane pane) {
    if (!_hidden.remove(pane)) _hidden.add(pane);
    _changed();
  }

  void _defaults() {
    _sizes.clear();
    _hidden.clear();
    _sidesSwapped = false;
    _timelineOnTop = false;
    _inspectorTab = InspectorTab.combined;
  }

  void reset() {
    _defaults();
    _changed();
  }

  // A preset is a single layout change, not a mode. Save its concrete values
  // so that subsequent manual adjustments survive restarting the editor.
  void applyPreset(StudioPreset preset) {
    _defaults();
    switch (preset) {
      case StudioPreset.editing:
        _sizes[StudioPane.courses] = 240;
        _sizes[StudioPane.inspector] = 320;
        _sizes[StudioPane.tracks] = 300;
      case StudioPreset.subtitles:
        _hidden.add(StudioPane.courses);
        _sizes[StudioPane.inspector] = 380;
        _sizes[StudioPane.tracks] = 220;
        _inspectorTab = InspectorTab.properties;
        _sidesSwapped = true;
      case StudioPreset.audio:
        _hidden.add(StudioPane.courses);
        _sizes[StudioPane.inspector] = 320;
        _sizes[StudioPane.tracks] = 400;
        _inspectorTab = InspectorTab.properties;
        _timelineOnTop = true;
      case StudioPreset.review:
        _hidden.add(StudioPane.inspector);
        _sizes[StudioPane.courses] = 260;
        _sizes[StudioPane.tracks] = 200;
    }
    _changed();
  }

  void _changed() {
    notifyListeners();
    final target = file;
    if (target == null) return;
    final snapshot = {
      if (_sidesSwapped) 'sidesSwapped': true,
      if (_timelineOnTop) 'timelineOnTop': true,
      if (_inspectorTab != InspectorTab.combined)
        'inspectorTab': _inspectorTab.name,
      for (final pane in StudioPane.values)
        pane.name: {'size': ?_sizes[pane], if (!visible(pane)) 'hidden': true},
    };
    _pending = _pending.then((_) async {
      try {
        await WorkspaceStore().writeJson(target, snapshot);
      } on FileSystemException catch (error) {
        debugPrint('无法保存本机布局：$error');
      }
    });
  }
}

class StudioLayoutMenu extends StatelessWidget {
  const StudioLayoutMenu({
    required this.layout,
    required this.editing,
    super.key,
  });

  final StudioLayout layout;
  final bool editing;

  PopupMenuItem<VoidCallback> _item(
    String id,
    IconData icon,
    String label,
    VoidCallback action, {
    bool checked = false,
  }) => PopupMenuItem(
    key: ValueKey(id),
    value: action,
    height: 36,
    child: Row(
      children: [
        Icon(icon, size: 17),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
        if (checked) const Icon(Icons.check, size: 17),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => PopupMenuButton<VoidCallback>(
    key: const ValueKey('workspace-layout'),
    tooltip: '面板布局',
    icon: const Icon(Icons.space_dashboard_outlined, size: 18),
    onSelected: (action) => action(),
    itemBuilder: (_) => [
      for (final pane in StudioPane.values)
        if (editing || pane == StudioPane.courses)
          _item(
            'toggle-${pane.name}',
            pane.icon,
            pane.label,
            () => layout.toggle(pane),
            checked: layout.visible(pane),
          ),
      const PopupMenuDivider(height: 8),
      _item(
        'swap-sides',
        Icons.swap_horiz,
        editing ? '交换左右面板' : (layout.sidesSwapped ? '课程栏移至左侧' : '课程栏移至右侧'),
        layout.swapSides,
      ),
      if (editing) ...[
        _item(
          'flip-timeline',
          Icons.swap_vert,
          layout.timelineOnTop ? '时间线移至底部' : '时间线移至顶部',
          layout.flipTimeline,
        ),
        const PopupMenuDivider(height: 8),
        for (final preset in StudioPreset.values)
          _item(
            'preset-${preset.name}',
            preset.icon,
            '预设 · ${preset.label}',
            () => layout.applyPreset(preset),
          ),
      ],
      const PopupMenuDivider(height: 8),
      _item('reset-layout', Icons.restart_alt, '恢复默认布局', layout.reset),
    ],
  );
}
