import 'dart:io';

import 'package:frameweave_studio/src/ui/resizable_split_view.dart';
import 'package:frameweave_studio/src/ui/studio_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Finder keyed(String id) => find.byKey(ValueKey(id));

Widget workbench(StudioLayout layout, {bool fullscreen = false}) {
  Widget field(String id) => Center(child: TextField(key: ValueKey(id)));
  return MaterialApp(
    home: Scaffold(
      body: Column(
        children: [
          SizedBox(
            height: 40,
            child: StudioLayoutMenu(layout: layout, editing: true),
          ),
          Expanded(
            child: ResizableSplitView(
              layout: layout,
              pane: StudioPane.courses,
              leading: true,
              fullscreen: fullscreen,
              defaultSize: (_) => 180,
              minSize: 160,
              minMainSize: 600,
              side: field('courses'),
              main: ResizableSplitView(
                layout: layout,
                pane: StudioPane.tracks,
                axis: Axis.vertical,
                fullscreen: fullscreen,
                defaultSize: (_) => 230,
                minSize: 200,
                minMainSize: 140,
                side: field('tracks'),
                main: ResizableSplitView(
                  layout: layout,
                  pane: StudioPane.inspector,
                  fullscreen: fullscreen,
                  defaultSize: (_) => 260,
                  minSize: 220,
                  minMainSize: 380,
                  side: field('inspector'),
                  main: field('preview'),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

void main() {
  test('FrameWeave reads a previous layout but never overwrites it', () async {
    final profile = await Directory.systemTemp.createTemp(
      'frameweave-profile-',
    );
    addTearDown(() => profile.delete(recursive: true));
    final legacy = File('${profile.path}/BootcampVideoStudio/layout.json');
    final current = File('${profile.path}/FrameWeaveStudio/layout.json');
    await legacy.parent.create();
    const original =
        '{"timelineOnTop":true,"inspectorTab":"assets","courses":{"size":277}}';
    await legacy.writeAsString(original);
    final layout = StudioLayout(current);
    expect(layout.timelineOnTop, isTrue);
    expect(layout.inspectorTab, InspectorTab.assets);
    expect(layout.size(StudioPane.courses), 277);
    expect(current.existsSync(), isFalse);
    layout.reset();
    await layout.saved;
    expect(current.existsSync(), isTrue);
    expect(StudioLayout(current).timelineOnTop, isFalse);
    expect(legacy.readAsStringSync(), original);
  });
  test(
    'old sizes and visibility survive migration, manual changes and reset',
    () async {
      final root = await Directory.systemTemp.createTemp('studio-docking-');
      addTearDown(() => root.delete(recursive: true));
      final file = File('${root.path}/layout.json');
      await file.writeAsString('''{
      "courses":{"size":202},"inspector":{"hidden":true},"tracks":{"size":-1}
    }''');
      final layout = StudioLayout(file);
      expect(layout.size(StudioPane.courses), 202);
      expect(layout.visible(StudioPane.inspector), isFalse);
      expect(layout.size(StudioPane.tracks), isNull);
      expect(layout.sidesSwapped, isFalse);
      expect(layout.timelineOnTop, isFalse);
      expect(layout.inspectorTab, InspectorTab.combined);

      var notifications = 0;
      layout.addListener(() => notifications++);
      layout.applyPreset(StudioPreset.subtitles);
      expect(notifications, 1);
      layout
        ..flipTimeline()
        ..resize(StudioPane.tracks, 365)
        ..selectTab(InspectorTab.assets);
      await layout.saved;
      final reopened = StudioLayout(file);
      expect(reopened.visible(StudioPane.courses), isFalse);
      expect(reopened.visible(StudioPane.inspector), isTrue);
      expect(reopened.size(StudioPane.inspector), 380);
      expect(reopened.size(StudioPane.tracks), 365);
      expect(reopened.sidesSwapped, isTrue);
      expect(reopened.timelineOnTop, isTrue);
      expect(reopened.inspectorTab, InspectorTab.assets);

      reopened.reset();
      await reopened.saved;
      final reset = StudioLayout(file);
      for (final pane in StudioPane.values) {
        expect(reset.visible(pane), isTrue);
        expect(reset.size(pane), isNull);
      }
      expect(reset.sidesSwapped, isFalse);
      expect(reset.timelineOnTop, isFalse);
      expect(reset.inspectorTab, InspectorTab.combined);

      await file.writeAsString('''{
      "courses":{"size":245},"sidesSwapped":"bad","inspectorTab":"unknown"
    }''');
      final partial = StudioLayout(file);
      expect(partial.size(StudioPane.courses), 245);
      expect(partial.sidesSwapped, isFalse);
      expect(partial.inspectorTab, InspectorTab.combined);
    },
  );

  Future<void> menu(WidgetTester tester, String action) async {
    await tester.tap(keyed('workspace-layout'));
    await tester.pumpAndSettle();
    await tester.tap(keyed(action));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'mirrored dividers follow the pointer and arrow keys on both axes',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final layout = StudioLayout();
      await tester.pumpWidget(workbench(layout));
      await menu(tester, 'swap-sides');
      await menu(tester, 'flip-timeline');
      expect(tester.getRect(keyed('pane-courses')).right, 1280);
      expect(tester.getRect(keyed('pane-inspector')).left, 0);
      expect(tester.getRect(keyed('pane-tracks')).top, 40);
      for (final (pane, delta, arrow, initial) in [
        (
          StudioPane.courses,
          const Offset(-50, 0),
          LogicalKeyboardKey.arrowLeft,
          180,
        ),
        (
          StudioPane.inspector,
          const Offset(50, 0),
          LogicalKeyboardKey.arrowRight,
          260,
        ),
        (
          StudioPane.tracks,
          const Offset(0, 50),
          LogicalKeyboardKey.arrowDown,
          230,
        ),
      ]) {
        final divider = keyed('split-${pane.name}');
        await tester.drag(divider, delta);
        await tester.pumpAndSettle();
        expect(layout.size(pane), initial + 50);
        final handle = find
            .descendant(of: divider, matching: find.byType(GestureDetector))
            .last;
        Focus.of(tester.element(handle)).requestFocus();
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(arrow);
        await tester.pumpAndSettle();
        expect(layout.size(pane), initial + 66);
        if (pane == StudioPane.tracks) {
          layout.flipTimeline();
        } else {
          layout.swapSides();
        }
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(arrow);
        await tester.pumpAndSettle();
        expect(layout.size(pane), initial + 50);
        if (pane != StudioPane.tracks) layout.swapSides();
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets(
    'presets, narrow windows and fullscreen preserve mounted panes and input',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 440));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final layout = StudioLayout();
      await tester.pumpWidget(workbench(layout));
      final states = {
        for (final id in ['courses', 'tracks', 'inspector', 'preview'])
          id: tester.state(keyed(id)),
      };
      await tester.enterText(keyed('inspector'), '未提交');
      await menu(tester, 'preset-review');
      expect(keyed('pane-inspector'), findsNothing);
      expect(tester.getSize(keyed('pane-courses')).width, 200);
      await menu(tester, 'preset-subtitles');
      expect(keyed('pane-courses'), findsNothing);
      expect(tester.getRect(keyed('pane-inspector')).left, 0);
      expect(layout.inspectorTab, InspectorTab.properties);
      await menu(tester, 'preset-audio');
      expect(tester.getRect(keyed('pane-tracks')).top, 40);
      expect(tester.getSize(keyed('pane-tracks')).height, 260);
      await tester.pumpWidget(workbench(layout, fullscreen: true));
      for (final pane in StudioPane.values) {
        expect(keyed('pane-${pane.name}'), findsNothing);
        expect(keyed('split-${pane.name}'), findsNothing);
      }
      expect(tester.getSize(keyed('preview')).width, 800);
      await tester.binding.setSurfaceSize(const Size(1280, 800));
      await tester.pumpWidget(workbench(layout));
      expect(tester.getSize(keyed('pane-tracks')).height, 400);
      await menu(tester, 'preset-editing');
      expect(tester.getSize(keyed('pane-courses')).width, 240);
      expect(layout.inspectorTab, InspectorTab.combined);
      await menu(tester, 'reset-layout');
      expect(tester.getSize(keyed('pane-courses')).width, 180);
      for (final entry in states.entries) {
        expect(tester.state(keyed(entry.key)), same(entry.value));
      }
      expect(find.text('未提交'), findsOneWidget);
    },
  );

  testWidgets('changing docking during a gesture cancels the stale resize', (
    tester,
  ) async {
    final layout = StudioLayout();
    await tester.pumpWidget(workbench(layout));
    final gesture = await tester.startGesture(
      tester.getCenter(keyed('split-tracks')),
    );
    await gesture.moveBy(const Offset(0, -60));
    await tester.pump();
    expect(tester.getSize(keyed('pane-tracks')).height, 290);
    layout.flipTimeline();
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(layout.size(StudioPane.tracks), isNull);
    expect(tester.getSize(keyed('pane-tracks')).height, 230);
    expect(tester.getRect(keyed('pane-tracks')).top, 40);
  });
}
