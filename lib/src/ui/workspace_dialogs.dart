import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../edit_plans.dart';
import '../repository.dart';

enum UnsavedChoice { save, discard }

Future<UnsavedChoice?> askUnsaved(
  BuildContext context,
  List<StudioLesson> lessons, {
  required bool exiting,
}) => showDialog<UnsavedChoice>(
  context: context,
  builder: (context) => AlertDialog(
    title: Text(exiting ? '退出前保存修改？' : '重新加载前保存修改？'),
    scrollable: true,
    content: Text(
      '${lessons.map((lesson) => lesson.title).join('\n')}\n\n放弃将丢弃这些课程的本地修改及本次编辑草稿。',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, UnsavedChoice.discard),
        child: const Text('放弃修改'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, UnsavedChoice.save),
        child: Text(lessons.length > 1 ? '全部保存' : '保存'),
      ),
    ],
  ),
);

Future<void> showWorkspaceError(BuildContext context, Object error) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('操作未完成'),
        scrollable: true,
        content: SelectableText('$error'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭'),
          ),
        ],
      ),
    );

String _stamp(File file) {
  final micros = int.tryParse(
    p.basenameWithoutExtension(file.path).split('-').first,
  );
  if (micros == null) return p.basename(file.path);
  return DateTime.fromMicrosecondsSinceEpoch(micros)
      .toString()
      .split('.')
      .first;
}

/// A filename's timestamp is not a revision check. Eligibility is re-checked
/// when applying the chosen snapshot, not just when opening the dialog.
Future<Object?> chooseSnapshot(
  BuildContext context,
  StudioLesson lesson,
  List<StudioDraft> drafts,
  List<File> versions, {
  required bool recovering,
}) => showDialog<Object>(
  context: context,
  builder: (context) => SimpleDialog(
    title: Text(recovering ? '发现本课自动草稿' : '本课草稿与历史版本'),
    children: [
      SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (lesson.draftReadErrors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: SelectableText(
                  '以下草稿无法读取，原件已保留：\n${lesson.draftReadErrors.join('\n')}',
                  style: const TextStyle(color: Colors.orange),
                ),
              ),
            if (drafts.isEmpty &&
                versions.isEmpty &&
                lesson.draftReadErrors.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('还没有草稿或历史版本。'),
              ),
            for (final draft in drafts)
              ListTile(
                leading: const Icon(Icons.edit_note),
                title: Text(
                  draft.baseRevision == lesson.baseRevision
                      ? '自动草稿'
                      : '过期草稿 · 仅可比较',
                ),
                subtitle: Text(p.basename(draft.file.path)),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(context, draft),
              ),
            for (final file in versions)
              ListTile(
                leading: const Icon(Icons.history),
                title: Text('历史版本 · ${_stamp(file)}'),
                subtitle: Text(
                  p.basename(file.path),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () => Navigator.pop(context, file),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(recovering ? '稍后处理' : '关闭'),
            ),
          ],
        ),
      ),
    ],
  ),
);

Future<ReviewEntry?> chooseReview(
  BuildContext context,
  List<ReviewEntry> entries, {
  List<String> readErrors = const [],
}) => showDialog<ReviewEntry>(
  context: context,
  builder: (context) => SimpleDialog(
    title: const Text('本课送审计划'),
    children: [
      SizedBox(
        width: 540,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (readErrors.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 8,
                ),
                child: SelectableText(
                  '以下送审文件无法读取，原件已保留：\n${readErrors.join('\n')}',
                  style: const TextStyle(color: Colors.orange),
                ),
              ),
            if (entries.isEmpty && readErrors.isEmpty)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('暂无计划。通过 MCP 预演并显式送审后，计划将显示在这里。'),
              ),
            for (final entry in entries)
              ListTile(
                key: ValueKey('review-${entry.plan.id}'),
                leading: const Icon(Icons.rate_review_outlined),
                title: Text(entry.plan.operationId),
                subtitle: Text(entry.createdAt),
                trailing: Text(switch (entry.status) {
                  'pending' => '待审核',
                  'stale' => '已过期',
                  'draft' => '本地草稿',
                  'committed' => '已保存',
                  'rejected' => '已拒绝',
                  _ => entry.status,
                }),
                onTap: () => Navigator.pop(context, entry),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    ],
  ),
);

enum DiffChoice { accept, reject }

Future<DiffChoice?> compareChanges(
  BuildContext context, {
  required String title,
  required String explanation,
  required Map<String, dynamic> summary,
  String? accept,
  String? reject,
  String close = '取消',
  VoidCallback? preview,
}) => showDialog<DiffChoice>(
  context: context,
  builder: (context) {
    final changes = summary['changes'] as List<Object?>;
    return AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 660,
        height: 360,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(explanation),
            const SizedBox(height: 10),
            Text(
              '${summary['headline']}',
              style: const TextStyle(color: Color(0xffaebdff)),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: changes.length,
                itemBuilder: (context, index) {
                  final change = changes[index]! as Map<Object?, Object?>;
                  final fields = change['fields'];
                  final before = change['before'];
                  final after = change['after'];
                  final details =
                      fields is List && before is Map && after is Map
                      ? fields
                            .map(
                              (field) =>
                                  '$field: ${jsonEncode(before[field])} → ${jsonEncode(after[field])}',
                            )
                            .join('\n')
                      : const JsonEncoder.withIndent('  ')
                            .convert({'原值': ?before, '新值': ?after});
                  return ExpansionTile(
                    title: Text(
                      '${change['text']}',
                      style: const TextStyle(fontSize: 14),
                    ),
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SelectableText(
                          details,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(close)),
        if (preview != null)
          TextButton.icon(
            onPressed: preview,
            icon: const Icon(Icons.movie_creation_outlined),
            label: const Text('渲染候选'),
          ),
        if (reject != null)
          TextButton(
            onPressed: () => Navigator.pop(context, DiffChoice.reject),
            child: Text(reject),
          ),
        if (accept != null)
          FilledButton(
            onPressed: () => Navigator.pop(context, DiffChoice.accept),
            child: Text(accept),
          ),
      ],
    );
  },
);
