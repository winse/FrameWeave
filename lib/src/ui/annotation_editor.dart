part of 'timeline_editor.dart';

extension _AnnotationEditor on _TimelineEditorState {
  void _syncAnnotationFields(
    FrameWeaveAnnotationRegion annotation, {
    bool syncInstruction = true,
  }) {
    _annotationError = null;
    _labelController.text = annotation.label;
    _noteController.text = annotation.note;
    // Editable numbers must round-trip even when only the note changes.
    _startController.text = annotation.startSeconds.toString();
    _endController.text = annotation.endSeconds.toString();
    _xController.text = annotation.x.toString();
    _yController.text = annotation.y.toString();
    _widthController.text = annotation.width.toString();
    _heightController.text = annotation.height.toString();
    if (syncInstruction) {
      _instructionController.text = _instructionFor(annotation);
    }
  }

  String _instructionFor(FrameWeaveAnnotationRegion annotation) {
    if (annotation.aiInstruction.trim().isNotEmpty) {
      return annotation.aiInstruction;
    }
    for (final request in project.aiRequests.reversed) {
      if (request.annotationId == annotation.id &&
          request.instruction.trim().isNotEmpty) {
        return request.instruction;
      }
    }
    return annotation.note;
  }

  void _selectAnnotation(FrameWeaveAnnotationRegion annotation) {
    if (_layout.inspectorTab == InspectorTab.assets) {
      _layout.selectTab(InspectorTab.properties);
    }
    _showInspectorTop();
    _redraw(() {
      _collapsed.remove('annotation');
      _selectedAnnotation = annotation;
      _selectedTrackId = null;
      _selectedIds.clear();
      _syncAnnotationFields(annotation);
    });
  }

  bool _isAnnotationVisible(FrameWeaveAnnotationRegion annotation) =>
      annotation.isVisibleAt(_playhead);

  Rect _annotationRect(FrameWeaveAnnotationRegion annotation, Size size) {
    final frame = annotation == _selectedAnnotation
        ? _draggedAnnotation ?? annotation
        : annotation;
    return Rect.fromLTWH(
      frame.x * size.width,
      frame.y * size.height,
      frame.width * size.width,
      frame.height * size.height,
    );
  }

  void _beginAnnotationPointerGesture(
    FrameWeaveAnnotationRegion annotation,
    PointerDownEvent event,
    Size canvasSize,
  ) {
    if (_annotationPointer != null) return;
    _selectAnnotation(annotation);
    _annotationPointer = event.pointer;
    _draggedAnnotation = annotation.copy();
    _annotationGestureStartGlobal = event.position;
    final bounds = _annotationRect(annotation, canvasSize);
    _annotationDragMode =
        event.localPosition.dx >= bounds.width - 16 &&
            event.localPosition.dy >= bounds.height - 16
        ? _AnnotationDragMode.resize
        : _AnnotationDragMode.move;
  }

  void _updateAnnotationPointer(PointerMoveEvent event, Size canvasSize) {
    final annotation = _draggedAnnotation;
    final mode = _annotationDragMode;
    final start = _annotationGestureStartGlobal;
    final original = _selectedAnnotation;
    if (event.pointer != _annotationPointer ||
        annotation == null ||
        mode == null ||
        start == null ||
        original == null ||
        original.id != annotation.id) {
      return;
    }
    final dx = (event.position.dx - start.dx) / canvasSize.width;
    final dy = (event.position.dy - start.dy) / canvasSize.height;
    if (mode == _AnnotationDragMode.move) {
      annotation.setRegion(
        x: (original.x + dx).clamp(0.0, 1 - original.width),
        y: (original.y + dy).clamp(0.0, 1 - original.height),
      );
    } else {
      annotation.setRegion(
        width: original.width + dx,
        height: original.height + dy,
      );
    }
    annotation.normalize(project.durationSeconds);
    _syncAnnotationFields(annotation, syncInstruction: false);
    _redraw(() {});
  }

  void _endAnnotationGesture() {
    _annotationPointer = null;
    _draggedAnnotation = null;
    _annotationDragMode = null;
    _annotationGestureStartGlobal = null;
  }

  void _endAnnotationPointerGesture(PointerEvent event) {
    if (_annotationPointer != event.pointer) return;
    final item = _draggedAnnotation;
    final original = _selectedAnnotation;
    _endAnnotationGesture();
    if (original == null || item == null || original.id != item.id) return;
    if (item.x != original.x ||
        item.y != original.y ||
        item.width != original.width ||
        item.height != original.height) {
      final before = project.copy();
      original.setRegion(
        x: item.x,
        y: item.y,
        width: item.width,
        height: item.height,
      );
      project.selectedAnnotationId = item.id;
      _changed('移动或缩放标注', before);
    }
  }

  void _startDraw(Offset local, Size size) {
    if (!_drawAnnotation) return;
    final point = _normalise(local, size);
    _redraw(() {
      _drawStart = point;
      _draftAnnotation = Rect.fromPoints(point, point);
    });
  }

  void _updateDraw(Offset local, Size size) {
    final draft = _draftAnnotation;
    if (draft == null) return;
    final start = _drawStart ?? draft.topLeft;
    _redraw(
      () => _draftAnnotation = Rect.fromPoints(start, _normalise(local, size)),
    );
  }

  void _finishDraw() {
    final draft = _draftAnnotation;
    if (draft == null) return;
    if (draft.isEmpty || _playhead >= project.durationSeconds) {
      _redraw(() {
        _draftAnnotation = null;
        _drawStart = null;
      });
      return;
    }
    final rect = Rect.fromLTRB(
      math.min(draft.left, draft.right).clamp(0, 1).toDouble(),
      math.min(draft.top, draft.bottom).clamp(0, 1).toDouble(),
      math.max(draft.left, draft.right).clamp(0, 1).toDouble(),
      math.max(draft.top, draft.bottom).clamp(0, 1).toDouble(),
    );
    final annotation = FrameWeaveAnnotationRegion(
      id: 'annotation-${DateTime.now().microsecondsSinceEpoch}',
      startSeconds: _playhead,
      endSeconds: math.min(project.durationSeconds, _playhead + 5),
      x: rect.left,
      y: rect.top,
      width: math.max(0.03, rect.width),
      height: math.max(0.03, rect.height),
    );
    final before = project.copy();
    TimelineEdits.addAnnotation(project, annotation);
    _drawAnnotation = false;
    _draftAnnotation = null;
    _drawStart = null;
    _selectAnnotation(annotation);
    _changed('创建标注', before);
  }

  Offset _normalise(Offset point, Size size) => Offset(
    (point.dx / size.width).clamp(0, 1),
    (point.dy / size.height).clamp(0, 1),
  );

  void _setDrawAnnotation(bool enabled) {
    _redraw(() {
      _drawAnnotation = enabled;
      if (!enabled) {
        _draftAnnotation = null;
        _drawStart = null;
      }
    });
  }

  FrameWeaveAnnotationRegion _annotationFromFields(
    FrameWeaveAnnotationRegion original,
  ) {
    double number(TextEditingController controller, String label) {
      final value = double.tryParse(controller.text);
      if (value == null || !value.isFinite) {
        throw FormatException('$label 必须是有限数值。');
      }
      return value;
    }

    final draft = original.copy()
      ..startSeconds = number(_startController, '开始时间')
      ..endSeconds = number(_endController, '结束时间')
      ..x = number(_xController, 'X')
      ..y = number(_yController, 'Y')
      ..width = number(_widthController, '宽度')
      ..height = number(_heightController, '高度');
    TimelineEdits.validateAnnotation(project, draft);
    if (_labelController.text != original.label) {
      final label = _labelController.text.trim();
      draft.label = label.isEmpty ? '待优化区域' : label;
    }
    if (_noteController.text != original.note) {
      draft.note = _noteController.text.trim();
    }
    // A suggested instruction (e.g. the old note) is not an edit.
    if (_instructionController.text != _instructionFor(original)) {
      draft.aiInstruction = _instructionController.text.trim();
    }
    return draft;
  }

  void _cancelAnnotationGesture(PointerEvent event) {
    if (_annotationPointer != event.pointer) return;
    _endAnnotationGesture();
    if (_selectedAnnotation != null) {
      _syncAnnotationFields(_selectedAnnotation!, syncInstruction: false);
    }
    _redraw(() {});
  }

  void _showAnnotationError(String message) {
    _redraw(() => _annotationError = message);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final anchor = _annotationErrorAnchor.currentContext;
      if (anchor != null) Scrollable.ensureVisible(anchor, alignment: .32);
    });
  }

  void _applyAnnotation({bool request = false}) {
    final annotation = _selectedAnnotation;
    if (annotation == null) return;
    if (widget.lesson.readOnly) {
      _showAnnotationError('课程只读，不能修改标注。');
      return;
    }
    final FrameWeaveAnnotationRegion draft;
    final FrameWeaveTimelineProject before;
    try {
      draft = _annotationFromFields(annotation);
      before = project.copy();
      if (request) {
        final instruction = _instructionController.text.trim();
        TimelineEdits.request(
          project,
          draft,
          'request-${DateTime.now().microsecondsSinceEpoch}',
          instruction.isEmpty ? '请优化框选区域的画面表达' : instruction,
          status: '待发送',
        );
      }
    } on FormatException catch (error) {
      _showAnnotationError(error.message);
      return;
    } on ArgumentError catch (error) {
      _showAnnotationError('${error.message}');
      return;
    }
    annotation
      ..setTimeRange(start: draft.startSeconds, end: draft.endSeconds)
      ..setRegion(
        x: draft.x,
        y: draft.y,
        width: draft.width,
        height: draft.height,
      )
      ..label = draft.label
      ..note = draft.note
      ..aiInstruction = draft.aiInstruction
      ..aiStatus = draft.aiStatus;
    project.selectedAnnotationId = annotation.id;
    _syncAnnotationFields(annotation);
    _changed(request ? '生成 AI 请求' : '修改标注', before);
  }

  void _deleteAnnotation() {
    final annotation = _selectedAnnotation;
    if (annotation == null) return;
    final before = project.copy();
    TimelineEdits.removeAnnotation(project, annotation.id);
    _selectedAnnotation = null;
    _changed('删除标注', before);
  }
}
