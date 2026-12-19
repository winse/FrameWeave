// Compatibility entry point for existing MCP hosts and their tool allowlists.
import 'frameweave_studio_mcp.dart' as frameweave;

Future<void> main(List<String> arguments) =>
    frameweave.runServer(arguments, legacyToolNames: true);
