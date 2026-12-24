import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'remote_widgets.dart';
import 'subtitle_appearance.dart';
import 'subtitle_asr.dart';
import 'subtitle_import.dart';
import 'subtitle_search.dart';

class PlayerTracksDialog extends StatefulWidget {
  const PlayerTracksDialog({
    super.key,
    required this.player,
    required this.isCurrent,
    required this.importBudget,
    this.searchQueries,
    this.mediaPath = '',
    this.asrApiUrl = '',
    this.asrApiKey = '',
    this.asrModel = 'whisper-1',
    this.television = false,
    this.onAudioSelected,
    this.onSubtitleSelected,
    this.subtitleOffsetSeconds = 0,
    this.onTimingShift,
    this.onTimingReset,
    this.appearance,
    this.onAppearanceChanged,
  });
  final Player player;
  final bool Function() isCurrent;
  final SubtitleImportBudget importBudget;
  final List<String>? searchQueries;
  final String mediaPath;
  final String asrApiUrl;
  final String asrApiKey;
  final String asrModel;
  final bool television;
  final void Function(AudioTrack)? onAudioSelected;
  final void Function(SubtitleTrack)? onSubtitleSelected;
  final double subtitleOffsetSeconds;
  final void Function(double delta)? onTimingShift;
  final VoidCallback? onTimingReset;
  final SubtitleAppearance? appearance;
  final VoidCallback? onAppearanceChanged;

  @override
  State<PlayerTracksDialog> createState() => _PlayerTracksDialogState();
}

class _PlayerTracksDialogState extends State<PlayerTracksDialog> {
  final _subscriptions = <StreamSubscription<dynamic>>[];
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _subscriptions.add(widget.player.stream.tracks.listen((_) => _refresh()));
    _subscriptions.add(widget.player.stream.track.listen((_) => _refresh()));
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy || !widget.isCurrent()) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '字幕操作失敗：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _audio(AudioTrack track) => _run(() async {
    await widget.player.setAudioTrack(track);
    if (widget.isCurrent()) widget.onAudioSelected?.call(track);
  });
  Future<void> _subtitle(SubtitleTrack track) => _run(() async {
    await widget.player.setSubtitleTrack(track);
    if (widget.isCurrent()) widget.onSubtitleSelected?.call(track);
  });

  Future<void> _import() => _run(() async {
    if (!widget.importBudget.available) return;
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['srt', 'vtt', 'ass', 'ssa'],
    );
    if (file == null || !mounted || !widget.isCurrent()) return;
    final size = file.lengthSync();
    if (size != null && size > subtitleImportLimit) {
      throw const FormatException('字幕檔案過大');
    }
    final text = await readSubtitle(
      file.readAsByteStream(),
      isCurrent: () => mounted && widget.isCurrent(),
    );
    if (text == null || !mounted || !widget.isCurrent()) return;
    widget.importBudget.consume();
    final track = SubtitleTrack.data(text, title: '外掛字幕');
    await widget.player.setSubtitleTrack(track);
    if (widget.isCurrent()) widget.onSubtitleSelected?.call(track);
  });

  Future<void> _autoSearch() => _run(() async {
    if (!widget.importBudget.available) return;
    final queries = (widget.searchQueries ?? const <String>[]).where((q) => q.trim().isNotEmpty).toList();
    if (queries.isEmpty) {
      throw const FormatException('無法取得番號或片名，無法自動搜尋字幕');
    }
    final outcome = await searchSubtitles(queries);
    final candidates = outcome.candidates;
    if (candidates.isEmpty) {
      final detail = outcome.notes.isEmpty ? '無' : outcome.notes.join('；');
      final fallback = await _recognizeAudio();
      if (fallback?.subtitle.text.isNotEmpty ?? false) {
        if (!mounted || !widget.isCurrent()) return;
        widget.importBudget.consume();
        final track = SubtitleTrack.data(
          fallback!.subtitle.text,
          title: 'AI 音軌辨識 · ${fallback.subtitle.model}',
        );
        await widget.player.setSubtitleTrack(track);
        if (widget.isCurrent()) widget.onSubtitleSelected?.call(track);
        return;
      }
      final fallbackError = fallback?.error ?? '';
      throw FormatException(
        '自動搜尋沒有可用字幕（$detail）${fallbackError.isEmpty ? '' : '；AI 音軌辨識備援：$fallbackError'}',
      );
    }
    if (!mounted || !widget.isCurrent()) return;
    final chosen = await showDialog<SubtitleCandidate>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('選擇字幕'),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final candidate in candidates)
                  ListTile(
                    title: Text(candidate.title),
                    subtitle: Text(
                      [
                        if (outcome.query.isNotEmpty) '關鍵字：${outcome.query}',
                        candidate.site,
                        candidate.format,
                        candidate.languages,
                      ].where((part) => part.isNotEmpty).join(' · '),
                    ),
                    onTap: () => Navigator.pop(context, candidate),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (chosen == null || !mounted || !widget.isCurrent()) return;
    final text = await downloadSubtitle(chosen);
    if (!mounted || !widget.isCurrent()) return;
    widget.importBudget.consume();
    final track = SubtitleTrack.data(text, title: '自動搜尋 · ${chosen.title}');
    await widget.player.setSubtitleTrack(track);
    if (widget.isCurrent()) widget.onSubtitleSelected?.call(track);
  });

  Future<({AsrSubtitle subtitle, String error})?> _recognizeAudio() async {
    final path = widget.mediaPath.trim();
    if (path.isEmpty || widget.asrApiKey.trim().isEmpty) return null;
    try {
      final subtitle = await generateAsrSubtitle(
        path,
        apiUrl: widget.asrApiUrl,
        apiKey: widget.asrApiKey,
        model: widget.asrModel,
      );
      return (subtitle: subtitle, error: '');
    } catch (error) {
      return (subtitle: AsrSubtitle(text: '', model: ''), error: '$error');
    }
  }

  Widget _timingButton(String key, String label, double? delta) {
    final enabled =
        !_busy && widget.isCurrent() && widget.onTimingShift != null;
    if (widget.television) {
      return RemoteButton(
        key: ValueKey(key),
        label: label,
        onPressed: enabled
            ? () => delta == null
                  ? widget.onTimingReset!()
                  : widget.onTimingShift!(delta)
            : null,
      );
    }
    return OutlinedButton(
      key: ValueKey(key),
      onPressed: enabled
          ? () => delta == null
                ? widget.onTimingReset!()
                : widget.onTimingShift!(delta)
          : null,
      child: Text(label),
    );
  }

  Widget _option(
    String key,
    String label,
    bool selected,
    VoidCallback action, {
    bool autofocus = false,
  }) {
    final enabled = !_busy && widget.isCurrent();
    if (widget.television) {
      return RemoteButton(
        key: ValueKey(key),
        label: label,
        selected: selected,
        autofocus: autofocus,
        onPressed: enabled ? action : null,
      );
    }
    return ListTile(
      key: ValueKey(key),
      title: Text(label),
      autofocus: autofocus,
      selected: selected,
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_off,
      ),
      onTap: enabled ? action : null,
    );
  }

  String _label(String? title, String? language, String? codec, int index) {
    final parts = [title, language, codec]
        .whereType<String>()
        .where((part) => part.trim().isNotEmpty)
        .join(' · ')
        .replaceAll(RegExp(r'[\x00-\x1f]'), ' ');
    return parts.isEmpty
        ? '軌道 $index'
        : parts.substring(0, parts.length.clamp(0, 100));
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.player.state;
    final audio = state.tracks.audio
        .where((track) => track.id != 'auto' && track.id != 'no')
        .take(128)
        .toList();
    final subtitles = state.tracks.subtitle
        .where((track) => track.id != 'auto' && track.id != 'no')
        .take(128)
        .toList();
    return AlertDialog(
      title: const Text('音軌與字幕'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text('投影會沿用選擇的音軌與文字字幕；文字字幕樣式可能簡化。'),
              if (_busy) const LinearProgressIndicator(),
              if (!widget.isCurrent()) const Text('影片已切換，請關閉後重新開啟選單。'),
              if (_error != null) Text(_error!),
              const Text('音軌'),
              _option(
                'audio-auto',
                '自動',
                state.track.audio.id == 'auto',
                () => _audio(AudioTrack.auto()),
                autofocus: true,
              ),
              for (var i = 0; i < audio.length; i++)
                _option(
                  'audio-$i',
                  _label(
                    audio[i].title,
                    audio[i].language,
                    audio[i].codec,
                    i + 1,
                  ),
                  state.track.audio == audio[i],
                  () => _audio(audio[i]),
                ),
              const SizedBox(height: 12),
              const Text('字幕'),
              _option(
                'subtitle-no',
                '關閉字幕',
                state.track.subtitle.id == 'no',
                () => _subtitle(SubtitleTrack.no()),
              ),
              _option(
                'subtitle-auto',
                '自動',
                state.track.subtitle.id == 'auto',
                () => _subtitle(SubtitleTrack.auto()),
              ),
              for (var i = 0; i < subtitles.length; i++)
                _option(
                  'subtitle-$i',
                  _label(
                    subtitles[i].title,
                    subtitles[i].language,
                    subtitles[i].codec,
                    i + 1,
                  ),
                  state.track.subtitle == subtitles[i],
                  () => _subtitle(subtitles[i]),
                ),
              _option(
                'subtitle-import',
                widget.importBudget.available
                    ? '開啟外掛字幕（SRT／VTT／ASS）'
                    : '匯入次數已滿，請重新開啟播放器',
                false,
                _import,
              ),
              _option('subtitle-search', '自動搜尋字幕', false, _autoSearch),
              const Text('外掛字幕僅套用目前影片；支援 UTF-8、UTF-16，最多 4 MB。'),
              const SizedBox(height: 12),
              const Text('字幕校時'),
              Text(
                widget.subtitleOffsetSeconds == 0
                    ? '目前與原始時間軸同步'
                    : '字幕偏移 ${widget.subtitleOffsetSeconds.toStringAsFixed(1)} 秒（負值提前，正值延後）',
              ),
              Row(
                children: [
                  Expanded(
                    child: _timingButton('timing-advance', '提前 0.5 秒', -0.5),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _timingButton('timing-delay', '延後 0.5 秒', 0.5),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: _timingButton('timing-reset', '校時重設', null)),
                ],
              ),
              const SizedBox(height: 12),
              const Text('字幕外觀'),
              if (widget.appearance != null)
                ..._appearanceControls(widget.appearance!),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('返回播放設定'),
        ),
      ],
    );
  }

  List<Widget> _appearanceControls(SubtitleAppearance appearance) {
    final enabled =
        !_busy && widget.isCurrent() && widget.onAppearanceChanged != null;
    void update(void Function() apply) {
      apply();
      widget.onAppearanceChanged!();
      setState(() {});
    }

    Widget slider(
      String key,
      String label,
      double value,
      double min,
      double max,
      double step,
      void Function(double) onChange,
    ) {
      return Column(
        key: ValueKey(key),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label ${value.toStringAsFixed(2)}'),
          Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            divisions: ((max - min) / step).round(),
            onChanged: enabled ? onChange : null,
          ),
        ],
      );
    }

    return [
      slider(
        'appearance-scale',
        '字體大小',
        appearance.scale,
        SubtitleAppearance.minScale,
        SubtitleAppearance.maxScale,
        0.05,
        (value) => update(() => appearance.scale = value),
      ),
      slider(
        'appearance-outline',
        '描邊粗細',
        appearance.outline,
        SubtitleAppearance.minOutline,
        SubtitleAppearance.maxOutline,
        0.25,
        (value) => update(() => appearance.outline = value),
      ),
      slider(
        'appearance-background',
        '底色濃度',
        appearance.backgroundAlpha.toDouble(),
        SubtitleAppearance.minBackgroundAlpha.toDouble(),
        SubtitleAppearance.maxBackgroundAlpha.toDouble(),
        1,
        (value) => update(() => appearance.backgroundAlpha = value.round()),
      ),
      slider(
        'appearance-position',
        '垂直位置',
        appearance.position.toDouble(),
        SubtitleAppearance.minPosition.toDouble(),
        SubtitleAppearance.maxPosition.toDouble(),
        1,
        (value) => update(() => appearance.position = value.round()),
      ),
      Wrap(
        spacing: 8,
        children: [
          for (final color in SubtitleAppearance.presetColors)
            KeyedSubtree(
              key: ValueKey(
                'appearance-color-0x${color.toRadixString(16).toUpperCase()}',
              ),
              child: TextButton(
                onPressed: enabled
                    ? () => update(() => appearance.color = color)
                    : null,
                style: TextButton.styleFrom(
                  backgroundColor: Color(color),
                  foregroundColor: color == 0xFF000000
                      ? Colors.white
                      : Colors.black,
                ),
                child: Text(color == appearance.color ? '使用中' : '切換'),
              ),
            ),
        ],
      ),
    ];
  }
}
