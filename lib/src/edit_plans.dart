import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'change_summary.dart';
import 'edit_commands.dart';
import 'repository.dart';
import 'timeline_models.dart';
import 'workspace_store.dart';

const _receiptKey = 'studioOperationReceipts';
const maxOperationReceipts = 200;

Map<String, dynamic> _receipts(FrameWeaveTimelineProject project) =>
    Map<String, dynamic>.from(project.extra[_receiptKey] as Map? ?? const {});

Object? _ordered(Object? value) {
  if (value is List) return value.map(_ordered).toList();
  if (value is! Map) return value;
  final keys = value.keys.cast<String>().toList()..sort();
  return {for (final key in keys) key: _ordered(value[key])};
}

/// A preview is detached from live data. Committing by plan ID never re-runs
/// operations (in particular those which allocate new annotation IDs).
class EditPlan {
  EditPlan._(
    this.lesson,
    this.baseRevision,
    this.baseHash,
    this.operationId,
    this.operationHash,
    this._candidate,
    this.results, {
    this.replayed = false,
  });

  final String lesson;
  final String baseRevision;
  final String baseHash;
  final String operationId;
  final String operationHash;
  final Map<String, dynamic> _candidate;
  final List<Map<String, dynamic>> results;
  final bool replayed;
  late final String id = jsonHash(_body());

  factory EditPlan.preview(
    StudioLesson lesson,
    List<Map<String, dynamic>> operations, {
    String? operationId,
  }) {
    lesson.requireWritable();
    if (operations.isEmpty) throw ArgumentError('operations 不能为空');
    final opId =
        operationId ?? 'op-$pid-${DateTime.now().microsecondsSinceEpoch}';
    if (opId.trim().isEmpty || opId.runes.length > 200) {
      throw ArgumentError('operation_id 不合法');
    }
    final hash = jsonHash(_ordered(operations));
    final base = lesson.timeline.toJson();
    final beforeHash = jsonHash(base);
    final receipts = _receipts(lesson.timeline);
    if (receipts.containsKey(opId)) {
      if (receipts[opId] != hash) throw StateError('该 operation_id 已用于其他操作');
      return EditPlan._(
        lesson.stem,
        lesson.baseRevision,
        beforeHash,
        opId,
        hash,
        base,
        const [],
        replayed: true,
      );
    }
    final working = lesson.timeline.copy();
    final changes = <Map<String, dynamic>>[];
    final prefix = jsonHash([lesson.stem, opId]).substring(0, 20);
    for (final entry in operations.indexed) {
      changes.add(
        TimelineEdits.apply(
          working,
          entry.$2,
          idSeed: '$prefix-${entry.$1}',
          image: (id) => lesson.assets
              .firstWhere(
                (asset) =>
                    asset.id == id &&
                    asset.kind == FrameWeaveTimelineAssetKind.image &&
                    asset.exists,
                orElse: () => throw StateError('Image asset not found: $id'),
              )
              .toTimelineAsset(),
        ),
      );
    }
    receipts[opId] = hash;
    while (receipts.length > maxOperationReceipts) {
      receipts.remove(receipts.keys.first);
    }
    working.extra[_receiptKey] = receipts;
    return EditPlan._(
      lesson.stem,
      lesson.baseRevision,
      beforeHash,
      opId,
      hash,
      working.toJson(),
      changes,
    );
  }

  Map<String, dynamic> _body() => {
    'lesson': lesson,
    'base_revision': baseRevision,
    'base_hash': baseHash,
    'operation_id': operationId,
    'operation_hash': operationHash,
    'candidate': _candidate,
  };

  factory EditPlan._read(Map<String, dynamic> json) {
    final candidate = json['candidate'];
    if (candidate is! Map) {
      throw const FormatException('送审计划缺少候选时间线');
    }
    final plan = EditPlan._(
      json['lesson'] as String,
      json['base_revision'] as String,
      json['base_hash'] as String,
      json['operation_id'] as String,
      json['operation_hash'] as String,
      Map<String, dynamic>.from(candidate),
      const [],
    );
    if (json['plan_id'] != plan.id) throw const FormatException('送审计划内容已改变');
    return plan;
  }

  FrameWeaveTimelineProject get candidate =>
      FrameWeaveTimelineProject.fromJson(_candidate)..normalize();
  Map<String, dynamic> diff(StudioLesson current) =>
      TimelineChangeSummary.compare(current.timeline.toJson(), _candidate);

  bool appliedTo(StudioLesson current) =>
      current.stem == lesson &&
      _receipts(current.timeline)[operationId] == operationHash;

  void checkBase(StudioLesson current) {
    current.requireWritable();
    if (current.stem != lesson) throw ArgumentError('课程与计划不匹配');
    if (baseRevision != current.baseRevision) {
      throw RevisionConflict(baseRevision, current.baseRevision);
    }
    if (baseHash != jsonHash(current.timeline.toJson())) {
      throw StateError('编辑会话已改变，请重新预演');
    }
  }

  Future<void> apply(
    StudioRepository repository,
    StudioLesson current, {
    required bool save,
  }) async {
    if (appliedTo(current)) {
      // On a receipt-only retry _candidate is the *current* session, not the
      // original staged edit. Only a frozen, unchanged draft may be promoted.
      if (save &&
          !replayed &&
          current.dirty &&
          current.baseRevision == baseRevision &&
          jsonHash(current.timeline.toJson()) == jsonHash(_candidate)) {
        await repository.saveLesson(
          current,
          source: 'mcp',
          operationId: operationId,
        );
      }
      return;
    }
    checkBase(current);
    final before = current.timeline;
    final dirty = current.dirty;
    current.timeline = candidate;
    current.dirty = true;
    try {
      if (save) {
        await repository.saveLesson(
          current,
          source: 'mcp',
          operationId: operationId,
        );
      }
      current.history.record('MCP · $operationId', before);
    } catch (_) {
      current.timeline = before;
      current.dirty = dirty;
      rethrow;
    }
  }
}

class ReviewEntry {
  const ReviewEntry(this.plan, this.status, this.createdAt);
  final EditPlan plan;
  final String status;
  final String createdAt;
}

/// Only an explicit hand-off writes a review sidecar; ordinary dry runs are
/// session-only. Approval creates an editable desktop draft, not a disk commit.
class ReviewQueue {
  ReviewQueue(this.repository);
  final StudioRepository repository;

  Directory _dir(StudioLesson lesson) => Directory(
    p.join(repository.rootPath, 'video-studio', 'edit-plans', lesson.stem),
  );
  File _file(StudioLesson lesson, EditPlan plan) =>
      File(p.join(_dir(lesson).path, '${plan.id}.json'));

  Future<void> _checkDisk(StudioLesson lesson, EditPlan plan) async {
    final actual = await repository.store.revision(File(lesson.metadataPath));
    if (actual != plan.baseRevision) {
      throw RevisionConflict(plan.baseRevision, actual);
    }
    if (lesson.dirty) throw StateError('请先处理本课未保存的修改，再送审或采用计划。');
    plan.checkBase(lesson);
  }

  Future<void> submit(StudioLesson lesson, EditPlan plan) =>
      repository.store.locked(File(lesson.metadataPath), () async {
        await _checkDisk(lesson, plan);
        if (plan.appliedTo(lesson)) throw StateError('此操作已提交');
        final file = _file(lesson, plan);
        if (await file.exists()) return;
        await repository.store.writeJson(file, {
          ...plan._body(),
          'plan_id': plan.id,
          'created_at': DateTime.now().toUtc().toIso8601String(),
          'status': 'pending',
        });
      });

  Future<bool> submitted(StudioLesson lesson, EditPlan plan) =>
      _file(lesson, plan).exists();

  Future<List<ReviewEntry>> entries(
    StudioLesson lesson, {
    StoredMetadata? persisted,
  }) async {
    final errors = <String>[];
    lesson.reviewReadErrors = errors;
    final dir = _dir(lesson);
    if (!await dir.exists()) return [];
    final timeline = persisted?.fields?['timeline'];
    final receipts = timeline is Map ? timeline[_receiptKey] : null;
    final revision = persisted?.revision ?? lesson.baseRevision;
    final entries = <ReviewEntry>[];
    await for (final file in dir.list(followLinks: false)) {
      if (file is! File || p.extension(file.path) != '.json') continue;
      try {
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) {
          throw const FormatException('送审计划不是 JSON 对象');
        }
        final raw = Map<String, dynamic>.from(decoded);
        final plan = EditPlan._read(raw);
        if (plan.lesson != lesson.stem ||
            p.basename(file.path) != '${plan.id}.json') {
          errors.add('${p.basename(file.path)}：课程或计划 ID 与文件名不匹配');
          continue;
        }
        final createdAt = raw['created_at'];
        if (createdAt is! String || createdAt.trim().isEmpty) {
          throw const FormatException('送审计划缺少创建时间');
        }
        final applied = persisted == null
            ? plan.appliedTo(lesson)
            : receipts is Map &&
                  receipts[plan.operationId] == plan.operationHash;
        final status = applied
            ? (persisted == null && lesson.dirty ? 'draft' : 'committed')
            : raw['status'] == 'rejected'
            ? 'rejected'
            : plan.baseRevision != revision
            ? 'stale'
            : 'pending';
        entries.add(ReviewEntry(plan, status, createdAt));
      } on FormatException catch (error) {
        errors.add('${p.basename(file.path)}：${error.message}');
      } on TypeError {
        errors.add('${p.basename(file.path)}：字段类型错误');
      } on FileSystemException catch (error) {
        errors.add('${p.basename(file.path)}：${error.message}');
      }
    }
    errors.sort();
    return entries..sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }

  Future<void> decide(
    StudioLesson lesson,
    EditPlan plan, {
    required bool accept,
  }) => repository.store.locked(File(lesson.metadataPath), () async {
    final file = _file(lesson, plan);
    final raw = Map<String, dynamic>.from(
      jsonDecode(await file.readAsString()) as Map,
    );
    if (EditPlan._read(raw).id != plan.id ||
        raw['status'] != 'pending' ||
        plan.appliedTo(lesson)) {
      throw StateError('此计划已处理或内容已改变');
    }
    if (accept) {
      await _checkDisk(lesson, plan);
      lesson.replaceTimeline(plan.candidate, '采用送审计划');
    } else {
      await repository.store.writeJson(file, {...raw, 'status': 'rejected'});
    }
  });
}
