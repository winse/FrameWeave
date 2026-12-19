import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

typedef _Json = Map<String, dynamic>;
typedef _Reply = ({bool isError, _Json data});

void main() {
  test(
    'old MCP configuration still resolves the old workspace variable and tools',
    () async {
      final root = await Directory.systemTemp.createTemp('frameweave-legacy-');
      addTearDown(() => root.delete(recursive: true));
      await File(p.join(root.path, 'manifest.json'))
          .writeAsString('{"lessons":[{"number":1,"slug":"legacy"}]}');
      final client = await _StdioClient.start(
        _dartExecutable(),
        root,
        useFlag: false,
        legacy: true,
      );
      final result = await client.call('get_course_timeline', 'legacy');
      expect(result.isError, isFalse, reason: '${result.data}');
      expect(
        result.data['lesson']['metadata_path'],
        p.join(root.path, 'video-studio', 'metadata', '01-legacy.json'),
      );
      expect(
        result.data['editing_guidance']['clip_trim'],
        contains('bootcamp_trim_clip'),
      );
    },
  );

  test('independent MCP processes serialize first writes and existing-file edits', () async {
    final root = await Directory.systemTemp.createTemp('frameweave-stdio-');
    addTearDown(() => root.delete(recursive: true));
    await File(p.join(root.path, 'manifest.json')).writeAsString(
      '{"lessons":[{"number":1,"slug":"new"},{"number":2,"slug":"existing"}]}',
    );
    final metadata = Directory(p.join(root.path, 'video-studio', 'metadata'));
    await metadata.create(recursive: true);
    await File(p.join(metadata.path, '02-existing.json'))
        .writeAsString('{"schemaVersion":3,"timeline":{"durationSeconds":10}}');

    final dart = _dartExecutable();
    final clients = await Future.wait([
      _StdioClient.start(dart, root, useFlag: false),
      _StdioClient.start(dart, root, useFlag: true),
    ]);
    expect(clients.first.process.pid, isNot(clients.last.process.pid));
    for (final lesson in ['01-new', '02-existing']) {
      await _race(clients, lesson, File(p.join(metadata.path, '$lesson.json')));
    }
  }, timeout: const Timeout(Duration(minutes: 1)));
}

Future<void> _race(List<_StdioClient> clients, String lesson, File file) async {
  final base = await file.exists()
      ? sha256.convert(await file.readAsBytes()).toString()
      : 'absent';
  final reads = await Future.wait([
    for (final client in clients) client.call('get_course_timeline', lesson),
  ]);
  for (final read in reads) {
    expect(read.isError, isFalse, reason: '${read.data}');
    expect(read.data['lesson']['metadata_path'], file.path);
    expect(read.data['lesson']['base_revision'], base);
    expect(read.data['timeline']['annotations'], isEmpty);
  }

  const ids = ['from-env', 'from-flag'];
  Future<_Reply> save(int i) => clients[i].call('create_annotation', lesson, {
    'save': true,
    'operation_id': '$lesson-${ids[i]}',
    'annotation_id': ids[i],
    'note': '第一行\n${ids[i]}',
    'start_seconds': 1 + i,
    'end_seconds': 3 + i,
    'x': 0.1,
    'y': 0.2,
    'width': 0.3,
    'height': 0.4,
  });

  // Both clients have read the same baseline. Write to both pipes before
  // awaiting either response; neither process is assumed to win the lock.
  final replies = await Future.wait([save(0), save(1)]);
  expect(
    replies.map((r) => r.isError),
    unorderedEquals([false, true]),
    reason: '$lesson: $replies',
  );
  final winner = replies.indexWhere((r) => !r.isError);
  final loser = 1 - winner;
  final saved = replies[winner].data;
  final conflict = replies[loser].data;
  final bytes = await file.readAsBytes();
  final revision = sha256.convert(bytes).toString();
  final disk = jsonDecode(utf8.decode(bytes));
  expect(saved['saved'], isTrue);
  expect(saved['annotation']['id'], ids[winner]);
  expect(saved['lesson']['base_revision'], revision);
  expect(conflict['code'], 'revision_conflict');
  expect(conflict['expected_revision'], base);
  expect(conflict['actual_revision'], revision);
  expect(disk['studioRevision'], 1);
  expect(disk['studioEdit']['operationId'], '$lesson-${ids[winner]}');
  expect(disk['timeline']['annotations'], [saved['annotation']]);

  final reload = await clients[loser].call('reload_timeline', lesson);
  expect(reload.isError, isFalse, reason: '${reload.data}');
  expect(reload.data['lesson']['base_revision'], revision);
  expect(reload.data['timeline']['annotations'], [saved['annotation']]);
  final retry = await save(loser);
  expect(retry.isError, isFalse, reason: '${retry.data}');
  expect(retry.data['saved'], isTrue);
  expect(retry.data['annotation']['id'], ids[loser]);
  final merged = jsonDecode(await file.readAsString());
  expect(merged['studioRevision'], 2);
  expect(merged['studioEdit']['baseRevision'], revision);
  expect(merged['studioEdit']['operationId'], '$lesson-${ids[loser]}');
  expect(
    merged['timeline']['annotations'],
    unorderedEquals([saved['annotation'], retry.data['annotation']]),
  );
}

String _dartExecutable() {
  // The Flutter CLI exports FLUTTER_ROOT. flutter_tester itself is not Dart
  // and does not support Isolate.resolvePackageUri.
  final sdk = Platform.environment['FLUTTER_ROOT'];
  if (sdk == null || sdk.isEmpty) fail('Run the stdio test with flutter test');
  return p.join(
    sdk,
    'bin',
    'cache',
    'dart-sdk',
    'bin',
    Platform.isWindows ? 'dart.exe' : 'dart',
  );
}

class _StdioClient {
  _StdioClient(this.process, this.legacy)
    : _lines = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
      _stderr = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .join();

  final Process process;
  final bool legacy;
  final StreamIterator<String> _lines;
  final Future<String> _stderr;
  int _id = 0;

  static Future<_StdioClient> start(
    String dart,
    Directory root, {
    required bool useFlag,
    bool legacy = false,
  }) async {
    final process = await Process.start(
      dart,
      [
        p.absolute(
          'bin',
          legacy
              ? 'bootcamp_video_studio_mcp.dart'
              : 'frameweave_studio_mcp.dart',
        ),
        if (useFlag) '--root=${root.path}',
      ],
      workingDirectory: root.path,
      // A conflicting, isolated fallback proves --root wins over the environment.
      environment: {
        'BOOTCAMP_VIDEO_ROOT': legacy
            ? root.path
            : p.join(root.path, 'unused-legacy'),
        'FRAMEWEAVE_ROOT': legacy
            ? ' '
            : useFlag
            ? p.join(root.path, 'unused')
            : root.path,
      },
    );
    final client = _StdioClient(process, legacy);
    addTearDown(client.close);
    return client;
  }

  Future<_Reply> call(
    String tool,
    String lesson, [
    _Json args = const {},
  ]) async {
    const timeout = Duration(seconds: 20);
    final id = ++_id;
    final request = jsonEncode({
      'jsonrpc': '2.0',
      'id': id,
      'method': 'tools/call',
      'params': {
        'name': legacy ? 'bootcamp_$tool' : 'frameweave_$tool',
        'arguments': {'lesson': lesson, ...args},
      },
    });
    process.stdin.add(utf8.encode('$request\n'));
    await process.stdin.flush().timeout(timeout);
    if (!await _lines.moveNext().timeout(timeout)) {
      fail(
        'MCP process ${process.pid} closed stdout during $tool: ${await _stderr.timeout(timeout)}',
      );
    }
    final response = jsonDecode(_lines.current) as _Json;
    expect(response['jsonrpc'], '2.0');
    expect(response['id'], id);
    expect(response['error'], isNull);
    final result = response['result'] as _Json;
    return (
      isError: result['isError'] == true,
      data: result['structuredContent'] as _Json,
    );
  }

  Future<void> close() async {
    const grace = Duration(seconds: 5);
    int? exitCode;
    try {
      await process.stdin.close().timeout(grace);
      exitCode = await process.exitCode.timeout(grace);
      expect(exitCode, 0, reason: await _stderr.timeout(grace));
      expect(
        await _lines.moveNext().timeout(grace),
        isFalse,
        reason: 'Unexpected stdout after the last JSON-RPC response',
      );
    } finally {
      if (exitCode == null) {
        process.kill(ProcessSignal.sigkill);
        await process.exitCode.timeout(grace);
      }
      await _lines.cancel();
    }
  }
}
