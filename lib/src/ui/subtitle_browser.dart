import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../course_structure.dart';
import '../repository.dart';
import 'common.dart';

class SubtitleBrowser extends StatefulWidget {
  const SubtitleBrowser({
    required this.lesson,
    required this.position,
    super.key,
  });
  final StudioLesson lesson;
  final double position;

  @override
  State<SubtitleBrowser> createState() => _SubtitleBrowserState();
}

class _SubtitleBrowserState extends State<SubtitleBrowser> {
  final _scroll = ScrollController();
  RegExp? _match;
  List<StudioSubtitleCue> get _cues => widget.lesson.subtitles;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _filter(String value) {
    if (_scroll.hasClients) _scroll.jumpTo(0);
    final term = value.trim();
    setState(
      () => _match = term.isEmpty
          ? null
          : RegExp(RegExp.escape(term), caseSensitive: false),
    );
  }

  Widget _text(String text) {
    final match = _match;
    if (match == null) return Text(text);
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final hit in match.allMatches(text)) {
      spans.add(TextSpan(text: text.substring(offset, hit.start)));
      spans.add(
        TextSpan(
          text: hit[0],
          style: const TextStyle(
            backgroundColor: Color(0xff785018),
            color: Colors.white,
          ),
        ),
      );
      offset = hit.end;
    }
    spans.add(TextSpan(text: text.substring(offset)));
    return Text.rich(TextSpan(children: spans));
  }

  Widget _cue(int index) {
    final cue = _cues[index];
    final scene = widget.lesson.sceneAt(cue.startSeconds);
    final regions = widget.lesson.timeline.annotations.where(
      (a) => a.startSeconds < cue.endSeconds && a.endSeconds > cue.startSeconds,
    );
    final valid = cue.startSeconds < widget.lesson.timeline.durationSeconds;
    Widget? adjacent(int i) {
      if (_match == null ||
          i < 0 ||
          i >= _cues.length ||
          _cues[i].sourcePath != cue.sourcePath) {
        return null;
      }
      return Text(
        _cues[i].text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: Colors.white54),
      );
    }

    return ListTile(
      key: ValueKey('subtitle-cue-$index'),
      selected: cue.contains(widget.position),
      enabled: valid,
      onTap: () => Navigator.pop(context, cue.startSeconds),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            [
              '${timecode(cue.startSeconds)} – ${timecode(cue.endSeconds)}',
              if (scene != null) '场景 ${scene.number} · ${scene.title}',
              if (regions.isNotEmpty)
                '标注：${regions.map((a) => a.label).join('、')}',
              if (!valid) '超出当前时间线',
            ].join('   '),
            style: const TextStyle(color: Color(0xffb7c6ff), fontSize: 12),
          ),
          ?adjacent(index - 1),
          _text(cue.text),
          ?adjacent(index + 1),
        ],
      ),
      trailing: const Icon(Icons.arrow_forward, size: 16),
    );
  }

  @override
  Widget build(BuildContext context) {
    final matches = [
      for (var i = 0; i < _cues.length; i++)
        if (_match?.hasMatch(_cues[i].text) ?? true) i,
    ];
    final active = widget.lesson.subtitleAt(widget.position);
    return AlertDialog(
      title: Text(
        '字幕检索 · ${widget.lesson.title}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      content: SizedBox(
        width: 680,
        height: 480,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              key: const ValueKey('subtitle-query'),
              autofocus: true,
              onChanged: _filter,
              decoration: const InputDecoration(
                hintText: '输入关键词，点击结果定位',
                prefixIcon: Icon(Icons.search),
              ),
            ),
            const SizedBox(height: 8),
            if (_cues.isNotEmpty)
              Text(
                '${matches.length} / ${_cues.length}   ${p.basename(_cues.first.sourcePath)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, color: Colors.white60),
              ),
            if (active != null && _match == null)
              Text(
                '当前位置：${active.text}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            const Divider(),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(
                        _cues.isEmpty ? '本课没有可用的 SRT / VTT 字幕' : '没有匹配的字幕',
                      ),
                    )
                  : ListView.separated(
                      controller: _scroll,
                      itemCount: matches.length,
                      itemBuilder: (_, i) => _cue(matches[i]),
                      separatorBuilder: (_, _) => const Divider(height: 1),
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
