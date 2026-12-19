import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'studio_layout.dart';

/// One flexible main area and a docked pane. Nest splits to keep the timeline
/// spanning the preview and inspector, whether docked above or below them.
class ResizableSplitView extends StatefulWidget {
  const ResizableSplitView({
    required this.layout,
    required this.pane,
    required this.side,
    required this.main,
    required this.defaultSize,
    required this.minSize,
    required this.minMainSize,
    this.maxSize = double.infinity,
    this.axis = Axis.horizontal,
    this.leading = false,
    this.fullscreen = false,
    super.key,
  });

  final StudioLayout layout;
  final StudioPane pane;
  final Widget side;
  final Widget main;
  final double Function(double available) defaultSize;
  final double minSize;
  final double minMainSize;
  final double maxSize;
  final Axis axis;
  final bool leading;
  final bool fullscreen;

  @override
  State<ResizableSplitView> createState() => _ResizableSplitViewState();
}

class _ResizableSplitViewState extends State<ResizableSplitView> {
  double? _dragSize;
  double _origin = 0;
  double _initial = 0;
  bool _hover = false;
  bool _focus = false;

  bool get _horizontal => widget.axis == Axis.horizontal;
  double _coordinate(Offset point) => _horizontal ? point.dx : point.dy;
  bool get _leading =>
      widget.leading !=
      (_horizontal ? widget.layout.sidesSwapped : widget.layout.timelineOnTop);
  int get _sign => _leading ? 1 : -1;

  @override
  void initState() {
    super.initState();
    widget.layout.addListener(_layoutChanged);
  }

  // A command may hide, move or resize a pane while the pointer is down.
  // Don't let the old gesture overwrite the new layout on pointer up.
  void _layoutChanged() => setState(() => _dragSize = null);

  @override
  void didUpdateWidget(ResizableSplitView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.layout != oldWidget.layout) {
      oldWidget.layout.removeListener(_layoutChanged);
      widget.layout.addListener(_layoutChanged);
    }
    if (widget.layout != oldWidget.layout ||
        widget.fullscreen != oldWidget.fullscreen ||
        widget.leading != oldWidget.leading ||
        widget.axis != oldWidget.axis) {
      _dragSize = null;
      _hover = _focus = false;
    }
  }

  @override
  void dispose() {
    widget.layout.removeListener(_layoutChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: _split);

  Widget _split(BuildContext context, BoxConstraints constraints) {
    final total = _horizontal ? constraints.maxWidth : constraints.maxHeight;
    final max = math.min(
      widget.maxSize,
      math.max(0.0, total - widget.minMainSize),
    );
    final min = math.min(widget.minSize, max);
    double clamp(double value) => value.clamp(min, max);
    final size = clamp(
      _dragSize ?? widget.layout.size(widget.pane) ?? widget.defaultSize(total),
    );
    final visible = !widget.fullscreen && widget.layout.visible(widget.pane);
    final side = Visibility(
      visible: visible,
      maintainState: true,
      child: SizedBox(
        key: ValueKey('pane-${widget.pane.name}'),
        width: _horizontal ? size : null,
        height: _horizontal ? null : size,
        child: widget.side,
      ),
    );
    final line = _leading ? size : total - size;
    return Stack(
      fit: StackFit.expand,
      children: [
        // Reverse the physical layout, not the child list. Both subtrees keep
        // their element slots, including the player and uncommitted text.
        Flex(
          direction: widget.axis,
          textDirection: _leading ? TextDirection.ltr : TextDirection.rtl,
          verticalDirection: _leading
              ? VerticalDirection.down
              : VerticalDirection.up,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            side,
            Expanded(child: widget.main),
          ],
        ),
        // The hit target straddles the boundary without taking layout space.
        if (visible && max > min)
          Positioned(
            left: _horizontal ? line - 6 : 0,
            top: _horizontal ? 0 : line - 6,
            width: _horizontal ? 12 : constraints.maxWidth,
            height: _horizontal ? constraints.maxHeight : 12,
            child: _divider(size, clamp),
          ),
      ],
    );
  }

  Widget _divider(double size, double Function(double) clamp) {
    final active = _hover || _focus || _dragSize != null;
    final label = widget.pane.label;
    void commit(double? value) => widget.layout.resize(widget.pane, value);
    void step(int direction) => commit(clamp(size + direction * 16));
    void start(DragStartDetails d) {
      _origin = _coordinate(d.globalPosition);
      _initial = size;
      setState(() => _dragSize = size);
    }

    void move(DragUpdateDetails d) {
      if (_dragSize == null) return;
      final delta = _coordinate(d.globalPosition) - _origin;
      setState(() => _dragSize = clamp(_initial + delta * _sign));
    }

    void end(DragEndDetails d) {
      final result = _dragSize;
      if (result == null) return;
      setState(() => _dragSize = null);
      if (result != _initial) commit(clamp(result));
    }

    void cancel() {
      if (_dragSize != null) setState(() => _dragSize = null);
    }

    Widget mark(double thickness, double length, Color color) => SizedBox(
      width: _horizontal ? thickness : length,
      height: _horizontal ? length : thickness,
      child: ColoredBox(color: color),
    );
    return Semantics(
      label: '调整$label大小',
      value: '${size.round()} 像素',
      increasedValue: '${clamp(size + 16).round()} 像素',
      decreasedValue: '${clamp(size - 16).round()} 像素',
      onIncrease: () => step(1),
      onDecrease: () => step(-1),
      child: FocusableActionDetector(
        key: ValueKey('split-${widget.pane.name}'),
        mouseCursor: _horizontal
            ? SystemMouseCursors.resizeColumn
            : SystemMouseCursors.resizeRow,
        onShowFocusHighlight: (value) => setState(() => _focus = value),
        onShowHoverHighlight: (value) => setState(() => _hover = value),
        shortcuts: {
          SingleActivator(
            _horizontal
                ? LogicalKeyboardKey.arrowLeft
                : LogicalKeyboardKey.arrowUp,
          ): VoidCallbackIntent(
            () => step(-_sign),
          ),
          SingleActivator(
            _horizontal
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowDown,
          ): VoidCallbackIntent(
            () => step(_sign),
          ),
          const SingleActivator(LogicalKeyboardKey.home): VoidCallbackIntent(
            () => commit(null),
          ),
        },
        actions: {VoidCallbackIntent: VoidCallbackAction()},
        child: Tooltip(
          message: '拖动调整$label · 双击恢复默认大小',
          waitDuration: const Duration(milliseconds: 650),
          child: Listener(
            onPointerCancel: (_) => cancel(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              dragStartBehavior: DragStartBehavior.down,
              onDoubleTap: () => commit(null),
              onHorizontalDragStart: _horizontal ? start : null,
              onHorizontalDragUpdate: _horizontal ? move : null,
              onHorizontalDragEnd: _horizontal ? end : null,
              onVerticalDragStart: _horizontal ? null : start,
              onVerticalDragUpdate: _horizontal ? null : move,
              onVerticalDragEnd: _horizontal ? null : end,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  mark(
                    active ? 3 : 1,
                    double.infinity,
                    active ? const Color(0xff859aff) : const Color(0xff303b4d),
                  ),
                  mark(
                    3,
                    28,
                    active ? const Color(0xffdce3ff) : const Color(0xff63728b),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
