import 'dart:convert';
import 'dart:io';

import 'package:frameweave_studio/src/edit_commands.dart';
import 'package:frameweave_studio/src/edit_plans.dart';
import 'package:frameweave_studio/src/mcp_server.dart';
import 'package:frameweave_studio/src/repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late StudioRepository repository;
  late FrameWeaveMcpServer mcp;
  late File metadata;
  const create = {
    'type': 'create_annotation',
    'annotation_id': 'box',
    'x': 0.2,
    'y': 0.1,
    'width': 0.3,
    'height': 0.4,
    'start_seconds': 1,
    'end_seconds': 3,
  };
  const request = {
    'type': 'create_ai_request',
    'annotation_id': 'box',
    'instruction': 'check contrast',
  };
  Future<StudioLesson> load() async => (await repository.loadLessons()).single;
  Future<Map<String, dynamic>> call(
    String name,
    Map<String, dynamic> args, {
    bool error = false,
  }) async {
    final reply = await mcp.handleRequest({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'tools/call',
      'params': {
        'name': 'frameweave_$name',
        'arguments': {'lesson': 1, ...args},
      },
    });
    final result = reply!['result'];
    expect(
      result['isError'] == true,
      error,
      reason: result['content'].toString(),
    );
    return Map<String, dynamic>.from(result['structuredContent'] as Map);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('frameweave-txn-');
    await File(p.join(root.path, 'manifest.json'))
        .writeAsString('{"lessons":[{"slug":"one","number":1}]}');
    metadata = File(
      p.join(root.path, 'video-studio', 'metadata', '01-one.json'),
    );
    await metadata.parent.create(recursive: true);
    await metadata.writeAsString(
      '{"timeline":{"durationSeconds":15},"keep":true}',
    );
    repository = StudioRepository(root.path);
    mcp = FrameWeaveMcpServer(StudioRepository(root.path));
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'tool schemas keep transaction flags out of the six operation variants',
    () async {
      final reply = await mcp.handleRequest({'id': 1, 'method': 'tools/list'});
      final tools = {
        for (final tool in reply!['result']['tools'] as List)
          tool['name']: tool['inputSchema'],
      };
      expect(tools, hasLength(23));
      final batch = tools['frameweave_apply_edit_plan'];
      expect(batch['properties']['dry_run']['default'], true);
      expect(batch['additionalProperties'], false);
      final variants =
          batch['properties']['operations']['items']['oneOf'] as List;
      expect(variants, hasLength(9));
      for (final variant in variants) {
        final fields = variant['properties'] as Map;
        final type = fields['type']['const'];
        final single = tools['frameweave_$type'];
        expect(single['additionalProperties'], false);
        expect(variant['additionalProperties'], false);
        expect(single['properties']['operation_id']['maxLength'], 200);
        for (final flag in ['dry_run', 'submit_for_review', 'save']) {
          expect(single['properties'][flag]['default'], false);
          expect(batch['properties'][flag]['type'], 'boolean');
          expect(fields, isNot(contains(flag)));
        }
        for (final option in [
          'lesson',
          'operation_id',
          'plan_id',
          'operations',
        ]) {
          expect(fields, isNot(contains(option)));
        }
        if (type == 'delete_annotation') {
          expect(fields['cascade']['default'], false);
        }
        if (type == 'add_image_overlay') {
          expect(fields['z_index']['type'], 'integer');
        }
      }
    },
  );

  test(
    'invalid fields, flags and nested envelopes cannot alter dirty edits',
    () async {
      await call('apply_edit_plan', {
        'operations': [create, request],
        'dry_run': false,
      });
      final snapshot = await call('get_course_timeline', {});
      final disk = await metadata.readAsBytes();
      const update = {'annotation_id': 'box', 'label': 'new'};
      const deletion = {'type': 'delete_annotation', 'annotation_id': 'box'};
      for (final extra in <Map<String, dynamic>>[
        {'type': 'delete_annotation'},
        {'operation_id': ''},
        {'operation_id': null},
        {'operation_id': 'x' * 201},
        {'annotation_id': '  '},
        {'lesson': 1.5},
        {'dry_run': 1},
        {'submit_for_review': 'true'},
        {'save': 'false'},
        {'dry_run': true, 'save': true},
        {'submit_for_review': true},
        {'plan_id': ''},
        {'cascade': false},
        {'label': null},
        {'start_seconds': '1'},
        {'x': double.nan},
        {'y': -0.1},
        {'width': 0},
        {'height': 1.5},
        {'width': .005},
        {'x': .9, 'width': .3},
        {'y': .8},
      ]) {
        final result = await call('update_annotation', {
          ...update,
          ...extra,
        }, error: true);
        expect(result['code'], 'invalid_arguments', reason: '$extra');
      }
      await call('update_annotation', {'annotation_id': 'box'}, error: true);
      await call('delete_annotation', {
        'annotation_id': 'box',
        'cascade': 'true',
      }, error: true);
      await call('reload_timeline', {'discard_changes': 'yes'}, error: true);
      for (final extra in <Map<String, dynamic>>[
        {'dry_run': false},
        {'save': true},
        {'lesson': 1},
        {'submit_for_review': true},
        {'operation_id': 'nested'},
        {'plan_id': 'nested'},
        {
          'flags': {'save': true},
        },
        {
          'operations': [deletion],
        },
        {'cascade': 1},
        {'cascade': null},
        {'typo': false},
      ]) {
        final result = await call('apply_edit_plan', {
          'operations': [
            request,
            {...deletion, ...extra},
          ],
          'dry_run': false,
          'save': true,
        }, error: true);
        expect(result['code'], 'invalid_arguments', reason: '$extra');
      }
      for (final args in <Map<String, dynamic>>[
        {
          'operations': [deletion],
          'save': true,
        },
        {
          'operations': [deletion],
          'dry_run': true,
          'save': true,
        },
        {
          'operations': [deletion],
          'dry_run': false,
          'submit_for_review': true,
        },
        {
          'operations': [deletion],
          'plan_id': '',
        },
        {
          'operations': [deletion],
          'plan_id': 'x',
        },
        {'plan_id': 'x', 'operation_id': 'override'},
        {
          'operations': [deletion],
          'operation_id': ' ',
        },
        {'operations': <Object?>[]},
        {
          'operations': [null],
        },
        {
          'operations': [
            {'type': 'apply_edit_plan'},
          ],
        },
        {
          'operations': [deletion],
          'dry_run': false,
          'save': true,
          'typo': 1,
        },
      ]) {
        final result = await call('apply_edit_plan', args, error: true);
        expect(result['code'], 'invalid_arguments', reason: '$args');
      }
      for (final z in [1.5, double.infinity, '1']) {
        final result = await call('add_image_overlay', {
          'asset_id': 'image-2',
          'start_seconds': 1,
          'duration_seconds': 1,
          'z_index': z,
        }, error: true);
        expect(result['code'], 'invalid_arguments');
      }
      expect(await call('get_course_timeline', {}), snapshot);
      expect((await call('list_edit_plans', {}))['plans'], isEmpty);
      expect(await metadata.readAsBytes(), disk);
      await call('delete_annotation', {
        'annotation_id': 'box',
        'cascade': true,
      });
      expect(
        (await call('get_course_timeline', {}))['timeline']['aiRequests'],
        isEmpty,
      );
    },
  );

  test('single tools stage by default, validate IDs, protect dirty reload and retain orphan requests', () async {
    final args = Map.of(create)..remove('type');
    final before = await metadata.readAsBytes();
    final staged = await call('create_annotation', args);
    expect(staged['saved'], isFalse);
    expect(await metadata.readAsBytes(), before);
    await call('create_annotation', args, error: true);
    await call('reload_timeline', {}, error: true);
    await call('create_ai_request', {
      'annotation_id': 'box',
      'instruction': 'edit',
    });
    await call('delete_annotation', {'annotation_id': 'box', 'save': true});
    final lesson = await load();
    expect(lesson.timeline.annotations, isEmpty);
    expect(lesson.timeline.aiRequests.single.annotationId, 'box');
    expect(lesson.metadataExtras['keep'], true);
  });

  test('clearing an instruction in a frozen candidate keeps the original request intact', () async {
    await call('apply_edit_plan', {
      'operations': [create, request],
      'dry_run': false,
      'save': true,
    });
    final preview = await call('apply_edit_plan', {
      'operations': [
        {
          'type': 'update_annotation',
          'annotation_id': 'box',
          'ai_instruction': '',
        },
      ],
    });
    expect(preview['changes']['changes'].single['after']['aiInstruction'], '');
    await call('apply_edit_plan', {
      'plan_id': preview['plan_id'],
      'dry_run': false,
      'save': true,
    });
    final saved = (await load()).timeline;
    expect(saved.annotations.single.aiInstruction, '');
    expect(saved.aiRequests.single.instruction, 'check contrast');
  });

  test('a failed batch and default dry run are side-effect free; commit uses frozen IDs', () async {
    final original = await metadata.readAsBytes();
    await call('apply_edit_plan', {
      'operations': [create, create],
      'dry_run': false,
      'save': true,
    }, error: true);
    await call('apply_edit_plan', {
      'operations': [
        {...create, 'end_seconds': 0},
      ],
    }, error: true);
    final preview = await call('apply_edit_plan', {
      'operations': [create, request],
    });
    final id = preview['operations'][1]['ai_request']['id'];
    expect(
      (await call('get_course_timeline', {}))['timeline']['annotations'],
      isEmpty,
    );
    expect(await metadata.readAsBytes(), original);
    expect((await call('list_edit_plans', {}))['plans'], isEmpty);
    await call('apply_edit_plan', {
      'plan_id': preview['plan_id'],
      'dry_run': false,
      'save': true,
    });
    expect((await load()).timeline.aiRequests.single.id, id);
    expect((await load()).revision, 1);
  });

  test(
    'operation IDs survive restart, differing intent cannot reuse the key',
    () async {
      final op = {
        'operations': [create, request],
        'dry_run': false,
        'save': true,
        'operation_id': 'retry',
      };
      await call('apply_edit_plan', op);
      final bytes = await metadata.readAsBytes();
      mcp = FrameWeaveMcpServer(StudioRepository(root.path));
      final retry = await call('apply_edit_plan', op);
      expect(retry['replayed'], true);
      await call('apply_edit_plan', {
        ...op,
        'operations': [create],
      }, error: true);
      expect(await metadata.readAsBytes(), bytes);
      expect((await load()).timeline.aiRequests, hasLength(1));
    },
  );

  test(
    'a retry promotes only the exact staged candidate and reports real writes',
    () async {
      final args = Map<String, dynamic>.of(create)..remove('type');
      args['operation_id'] = 'first';
      final staged = await call('create_annotation', args);
      final promoted = await call('create_annotation', {...args, 'save': true});
      expect(promoted['replayed'], true);
      expect(promoted['saved'], true);
      expect(promoted['plan_id'], staged['plan_id']);
      final bytes = await metadata.readAsBytes();
      final retry = await call('apply_edit_plan', {
        'plan_id': staged['plan_id'],
        'dry_run': false,
        'save': true,
      });
      expect(retry['replayed'], true);
      expect(retry['saved'], false);
      expect(retry['changes']['change_count'], 0);
      expect(await metadata.readAsBytes(), bytes);

      // After restart only the receipt survives. A freshly generated replay
      // plan must not confer permission to save the later request.
      mcp = FrameWeaveMcpServer(StudioRepository(root.path));
      await call('create_ai_request', Map.of(request)..remove('type'));
      final snapshot = await call('get_course_timeline', {});
      final receipt = await call('create_annotation', {...args, 'save': true});
      expect(receipt['replayed'], true);
      expect(receipt['saved'], false);
      final replay = await call('apply_edit_plan', {
        'plan_id': receipt['plan_id'],
        'dry_run': false,
        'save': true,
      });
      expect(replay['replayed'], true);
      expect(replay['saved'], false);
      expect(await call('get_course_timeline', {}), snapshot);
      expect(await metadata.readAsBytes(), bytes);
    },
  );

  test(
    'operation and plan retries cannot save subsequent unsaved edits',
    () async {
      final original = await metadata.readAsBytes();
      final operation = {
        'operation_id': 'a',
        'operations': [create],
      };
      final preview = await call('apply_edit_plan', operation);
      final byId = {'plan_id': preview['plan_id']};
      await call('apply_edit_plan', {...byId, 'dry_run': false});
      await call('create_ai_request', Map.of(request)..remove('type'));
      final snapshot = await call('get_course_timeline', {});
      for (final args in [operation, byId]) {
        final retry = await call('apply_edit_plan', {
          ...args,
          'dry_run': false,
          'save': true,
        });
        expect(retry['replayed'], true);
        expect(retry['saved'], false);
        expect(retry['lesson']['dirty'], true);
        expect(retry['changes']['change_count'], 0);
        expect(retry['after'], retry['before']);
        expect(await call('get_course_timeline', {}), snapshot);
        expect(await metadata.readAsBytes(), original);
      }
      await call('save_timeline', {});
      final lesson = await load();
      expect(lesson.timeline.aiRequests, hasLength(1));
      expect(lesson.timeline.annotations, hasLength(1));
      expect(lesson.revision, 1);
    },
  );

  test(
    'stale MCP commit is rejected and rolled back without altering session',
    () async {
      final preview = await call('apply_edit_plan', {
        'operations': [create],
      });
      final other = await load();
      other.timeline.durationSeconds = 16;
      await repository.saveLesson(other);
      final conflict = await call('apply_edit_plan', {
        'plan_id': preview['plan_id'],
        'dry_run': false,
        'save': true,
      }, error: true);
      expect(conflict['code'], 'revision_conflict');
      expect(
        (await call('get_course_timeline', {}))['timeline']['annotations'],
        isEmpty,
      );
      expect((await load()).timeline.durationSeconds, 16);
    },
  );

  test('handoff is cross-instance, refuses dirty accept and supports reject, undo, save and reload', () async {
    final desktop = await load();
    final queue = ReviewQueue(repository);
    final original = await metadata.readAsBytes();
    final submission = await call('apply_edit_plan', {
      'operations': [create, request],
      'submit_for_review': true,
    });
    final plan = (await queue.entries(desktop)).single.plan;
    expect(submission['plan_id'], plan.id);
    await call('apply_edit_plan', {
      'plan_id': plan.id,
      'dry_run': false,
      'save': true,
    }, error: true);
    desktop.dirty = true;
    await expectLater(
      queue.decide(desktop, plan, accept: true),
      throwsStateError,
    );
    desktop.dirty = false;
    await queue.decide(desktop, plan, accept: false);
    expect((await queue.entries(desktop)).single.status, 'rejected');
    await expectLater(
      queue.decide(desktop, plan, accept: true),
      throwsStateError,
    );
    await call('apply_edit_plan', {
      'operations': [create, request],
      'submit_for_review': true,
    });
    final pending = (await queue.entries(desktop))
        .firstWhere((e) => e.status == 'pending');
    await queue.decide(desktop, pending.plan, accept: true);
    expect(desktop.dirty, true);
    expect(await metadata.readAsBytes(), original);
    expect(desktop.restoreEdit(), true);
    expect(desktop.timeline.annotations, isEmpty);
    expect(desktop.restoreEdit(redo: true), true);
    final snapshot = desktop.timeline.copy();
    TimelineEdits.removeAnnotation(desktop.timeline, 'box', cascade: true);
    desktop.recordEdit('删除', snapshot);
    expect(desktop.timeline.aiRequests, isEmpty);
    desktop.restoreEdit();
    expect(desktop.timeline.aiRequests.single.instruction, 'check contrast');
    await repository.saveLesson(desktop);
    final reopened = await load();
    expect(
      (await queue.entries(reopened)).any((e) => e.status == 'committed'),
      true,
    );
    expect(jsonDecode(await metadata.readAsString())['keep'], isTrue);
  });

  test('polling reviews observes desktop commits and stale proposals without replacing dirty edits', () async {
    final desktop = await load();
    final queue = ReviewQueue(repository);
    final single = Map<String, dynamic>.of(create)..remove('type');
    final submission = await call('create_annotation', {
      ...single,
      'dry_run': true,
      'submit_for_review': true,
    });
    expect(submission['submitted'], true);
    final plan = (await queue.entries(desktop)).single.plan;
    await call('apply_edit_plan', {
      'operations': [create, request],
      'submit_for_review': true,
    });
    await call('create_annotation', {...single, 'annotation_id': 'local'});
    final snapshot = await call('get_course_timeline', {});
    await queue.decide(desktop, plan, accept: true);
    final pending = await call('list_edit_plans', {});
    expect(
      (pending['plans'] as List).map((p) => p['status']),
      everyElement('pending'),
    );
    await repository.saveLesson(desktop);
    final status = await call('list_edit_plans', {});
    expect(status['disk_revision'], desktop.baseRevision);
    expect(status['session_stale'], true);
    expect(status['lesson']['dirty'], true);
    expect(
      (status['plans'] as List).map((p) => p['status']),
      unorderedEquals(['committed', 'stale']),
    );
    expect(await call('get_course_timeline', {}), snapshot);
    final conflict = await call('save_timeline', {}, error: true);
    expect(conflict['code'], 'revision_conflict');
    expect((await load()).timeline.annotations.single.id, 'box');
  });

  test('render task filtering resolves numeric and named lesson selectors; bad input creates no task', () async {
    final tasks = Directory(p.join(root.path, 'video-studio', 'render-tasks'));
    await tasks.create(recursive: true);
    for (final slug in ['one', 'other']) {
      await File(p.join(tasks.path, '$slug.json')).writeAsString(
        jsonEncode({'id': slug, 'lesson': slug, 'status': 'completed'}),
      );
    }
    for (final selector in [1, '1', '01-one', 'one']) {
      final list = await call('list_render_tasks', {'lesson': selector});
      expect(list['tasks'].single['lesson'], 'one');
    }
    for (final invalid in [null, ' ', false, 1.5, 2]) {
      await call('list_render_tasks', {'lesson': invalid}, error: true);
    }
    for (final args in <Map<String, dynamic>>[
      {'plan_id': ''},
      {'output_path': 1},
      {'output_path': '  '},
      {'start_seconds': '0'},
      {'start_seconds': double.infinity},
      {'end_seconds': 'oops'},
      {'end_seconds': null},
      {'end_seconds': 16},
      {'start_seconds': 3, 'end_seconds': 2},
      {'include_annotations': 'true'},
      {'burn_subtitles': 0},
      {'burn_subtitle': true},
    ]) {
      final result = await call('start_preview_render', args, error: true);
      expect(result['code'], 'invalid_arguments', reason: '$args');
    }
    expect(await tasks.list().length, 2);
  });

  test(
    'a disk change after handoff blocks adoption even before desktop reloads',
    () async {
      final desktop = await load();
      await call('apply_edit_plan', {
        'operations': [create],
        'submit_for_review': true,
      });
      final queue = ReviewQueue(repository);
      final plan = (await queue.entries(desktop)).single.plan;
      await repository.saveLesson(await load());
      await expectLater(
        queue.decide(desktop, plan, accept: true),
        throwsA(isA<RevisionConflict>()),
      );
      expect(desktop.timeline.annotations, isEmpty);
    },
  );
}
