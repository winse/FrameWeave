import 'dart:io';

import 'package:bootcamp_video_studio/src/mcp_server.dart';
import 'package:bootcamp_video_studio/src/repository.dart';

Future<void> main(List<String> arguments) async {
  final rootArgument = arguments
      .where((argument) => argument.startsWith('--root='))
      .map((argument) => argument.substring('--root='.length).trim())
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  final root = rootArgument.isEmpty
      ? StudioRepository.resolveRoot()
      : rootArgument;
  final server = BootcampMcpServer(StudioRepository(root));

  try {
    await server.serveStdio();
  } catch (error, stackTrace) {
    stderr.writeln('bootcamp-video-studio MCP server failed: $error');
    stderr.writeln(stackTrace);
    exitCode = 1;
  }
}
