import 'timeline_models.dart';

typedef _Checkpoint = ({String label, BootcampTimelineProject project});

/// One checkpoint per completed command (not per pointer event). History belongs
/// to the lesson so changing views or courses doesn't lose undo/redo.
class TimelineHistory {
  TimelineHistory({this.limit = 60});
  final int limit;
  final List<_Checkpoint> _past = [];
  final List<_Checkpoint> _future = [];

  String? get undoLabel => _past.lastOrNull?.label;
  String? get redoLabel => _future.lastOrNull?.label;

  void record(String label, BootcampTimelineProject before) {
    _past.add((label: label, project: before));
    if (_past.length > limit) _past.removeAt(0);
    _future.clear();
  }

  BootcampTimelineProject? undo(BootcampTimelineProject current) =>
      _restore(current, _past, _future);

  BootcampTimelineProject? redo(BootcampTimelineProject current) =>
      _restore(current, _future, _past);

  BootcampTimelineProject? _restore(
    BootcampTimelineProject current,
    List<_Checkpoint> from,
    List<_Checkpoint> to,
  ) {
    if (from.isEmpty) return null;
    final entry = from.removeLast();
    to.add((label: entry.label, project: current.copy()));
    return entry.project;
  }

  void clear() {
    _past.clear();
    _future.clear();
  }
}
