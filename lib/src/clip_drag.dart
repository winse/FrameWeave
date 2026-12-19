import 'dart:math' as math;

import 'edit_commands.dart';
import 'timeline_models.dart';

enum ClipHandle { body, left, right }

/// An in-progress drag is a preview. A save, an autosave or a pointer cancel
/// must never see a half-applied trim. Commit updates the original objects once.
class ClipDrag {
  ClipDrag(this.project, Set<String> ids, this.anchor, this.handle)
    : _original = {
        for (final clip in project.clips)
          if (!clip.locked &&
              (handle == ClipHandle.body
                  ? ids.contains(clip.id)
                  : clip.id == anchor))
            clip.id: clip.copy(),
      };

  final FrameWeaveTimelineProject project;
  final String anchor;
  final ClipHandle handle;
  final Map<String, FrameWeaveTimelineClip> _original;
  final Map<String, FrameWeaveTimelineClip> preview = {};

  void update(
    double delta, {
    Iterable<double> targets = const [],
    double tolerance = 0,
  }) {
    final first = _original[anchor];
    if (first == null) return;
    final duration = project.durationSeconds;
    if (tolerance > 0 && delta != 0) {
      var best = tolerance;
      var adjustment = 0.0;
      final edges = [
        if (handle != ClipHandle.right) first.startSeconds,
        if (handle != ClipHandle.left) first.endSeconds,
      ];
      for (final target in targets) {
        for (final edge in edges) {
          final error = target - edge - delta;
          if (error.abs() < best) {
            adjustment = error;
            best = error.abs();
          }
        }
      }
      delta += adjustment;
    }
    preview.clear();
    if (delta == 0) return;
    if (handle == ClipHandle.body) {
      // Clamp the entire group, not each member, to preserve relative spacing.
      for (final clip in _original.values) {
        delta = delta.clamp(
          -clip.startSeconds,
          math.max(0.0, duration - clip.endSeconds),
        );
      }
      for (final clip in _original.values) {
        final next = clip.copy();
        TimelineEdits.move(next, clip.startSeconds + delta, duration);
        preview[clip.id] = next;
      }
    } else {
      final next = first.copy();
      TimelineEdits.trim(
        next,
        first.startSeconds + (handle == ClipHandle.left ? delta : 0),
        math.min(
          duration,
          first.endSeconds + (handle == ClipHandle.right ? delta : 0),
        ),
      );
      preview[anchor] = next;
    }
  }

  FrameWeaveTimelineProject? commit() {
    if (!preview.values.any((next) {
      final old = _original[next.id]!;
      return (next.startSeconds - old.startSeconds).abs() > 1e-8 ||
          (next.durationSeconds - old.durationSeconds).abs() > 1e-8;
    })) {
      return null;
    }
    final live = project.clips.where((c) => preview.containsKey(c.id)).toList();
    if (live.length != preview.length || live.any((c) => c.locked)) return null;
    final before = project.copy();
    for (final clip in live) {
      final next = preview[clip.id]!;
      clip.startSeconds = next.startSeconds;
      if (handle != ClipHandle.body) {
        clip
          ..durationSeconds = next.durationSeconds
          ..sourceInSeconds = next.sourceInSeconds
          ..sourceOutSeconds = next.sourceOutSeconds;
      }
    }
    return before;
  }
}
