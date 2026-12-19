import 'dart:io';

import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/asset_browser.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

FrameWeaveTimelineAsset _asset(
  String id,
  FrameWeaveTimelineAssetKind kind, {
  String path = '',
  bool exists = true,
}) => FrameWeaveTimelineAsset(
  id: id,
  label: id,
  kind: kind,
  path: path,
  exists: exists,
);

Finder _key(String name) => find.byKey(ValueKey(name));
Finder _button(String id) => _key('asset-button-$id');

Future<void> _pump(
  WidgetTester tester,
  List<FrameWeaveTimelineAsset> assets, {
  ValueChanged<FrameWeaveTimelineAsset>? onAdd,
  DragTargetAcceptWithDetails<FrameWeaveTimelineAsset>? onDrop,
  VoidCallback? command,
  double height = 440,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        body: CallbackShortcuts(
          bindings: {
            if (command != null) ...{
              const SingleActivator(LogicalKeyboardKey.space): command,
              const SingleActivator(LogicalKeyboardKey.delete): command,
              const SingleActivator(LogicalKeyboardKey.keyK, control: true):
                  command,
            },
          },
          child: Row(
            children: [
              SizedBox(
                width: 192,
                height: height,
                child: ListView(
                  children: [
                    AssetBrowser(assets: assets, onAdd: onAdd ?? (_) {}),
                  ],
                ),
              ),
              Expanded(
                child: DragTarget<FrameWeaveTimelineAsset>(
                  onAcceptWithDetails: onDrop,
                  builder: (_, _, _) =>
                      const SizedBox.expand(key: ValueKey('drop')),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _menu(WidgetTester tester, String id) async {
  final mouse = await tester.startGesture(
    tester.getCenter(_button(id)),
    buttons: kSecondaryButton,
    kind: PointerDeviceKind.mouse,
  );
  await mouse.up();
  await tester.pumpAndSettle();
}

void main() {
  final search = _key('asset-search');
  const text = FrameWeaveTimelineAssetKind.text;
  const video = FrameWeaveTimelineAssetKind.video;
  const image = FrameWeaveTimelineAssetKind.image;

  testWidgets(
    'search spans pages and combines with type at inspector minimum width',
    (tester) async {
      final assets = [
        for (var i = 0; i < 26; i++) _asset('Card $i', text, exists: false),
        _asset('Intro', video, path: 'clip/HELLO.mp4'),
      ];
      await _pump(tester, assets);
      expect(_button('Card 0'), findsOneWidget);
      expect(_button('Card 12'), findsNothing);
      final more = _key('asset-show-more');
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(_button('Card 12'), findsOneWidget);
      await tester.ensureVisible(search);
      await tester.enterText(search, '  hello ');
      await tester.pumpAndSettle();
      expect(_button('Intro'), findsOneWidget);
      expect(_button('Card 0'), findsNothing);
      await tester.tap(_key('asset-kind'));
      await tester.pumpAndSettle();
      await tester.tap(_key('asset-kind-text'));
      await tester.pumpAndSettle();
      expect(find.text('未找到匹配素材'), findsOneWidget);
      await tester.tap(find.byTooltip('清除素材搜索'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(_button('Card 0'), findsOneWidget);
      expect(_button('Card 12'), findsNothing);
      await tester.enterText(search, 'intro');
      await tester.pumpAndSettle();
      await tester.tap(find.text('清空筛选'));
      await tester.pumpAndSettle();
      await tester.enterText(search, 'intro');
      await tester.pumpAndSettle();
      expect(_button('Intro'), findsOneWidget);
    },
  );

  testWidgets('search keeps editor shortcuts out of text input', (
    tester,
  ) async {
    var commands = 0;
    await _pump(tester, [], command: () => commands++);
    expect(find.text('暂无素材'), findsOneWidget);
    await tester.enterText(search, 'title');
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(commands, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(search).controller!.text, isEmpty);
  });

  testWidgets(
    'missing file is inspectable but cannot be clicked, added or dragged',
    (tester) async {
      final missing = _asset('Lost', image, path: 'missing.png', exists: false);
      final added = <FrameWeaveTimelineAsset>[];
      await _pump(tester, [missing], onAdd: added.add);
      expect(tester.widget<OutlinedButton>(_button('Lost')).onPressed, isNull);
      expect(find.byType(Draggable<FrameWeaveTimelineAsset>), findsNothing);
      await _menu(tester, 'Lost');
      await tester.tap(find.text('添加到播放头'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看素材信息'));
      await tester.pumpAndSettle();
      expect(find.textContaining('missing.png'), findsOneWidget);
      expect(find.textContaining('文件缺失'), findsOneWidget);
      expect(added, isEmpty);
    },
  );

  testWidgets(
    'click and context add once; drag carries the original object at pointer offset',
    (tester) async {
      final card = _asset('Title', text, exists: false);
      final caption = _asset(
        'Caption',
        FrameWeaveTimelineAssetKind.subtitle,
        exists: false,
      );
      final added = <FrameWeaveTimelineAsset>[];
      DragTargetDetails<FrameWeaveTimelineAsset>? drop;
      await _pump(
        tester,
        [card, caption],
        onAdd: added.add,
        onDrop: (data) => drop = data,
      );
      await tester.tap(_button('Title'));
      await _menu(tester, 'Caption');
      expect(added, [card]);
      await tester.tap(find.text('添加到播放头'));
      await tester.pumpAndSettle();
      expect(added, [card, caption]);
      final start = tester.getCenter(_button('Title'));
      final end = tester.getCenter(_key('drop'));
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(26, 0));
      await tester.pump();
      await drag.moveTo(end);
      await tester.pump();
      await drag.up();
      await tester.pumpAndSettle();
      expect(drop?.data, same(card));
      expect(drop?.offset, end);
      expect(added, [card, caption]);
    },
  );

  testWidgets('narrow inspector tolerates large text and long labels', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final title = '课程标题' * 20;
    await _pump(tester, [_asset(title, text)]);
    await tester.enterText(search, '标题');
    await tester.pumpAndSettle();
    expect(_button(title).hitTestable(), findsOneWidget);
    await tester.tap(_key('asset-kind'));
    await tester.pumpAndSettle();
    expect(_key('asset-kind-text').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('replacing an asset while its menu is open invalidates add', (
    tester,
  ) async {
    final added = <FrameWeaveTimelineAsset>[];
    await _pump(tester, [
      _asset('Intro', video, path: 'old.mp4'),
    ], onAdd: added.add);
    await _menu(tester, 'Intro');
    await _pump(tester, [
      _asset('Intro', video, path: 'new.mp4'),
    ], onAdd: added.add);
    await tester.tap(find.text('添加到播放头'));
    await tester.pumpAndSettle();
    expect(added, isEmpty);
  });

  testWidgets(
    'offscreen image loads on scroll, non-local video keeps an icon',
    (tester) async {
      final fixture = File('test/fixtures/cover.png').absolute.path;
      await _pump(tester, [
        _asset('Remote', video, path: 'https://invalid.example/test.mp4'),
        for (var i = 0; i < 6; i++) _asset('Card $i', text),
        _asset('Cover', image, path: fixture),
      ], height: 140);
      final thumbnail = find.descendant(
        of: _button('Cover'),
        matching: find.byType(RawImage),
      );
      expect(thumbnail, findsNothing);
      expect(find.byIcon(Icons.movie_outlined), findsOneWidget);
      await tester.ensureVisible(_button('Cover'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 60 && thumbnail.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(thumbnail, findsOneWidget);
      expect(
        tester.widget<RawImage>(thumbnail).image!.width,
        lessThanOrEqualTo(96),
      );
      await tester.ensureVisible(_button('Remote'));
      await tester.pumpAndSettle();
      expect(thumbnail, findsNothing);
    },
  );
}
