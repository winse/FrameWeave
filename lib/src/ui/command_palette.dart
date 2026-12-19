import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// A snapshot for display. Resolve the id against live commands before running it.
class StudioCommand {
  const StudioCommand(
    this.id,
    this.group,
    this.title,
    this.run, {
    this.shortcut,
    this.alternate,
    this.disabledReason,
  });

  final String id;
  final String group;
  final String title;
  final VoidCallback run;
  final SingleActivator? shortcut;
  final SingleActivator? alternate;
  final String? disabledReason;
  bool get enabled => disabledReason == null;

  String get keys => [
    for (final key in [shortcut, alternate].nonNulls)
      [
        if (key.control) 'Ctrl',
        if (key.shift) 'Shift',
        if (key.alt) 'Alt',
        key.trigger == LogicalKeyboardKey.space
            ? 'Space'
            : key.trigger.keyLabel,
      ].join('+'),
  ].join(' / ');

  static bool get editingText =>
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<EditableText>() !=
      null;

  static KeyEventResult handle(
    KeyEvent event,
    Iterable<StudioCommand> commands,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final keyboard = HardwareKeyboard.instance;
    for (final command in commands) {
      if (command.shortcut?.accepts(event, keyboard) == true ||
          command.alternate?.accepts(event, keyboard) == true) {
        if (!command.enabled) return KeyEventResult.ignored;
        command.run();
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }
}

class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.commands, required this.help});
  final List<StudioCommand> commands;
  final bool help;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  static const _itemHeight = 50.0;
  final _scroll = ScrollController();
  final _query = TextEditingController();
  int _selected = -1;
  late List<StudioCommand> _matches;

  @override
  void initState() {
    super.initState();
    _filter('');
  }

  @override
  void dispose() {
    _query.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String query) {
    final words = query.toLowerCase().trim().split(RegExp(r'\s+'));
    _matches = widget.commands.where((item) {
      if (widget.help && item.shortcut == null) return false;
      final text = '${item.title} ${item.group} ${item.keys} ${item.id}'
          .toLowerCase();
      return words.every(text.contains);
    }).toList();
    _selected = _matches.indexWhere((item) => item.enabled);
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  void _move(int delta) {
    if (_selected < 0) return;
    var index = _selected;
    do {
      index = (index + delta) % _matches.length;
    } while (!_matches[index].enabled);
    setState(() => _selected = index);
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final top = index * _itemHeight;
    final offset = math.min(
      top,
      math.max(position.pixels, top + _itemHeight - position.viewportDimension),
    );
    _scroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
  }

  void _choose(int index) {
    if (index < 0 ||
        !_matches[index].enabled ||
        ModalRoute.isCurrentOf(context) != true) {
      return;
    }
    Navigator.pop(context, _matches[index].id);
  }

  @override
  Widget build(BuildContext context) => Dialog(
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    child: SizedBox(
      width: 560,
      height: 480,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 6, 8),
            child: Row(
              children: [
                Expanded(
                  child: Focus(
                    canRequestFocus: false,
                    onKeyEvent: (_, event) {
                      // Keep candidate selection and confirmation with the IME.
                      if (!_query.value.composing.isCollapsed) {
                        return KeyEventResult.skipRemainingHandlers;
                      }
                      if (event is KeyUpEvent) return KeyEventResult.ignored;
                      switch (event.logicalKey) {
                        case LogicalKeyboardKey.arrowDown:
                          _move(1);
                        case LogicalKeyboardKey.arrowUp:
                          _move(-1);
                        case LogicalKeyboardKey.enter:
                        case LogicalKeyboardKey.numpadEnter:
                          if (event is KeyDownEvent) _choose(_selected);
                        default:
                          return KeyEventResult.ignored;
                      }
                      return KeyEventResult.handled;
                    },
                    child: TextField(
                      controller: _query,
                      autofocus: true,
                      key: const ValueKey('command-query'),
                      decoration: InputDecoration(
                        prefixIcon: Icon(
                          widget.help ? Icons.keyboard : Icons.search,
                          size: 20,
                        ),
                        hintText: widget.help
                            ? '快捷键帮助 · 搜索操作或按键'
                            : '搜索命令、类别或快捷键',
                      ),
                      onChanged: (value) => setState(() => _filter(value)),
                      onSubmitted: (_) => _choose(_selected),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭 (Esc)',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: _matches.isEmpty
                ? const Center(child: Text('没有匹配的命令'))
                : ListView.builder(
                    controller: _scroll,
                    itemExtent: _itemHeight,
                    itemCount: _matches.length,
                    itemBuilder: (_, index) {
                      final item = _matches[index];
                      return InkWell(
                        key: ValueKey('command-${item.id}'),
                        onTap: item.enabled ? () => _choose(index) : null,
                        child: Ink(
                          color: index == _selected
                              ? const Color(0xff293957)
                              : Colors.transparent,
                          padding: const EdgeInsets.symmetric(horizontal: 18),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 62,
                                child: Text(
                                  item.group,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Color(0xffa4b6df),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: item.enabled
                                            ? Colors.white
                                            : Colors.white54,
                                      ),
                                    ),
                                    if (item.disabledReason case final reason?)
                                      Text(
                                        reason,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: Colors.white54,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              Text(
                                item.keys,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          const Divider(height: 1),
          const Padding(
            padding: EdgeInsets.all(10),
            child: Text(
              '↑ ↓ 选择      Enter 执行      Esc 关闭',
              style: TextStyle(fontSize: 12, color: Colors.white60),
            ),
          ),
        ],
      ),
    ),
  );
}
