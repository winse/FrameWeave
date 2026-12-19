import 'dart:io';

import 'package:frameweave_studio/src/mcp_server.dart';
import 'package:frameweave_studio/src/repository.dart';

Future<void> main(List<String> arguments) => runServer(arguments);

Future<void> runServer(
  List<String> arguments, {
  bool legacyToolNames = false,
}) async {
  final rootArgument = arguments
      .where((argument) => argument.startsWith('--root='))
      .map((argument) => argument.substring('--root='.length).trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final root = rootArgument.isEmpty
      ? StudioRepository.resolveRoot()
      : rootArgument;
  final server = FrameWeaveMcpServer(
    StudioRepository(root),
    legacyToolNames: legacyToolNames,
  );

  try {
    await server.serveStdio();
  } catch (error, stackTrace) {
    stderr.writeln('frameweave-studio MCP server failed: $error');
    stderr.writeln(stackTrace);
    exitCode = 1;
  }
}
