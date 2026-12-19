import 'dart:async';

import 'package:flutter/material.dart';

/// One transient message per window, above the timeline and outside its layout.
class StudioNotice extends StatefulWidget {
  const StudioNotice._(this.message, this.error, this.dismiss);

  final String message;
  final bool error;
  final VoidCallback dismiss;
  static final _current = Expando<OverlayEntry>();

  static void show(BuildContext context, String message, {bool error = false}) {
    if (!context.mounted) return;
    final overlay = Overlay.of(context, rootOverlay: true);
    _current[overlay]
      ?..remove()
      ..dispose();

    late final OverlayEntry entry;
    void dismiss() {
      if (_current[overlay] != entry) return;
      _current[overlay] = null;
      entry
        ..remove()
        ..dispose();
    }

    entry = OverlayEntry(
      builder: (_) => StudioNotice._(message, error, dismiss),
    );
    _current[overlay] = entry;
    overlay.insert(entry);
  }

  @override
  State<StudioNotice> createState() => _StudioNoticeState();
}

class _StudioNoticeState extends State<StudioNotice> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(Duration(seconds: widget.error ? 6 : 3), widget.dismiss);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Positioned(
      top: 46,
      left: 12,
      right: 12,
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Material(
            color: colors.surfaceContainerHighest,
            elevation: 6,
            borderRadius: BorderRadius.circular(8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(width: 12),
                Icon(
                  widget.error ? Icons.error_outline : Icons.info_outline,
                  color: widget.error ? colors.error : colors.primary,
                  size: 18,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      widget.message,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                IconButton(
                  tooltip: '关闭提示',
                  onPressed: widget.dismiss,
                  icon: const Icon(Icons.close, size: 16),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
