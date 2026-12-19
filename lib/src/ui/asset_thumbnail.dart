import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;

import '../repository.dart';
import '../timeline_models.dart';
import 'common.dart';

class AssetThumbnail extends StatelessWidget {
  const AssetThumbnail({super.key, required this.asset});
  final FrameWeaveTimelineAsset asset;

  @override
  Widget build(BuildContext context) {
    final path = asset.path;
    final kind = asset.kind;
    final fallback = Icon(assetIcon(kind), size: 16);
    if (!asset.exists ||
        (kind != FrameWeaveTimelineAssetKind.image &&
            kind != FrameWeaveTimelineAssetKind.video) ||
        !p.isAbsolute(path) ||
        path.contains('\x00') ||
        path.replaceAll('\\', '/').startsWith('//') ||
        !StudioAsset.extensionsFor(kind)
            .contains(p.extension(path).toLowerCase())) {
      return fallback;
    }
    return _Preview(
      key: ValueKey((path, kind)),
      asset: asset,
      fallback: fallback,
    );
  }
}

class _Preview extends StatefulWidget {
  const _Preview({super.key, required this.asset, required this.fallback});
  final FrameWeaveTimelineAsset asset;
  final Widget fallback;

  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  ScrollPosition? _scroll;
  ui.Image? _image;
  bool _scheduled = false;
  bool _loading = false;
  bool _visible = false;
  bool _enabled = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _scroll?.removeListener(_schedule);
    _scroll = Scrollable.maybeOf(context)?.position;
    _scroll?.addListener(_schedule);
    _enabled = TickerMode.valuesOf(context).enabled;
    _schedule();
  }

  @override
  void didUpdateWidget(_Preview oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  @override
  void dispose() {
    _scroll?.removeListener(_schedule);
    _image?.dispose();
    super.dispose();
  }

  // The whole browser is one inspector list item. Only decode rows intersecting
  // its viewport, and drop their own image handles when they leave it.
  void _schedule() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!mounted) return;
      final box = context.findRenderObject()! as RenderBox;
      final viewport = RenderAbstractViewport.maybeOf(box);
      final visible =
          _enabled &&
          box.hasSize &&
          (viewport == null ||
              viewport.paintBounds.overlaps(
                box.localToGlobal(Offset.zero, ancestor: viewport) & box.size,
              ));
      if (_visible == visible) return;
      _visible = visible;
      if (visible && !_loading) {
        unawaited(_load());
      } else if (!visible && _image != null) {
        _image!.dispose();
        setState(() => _image = null);
      }
    });
  }

  Future<void> _load() async {
    _loading = true;
    final image = await _Thumbnails.get(
      widget.asset,
      () => mounted && _visible,
    );
    _loading = false;
    if (image == null) return;
    if (!mounted || !_visible) {
      image.dispose();
      return;
    }
    setState(() => _image = image);
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 40,
    height: 24,
    child: _image == null
        ? widget.fallback
        : RawImage(image: _image, fit: BoxFit.contain),
  );
}

class _Thumbnails {
  static final _cache = <Object, Future<ui.Image?>>{};
  static final _waiting = Queue<Completer<void>>();
  static int _active = 0;

  static Future<ui.Image?> get(
    FrameWeaveTimelineAsset asset,
    bool Function() visible,
  ) async {
    if (_active == 2) {
      final turn = Completer<void>();
      _waiting.add(turn);
      await turn.future;
    } else {
      _active++;
    }
    try {
      if (!visible()) return null;
      final stat = await FileStat.stat(asset.path);
      if (!visible() ||
          stat.type != FileSystemEntityType.file ||
          stat.size <= 0) {
        return null;
      }
      final key = (asset.path, asset.kind, stat.size, stat.modified);
      final pending = _cache.remove(key) ?? _decode(asset);
      _cache[key] = pending;
      if (_cache.length > 48) {
        final oldest = _cache.remove(_cache.keys.first)!;
        unawaited(oldest.then((image) => image?.dispose()));
      }
      return (await pending)?.clone();
    } on IOException {
      return null;
    } finally {
      if (_waiting.isEmpty) {
        _active--;
      } else {
        _waiting.removeFirst().complete();
      }
    }
  }

  static Future<ui.Image?> _decode(FrameWeaveTimelineAsset asset) async {
    try {
      final buffer = asset.kind == FrameWeaveTimelineAssetKind.video
          ? await _videoFrame(asset.path)
          : await ui.ImmutableBuffer.fromFilePath(asset.path);
      if (buffer == null) return null;
      final codec = await ui.instantiateImageCodecWithSize(
        buffer,
        getTargetSize: (width, height) => width * 54 > height * 96
            ? const ui.TargetImageSize(width: 96)
            : const ui.TargetImageSize(height: 54),
      );
      try {
        return (await codec.getNextFrame()).image;
      } finally {
        codec.dispose();
      }
    } on Exception {
      // Invalid image, unavailable ffmpeg or unsupported stream: keep the icon.
      return null;
    }
  }

  static Future<ui.ImmutableBuffer?> _videoFrame(String path) async {
    final process = await Process.start('ffmpeg', [
      '-nostdin',
      '-v',
      'error',
      '-threads',
      '1',
      '-protocol_whitelist',
      'file',
      '-format_whitelist',
      'mov,matroska,webm,avi,asf,flv,mpeg,mpegvideo,mpegts',
      '-i',
      path,
      '-map',
      '0:v:0',
      '-frames:v',
      '1',
      '-vf',
      'scale=96:54:force_original_aspect_ratio=decrease',
      '-threads',
      '1',
      '-f',
      'image2pipe',
      '-vcodec',
      'png',
      'pipe:1',
    ]);
    final timer = Timer(
      const Duration(seconds: 5),
      () => process.kill(ProcessSignal.sigkill),
    );
    try {
      final bytes = BytesBuilder(copy: false);
      await Future.wait([
        process.stderr.drain<void>(),
        process.stdout.forEach(bytes.add),
      ]);
      if (await process.exitCode != 0 || bytes.isEmpty) return null;
      return await ui.ImmutableBuffer.fromUint8List(bytes.takeBytes());
    } finally {
      timer.cancel();
    }
  }
}
