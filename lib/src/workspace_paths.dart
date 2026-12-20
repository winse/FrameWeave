import 'dart:io';

import 'package:path/path.dart' as p;

/// Centralized path normalization, cross-drive asset resolution, and portable
/// FFmpeg / FFprobe discovery shared by desktop UI, repository, and MCP server.
class WorkspacePaths {
  static const _legacyArtifactPrefix = 'artifacts/palantir-bootcamp-videos/';

  static String toNativeSeparators(String raw) => raw
      .replaceAll('\\', Platform.pathSeparator)
      .replaceAll('/', Platform.pathSeparator);

  /// Strips the historical `artifacts/palantir-bootcamp-videos/` prefix
  /// regardless of slash style or casing.
  static String stripLegacyArtifactPrefix(String raw) {
    final slashNormalized = raw.replaceAll('\\', '/');
    final index = slashNormalized.toLowerCase().indexOf(_legacyArtifactPrefix);
    if (index >= 0) {
      return slashNormalized.substring(index + _legacyArtifactPrefix.length);
    }
    return raw;
  }

  static final _windowsDriveAbsolute = RegExp(r'^[a-zA-Z]:[\\/]');

  static bool isCrossPlatformAbsolute(String path) =>
      p.isAbsolute(path) ||
      _windowsDriveAbsolute.hasMatch(path) ||
      path.startsWith(r'\\');

  /// Resolves [raw] against [rootPath], falling back to [fallback] under
  /// [rootPath] when [raw] is empty or (when [requireExistsForRelative] is
  /// true) missing on disk. Preserves external / cross-drive absolute imports.
  static String resolveAssetPath(
    String rootPath,
    Object? raw,
    String fallback, {
    bool requireExistsForRelative = true,
  }) {
    final text = raw is String ? raw.trim() : '';
    if (text.isEmpty) {
      return fallback.isEmpty
          ? ''
          : p.normalize(p.join(rootPath, toNativeSeparators(fallback)));
    }
    final stripped = stripLegacyArtifactPrefix(text);
    final normalized = toNativeSeparators(stripped);
    if (isCrossPlatformAbsolute(normalized)) {
      return p.normalize(normalized);
    }
    final candidate = p.normalize(p.join(rootPath, normalized));
    if (!requireExistsForRelative ||
        text == fallback ||
        File(candidate).existsSync()) {
      return candidate;
    }
    return p.normalize(p.join(rootPath, toNativeSeparators(fallback)));
  }

  /// Resolves a media clip source path for rendering or playback, supporting
  /// both workspace-relative paths and external / cross-drive absolute paths.
  static String resolveMediaSource(String rootPath, String raw) {
    if (raw.trim().isEmpty) return '';
    final stripped = stripLegacyArtifactPrefix(raw.trim());
    final normalized = toNativeSeparators(stripped);
    if (isCrossPlatformAbsolute(normalized)) {
      return p.normalize(normalized);
    }
    return p.normalize(p.join(rootPath, normalized));
  }

  /// Produces a deterministic, cross-drive-safe key for hashing asset IDs.
  /// Assets inside [rootPath] use forward-slash relative paths so moving a
  /// workspace folder preserves IDs; external / cross-drive imports use their
  /// canonical absolute path without risking cross-drive `p.relative` quirks.
  static String stableAssetKey(String rootPath, String targetPath) {
    final canonicalRoot = p.canonicalize(rootPath);
    final canonicalTarget = p.canonicalize(targetPath);
    if (p.equals(canonicalRoot, canonicalTarget) ||
        p.isWithin(canonicalRoot, canonicalTarget)) {
      return p
          .relative(canonicalTarget, from: canonicalRoot)
          .replaceAll('\\', '/');
    }
    return canonicalTarget.replaceAll('\\', '/');
  }

  /// Resolves `ffmpeg` or `ffprobe` by checking:
  /// 1. If [toolOrPath] contains a path separator, returns it directly.
  /// 2. `FRAMEWEAVE_FFMPEG_DIR` environment variable.
  /// 3. Portable folders next to the running executable (`./`, `./bin`, `./ffmpeg`).
  /// 4. `./bin` or `./ffmpeg` under current working directory.
  /// 5. System `PATH`.
  /// Returns `null` if not found anywhere.
  static String? tryResolveMediaExecutable(
    String toolOrPath, {
    Map<String, String>? environment,
    String? executableDir,
    String? workingDir,
  }) {
    final trimmed = toolOrPath.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.contains('/') || trimmed.contains('\\')) {
      final direct = File(trimmed);
      return direct.existsSync() ? direct.absolute.path : null;
    }
    final env = environment ?? Platform.environment;
    final exeName =
        Platform.isWindows && !trimmed.toLowerCase().endsWith('.exe')
        ? '$trimmed.exe'
        : trimmed;

    final searchDirs = <String>[];
    final envDir = env['FRAMEWEAVE_FFMPEG_DIR']?.trim();
    if (envDir != null && envDir.isNotEmpty) {
      searchDirs.add(envDir.replaceAll('"', ''));
    }
    final resolvedExeDir =
        executableDir ?? File(Platform.resolvedExecutable).parent.path;
    if (resolvedExeDir.isNotEmpty) {
      searchDirs.addAll([
        resolvedExeDir,
        p.join(resolvedExeDir, 'bin'),
        p.join(resolvedExeDir, 'ffmpeg'),
      ]);
    }
    final cwd = workingDir ?? Directory.current.path;
    if (cwd.isNotEmpty) {
      searchDirs.addAll([p.join(cwd, 'bin'), p.join(cwd, 'ffmpeg')]);
    }
    final systemPath =
        env['PATH'] ??
        env['Path'] ??
        env.entries
            .where((e) => e.key.toLowerCase() == 'path')
            .map((e) => e.value)
            .firstOrNull ??
        '';
    for (final entry in systemPath.split(Platform.isWindows ? ';' : ':')) {
      final clean = entry.trim().replaceAll('"', '');
      if (clean.isNotEmpty) searchDirs.add(clean);
    }

    final seen = <String>{};
    for (final dir in searchDirs) {
      final key = Platform.isWindows ? dir.toLowerCase() : dir;
      if (!seen.add(key)) continue;
      final candidate = File(p.join(dir, exeName));
      if (candidate.existsSync()) return candidate.absolute.path;
    }
    return null;
  }

  static String requireMediaExecutable(
    String toolOrPath, {
    Map<String, String>? environment,
    String? executableDir,
    String? workingDir,
  }) {
    final found = tryResolveMediaExecutable(
      toolOrPath,
      environment: environment,
      executableDir: executableDir,
      workingDir: workingDir,
    );
    if (found != null) return found;
    throw StateError(
      '$toolOrPath was not found in FRAMEWEAVE_FFMPEG_DIR, app directory, or PATH.',
    );
  }
}
