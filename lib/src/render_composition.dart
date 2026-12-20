part of 'render_tasks.dart';

/// Times in a filter graph are relative to the requested preview, not the
/// lesson. All filters use half-open intervals at cuts and overlay boundaries.
class _Window {
  const _Window(this.start, this.end);
  final double start;
  final double end;
  double get duration => end - start;
  String get enable =>
      "enable='gte(t,${_seconds(start)})*lt(t,${_seconds(end)})'";
}

String _seconds(double value) => value.toStringAsFixed(6);

typedef _Box = ({int x, int y, int width, int height});

class _Composition {
  _Composition(this.job, this.project, this.scratch, {this.probe});

  final _RenderJob job;
  final FrameWeaveTimelineProject project;
  final Directory scratch;
  final MediaProbe? probe;
  late final output = File(p.join(scratch.path, 'output.mp4'));
  late final _start = job.task.startSeconds!;
  late final _end = job.task.endSeconds!;
  late final _durationSeconds = _end - _start;
  late final _duration = _seconds(_durationSeconds);
  final _inputs = <String>[];
  final _filters = <String>[];
  final _audio = <String>[];
  final _probes = <String, Map<String, double?>>{};
  var _inputCount = 0;
  var _layer = 0;
  String get _video => '[v$_layer]';
  String _nextLayer() => '[v${++_layer}]';

  _Window? _intersection(double start, double end) {
    final left = math.max(start, _start);
    final right = math.min(end, _end);
    return right > left ? _Window(left - _start, right - _start) : null;
  }

  _Box _box(double x, double y, double width, double height) => (
    x: (x * project.canvasWidth).round(),
    y: (y * project.canvasHeight).round(),
    width: math.max(1, (width * project.canvasWidth).round()),
    height: math.max(1, (height * project.canvasHeight).round()),
  );

  Future<void> render(List<StudioSubtitleCue> cues) async {
    final width = project.canvasWidth;
    final height = project.canvasHeight;
    if (width < 1 || height < 1 || !project.fps.isFinite || project.fps <= 0) {
      throw StateError('Invalid project canvas or frame rate.');
    }
    _filters.add(
      'color=c=black:s=${width}x$height:r=${project.fps}:d=$_duration,format=yuv444p$_video',
    );
    final clips = project.layersWhere(
      (clip) =>
          clip.kind != FrameWeaveTimelineAssetKind.subtitle ||
          job.task.burnSubtitles,
    );

    // A gap in an edited project is black. Never fill it (or a broken clip)
    // with lesson.videoPath, an older preview, or an evidence recording.
    var hasContent = false;
    for (final clip in clips) {
      job.checkCancelled();
      final gain = project.audioGainFor(clip);
      // A muted video still contributes its picture. A muted sound clip
      // contributes nothing and need not open (or even have) a source file.
      if (clip.kind == FrameWeaveTimelineAssetKind.audio && gain == 0) continue;
      final window = _clipWindow(clip);
      final isText =
          clip.kind == FrameWeaveTimelineAssetKind.text ||
          clip.kind == FrameWeaveTimelineAssetKind.subtitle;
      if (isText) {
        final text = clip.text ?? clip.label;
        if (text.trim().isEmpty) continue;
        hasContent = true;
        if (window != null) {
          await _text(
            text,
            window,
            _box(clip.x, clip.y, clip.width, clip.height),
            opacity: clip.opacity,
          );
        }
        continue;
      }
      final path = _sourcePath(clip.path);
      if (window == null) {
        hasContent = hasContent || await File(path).exists();
        continue;
      }
      if (path.isEmpty || !await File(path).exists()) {
        throw StateError(
          'Missing ${clip.kind.name} source for clip ${clip.id}: ${clip.path}',
        );
      }
      await _media(clip, path, window, gain);
      hasContent = true;
    }
    if (!hasContent) {
      throw StateError(
        'This timeline has no visible video, image or text and no audible sound.',
      );
    }

    for (final cue in cues) {
      final window = _intersection(cue.startSeconds, cue.endSeconds);
      if (window != null && cue.text.trim().isNotEmpty) {
        await _text(cue.text, window, _box(0.04, 0.69, 0.92, 0.29));
      }
    }
    if (job.task.includeAnnotations) {
      for (final annotation in project.annotations) {
        final window = _intersection(
          annotation.startSeconds,
          annotation.endSeconds,
        );
        if (window != null) await _annotation(annotation, window);
      }
    }
    if (_audio.isNotEmpty) {
      _filters.add('anullsrc=r=48000:cl=stereo:d=$_duration[silence]');
      _filters.add(
        '[silence]${_audio.join()}amix=inputs=${_audio.length + 1}:duration=first:normalize=0[mix]',
      );
    }
    // Even one course can contain hundreds of captions. Keep the graph off
    // the Windows command line, and keep user-supplied text out of the graph.
    await File(p.join(scratch.path, 'graph.txt'))
        .writeAsString(_filters.join(';\n'));
    final arguments = <String>[
      '-hide_banner',
      '-loglevel',
      'error',
      '-nostats',
      '-progress',
      'pipe:1',
      '-nostdin',
      '-n',
      '-xerror',
      ..._inputs,
      '-filter_complex_threads',
      '2',
      '-/filter_complex',
      'graph.txt',
      '-map',
      _video,
      if (_audio.isNotEmpty) ...[
        '-map',
        '[mix]',
        '-c:a',
        'aac',
        '-b:a',
        '160k',
      ],
      '-t',
      _duration,
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '18',
      '-pix_fmt',
      width.isEven && height.isEven ? 'yuv420p' : 'yuv444p',
      '-movflags',
      '+faststart',
      p.basename(output.path),
    ];
    try {
      await job.run(
        'ffmpeg',
        arguments,
        scratch: scratch,
        totalSeconds: _durationSeconds,
      );
    } on StateError catch (error) {
      // Older FFmpeg versions predate the -/option syntax. FFmpeg 9 removed
      // the old spelling. Only retry option parsing, never a failed render.
      if (!error.message.contains("Unrecognized option '/filter_complex'")) {
        rethrow;
      }
      arguments[arguments.indexOf('-/filter_complex')] =
          '-filter_complex_script';
      await job.run(
        'ffmpeg',
        arguments,
        scratch: scratch,
        totalSeconds: _durationSeconds,
      );
    }
  }

  _Window? _clipWindow(FrameWeaveTimelineClip clip) {
    if (!clip.startSeconds.isFinite ||
        !clip.durationSeconds.isFinite ||
        clip.durationSeconds <= 0) {
      throw StateError('Invalid time range for clip ${clip.id}.');
    }
    var end = clip.endSeconds;
    if (clip.kind == FrameWeaveTimelineAssetKind.video ||
        clip.kind == FrameWeaveTimelineAssetKind.audio) {
      final sourceEnd = math.min(
        clip.effectiveSourceOutSeconds,
        clip.sourceDurationSeconds ?? double.infinity,
      );
      if (!clip.sourceInSeconds.isFinite ||
          clip.sourceInSeconds < 0 ||
          !sourceEnd.isFinite ||
          sourceEnd <= clip.sourceInSeconds) {
        throw StateError('Invalid source range for clip ${clip.id}.');
      }
      end = math.min(
        end,
        clip.startSeconds + (sourceEnd - clip.sourceInSeconds),
      );
    }
    return _intersection(clip.startSeconds, end);
  }

  String _sourcePath(String raw) =>
      WorkspacePaths.resolveMediaSource(job.files.root, raw);

  Future<Map<String, double?>> _streams(String path) async {
    final cached = _probes[path];
    if (cached != null) return cached;
    if (probe != null) {
      job.checkCancelled();
      final info = await probe!.inspect(path);
      if (info != null) {
        final streams = <String, double?>{
          if (info.width > 0 && info.height > 0)
            'video': info.durationSeconds > 0 ? info.durationSeconds : null,
          if (info.hasAudio)
            'audio':
                info.audioDurationSeconds ??
                (info.durationSeconds > 0 ? info.durationSeconds : null),
        };
        if (streams.isNotEmpty) return _probes[path] = streams;
      }
    }
    final response = await job.run('ffprobe', [
      '-v',
      'error',
      '-protocol_whitelist',
      'file',
      '-show_entries',
      'stream=codec_type,duration:stream_disposition=attached_pic:format=duration',
      '-of',
      'json',
      path,
    ], scratch: scratch);
    final data = jsonDecode(response) as Map<Object?, Object?>;
    final format = data['format'] as Map<Object?, Object?>?;
    final duration = double.tryParse('${format?['duration']}');
    final streams = <String, double?>{};
    for (final rawStream in data['streams'] as List<Object?>) {
      final stream = rawStream! as Map<Object?, Object?>;
      final disposition = stream['disposition'] as Map<Object?, Object?>?;
      if (disposition?['attached_pic'] == 1) continue;
      final kind = stream['codec_type']! as String;
      streams.putIfAbsent(
        kind,
        () => double.tryParse('${stream['duration']}') ?? duration,
      );
    }
    return _probes[path] = streams;
  }

  Future<void> _media(
    FrameWeaveTimelineClip clip,
    String path,
    _Window window,
    double gain,
  ) async {
    final index = _inputCount++;
    final image = clip.kind == FrameWeaveTimelineAssetKind.image;
    final audioOnly = clip.kind == FrameWeaveTimelineAssetKind.audio;
    var hasAudio = false;
    if (!image) {
      final streams = await _streams(path);
      // Detached sound can point to the same MP4 as a video layer.
      final kind = clip.kind.name;
      if (!streams.containsKey(kind)) {
        throw StateError('No $kind stream in ${clip.id}: $path');
      }
      final from =
          clip.sourceInSeconds + (_start + window.start - clip.startSeconds);
      final length = streams[kind];
      if (length != null &&
          (from >= length ||
              from + window.duration > length + 1 / project.fps)) {
        throw StateError(
          'Source range for clip ${clip.id} exceeds the $kind length (${length}s): $path',
        );
      }
      _inputs.addAll([
        '-ss',
        _seconds(math.max(0, from)),
        '-t',
        _seconds(window.duration),
      ]);
      hasAudio = gain > 0 && streams.containsKey('audio');
    }
    _inputs.addAll([
      '-protocol_whitelist',
      'file',
      '-threads',
      '1',
      '-i',
      path,
    ]);
    if (hasAudio) {
      final delay = (window.start * 48000).round();
      _filters.add(
        '[$index:a:0]atrim=duration=${_seconds(window.duration)},asetpts=PTS-STARTPTS,'
        'aresample=48000,aformat=sample_fmts=fltp:channel_layouts=stereo,'
        'volume=$gain,adelay=${delay}S:all=1[a$index]',
      );
      _audio.add('[a$index]');
    }
    if (audioOnly) return;
    final box = _box(clip.x, clip.y, clip.width, clip.height);
    final timing = image
        ? 'trim=end_frame=1,setpts=0'
        : 'trim=duration=${_seconds(window.duration)},settb=AVTB,setpts=PTS-STARTPTS+${_seconds(window.start)}/TB';
    final alpha = clip.opacity == 1
        ? ''
        : ',format=rgba,colorchannelmixer=aa=${clip.opacity}';
    final stream = image ? 'v' : 'V'; // Skip embedded cover art on videos.
    _filters.add(
      '[$index:$stream:0]$timing,scale=${box.width}:${box.height},setsar=1$alpha[layer$index]',
    );
    final eof = image ? 'repeat' : 'pass';
    _filters.add(
      '$_video[layer$index]overlay=x=${box.x}:y=${box.y}:format=yuv444:eof_action=$eof:${window.enable}${_nextLayer()}',
    );
  }

  Future<void> _annotation(
    FrameWeaveAnnotationRegion annotation,
    _Window window,
  ) async {
    final box = _box(
      annotation.x,
      annotation.y,
      annotation.width,
      annotation.height,
    );
    final border = math.max(2, (project.canvasHeight / 300).round());
    _filters.add(
      '${_video}drawbox=x=${box.x}:y=${box.y}:w=${box.width}:h=${box.height}:'
      'c=0xffb030:t=$border:${window.enable}${_nextLayer()}',
    );
    if (annotation.label.trim().isNotEmpty) {
      final height = math.min(
        box.height,
        math.max(14, (project.canvasHeight / 16).round()),
      );
      await _text(annotation.label, window, (
        x: box.x,
        y: box.y,
        width: box.width,
        height: height,
      ));
    }
  }

  Future<void> _text(
    String text,
    _Window window,
    _Box box, {
    double opacity = 1,
  }) async {
    job.checkCancelled();
    final file = 'text-$_layer.txt';
    final size = math.max(10, (project.canvasHeight / 24).round());
    final lines = _wrap(text, math.max(1, (box.width / size).floor()));
    final fontSize = math.min(
      size,
      math.max(6, (box.height / (lines.length * 1.2)).floor()),
    );
    await File(p.join(scratch.path, file)).writeAsString(lines.join('\n'));
    _filters.add(
      '${_video}drawtext=${_font}textfile=$file:expansion=none:fontcolor=white:'
      'fontsize=$fontSize:alpha=$opacity:box=1:boxcolor=black@0.55:boxborderw=2:'
      'x=${box.x}+(${box.width}-text_w)/2:y=${box.y}+(${box.height}-text_h)/2:'
      '${window.enable}${_nextLayer()}',
    );
  }

  static List<String> _wrap(String text, int columns) {
    final lines = <String>[];
    final line = StringBuffer();
    var used = 0.0;
    for (final rune in text.replaceAll('\r', '').runes) {
      final width = rune < 128 ? 0.6 : 1.0;
      if (rune == 10 || (used + width > columns && line.isNotEmpty)) {
        lines.add(line.toString());
        line.clear();
        used = 0;
      }
      if (rune != 10) {
        line.writeCharCode(rune);
        used += width;
      }
    }
    lines.add(line.toString());
    return lines;
  }

  static final _font = _fontFile();

  static String _fontFile() {
    final windows = Platform.environment['WINDIR'] ?? r'C:\Windows';
    final fonts = Platform.isWindows
        ? [
            for (final name in [
              'msyh.ttc',
              'simhei.ttf',
              'simsun.ttc',
              'arial.ttf',
            ])
              p.join(windows, 'Fonts', name),
          ]
        : [
            '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
            '/System/Library/Fonts/PingFang.ttc',
          ];
    for (final path in fonts) {
      if (!path.contains("'") && File(path).existsSync()) {
        final value = path.replaceAll('\\', '/').replaceAll(':', r'\:');
        return "fontfile='$value':";
      }
    }
    return ''; // Let drawtext use its system font provider.
  }
}
