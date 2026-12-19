import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:bootcamp_video_studio/main.dart';
import 'package:bootcamp_video_studio/src/edit_plans.dart';
import 'package:bootcamp_video_studio/src/repository.dart';
import 'package:bootcamp_video_studio/src/timeline_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// Real file events need a turn of the host event loop between fake UI frames.
Future<void> _until(
  WidgetTester tester,
  bool Function() ready, {
  bool settle = true,
}) async {
  final deadline = Stopwatch()..start();
  while (!ready()) {
    if (deadline.elapsed > const Duration(seconds: 10)) {
      fail(
        'Workspace did not reach the requested state. Visible text: ${tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).join(' | ')}',
      );
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

void main() {
  late Directory root;
  late File metadata;
  late StudioRepository repository;
  late Directory drafts;
  const original =
      '{"timeline":{"durationSeconds":10},"scriptScenes":[{"id":"scene-01","number":1,"durationTargetSeconds":10,"title":"Intro"}]}';
  setUp(() async {
    root = await Directory.systemTemp.createTemp('studio-shell-');
    await File(p.join(root.path, 'manifest.json')).writeAsString(
      '{"lessons":[{"number":1,"slug":"one","title":"First"},{"number":2,"slug":"two","title":"Second"}]}',
    );
    metadata = File(
      p.join(root.path, 'video-studio', 'metadata', '01-one.json'),
    );
    await metadata.parent.create(recursive: true);
    await metadata.writeAsString(original);
    drafts = Directory(p.join(root.path, 'video-studio', 'drafts', '01-one'));
    repository = StudioRepository(root.path);
  });
  tearDown(() async => root.delete(recursive: true));

  bool hasDraft() =>
      drafts.existsSync() &&
      drafts.listSync().any((file) => file.path.endsWith('.json'));
  StudioLesson current(WidgetTester tester) =>
      tester.widget<TimelineEditor>(find.byType(TimelineEditor)).lesson;
  bool busy(WidgetTester tester) =>
      tester.widget<TimelineEditor>(find.byType(TimelineEditor)).suspended;
  Future<void> boot(WidgetTester tester, {bool recovery = false}) async {
    await tester.binding.setSurfaceSize(const Size(1100, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StudioShell(
          repository: repository,
          windowControls: false,
          enablePreview: false,
        ),
      ),
    );
    await _until(
      tester,
      () => recovery
          ? find.text('发现本课自动草稿').evaluate().isNotEmpty
          : find.byType(TimelineEditor).evaluate().isNotEmpty,
    );
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> addCard(WidgetTester tester) async {
    final button = find.byKey(
      ValueKey('asset-button-text-${current(tester).slug}'),
    );
    await tester.ensureVisible(button);
    await tap(tester, button);
    expect(current(tester).dirty, isTrue);
  }

  testWidgets(
    'desktop writes only a draft until Save; reload and exit can be cancelled across lessons',
    (tester) async {
      await boot(tester);
      expect(
        tester
            .widget<TimelineEditor>(find.byType(TimelineEditor))
            .courseDurationSeconds,
        10,
      );
      await addCard(tester);
      await tester.pump(const Duration(milliseconds: 700));
      await _until(tester, hasDraft);
      expect(metadata.readAsStringSync(), original);
      await tap(tester, find.byTooltip('重新加载时间线'));
      await tap(tester, find.text('取消'));
      expect(current(tester).timeline.clips, hasLength(1));
      await tap(tester, find.text('Second'));
      expect(current(tester).slug, 'two');
      expect(current(tester).hasDuration, isFalse);
      final cancel = tester.binding.handleRequestAppExit();
      await tester.pumpAndSettle();
      expect(find.text('退出前保存修改？'), findsOneWidget);
      await tap(tester, find.text('取消'));
      expect(await cancel, AppExitResponse.cancel);
      expect(hasDraft(), isTrue);
      await tap(tester, find.text('First'));
      await tap(tester, find.byTooltip('保存时间线'));
      await _until(tester, () => !busy(tester) && !hasDraft());
      expect(
        jsonDecode(metadata.readAsStringSync())['timeline']['clips'],
        hasLength(1),
      );
      expect(current(tester).dirty, isFalse);
      await addCard(tester);
      AppExitResponse? discarded;
      tester.binding.handleRequestAppExit().then((value) => discarded = value);
      await tester.pumpAndSettle();
      await tap(tester, find.text('放弃修改'));
      await _until(tester, () => discarded != null);
      expect(discarded, AppExitResponse.exit);
      expect(
        jsonDecode(metadata.readAsStringSync())['timeline']['clips'],
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'startup recovery and a history rollback remain drafts until explicitly saved',
    (tester) async {
      await tester.runAsync(() async {
        final lesson = (await repository.loadLessons()).first;
        lesson.timeline.durationSeconds = 16;
        lesson.dirty = true;
        await repository.saveDraft(lesson);
      });
      await boot(tester, recovery: true);
      await tap(tester, find.text('自动草稿'));
      await tap(tester, find.text('恢复为草稿'));
      await _until(tester, () => !busy(tester));
      expect(current(tester).timeline.durationSeconds, 16);
      expect(metadata.readAsStringSync(), original);
      await tap(tester, find.byTooltip('保存时间线'));
      await _until(tester, () => !busy(tester) && !hasDraft());
      await tap(tester, find.byTooltip('草稿与历史版本'));
      await _until(
        tester,
        () => find.textContaining('历史版本 · ').evaluate().isNotEmpty,
      );
      await tap(tester, find.textContaining('历史版本 · '));
      await _until(tester, () => find.text('恢复为草稿').evaluate().isNotEmpty);
      await tap(tester, find.text('恢复为草稿'));
      await _until(tester, () => !busy(tester) && hasDraft());
      expect(current(tester).timeline.durationSeconds, 10);
      expect(current(tester).dirty, isTrue);
      expect(
        jsonDecode(metadata.readAsStringSync())['timeline']['durationSeconds'],
        16,
      );
    },
  );

  testWidgets(
    'desktop can inspect a handed-off proposal and open candidate rendering before adoption',
    (tester) async {
      await tester.runAsync(() async {
        final lesson = (await repository.loadLessons()).first;
        final plan = EditPlan.preview(lesson, [
          {
            'type': 'create_annotation',
            'annotation_id': 'region',
            'label': 'Reviewed',
            'x': .1,
            'y': .1,
            'width': .2,
            'height': .3,
            'start_seconds': 0,
            'end_seconds': 3,
          },
        ], operationId: 'case-27');
        await ReviewQueue(repository).submit(lesson, plan);
      });
      await boot(tester);
      await tap(tester, find.byTooltip('审核 MCP 计划'));
      await _until(tester, () => find.text('case-27').evaluate().isNotEmpty);
      await tap(tester, find.text('case-27'));
      expect(find.text('标注 region 已添加'), findsOneWidget);
      await tap(tester, find.text('渲染候选'));
      expect(find.text('渲染候选 · 不改动本课'), findsOneWidget);
      expect(current(tester).timeline.annotations, isEmpty);
      await tap(tester, find.text('关闭'));
      await tap(tester, find.text('采用为草稿'));
      await _until(tester, () => !busy(tester) && hasDraft());
      expect(current(tester).timeline.annotations.single.id, 'region');
      expect(current(tester).dirty, isTrue);
      expect(metadata.readAsStringSync(), original);
      await tap(tester, find.byKey(const ValueKey('timeline-undo')));
      expect(current(tester).timeline.annotations, isEmpty);
      expect(current(tester).dirty, isFalse);
      await tester.pump(const Duration(milliseconds: 700));
      // Deletion precedes closing the OS lock. Wait for that close before teardown.
      var unlocked = false;
      repository.store
          .locked(metadata, () async {})
          .then((_) => unlocked = true);
      await _until(tester, () => unlocked && !hasDraft());
      expect(metadata.readAsStringSync(), original);
    },
  );

  testWidgets(
    'conflict comparison retains live edits until explicit discard and reload',
    (tester) async {
      await boot(tester);
      await tester.runAsync(() async {
        final mcp = StudioRepository(root.path);
        final other = (await mcp.loadLessons()).first;
        other.timeline.durationSeconds = 25;
        await mcp.saveLesson(other, source: 'mcp');
      });
      await addCard(tester);
      final external = metadata.readAsStringSync();
      await tap(tester, find.byTooltip('保存时间线'));
      await _until(tester, () => find.text('保留本地草稿').evaluate().isNotEmpty);
      await tap(tester, find.text('保留本地草稿'));
      expect(hasDraft(), isTrue);
      expect(current(tester).timeline.clips, hasLength(1));
      expect(current(tester).timeline.durationSeconds, 10);
      expect(metadata.readAsStringSync(), external);
      await tap(tester, find.byTooltip('重新加载时间线'));
      await tap(tester, find.text('放弃修改'));
      await _until(tester, () => !busy(tester));
      expect(current(tester).timeline.durationSeconds, 25);
      expect(current(tester).dirty, isFalse);
      expect(current(tester).history.undoLabel, isNull);
      expect(hasDraft(), isFalse);
    },
  );

  testWidgets(
    'continuous playback skips an unknown lesson and opens the next video',
    (tester) async {
      await tester.runAsync(() async {
        await File(p.join(root.path, 'manifest.json')).writeAsString(
          '{"lessons":[{"number":1,"slug":"one"},{"number":2,"slug":"two"},{"number":3,"slug":"three"}]}',
        );
        final source = File(p.join(root.path, 'third.mp4'));
        await source.writeAsString('test media placeholder');
        final next = (await repository.loadLessons()).last;
        next.timeline.clips.add(
          BootcampTimelineClip(
            id: 'video',
            assetId: 'file',
            label: 'demo',
            path: source.path,
            kind: BootcampTimelineAssetKind.video,
            startSeconds: 0,
            durationSeconds: 15,
          ),
        );
        await repository.saveLesson(next);
      });
      await boot(tester);
      await tester.tap(find.byTooltip('播放'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 11));
      await _until(
        tester,
        () => current(tester).slug == 'three',
        settle: false,
      );
      expect(find.byTooltip('暂停'), findsOneWidget);
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(current(tester).number, 3);
    },
  );
}
