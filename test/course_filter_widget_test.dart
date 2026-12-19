import 'package:frameweave_studio/main.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _Lessons extends StudioRepository {
  _Lessons() : super('.');

  @override
  Future<List<StudioDraft>> drafts(StudioLesson lesson) async => [];

  @override
  Future<List<StudioLesson>> loadLessons() async => [
    for (final number in [1, 7, for (var i = 20; i <= 60; i++) i])
      StudioLesson(
        number: number,
        slug: 'lesson-$number',
        title: number == 7 ? 'Audio Editing' : 'Lesson $number',
        videoPath: '',
        audioPath: '',
        metadataPath: '',
        timeline: FrameWeaveTimelineProject.empty(),
        assets: const [],
        metadataExtras: {
          'scriptScenes': [
            {
              'id': 'intro',
              'number': 1,
              'title': 'Intro',
              'durationTargetSeconds': 8,
            },
            {
              'id': 'details',
              'number': 2,
              'title': number == 7 ? '混音练习' : 'Details',
              'durationTargetSeconds': 22,
            },
          ],
        },
      ),
  ];
}

void main() {
  final search = find.byKey(const ValueKey('lesson-search'));
  final clear = find.byTooltip('清除课程搜索');
  final details = find.byKey(const ValueKey('scene-nav-details'));
  TimelineEditor editor(WidgetTester tester) =>
      tester.widget<TimelineEditor>(find.byType(TimelineEditor));

  Future<void> boot(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: StudioShell(
          repository: _Lessons(),
          enablePreview: false,
          windowControls: false,
          setFullscreen: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> filter(WidgetTester tester, String text) async {
    await tester.enterText(search, text);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'narrow rail filters lazily and opens the original lesson index',
    (tester) async {
      await boot(tester);
      expect(find.text('Lesson 60'), findsNothing);
      expect(clear, findsNothing);
      await filter(tester, '  aUDio ');
      expect(find.text('Audio Editing'), findsOneWidget);
      expect(details, findsNothing);
      expect(editor(tester).selectedLessonIndex, 0);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(editor(tester).selectedLessonIndex, 1);
      expect(details, findsOneWidget);
      await filter(tester, '60');
      await tester.tap(find.text('Lesson 60'));
      await tester.pumpAndSettle();
      expect(editor(tester).lesson.number, 60);
      await filter(tester, '07');
      await tester.tap(find.text('Audio Editing'));
      await tester.pumpAndSettle();
      expect(editor(tester).selectedLessonIndex, 1);
    },
  );

  testWidgets(
    'scene search jumps across lessons and clearing preserves the playhead',
    (tester) async {
      await boot(tester);
      await filter(tester, '混音');
      expect(find.byKey(const ValueKey('scene-nav-intro')), findsNothing);
      await tester.tap(details);
      await tester.pumpAndSettle();
      expect(editor(tester).lesson.number, 7);
      expect(editor(tester).selectedScene?.id, 'details');
      expect(editor(tester).playhead, 8);
      await tester.tap(clear);
      await tester.pumpAndSettle();
      expect(clear, findsNothing);
      expect(tester.widget<TextField>(search).focusNode!.hasFocus, isTrue);
      expect(editor(tester).playhead, 8);
      expect(editor(tester).selectedScene?.id, 'details');
      await tester.tap(find.byKey(const ValueKey('scene-nav-intro')));
      await tester.pumpAndSettle();
      expect(editor(tester).playhead, 0);
    },
  );

  testWidgets('Esc clears an empty result before exiting fullscreen', (
    tester,
  ) async {
    await boot(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pumpAndSettle();
    await filter(tester, 'missing');
    expect(find.text('未找到课程或场景'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('未找到课程或场景'), findsNothing);
    expect(find.text('Audio Editing'), findsOneWidget);
    expect(find.byTooltip('退出全屏 (Esc)'), findsOneWidget);
    expect(clear, findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byTooltip('全屏 (F11)'), findsOneWidget);
  });
}
