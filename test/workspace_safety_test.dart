import 'dart:convert';
import 'dart:io';

import 'package:bootcamp_video_studio/src/change_summary.dart';
import 'package:bootcamp_video_studio/src/repository.dart';
import 'package:bootcamp_video_studio/src/timeline_models.dart';
import 'package:bootcamp_video_studio/src/workspace_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late File document;
  late StudioRepository repo;
  Future<StudioLesson> read() async => (await repo.loadLessons()).single;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('bvs-storage-');
    repo = StudioRepository(root.path);
    await File(p.join(root.path, 'manifest.json'))
        .writeAsString('{"lessons":[{"number":1,"slug":"example"}]}');
    document = File(
      p.join(root.path, 'video-studio', 'metadata', '01-example.json'),
    );
    await document.parent.create(recursive: true);
  });
  tearDown(() => root.delete(recursive: true));

  test('snapshots retain independent requests, nested extras and the live clip order', () {
    final original = BootcampTimelineProject.fromJson({
      'clips': [
        {'id': 'b', 'startSeconds': 5, 'locked': true},
        {'id': 'a', 'startSeconds': 1, 'hidden': true},
      ],
      'aiRequests': [
        {
          'id': 'r',
          'annotationId': 'a',
          'instruction': 'keep',
          'status': 'ready',
          'error': 'old',
          'region': {
            'x': 0.1,
            'extra': {'keep': true},
          },
          'nested': [
            {'v': 1},
          ],
        },
      ],
    });
    final copy = original.copy();
    expect(copy.toJson(), original.toJson());
    expect(original.clips.first.id, 'b');
    expect(copy.clips.last.hidden, isTrue);
    expect(copy.clips.first.locked, isTrue);
    final request = copy.aiRequests.single;
    request.instruction = 'changed';
    request.extra['nested'][0]['v'] = 9;
    request.regionExtra['extra']['keep'] = false;
    final initial = original.aiRequests.single;
    expect(initial.instruction, 'keep');
    expect(initial.extra['nested'][0]['v'], 1);
    expect(initial.regionExtra['extra']['keep'], true);
  });

  test(
    'history differences include canvas, frame rate and changed source length',
    () {
      final project = BootcampTimelineProject.fromJson({
        'clips': [
          {'id': 'clip', 'kind': 'video', 'sourceDurationSeconds': 11},
        ],
      });
      final before = project.toJson();
      project.canvasWidth = 800;
      project.canvasHeight = 600;
      project.fps = 25;
      project.clips.single.sourceDurationSeconds = 18;
      final changes =
          TimelineChangeSummary.compare(before, project.toJson())['changes']
              as List;
      expect(changes.first['fields'], ['sourceDurationSeconds']);
      expect(
        changes.skip(1).map((c) => c['field']),
        unorderedEquals(['canvasWidth', 'canvasHeight', 'fps']),
      );
    },
  );

  test(
    'stale desktop writes and newly created files cannot overwrite MCP changes',
    () async {
      await document.writeAsString(
        '{"future":"x,]", "timeline":{"durationSeconds":9,},}',
      );
      final desktop = await read();
      final mcp = (await StudioRepository(root.path).loadLessons()).single;
      mcp.timeline.annotations.add(
        BootcampAnnotationRegion.fromJson({'id': 'ai'}),
      );
      await repo.saveLesson(mcp, source: 'mcp', operationId: 'op1');
      final committed = await document.readAsString();
      expect(jsonDecode(committed)['future'], 'x,]');
      expect(jsonDecode(committed)['studioEdit']['operationId'], 'op1');
      desktop.dirty = true;
      desktop.timeline.durationSeconds = 18;
      await expectLater(
        repo.saveLesson(desktop),
        throwsA(isA<RevisionConflict>()),
      );
      expect(await document.readAsString(), committed);
      expect(desktop.dirty, isTrue);
      expect(desktop.timeline.durationSeconds, 18);
      await repo.reloadLesson(desktop);
      expect(desktop.timeline.annotations.single.id, 'ai');
      await repo.saveLesson(desktop);
      expect(desktop.revision, 2);
      await document.delete();
      await expectLater(
        repo.saveLesson(desktop),
        throwsA(isA<RevisionConflict>()),
      );
      expect(await document.exists(), isFalse);
    },
  );

  test('two first writes have exactly one winner', () async {
    final a = await read();
    final b = await read();
    Future<bool> commit(StudioLesson l) async {
      try {
        await repo.saveLesson(l);
        return true;
      } on RevisionConflict {
        return false;
      }
    }

    expect(
      await Future.wait([commit(a), commit(b)]),
      unorderedEquals([true, false]),
    );
    expect((await read()).revision, 1);
  });

  test('invalid JSON remains read-only; failed reload does not modify a live timeline', () async {
    final good = await read();
    good.timeline.durationSeconds = 77;
    const raw = '{"truncated":';
    await document.writeAsString(raw);
    final broken = await read();
    expect(broken.readOnly, isTrue);
    await expectLater(repo.saveLesson(broken), throwsStateError);
    await expectLater(repo.reloadLesson(good), throwsFormatException);
    expect(good.timeline.durationSeconds, 77);
    expect(await document.readAsString(), raw);
    await document.writeAsString('{"timeline":{"clips":"bad"}}');
    expect((await read()).readOnly, isTrue);
  });

  test(
    'future schemas and unencodable numbers never become editable defaults',
    () async {
      for (final raw in [
        '{"schemaVersion":"4"}',
        '{"timeline":{"schemaVersion":4}}',
        '{"schemaVersion":"not-a-version"}',
        '{"timeline":{"durationSeconds":"Infinity"}}',
        '{"timeline":{"annotations":[{"startSeconds":"NaN"}]}}',
        '{"timeline":{"fps":1e999}}',
        '{"extension":[{"futureValue":1e999}]}',
      ]) {
        await document.writeAsString(raw);
        final broken = await read();
        expect(broken.readOnly, isTrue, reason: raw);
        await expectLater(repo.saveLesson(broken), throwsStateError);
        expect(await document.readAsString(), raw);
      }
      await document.writeAsString(
        '{"schemaVersion":"2","timeline":{"fps":"25"}}',
      );
      final compatible = await read();
      expect(compatible.readOnly, isFalse);
      expect(compatible.timeline.fps, 25);
    },
  );

  test(
    'recovery never overwrites another session or deletes a newer draft',
    () async {
      final owner = await read()
        ..dirty = true;
      owner.timeline.durationSeconds = 12;
      await repo.saveDraft(owner);
      final second = StudioRepository(root.path);
      final fresh = (await second.loadLessons()).single;
      final shown = (await second.drafts(fresh)).single;
      second.recoverDraft(fresh, shown);
      expect(fresh.timeline.durationSeconds, 12);
      fresh.timeline.durationSeconds = 15;
      await second.saveDraft(fresh);
      expect(
        (await repo.drafts(owner)).map((d) => d.timeline.durationSeconds),
        unorderedEquals([12, 15]),
      );
      owner.timeline.durationSeconds = 19;
      await repo.saveDraft(owner);
      await second.saveLesson(fresh);
      await second.discardDraft(fresh);
      expect((await second.drafts(fresh)).single.timeline.durationSeconds, 19);
      await expectLater(second.discardDraft(fresh, shown), throwsStateError);
      final newest = (await second.drafts(fresh)).single;
      expect(newest.timeline.durationSeconds, 19);
      expect((await read()).timeline.durationSeconds, 15);
      await second.discardDraft(fresh, newest);
      expect(await repo.drafts(owner), isEmpty);
    },
  );

  test('one corrupt sidecar does not hide the other drafts or become a blank course', () async {
    final lesson = await read()
      ..dirty = true;
    lesson.timeline.durationSeconds = 8;
    await repo.saveDraft(lesson);
    final valid = (await repo.drafts(lesson)).single;
    final broken = File(p.join(valid.file.parent.path, 'damaged.json'));
    await broken.writeAsString('{"timeline":');
    final reopened = await read();
    final draft = (await repo.drafts(reopened)).single;
    expect(reopened.draftReadErrors.single, contains('damaged.json'));
    repo.recoverDraft(reopened, draft);
    expect(reopened.timeline.durationSeconds, 8);
    expect(() => repo.recoverDraft(reopened, draft), throwsStateError);
    expect(await broken.readAsString(), '{"timeline":');
    expect(document.existsSync(), isFalse);
  });

  test(
    'replacement failure leaves the original intact and removes its temp file',
    () async {
      const raw = '{"title":"keep"}';
      await document.writeAsString(raw);
      repo = StudioRepository(
        root.path,
        store: WorkspaceStore(
          replace: (temp, target) async {
            if (target.path == document.path) {
              throw const FileSystemException('injected failure');
            }
            await temp.rename(target.path);
          },
        ),
      );
      final lesson = await read()
        ..dirty = true;
      await expectLater(
        repo.saveLesson(lesson),
        throwsA(isA<FileSystemException>()),
      );
      expect(await document.readAsString(), raw);
      expect(lesson.dirty, isTrue);
      expect(document.parent.listSync().whereType<File>().length, 1);
    },
  );

  test(
    'save freezes its snapshot and does not mark newer edits clean',
    () async {
      final lesson = await read();
      lesson.timeline.durationSeconds = 12;
      final saving = repo.saveLesson(lesson);
      lesson.timeline.durationSeconds = 19;
      await saving;
      expect(lesson.dirty, isTrue);
      expect(lesson.timeline.durationSeconds, 19);
      expect((await read()).timeline.durationSeconds, 12);
    },
  );

  test('draft recovery is explicit and bound to its base; ten versions can be restored', () async {
    final lesson = await read();
    lesson.dirty = true;
    lesson.timeline.durationSeconds = 13;
    await repo.saveDraft(lesson);
    expect(document.existsSync(), isFalse);
    final reopened = await read();
    final draft = (await repo.drafts(reopened)).single;
    repo.recoverDraft(reopened, draft);
    expect(reopened.timeline.durationSeconds, 13);
    expect(reopened.dirty, isTrue);
    await repo.saveLesson(reopened);
    expect(
      () => repo.recoverDraft(reopened, draft),
      throwsA(isA<RevisionConflict>()),
    );
    await repo.discardDraft(reopened);
    expect(await repo.drafts(reopened), isEmpty);
    for (var i = 1; i <= 12; i++) {
      reopened.timeline.durationSeconds = 13.0 + i;
      await repo.saveLesson(reopened);
    }
    final history = await repo.versions(reopened);
    expect(history, hasLength(10));
    final previous = await repo.versionTimeline(reopened, history.first);
    expect(previous.durationSeconds, 24);
    reopened.replaceTimeline(previous, 'restore');
    expect((await read()).timeline.durationSeconds, 25);
    expect(reopened.restoreEdit(), isTrue);
    expect(reopened.timeline.durationSeconds, 25);
    expect(reopened.dirty, isFalse);
    expect(reopened.restoreEdit(redo: true), isTrue);
    expect(reopened.timeline.durationSeconds, 24);
  });
}
