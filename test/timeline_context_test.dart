import 'package:frameweave_studio/src/playback_controller.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:frameweave_studio/src/timeline_models.dart';
import 'package:frameweave_studio/src/ui/timeline_tracks.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Finder _key(String id) => find.byKey(ValueKey('timeline-$id'));

StudioLesson _lesson(int number) => StudioLesson(
  number: number,
  slug: 'lesson-$number',
  title: 'Lesson $number',
  videoPath: '',
  audioPath: '',
  metadataPath: '',
  metadataExtras: const {},
  assets: const [
    StudioAsset(
      id: 'title',
      label: '标题',
      kind: FrameWeaveTimelineAssetKind.text,
      path: '',
    ),
    StudioAsset(
      id: 'lost',
      label: '缺失',
      kind: FrameWeaveTimelineAssetKind.audio,
      path: 'missing.mp3',
      exists: false,
    ),
  ],
  timeline: FrameWeaveTimelineProject.empty()
    ..clips.addAll([
      for (final (i, name) in ['a', 'b', 'locked'].indexed)
        FrameWeaveTimelineClip(
          id: name,
          assetId: 'title',
          label: name,
          path: '',
          kind: FrameWeaveTimelineAssetKind.text,
          startSeconds: 1 + i * 8.0,
          durationSeconds: 5,
          locked: i == 2,
        ),
    ]),
);

class _Workbench {
  final lessons = [_lesson(1), _lesson(2), _lesson(3)];
  StudioLesson get lesson => lessons[1];
  FrameWeaveTimelineProject get project => lesson.timeline;
  FrameWeaveTimelineTrack get track => project.trackFor(project.clips.first);
  final key = GlobalKey<TimelineTracksState>();
  final drops = <(FrameWeaveTimelineAsset, FrameWeaveTimelineTrack, double)>[];
  final deleted = <String>{};
  Set<String> selected = {'a', 'b', 'locked'};
  late StateSetter update;
  late final playback = PlaybackController(
    project: () => project,
    enablePreview: false,
    initialPosition: 5,
  );

  Future<void> pump(WidgetTester tester) async {
    addTearDown(playback.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (_, setState) {
              update = setState;
              return Column(
                children: [
                  Row(
                    children: [
                      for (final asset in lesson.timelineAssets)
                        Draggable<FrameWeaveTimelineAsset>(
                          data: asset,
                          dragAnchorStrategy: pointerDragAnchorStrategy,
                          feedback: const SizedBox(width: 90, height: 30),
                          child: SizedBox(
                            key: ValueKey('timeline-source-${asset.id}'),
                            width: 100,
                            height: 50,
                            child: Text(asset.label),
                          ),
                        ),
                    ],
                  ),
                  Expanded(
                    child: Focus(
                      child: TimelineTracks(
                        key: key,
                        lesson: lesson,
                        lessons: lessons,
                        lessonIndex: 1,
                        offsets: const [0, 30, 60],
                        duration: 90,
                        scene: null,
                        playback: playback,
                        selectedIds: selected,
                        onSelect: (ids) => setState(() => selected = ids),
                        onSelectTrack: (_) {},
                        onEdit: (label, before) => setState(
                          () => lesson.history.record(label, before),
                        ),
                        onRemove: () => deleted.addAll(selected),
                        onUndo: () => setState(
                          () => lesson.timeline = lesson.history.undo(project)!,
                        ),
                        onRedo: () {},
                        onDropAsset: (asset, track, seconds) =>
                            drops.add((asset, track, seconds)),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }
}

Future<void> _tap(WidgetTester tester, String key, {bool right = false}) async {
  await tester.tap(
    _key(key),
    kind: PointerDeviceKind.mouse,
    buttons: right ? kSecondaryButton : kPrimaryButton,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'clip context actions preserve groups, exclude locked clips and undo once',
    (tester) async {
      final w = _Workbench();
      await w.pump(tester);
      final original = w.project.toJson();
      await _tap(tester, 'clip-b', right: true);
      expect(w.selected, {'a', 'b', 'locked'});
      expect(w.playback.position, 5);
      expect(w.lesson.history.undoLabel, isNull);
      await _tap(tester, 'clip-menu-hide');
      expect(w.project.clips.map((c) => c.hidden), [true, true, false]);
      await _tap(tester, 'undo');
      expect(w.project.toJson(), original);
      expect(w.lesson.history.undoLabel, isNull);
      await _tap(tester, 'clip-a', right: true);
      await _tap(tester, 'clip-menu-copy');
      expect(w.project.clips, hasLength(5));
      expect(w.selected, hasLength(2));
      expect(w.lesson.history.undoLabel, '复制片段');
    },
  );

  testWidgets(
    'right click retargets without dragging; only unlock is enabled on a locked clip',
    (tester) async {
      final w = _Workbench()..selected = {'a'};
      await w.pump(tester);
      await _tap(tester, 'clip-locked', right: true);
      expect(w.selected, {'locked'});
      for (final op in ['copy', 'delete', 'hide']) {
        expect(
          tester.widget<PopupMenuItem<String>>(_key('clip-menu-$op')).enabled,
          isFalse,
        );
      }
      await _tap(tester, 'clip-menu-lock');
      expect(w.project.clips.last.locked, isFalse);
      await _tap(tester, 'clip-b', right: true);
      await _tap(tester, 'clip-menu-delete');
      expect(w.deleted, {'b'});
      expect(w.playback.position, 5);
      await tester.drag(_key('clip-a'), const Offset(30, 0));
      await tester.pumpAndSettle();
      expect(w.project.clips.first.startSeconds, greaterThan(1));
      expect(w.lesson.history.undoLabel, '移动片段');
    },
  );

  testWidgets(
    'stale menus and read-only commands cannot mutate a replacement project',
    (tester) async {
      final w = _Workbench();
      await w.pump(tester);
      await _tap(tester, 'clip-a', right: true);
      w.update(() => w.lesson.timeline = w.project.copy());
      await tester.pumpAndSettle();
      await _tap(tester, 'clip-menu-hide');
      w.update(() => w.lesson.readError = 'read only');
      await tester.pump();
      w.key.currentState!
        ..duplicateSelection()
        ..toggleSelectionLock()
        ..toggleSelectionVisibility()
        ..addLayer(FrameWeaveTimelineTrackKind.text);
      expect(w.lesson.history.undoLabel, isNull);
      expect(w.project.clips.first.hidden, isFalse);
      expect(tester.widget<IconButton>(_key('copy')).onPressed, isNull);
    },
  );

  testWidgets(
    'right click opens layer options without seeking or changing clip selection',
    (tester) async {
      final w = _Workbench();
      await w.pump(tester);
      final id = w.track.id;
      final index = w.project.tracks.indexOf(w.track);
      await _tap(tester, 'track-$id', right: true);
      expect(w.lesson.history.undoLabel, isNull);
      expect(w.selected, {'a', 'b', 'locked'});
      expect(w.playback.position, 5);
      await _tap(tester, 'track-up-$id');
      expect(w.project.tracks.indexOf(w.track), index - 1);
      expect(w.lesson.history.undoLabel, '调整图层顺序');
    },
  );

  testWidgets(
    'asset drag crosses lesson boundaries and uses pointer time after zoom and pan',
    (tester) async {
      final w = _Workbench();
      await w.pump(tester);
      final marker = _key('drop-marker');
      final drag = await tester.startGesture(
        tester.getCenter(_key('source-title')),
      );
      await drag.moveTo(tester.getCenter(_key('course-clip-0-a')));
      await tester.pump();
      expect(marker, findsNothing);
      await drag.moveTo(tester.getCenter(_key('clip-a')));
      await tester.pump();
      expect(marker, findsOneWidget);
      await drag.moveTo(tester.getCenter(_key('course-clip-2-a')));
      await tester.pump();
      expect(marker, findsNothing);
      await drag.up();
      await tester.pumpAndSettle();
      expect(w.drops, isEmpty);
      await _tap(tester, 'zoom-in');
      w.key.currentState!.zoomIn();
      await tester.pumpAndSettle();
      final scale = (tester.getSize(_key('ruler')).width - 2) / 90;
      tester
          .widget<SingleChildScrollView>(_key('scroll'))
          .controller!
          .jumpTo(37 * scale);
      await tester.pumpAndSettle();
      final pointer = tester.getCenter(_key('clip-b'));
      final next = await tester.startGesture(
        tester.getCenter(_key('source-title')),
      );
      await next.moveTo(pointer - const Offset(10, 0));
      await tester.pump();
      await next.moveTo(pointer);
      await tester.pump();
      expect(tester.getTopLeft(marker).dx, closeTo(pointer.dx, .01));
      await next.up();
      await tester.pumpAndSettle();
      final (asset, track, seconds) = w.drops.single;
      expect(asset.id, 'title');
      expect(track, w.track);
      expect(seconds, closeTo(11.5, .001));
      expect(marker, findsNothing);
      expect(w.playback.position, 5);
      expect(w.lesson.history.undoLabel, isNull);
    },
  );

  testWidgets(
    'missing files, mismatched or hidden layers and stale assets reject drops',
    (tester) async {
      final w = _Workbench();
      await w.pump(tester);
      final audio = w.project.tracks.firstWhere(
        (t) => t.kind == FrameWeaveTimelineTrackKind.audio,
      );
      final audioLane = Offset(
        tester.getCenter(_key('clip-b')).dx,
        tester.getCenter(_key('track-${audio.id}')).dy,
      );
      for (final id in ['lost', 'title']) {
        await tester.dragFrom(
          tester.getCenter(_key('source-$id')),
          audioLane - tester.getCenter(_key('source-$id')),
        );
        await tester.pumpAndSettle();
      }
      await _tap(tester, 'track-visibility-${w.track.id}');
      final point = tester.getCenter(_key('clip-a'));
      await tester.dragFrom(
        tester.getCenter(_key('source-title')),
        point - tester.getCenter(_key('source-title')),
      );
      await tester.pumpAndSettle();
      await _tap(tester, 'track-visibility-${w.track.id}');
      final drag = await tester.startGesture(
        tester.getCenter(_key('source-title')),
      );
      await drag.moveTo(point);
      await tester.pump();
      expect(_key('drop-marker'), findsOneWidget);
      w.lesson.assets = [];
      await drag.up();
      await tester.pumpAndSettle();
      expect(w.drops, isEmpty);
    },
  );
}
