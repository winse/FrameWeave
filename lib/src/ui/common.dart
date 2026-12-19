import 'package:flutter/material.dart';

import '../timeline_models.dart';

IconData assetIcon(FrameWeaveTimelineAssetKind kind) => switch (kind) {
  FrameWeaveTimelineAssetKind.image => Icons.image_outlined,
  FrameWeaveTimelineAssetKind.video => Icons.movie_outlined,
  FrameWeaveTimelineAssetKind.audio => Icons.graphic_eq,
  FrameWeaveTimelineAssetKind.text => Icons.title_outlined,
  FrameWeaveTimelineAssetKind.subtitle => Icons.closed_caption_outlined,
};
String formatTime(double seconds) {
  final total = seconds.round().clamp(0, 359999);
  final minutes = total ~/ 60;
  final secs = total % 60;
  return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

String timecode(double seconds) {
  final ms = (seconds * 1000).round().clamp(0, 359999999);
  final minutes = (ms ~/ 60000).toString().padLeft(2, '0');
  final secs = (ms ~/ 1000 % 60).toString().padLeft(2, '0');
  return '$minutes:$secs.${(ms % 1000).toString().padLeft(3, '0')}';
}
