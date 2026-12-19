import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../timeline_models.dart';
import 'asset_thumbnail.dart';
import 'common.dart';

class AssetBrowser extends StatefulWidget {
  const AssetBrowser({super.key, required this.assets, required this.onAdd});

  final List<FrameWeaveTimelineAsset> assets;
  final ValueChanged<FrameWeaveTimelineAsset> onAdd;

  @override
  State<AssetBrowser> createState() => _AssetBrowserState();
}

enum _AssetAction { add, details }

bool _available(FrameWeaveTimelineAsset asset) =>
    asset.exists ||
    asset.kind == FrameWeaveTimelineAssetKind.text ||
    asset.kind == FrameWeaveTimelineAssetKind.subtitle;

class _AssetBrowserState extends State<AssetBrowser> {
  static const _pageSize = 12;
  final _search = TextEditingController();
  final _focus = FocusNode();
  FrameWeaveTimelineAssetKind? _kind;
  int _limit = _pageSize;

  @override
  void dispose() {
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _clear({bool resetKind = false}) {
    setState(() {
      _search.clear();
      if (resetKind) _kind = null;
      _limit = _pageSize;
    });
    _focus.requestFocus();
  }

  KeyEventResult _searchKey(FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.tab || !_focus.hasFocus) {
      return KeyEventResult.ignored;
    }
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape &&
        _search.value.composing.isCollapsed) {
      _search.text.isEmpty ? _focus.unfocus() : _clear();
      return KeyEventResult.handled;
    }
    // Native text input / IME still receives unhandled keys, not the editor.
    return KeyEventResult.skipRemainingHandlers;
  }

  Widget _filters() => Row(
    children: [
      Expanded(
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: _searchKey,
          child: DefaultTextEditingShortcuts(
            child: TextField(
              key: const ValueKey('asset-search'),
              controller: _search,
              focusNode: _focus,
              textInputAction: TextInputAction.search,
              onChanged: (_) => setState(() => _limit = _pageSize),
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                isDense: true,
                hintText: '搜索素材',
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                prefixIcon: const Icon(Icons.search, size: 16),
                prefixIconConstraints: const BoxConstraints.tightFor(width: 26),
                suffixIconConstraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: '清除素材搜索',
                        padding: EdgeInsets.zero,
                        onPressed: _clear,
                        icon: const Icon(Icons.close, size: 15),
                      ),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(width: 6),
      PopupMenuButton<String>(
        key: const ValueKey('asset-kind'),
        tooltip: '筛选素材类型',
        initialValue: _kind?.name ?? 'all',
        popUpAnimationStyle: AnimationStyle.noAnimation,
        onSelected: (name) => setState(() {
          _kind = name == 'all'
              ? null
              : FrameWeaveTimelineAssetKind.values.byName(name);
          _limit = _pageSize;
        }),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'all', child: Text('全部素材')),
          for (final kind in FrameWeaveTimelineAssetKind.values)
            PopupMenuItem(
              key: ValueKey('asset-kind-${kind.name}'),
              value: kind.name,
              child: Row(
                children: [
                  Icon(assetIcon(kind), size: 16),
                  const SizedBox(width: 8),
                  Text(
                    FrameWeaveTimelineTrackKind.values.byName(kind.name).label,
                  ),
                ],
              ),
            ),
        ],
        child: SizedBox(
          width: 54,
          height: 32,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              children: [
                Text(
                  _kind == null
                      ? '全部'
                      : FrameWeaveTimelineTrackKind.values
                            .byName(_kind!.name)
                            .label,
                  style: const TextStyle(fontSize: 12),
                ),
                const Icon(Icons.arrow_drop_down, size: 18),
              ],
            ),
          ),
        ),
      ),
    ],
  );

  Future<void> _menu(FrameWeaveTimelineAsset asset, Offset position) async {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final action = await showMenu<_AssetAction>(
      context: context,
      position: RelativeRect.fromSize(
        overlay.globalToLocal(position) & Size.zero,
        overlay.size,
      ),
      popUpAnimationStyle: AnimationStyle.noAnimation,
      items: [
        PopupMenuItem(
          value: _AssetAction.add,
          enabled: _available(asset),
          child: const Text('添加到播放头'),
        ),
        const PopupMenuItem(value: _AssetAction.details, child: Text('查看素材信息')),
      ],
    );
    if (!mounted || action == null) return;
    // The inspector can update while the menu is open. Never add a stale item.
    final current = widget.assets
        .where(
          (a) =>
              a.id == asset.id &&
              a.kind == asset.kind &&
              a.path == asset.path &&
              a.label == asset.label,
        )
        .firstOrNull;
    if (current == null) return;
    if (action == _AssetAction.add) {
      if (_available(current)) widget.onAdd(current);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: const Text('素材信息'),
        content: SelectableText(
          [
            current.label,
            '类型：${current.trackKind.label}',
            if (current.path.isNotEmpty) '路径：${current.path}',
            if (!_available(current)) '文件缺失',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Widget _row(FrameWeaveTimelineAsset asset) {
    final enabled = _available(asset);
    final button = OutlinedButton.icon(
      key: ValueKey('asset-button-${asset.id}'),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        minimumSize: const Size(0, 36),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: enabled ? () => widget.onAdd(asset) : null,
      icon: enabled
          ? AssetThumbnail(asset: asset)
          : const Icon(Icons.broken_image_outlined, size: 16),
      label: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          enabled ? asset.label : '缺失 · ${asset.label}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 12),
        ),
      ),
    );
    return Padding(
      key: ValueKey('asset-row-${asset.id}'),
      padding: const EdgeInsets.only(top: 5),
      child: GestureDetector(
        onSecondaryTapUp: (event) => _menu(asset, event.globalPosition),
        child: Tooltip(
          message:
              '${asset.trackKind.label} · ${asset.label}${enabled ? '' : '（文件缺失）'}',
          child: !enabled
              ? button
              : Draggable<FrameWeaveTimelineAsset>(
                  data: asset,
                  dragAnchorStrategy: pointerDragAnchorStrategy,
                  allowedButtonsFilter: (buttons) => buttons == kPrimaryButton,
                  feedback: Transform.translate(
                    offset: const Offset(10, 10),
                    child: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        constraints: const BoxConstraints(maxWidth: 200),
                        padding: const EdgeInsets.all(8),
                        child: Text(
                          asset.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  child: button,
                ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final matches = widget.assets
        .where(
          (asset) =>
              (_kind == null || _kind == asset.kind) &&
              (query.isEmpty ||
                  asset.label.toLowerCase().contains(query) ||
                  asset.path.toLowerCase().contains(query)),
        )
        .take(_limit + 1)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _filters(),
        for (final asset in matches.take(_limit)) _row(asset),
        if (matches.length > _limit)
          TextButton(
            key: const ValueKey('asset-show-more'),
            onPressed: () => setState(() => _limit += _pageSize),
            child: const Text('显示更多素材'),
          ),
        if (matches.isEmpty) ...[
          const SizedBox(height: 10),
          Text(
            widget.assets.isEmpty ? '暂无素材' : '未找到匹配素材',
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 12),
          ),
          if (_kind != null || _search.text.isNotEmpty)
            TextButton(
              onPressed: () => _clear(resetKind: true),
              child: const Text('清空筛选'),
            ),
        ],
      ],
    );
  }
}
