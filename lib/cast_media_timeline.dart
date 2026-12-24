enum CastFinishAssessment { notFinished, completed, premature, unknownDuration }

class CastMediaTimeline {
  Duration _lastPosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  Duration _expectedDuration = Duration.zero;
  Duration _estimatedPosition = Duration.zero;
  Duration _startPosition = Duration.zero;
  DateTime? _playingSince;
  Duration? _pendingSeekPosition;
  DateTime? _pendingSeekDeadline;

  Duration _audioClockOffset = Duration.zero;

  static const Duration _maxAudioClockDrift = Duration(seconds: 2);
  static const double _audioClockOffsetGain = 0.25;

  Duration get audioClockOffset => _audioClockOffset;

  Duration get startPosition => _startPosition;

  Duration position(Duration receiverPosition, {DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    final elapsed = _playingSince == null
        ? Duration.zero
        : currentTime.difference(_playingSince!);
    final estimated = _estimatedPosition + elapsed + _audioClockOffset;
    if (receiverPositionIsStale(receiverPosition, now: currentTime)) {
      return estimated;
    }
    return _maxPosition(receiverPosition, _lastPosition, estimated);
  }

  Duration duration(Duration receiverDuration) => _maxDuration(
    _maxDuration(receiverDuration, _lastDuration),
    _expectedDuration,
  );

  void beginMedia({
    required Duration position,
    required Duration duration,
    required bool transformed,
  }) {
    _lastPosition = Duration.zero;
    _lastDuration = Duration.zero;
    _startPosition = transformed ? Duration.zero : position;
    _estimatedPosition = _startPosition;
    _audioClockOffset = Duration.zero;
    _playingSince = null;
    _pendingSeekPosition = null;
    _pendingSeekDeadline = null;
    _expectedDuration = transformed && duration > position
        ? duration - position
        : duration;
  }

  void beginLoading() {
    _lastPosition = Duration.zero;
    _lastDuration = Duration.zero;
    _estimatedPosition = _startPosition;
    _audioClockOffset = Duration.zero;
    _playingSince = null;
  }

  void observe({
    required Duration position,
    required Duration duration,
    required bool playing,
    DateTime? now,
  }) {
    final currentTime = now ?? DateTime.now();
    _updateEstimate(position, playing: playing, now: currentTime);
    if (!receiverPositionIsStale(position, now: currentTime)) {
      if (position > _lastPosition) _lastPosition = position;
      if (duration > _lastDuration) _lastDuration = duration;
    }
  }

  void seek(Duration position, {required bool playing, DateTime? now}) {
    final currentTime = now ?? DateTime.now();
    _pendingSeekPosition = position;
    _pendingSeekDeadline = currentTime.add(const Duration(seconds: 5));
    _lastPosition = position;
    _estimatedPosition = position;
    _startPosition = position;
    _audioClockOffset = Duration.zero;
    _playingSince = playing ? currentTime : null;
  }

  void clearPendingSeek() {
    _pendingSeekPosition = null;
    _pendingSeekDeadline = null;
  }

  CastFinishAssessment assessFinished({
    required bool finished,
    required Duration position,
    required Duration duration,
    DateTime? now,
  }) {
    if (!finished) return CastFinishAssessment.notFinished;
    observe(position: position, duration: duration, playing: false, now: now);
    final mediaDuration = this.duration(duration);
    final mediaPosition = this.position(position, now: now);
    if (mediaDuration <= Duration.zero) {
      return mediaPosition >= const Duration(seconds: 60)
          ? CastFinishAssessment.completed
          : CastFinishAssessment.unknownDuration;
    }
    return mediaPosition >= mediaDuration - _completionTolerance(mediaDuration)
        ? CastFinishAssessment.completed
        : CastFinishAssessment.premature;
  }

  String prematureFinishDetail({
    required Duration position,
    required Duration duration,
  }) {
    final mediaPosition = this.position(position);
    final mediaDuration = this.duration(duration);
    return '電視端提早結束影片（${mediaPosition.inMinutes} 分 ${mediaPosition.inSeconds % 60} 秒／${mediaDuration.inMinutes} 分 ${mediaDuration.inSeconds % 60} 秒），已停止自動切換下一集';
  }

  bool receiverPositionIsStale(Duration position, {DateTime? now}) {
    final target = _pendingSeekPosition;
    final deadline = _pendingSeekDeadline;
    if (target == null || deadline == null) return false;
    final currentTime = now ?? DateTime.now();
    if (currentTime.isAfter(deadline)) {
      _pendingSeekPosition = null;
      _pendingSeekDeadline = null;
      return false;
    }
    if ((position - target).abs() <= const Duration(seconds: 2)) {
      _pendingSeekPosition = null;
      _pendingSeekDeadline = null;
      return false;
    }
    return true;
  }

  void _updateEstimate(
    Duration receiverPosition, {
    required bool playing,
    required DateTime now,
  }) {
    final started = _playingSince;
    var estimated = _estimatedPosition;
    if (started != null) estimated += now.difference(started);
    final drift = receiverPosition - (estimated + _audioClockOffset);
    if (playing &&
        !receiverPositionIsStale(receiverPosition, now: now) &&
        drift.abs() <= _maxAudioClockDrift) {
      _audioClockOffset += Duration(
        microseconds: (drift.inMicroseconds * _audioClockOffsetGain).round(),
      );
      final micros = _audioClockOffset.inMicroseconds.clamp(
        -_maxAudioClockDrift.inMicroseconds,
        _maxAudioClockDrift.inMicroseconds,
      );
      if (micros != _audioClockOffset.inMicroseconds) {
        _audioClockOffset = Duration(microseconds: micros);
      }
    } else {
      _audioClockOffset = Duration.zero;
    }
    if (!receiverPositionIsStale(receiverPosition, now: now) &&
        receiverPosition > estimated) {
      estimated = receiverPosition;
    }
    _estimatedPosition = estimated;
    _playingSince = playing ? now : null;
  }

  Duration _maxPosition(Duration first, Duration second, Duration third) {
    var result = first;
    if (second > result) result = second;
    if (third > result) result = third;
    return result;
  }

  Duration _maxDuration(Duration first, Duration second) =>
      first > second ? first : second;

  Duration _completionTolerance(Duration duration) => Duration(
    milliseconds: (duration.inMilliseconds * 0.01)
        .round()
        .clamp(2000, 4000)
        .toInt(),
  );
}
