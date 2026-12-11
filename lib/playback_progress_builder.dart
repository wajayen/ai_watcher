import 'dart:async';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'cast_controller.dart';

class PlaybackProgressBuilder extends StatefulWidget {
  const PlaybackProgressBuilder({
    super.key,
    required this.player,
    this.castController,
    this.enabled = true,
    required this.builder,
  });
  final Player player;
  final CastController? castController;
  final bool enabled;
  final Widget Function(BuildContext, double, double, double) builder;
  @override
  State<PlaybackProgressBuilder> createState() =>
      _PlaybackProgressBuilderState();
}

class _PlaybackProgressBuilderState extends State<PlaybackProgressBuilder>
    with WidgetsBindingObserver {
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _timer;
  bool _foreground = true, _ticking = true;
  (double, double, double)? _rendered;

  (double, double, double) get _values {
    final remote = widget.castController;
    final casting = remote?.isCasting == true;
    final state = widget.player.state;
    return (
      (casting ? remote!.duration : state.duration).inMilliseconds / 1000,
      (casting ? remote!.position : state.position).inMilliseconds / 1000,
      casting ? 0 : state.buffer.inMilliseconds / 1000,
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _attach();
  }

  void _attach() {
    for (final stream in [
      widget.player.stream.position,
      widget.player.stream.duration,
      widget.player.stream.buffer,
    ]) {
      _subscriptions.add(stream.listen((_) => _changed()));
    }
    widget.castController?.addListener(_changed);
  }

  void _detach(CastController? cast) {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    cast?.removeListener(_changed);
    _timer?.cancel();
    _timer = null;
  }

  void _changed() {
    if (!mounted ||
        !widget.enabled ||
        !_foreground ||
        !_ticking ||
        _timer != null) {
      return;
    }
    _timer = Timer(const Duration(milliseconds: 250), () {
      _timer = null;
      if (mounted &&
          widget.enabled &&
          _foreground &&
          _ticking &&
          _rendered != _values) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _ticking = TickerMode.valuesOf(context).enabled;
    _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    if (!_foreground) {
      _timer?.cancel();
      _timer = null;
    } else {
      _changed();
    }
  }

  @override
  void didUpdateWidget(PlaybackProgressBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player ||
        oldWidget.castController != widget.castController) {
      _detach(oldWidget.castController);
      _attach();
    }
    if (!widget.enabled) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void dispose() {
    _detach(widget.castController);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final values = _rendered = _values;
    return widget.builder(context, values.$1, values.$2, values.$3);
  }
}
