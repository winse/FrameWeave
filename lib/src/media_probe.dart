import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Probed media attributes, never project defaults.
class MediaInfo {
  const MediaInfo({
    this.durationSeconds = 0,
    this.width = 0,
    this.height = 0,
    this.fps = 0,
    this.hasAudio = false,
    this.audioDurationSeconds,
  });

  final double durationSeconds;
  final int width;
  final int height;
  final double fps;
  final bool hasAudio;

  /// Length of the first audio stream, if known. It can end before the video.
  final double? audioDurationSeconds;
}

/// Probes local media without blocking the UI or requiring FFprobe to be installed.
class MediaProbe {
  MediaProbe({
    this.executable = 'ffprobe',
    this.timeout = const Duration(seconds: 5),
  });

  final String executable;
  final Duration timeout;
  final _cache =
      <String, ({int size, DateTime modified, Future<MediaInfo?> info})>{};

  Future<MediaInfo?> inspect(String path) async {
    if (path.trim().isEmpty) return null;
    final absolute = p.normalize(p.absolute(path));
    final key = Platform.isWindows ? absolute.toLowerCase() : absolute;
    final FileStat stat;
    try {
      stat = await FileStat.stat(absolute).timeout(timeout);
    } on FileSystemException {
      return null;
    } on TimeoutException {
      return null;
    }
    if (stat.type != FileSystemEntityType.file || stat.size <= 0) {
      _cache.remove(key);
      return null;
    }
    final cached = _cache[key];
    if (cached != null &&
        cached.size == stat.size &&
        cached.modified == stat.modified) {
      return cached.info;
    }

    // Share an in-flight probe too, but allow a retry after a transient failure.
    final pending = _inspectFile(absolute);
    _cache[key] = (size: stat.size, modified: stat.modified, info: pending);
    final info = await pending;
    if (info == null && identical(_cache[key]?.info, pending)) {
      _cache.remove(key);
    }
    return info;
  }

  Future<MediaInfo?> _inspectFile(String path) async {
    Process? running;
    var expired = false;
    Future<MediaInfo?> run() async {
      final process = await Process.start(executable, [
        '-v',
        'error',
        '-protocol_whitelist',
        'file',
        '-show_entries',
        'format=duration:stream=codec_type,duration,width,height,'
            'avg_frame_rate,r_frame_rate:stream_disposition=attached_pic',
        '-of',
        'json',
        '-i',
        path,
      ]);
      running = process;
      if (expired) {
        process.kill(ProcessSignal.sigkill);
        return null;
      }
      final result = await Future.wait<Object?>([
        process.exitCode,
        process.stdout.transform(utf8.decoder).join(),
        process.stderr.drain(),
      ]);
      if (result.first != 0) return null;
      return _decode(jsonDecode(result[1] as String));
    }

    try {
      return await run().timeout(
        timeout,
        onTimeout: () {
          expired = true;
          running?.kill(ProcessSignal.sigkill);
          return null;
        },
      );
    } on IOException {
      return null;
    } on FormatException {
      return null;
    }
  }

  static MediaInfo? _decode(Object? data) {
    if (data is! Map) return null;
    final streams = data['streams'];
    if (streams is! List) return null;
    Map<String, dynamic>? video;
    Map<String, dynamic>? audio;
    for (final stream in streams.whereType<Map<String, dynamic>>()) {
      if (stream['codec_type'] == 'audio') audio ??= stream;
      if (stream['codec_type'] != 'video') continue;
      final disposition = stream['disposition'];
      if (disposition is Map && disposition['attached_pic'] == 1) continue;
      video ??= stream;
    }
    if (video == null && audio == null) return null;
    final format = data['format'];
    // A trailing audio stream must not make a video clip longer than its frames.
    var duration = _positive((video ?? audio)?['duration']);
    if (duration == 0 && format is Map) {
      duration = _positive(format['duration']);
    }
    final audioDuration = video == null
        ? duration
        : _positive(audio?['duration']);
    final average = _rate(video?['avg_frame_rate']);
    return MediaInfo(
      durationSeconds: duration,
      width: _positive(video?['width']).toInt(),
      height: _positive(video?['height']).toInt(),
      fps: average > 0 ? average : _rate(video?['r_frame_rate']),
      hasAudio: audio != null,
      audioDurationSeconds: audioDuration > 0 ? audioDuration : null,
    );
  }

  static double _positive(Object? raw) {
    final value = double.tryParse('$raw');
    return value != null && value.isFinite && value > 0 ? value : 0;
  }

  static double _rate(Object? raw) {
    final parts = '$raw'.split('/');
    if (parts.length == 1) return _positive(raw);
    if (parts.length != 2) return 0;
    final denominator = _positive(parts.last);
    if (denominator == 0) return 0;
    final fps = _positive(parts.first) / denominator;
    return fps.isFinite ? fps : 0;
  }
}
