import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:frameweave_studio/main.dart';
import 'package:frameweave_studio/src/edit_plans.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/studio_layout.dart';
import 'package:frameweave_studio/src/ui/timeline_tracks.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  Future<void> boot(
    WidgetTester tester, {
    bool recovery = false,
    Size size = const Size(1100, 700),
    Future<void> Function(bool)? setFullscreen,
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StudioShell(
          repository: repository,
          windowControls: false,
          enablePreview: false,
          setFullscreen: setFullscreen,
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

  Future<void> escape(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }

  final fullscreen = find.byKey(const ValueKey('workspace-fullscreen'));
  final title = find.text('FrameWeave Studio');
  final perspective = find.text('课程 + 时间');

  Finder keyed(String value) => find.byKey(ValueKey(value));
  Future<void> layoutAction(WidgetTester tester, String action) async {
    await tap(tester, keyed('workspace-layout'));
    await tap(tester, keyed(action));
  }

  Future<void> ctrl(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'command palette filters, skips disabled actions and uses physical keys',
    (tester) async {
      await boot(
        tester,
        size: const Size(800, 440),
        setFullscreen: (_) async {},
      );
      final lesson = current(tester);
      await ctrl(tester, LogicalKeyboardKey.keyK);
      final query = keyed('command-query');
      expect(query, findsOneWidget);
      await tester.enterText(query, 'Ctrl+D');
      await tester.pump();
      expect(find.text('请先选中片段'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      expect(query, findsOneWidget);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '新建图层',
          composing: TextRange(start: 0, end: 4),
          selection: TextSelection.collapsed(offset: 4),
        ),
      );
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(query, findsOneWidget);
      expect(lesson.history.undoLabel, isNull);
      await tester.enterText(query, '新建 图层');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(query, findsNothing);
      expect(
        lesson.timeline.tracks.where(
          (t) => t.kind == FrameWeaveTimelineTrackKind.image,
        ),
        hasLength(2),
      );
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(lesson.timeline.tracks, hasLength(5));
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.f1);
      await tester.pumpAndSettle();
      await tester.enterText(query, 'Ctrl+Shift+Z');
      await tester.pump();
      expect(keyed('command-redo'), findsOneWidget);
      await escape(tester);
      expect(query, findsNothing);
      expect(title, findsNothing);
      await escape(tester);
      expect(title, findsOneWidget);
    },
  );

  testWidgets(
    'transport keys pause and step without editing; save shows feedback',
    (tester) async {
      await boot(tester);
      final lesson = current(tester);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byTooltip('暂停'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.period);
      await tester.pumpAndSettle();
      expect(find.byTooltip('播放'), findsOneWidget);
      final tracks = tester.widget<TimelineTracks>(find.byType(TimelineTracks));
      final position = tracks.playback.position;
      await tester.sendKeyEvent(LogicalKeyboardKey.comma);
      await tester.pumpAndSettle();
      expect(
        tracks.playback.position,
        closeTo(position - 1 / lesson.timeline.fps, .0001),
      );
      expect(lesson.dirty, isFalse);
      await addCard(tester);
      await ctrl(tester, LogicalKeyboardKey.keyS);
      await _until(tester, () => !lesson.dirty && !busy(tester));
      expect(find.text('时间线已保存 · v${lesson.revision}'), findsOneWidget);
      await tap(tester, find.byTooltip('关闭提示'));
      expect(find.byTooltip('关闭提示'), findsNothing);
    },
  );

  testWidgets(
    'editor commands share selection and undo, respect search and recheck locks',
    (tester) async {
      await boot(tester);
      final lesson = current(tester);
      await addCard(tester);
      await ctrl(tester, LogicalKeyboardKey.keyD);
      expect(lesson.timeline.clips, hasLength(2));
      final copy = lesson.timeline.clips.firstWhere(
        (c) => c.id.startsWith('copy-'),
      );
      await ctrl(tester, LogicalKeyboardKey.keyH);
      expect(copy.hidden, isTrue);
      await ctrl(tester, LogicalKeyboardKey.keyL);
      expect(copy.locked, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      expect(lesson.timeline.clips, hasLength(2));
      await ctrl(tester, LogicalKeyboardKey.keyL);
      await tap(tester, keyed('workspace-commands'));
      await tester.enterText(keyed('command-query'), '删除未锁定');
      await tester.pump();
      copy.locked = true;
      await tap(tester, keyed('command-delete'));
      expect(lesson.timeline.clips, hasLength(2));
      copy.locked = false;
      await tap(tester, keyed('inspector-assets'));
      await tester.enterText(keyed('asset-search'), 'text');
      await tester.pump();
      await ctrl(tester, LogicalKeyboardKey.keyD);
      await tester.sendKeyEvent(LogicalKeyboardKey.delete);
      await tester.sendKeyEvent(LogicalKeyboardKey.period);
      await tester.pump();
      expect(lesson.timeline.clips, hasLength(2));
      expect(lesson.history.undoLabel, '解锁片段');
      expect(
        tester.widget<TimelineEditor>(find.byType(TimelineEditor)).playhead,
        0,
      );
    },
  );

  testWidgets(
    'dragging a browser asset selects the exact lane and time with one undo',
    (tester) async {
      await boot(tester, size: const Size(1440, 900));
      final lesson = current(tester);
      final original = lesson.timeline.tracks.firstWhere(
        (t) => t.kind == FrameWeaveTimelineTrackKind.text,
      );
      await tap(tester, keyed('timeline-add-track'));
      await tap(tester, keyed('timeline-add-track-text'));
      final ruler = tester.getRect(keyed('timeline-ruler'));
      final x = ruler.left + (ruler.width - 2) * .35;
      final source = tester.getCenter(keyed('asset-button-text-one'));
      final drag = await tester.startGesture(source);
      await drag.moveTo(
        Offset(x, tester.getCenter(keyed('timeline-track-${original.id}')).dy),
      );
      await tester.pump();
      expect(keyed('timeline-drop-marker'), findsOneWidget);
      await drag.up();
      await tester.pumpAndSettle();
      final inserted = lesson.timeline.clips.single;
      expect(inserted.trackId, original.id);
      expect(inserted.startSeconds, closeTo(3.5, .01));
      expect(lesson.history.undoLabel, '添加素材');
      await ctrl(tester, LogicalKeyboardKey.keyZ);
      expect(lesson.timeline.clips, isEmpty);
      expect(lesson.history.undoLabel, '新建图层');
    },
  );

  testWidgets(
    'draft annotation text survives sections, tabs, docking and presets',
    (tester) async {
      await boot(tester, size: const Size(1440, 900));
      final editor = tester.state(find.byType(TimelineEditor));
      await tap(tester, keyed('draw-annotation-button'));
      final canvas = tester.getRect(keyed('annotation-draw-overlay'));
      await tester.dragFrom(
        canvas.topLeft + const Offset(40, 40),
        const Offset(90, 60),
      );
      await tester.pumpAndSettle();
      final lesson = current(tester);
      final history = lesson.history.undoLabel;
      final field = keyed('annotation-label-field');
      await tester.enterText(field, '尚未应用');
      await tester.pump();
      await tap(tester, keyed('section-annotation'));
      expect(field, findsNothing);
      await tap(tester, keyed('inspector-assets'));
      expect(keyed('asset-search'), findsOneWidget);
      await tap(tester, keyed('inspector-properties'));
      await tap(tester, keyed('section-annotation'));
      await layoutAction(tester, 'swap-sides');
      await layoutAction(tester, 'flip-timeline');
      await layoutAction(tester, 'preset-review');
      expect(field, findsNothing);
      await layoutAction(tester, 'preset-audio');
      expect(tester.state(find.byType(TimelineEditor)), same(editor));
      expect(tester.widget<TextField>(field).controller!.text, '尚未应用');
      expect(lesson.timeline.annotations.single.label, isNot('尚未应用'));
      expect(lesson.history.undoLabel, history);
    },
  );

  test(
    'layout preferences are independent, ordered and recover from damaged JSON',
    () async {
      final file = File(p.join(root.path, 'local', 'layout.json'));
      final layout = StudioLayout(file)
        ..resize(StudioPane.courses, 321)
        ..resize(StudioPane.inspector, 415)
        ..resize(StudioPane.courses, 357)
        ..toggle(StudioPane.inspector);
      await layout.saved;
      final reopened = StudioLayout(file);
      expect(reopened.size(StudioPane.courses), 357);
      expect(reopened.size(StudioPane.inspector), 415);
      expect(reopened.visible(StudioPane.inspector), isFalse);
      reopened.reset();
      await reopened.saved;
      expect(StudioLayout(file).size(StudioPane.courses), isNull);
      expect(StudioLayout(file).visible(StudioPane.inspector), isTrue);
      file.writeAsStringSync('{');
      expect(StudioLayout(file).size(StudioPane.inspector), isNull);
      expect(metadata.readAsStringSync(), original);
    },
  );

  testWidgets(
    'all three dividers follow the pointer and survive clamping and fullscreen',
    (tester) async {
      const wide = Size(1440, 900);
      await boot(tester, size: wide, setFullscreen: (_) async {});
      final editor = tester.state(find.byType(TimelineEditor));
      double width(String name) => tester.getSize(keyed('pane-$name')).width;
      double height() => tester.getSize(keyed('pane-tracks')).height;
      expect(width('courses'), 280);
      expect(width('inspector'), 320);
      expect(height(), 292);
      for (final (name, delta) in [
        ('courses', const Offset(75, 0)),
        ('inspector', const Offset(-60, 0)),
        ('tracks', const Offset(0, -100)),
      ]) {
        await tester.drag(keyed('split-$name'), delta);
        await tester.pumpAndSettle();
      }
      void verifySizes() {
        expect(width('courses'), 355);
        expect(width('inspector'), 380);
        expect(height(), 392);
      }

      verifySizes();
      await tester.binding.setSurfaceSize(const Size(800, 440));
      await tester.pumpAndSettle();
      expect(width('courses'), lessThanOrEqualTo(200));
      expect(width('inspector'), lessThanOrEqualTo(240));
      expect(
        tester.getSize(keyed('preview-canvas-stack')).height,
        greaterThan(0),
      );
      await tap(tester, fullscreen);
      expect(find.byTooltip('退出全屏 (Esc)').hitTestable(), findsOneWidget);
      await escape(tester);
      await tester.binding.setSurfaceSize(wide);
      await tester.pumpAndSettle();
      verifySizes();
      await tap(tester, keyed('preview-fullscreen'));
      expect(keyed('split-courses'), findsNothing);
      expect(keyed('split-tracks'), findsNothing);
      expect(tester.getRect(keyed('preview-viewport')), Offset.zero & wide);
      expect(
        tester.getRect(keyed('preview-canvas-stack')),
        const Rect.fromLTWH(0, 45, 1440, 810),
      );
      await escape(tester);
      verifySizes();
      expect(tester.state(find.byType(TimelineEditor)), same(editor));
      expect(current(tester).dirty, isFalse);
      expect(hasDraft(), isFalse);
    },
  );

  testWidgets(
    'collapse keeps editor state, reset restores all panes and sizes',
    (tester) async {
      await boot(tester, size: const Size(1440, 900));
      await addCard(tester);
      final editor = tester.state(find.byType(TimelineEditor));
      await tester.drag(keyed('split-inspector'), const Offset(-70, 0));
      await tester.pumpAndSettle();
      for (final name in ['inspector', 'tracks', 'courses']) {
        await layoutAction(tester, 'toggle-$name');
        expect(keyed('pane-$name'), findsNothing);
        expect(keyed('split-$name'), findsNothing);
      }
      await layoutAction(tester, 'toggle-inspector');
      expect(tester.getSize(keyed('pane-inspector')).width, 390);
      await layoutAction(tester, 'reset-layout');
      expect(tester.getSize(keyed('pane-inspector')).width, 320);
      expect(keyed('split-tracks'), findsOneWidget);
      expect(keyed('split-courses'), findsOneWidget);
      expect(tester.state(find.byType(TimelineEditor)), same(editor));
      expect(current(tester).timeline.clips, hasLength(1));
      await tap(tester, keyed('timeline-undo'));
      expect(current(tester).timeline.clips, isEmpty);
      expect(metadata.readAsStringSync(), original);
    },
  );

  testWidgets(
    'cancel and double click restore the divider without changing a lesson',
    (tester) async {
      await boot(tester, size: const Size(1440, 900));
      final split = keyed('split-courses');
      final rail = keyed('pane-courses');
      final drag = await tester.startGesture(tester.getCenter(split));
      await drag.moveBy(const Offset(900, 0));
      await tester.pump();
      expect(tester.getSize(rail).width, 520);
      await drag.moveBy(const Offset(-820, 0));
      await tester.pump();
      expect(tester.getSize(rail).width, 360);
      await drag.cancel();
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 280);
      await tester.drag(split, const Offset(70, 0));
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 350);
      await tester.tap(split);
      await tester.pump(const Duration(milliseconds: 80));
      await tester.tap(split);
      await tester.pumpAndSettle();
      expect(tester.getSize(rail).width, 280);
      expect(current(tester).dirty, isFalse);
    },
  );

  testWidgets(
    'keyboard adjusts a focused divider and Home restores automatic sizing',
    (tester) async {
      await boot(tester, size: const Size(1440, 900));
      final divider = keyed('split-inspector');
      final pane = keyed('pane-inspector');
      final handle = find
          .descendant(of: divider, matching: find.byType(GestureDetector))
          .last;
      Focus.of(tester.element(handle)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(tester.getSize(pane).width, 336);
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pumpAndSettle();
      expect(tester.getSize(pane).width, 320);
      expect(current(tester).dirty, isFalse);
    },
  );

  testWidgets(
    'fullscreen keeps the workbench controls and lets dialogs handle Esc first',
    (tester) async {
      final requests = <bool>[];
      await boot(tester, setFullscreen: (value) async => requests.add(value));
      expect(find.byTooltip('全屏 (F11)'), findsOneWidget);
      await tap(tester, fullscreen);
      expect(requests, [true]);
      expect(title, findsNothing);
      expect(find.byTooltip('退出全屏 (Esc)'), findsOneWidget);
      expect(find.byTooltip('保存时间线'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);
      expect(perspective, findsOneWidget);

      await tap(tester, find.byTooltip('检索字幕'));
      expect(find.byType(AlertDialog), findsOneWidget);
      await escape(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(requests, [true]);
      await tap(tester, fullscreen);
      expect(requests, [true, false]);
      expect(title, findsOneWidget);
    },
  );

  testWidgets('F11 ignores repeats and preserves edits and playback', (
    tester,
  ) async {
    final requests = <bool>[];
    await boot(tester, setFullscreen: (value) async => requests.add(value));
    await addCard(tester);
    await tester.tap(find.byTooltip('播放'));
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.f11);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    expect(requests, [true]);
    expect(title, findsNothing);
    expect(find.byTooltip('暂停'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    expect(requests, [true, false]);
    expect(title, findsOneWidget);
    expect(find.byTooltip('暂停'), findsOneWidget);
    expect(current(tester).dirty, isTrue);
    expect(current(tester).timeline.clips, hasLength(1));
    expect(metadata.readAsStringSync(), original);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final nested in [false, true]) {
    testWidgets(
      'Esc returns preview to the ${nested ? 'fullscreen' : 'windowed'} workbench',
      (tester) async {
        final requests = <bool>[];
        await boot(tester, setFullscreen: (value) async => requests.add(value));
        final editor = tester.state(find.byType(TimelineEditor));
        if (nested) await tap(tester, fullscreen);
        expect(find.byTooltip('全屏预览'), findsOneWidget);
        await tap(tester, find.byKey(const ValueKey('preview-fullscreen')));
        expect(requests, [true]);
        expect(fullscreen, findsNothing);
        expect(perspective, findsNothing);
        expect(tester.state(find.byType(TimelineEditor)), same(editor));

        await escape(tester);
        expect(perspective, findsOneWidget);
        expect(tester.state(find.byType(TimelineEditor)), same(editor));
        if (nested) {
          expect(requests, [true]);
          expect(find.byTooltip('退出全屏 (Esc)'), findsOneWidget);
          await escape(tester);
        }
        expect(requests, [true, false]);
        expect(title, findsOneWidget);
      },
    );
  }

  testWidgets(
    'fullscreen controls remain reachable on a 200% scaled 1080p screen',
    (tester) async {
      await tester.runAsync(() async {
        final srt = File(p.join(root.path, 'subtitles', '01-one.srt'));
        await srt.parent.create();
        await srt.writeAsString('1\n00:00:00,000 --> 00:00:04,000\nCaption');
      });
      // A 48 logical pixel taskbar is only present outside fullscreen.
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      const work = Size(960, 492);
      const screen = Size(960, 540);
      final requests = <bool>[];
      final preview = find.byKey(const ValueKey('preview-fullscreen'));
      final canvas = find.byKey(const ValueKey('preview-canvas-stack'));
      await boot(
        tester,
        size: work,
        setFullscreen: (value) async {
          requests.add(value);
          await tester.binding.setSurfaceSize(value ? screen : work);
        },
      );
      expect(find.text('Caption'), findsOneWidget);
      expect(tester.getSize(canvas).height, greaterThan(80));
      expect(fullscreen.hitTestable(), findsOneWidget);
      expect(preview.hitTestable(), findsOneWidget);
      await tap(tester, fullscreen);
      expect(fullscreen.hitTestable(), findsOneWidget);
      expect(preview.hitTestable(), findsOneWidget);
      await tap(tester, preview);
      expect(tester.getRect(canvas), Offset.zero & screen);
      expect(preview.hitTestable(), findsOneWidget);
      await escape(tester);
      await tap(tester, fullscreen);
      expect(title, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.f11);
      await tester.pumpAndSettle();
      expect(title, findsNothing);
      await escape(tester);
      expect(requests, [true, false, true, false]);
      expect(preview.hitTestable(), findsOneWidget);

      await tester.binding.setSurfaceSize(const Size(800, 440));
      await tester.pumpAndSettle();
      expect(tester.getSize(canvas).height, greaterThan(0));
      expect(tester.getBottomRight(find.text('音频')).dy, lessThan(440));
      expect(fullscreen.hitTestable(), findsOneWidget);
      expect(preview.hitTestable(), findsOneWidget);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('native rejection leaves the workbench windowed', (tester) async {
    final requests = <bool>[];
    await boot(
      tester,
      setFullscreen: (value) async {
        requests.add(value);
        throw PlatformException(code: 'fullscreen-denied');
      },
    );
    await tap(tester, fullscreen);
    expect(requests, [true]);
    expect(title, findsOneWidget);
    expect(find.byTooltip('全屏 (F11)'), findsOneWidget);
  });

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
      unawaited(
        tester.binding.handleRequestAppExit().then(
          (value) => discarded = value,
        ),
      );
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
      unawaited(
        repository.store
            .locked(metadata, () async {})
            .then((_) => unlocked = true),
      );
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
          FrameWeaveTimelineClip(
            id: 'video',
            assetId: 'file',
            label: 'demo',
            path: source.path,
            kind: FrameWeaveTimelineAssetKind.video,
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
