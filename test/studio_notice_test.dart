import 'dart:async';
import 'dart:io';

import 'package:frameweave_studio/src/render_tasks.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/render_dialog.dart';
import 'package:frameweave_studio/src/ui/studio_notice.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// Control the time of completion without requiring a particular media encoder.
class _Renders extends PreviewRenderService {
  _Renders(super.rootPath);

  late final finished = Completer<PreviewRenderTask>();
  final waits = <String>[];
  PreviewRenderTask? created;

  @override
  Future<PreviewRenderTask> createTask(
    StudioLesson lesson, {
    double? startSeconds,
    double? endSeconds,
    String? outputPath,
    bool includeAnnotations = false,
    bool burnSubtitles = false,
    FrameWeaveTimelineProject? timeline,
  }) async => created = PreviewRenderTask(
    id: 'mine',
    lesson: lesson.slug,
    outputPath: p.join(rootPath, 'preview.mp4'),
    status: 'running',
    createdAt: 'today',
  );

  @override
  Future<List<PreviewRenderTask>> list({String? lesson}) async => [
    ?created,
    PreviewRenderTask(
      id: 'previous',
      lesson: lesson!,
      outputPath: p.join(rootPath, 'old.mp4'),
      status: 'completed',
      createdAt: 'yesterday',
    ),
  ];

  @override
  Future<PreviewRenderTask?> waitFor(
    String id, {
    Duration timeout = const Duration(minutes: 2),
  }) async {
    waits.add(id);
    if (waits.length == 1) return created; // Timed out while still active.
    return finished.future;
  }

  void finish(String status) => finished.complete(created!..status = status);

  @override
  Future<void> cancel(String id) async => finish('cancelled');
}

void main() {
  testWidgets('notices replace, expire and dismiss without blocking edits', (
    tester,
  ) async {
    var edits = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: TextButton(
              onPressed: () => edits++,
              child: const Text('剪辑'),
            ),
          ),
        ),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    StudioNotice.show(context, '已保存');
    await tester.pump();
    expect(tester.getCenter(find.text('已保存')).dy, lessThan(120));
    await tester.tap(find.text('剪辑'));
    expect(edits, 1);
    await tester.pump(const Duration(seconds: 2));
    StudioNotice.show(context, '无法读取媒体时长。', error: true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(find.text('已保存'), findsNothing);
    expect(find.text('无法读取媒体时长。'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pump();
    expect(find.byType(StudioNotice), findsNothing);
    StudioNotice.show(context, '已导入');
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(find.byType(StudioNotice), findsNothing);
  });

  group('render notices', () {
    late _Renders service;
    late StudioLesson lesson;

    setUp(() async {
      final root = await Directory.systemTemp.createTemp('studio-notices-');
      addTearDown(() => root.delete(recursive: true));
      await File(p.join(root.path, 'manifest.json')).writeAsString(
        '{"lessons":[{"number":7,"slug":"demo","durationSeconds":5}]}',
      );
      lesson = (await StudioRepository(root.path).loadLessons()).single;
      service = _Renders(root.path);
    });

    Future<void> start(WidgetTester tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (workspace) => Scaffold(
              body: TextButton(
                onPressed: () => showDialog<void>(
                  context: workspace,
                  builder: (_) => RenderDialog(
                    workspaceContext: workspace,
                    service: service,
                    lesson: lesson,
                    enablePreview: false,
                  ),
                ),
                child: const Text('渲染'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('渲染'));
      await tester.pumpAndSettle();
      expect(find.byType(StudioNotice), findsNothing);
      await tester.tap(find.text('开始渲染'));
      await tester.pump();
      expect(find.text('第 7 课预览已开始渲染'), findsOneWidget);
    }

    Future<void> close(WidgetTester tester) async {
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(RenderDialog), findsNothing);
    }

    for (final (status, message) in [
      ('completed', '渲染完成'),
      ('failed', '渲染失败，请查看渲染记录'),
    ]) {
      testWidgets('$status after closing is shown once, never on reopen', (
        tester,
      ) async {
        await start(tester);
        await close(tester);
        await tester.pump(const Duration(seconds: 5));
        service.finish(status);
        await tester.pumpAndSettle();
        expect(find.text('第 7 课预览$message'), findsOneWidget);
        await tester.tap(find.byTooltip('关闭提示'));
        await tester.pump();
        await tester.tap(find.text('渲染'));
        await tester.pumpAndSettle();
        expect(service.waits, ['mine', 'mine']);
        expect(find.byType(StudioNotice), findsNothing);
      });
    }

    testWidgets('cancelling and refreshing produce only one result', (
      tester,
    ) async {
      await start(tester);
      await tester.tap(find.text('取消任务'));
      await tester.pumpAndSettle();
      expect(find.text('第 7 课预览渲染已取消'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭提示'));
      await tester.pump();
      await tester.tap(find.byTooltip('刷新任务'));
      await tester.pumpAndSettle();
      expect(find.byType(StudioNotice), findsNothing);
      expect(service.waits, ['mine', 'mine']);
    });

    testWidgets('disposed workspace cannot notify a replacement workspace', (
      tester,
    ) async {
      await start(tester);
      await close(tester);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      service.finish('completed');
      await tester.pumpAndSettle();
      expect(find.byType(StudioNotice), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
