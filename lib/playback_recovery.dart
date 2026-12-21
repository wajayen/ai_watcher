import 'models.dart';

enum PlaybackRecoveryAction { alternative, refresh, stop }

class PlaybackRecovery {
  static const maxAttempts = 3;
  int _attempts = 0;
  bool _refreshed = false;

  void reset() {
    _attempts = 0;
    _refreshed = false;
  }

  PlaybackRecoveryAction next(
    PlaybackPlan plan, {
    bool credentialsExpired = false,
  }) {
    if (_attempts >= maxAttempts) {
      return PlaybackRecoveryAction.stop;
    }
    if (!credentialsExpired && plan.hasAlternative) {
      _attempts++;
      return PlaybackRecoveryAction.alternative;
    }
    if (refreshExpired()) {
      return PlaybackRecoveryAction.refresh;
    }
    return PlaybackRecoveryAction.stop;
  }

  bool refreshExpired() {
    if (_refreshed || _attempts >= maxAttempts) return false;
    _attempts++;
    _refreshed = true;
    return true;
  }
}

class PlaybackHealth {
  static const stallTimeout = Duration(seconds: 20);
  Duration? _position;
  DateTime? _lastProgress;

  void reset() {
    _position = null;
    _lastProgress = null;
  }

  bool stalled({
    required Duration position,
    required bool playing,
    required bool foreground,
    required DateTime now,
  }) {
    if (!playing || !foreground || position != _position) {
      _position = position;
      _lastProgress = now;
      return false;
    }
    _lastProgress ??= now;
    return now.difference(_lastProgress!) >= stallTimeout;
  }
}

class PlaybackResumeGuard {
  Duration? _target;
  Duration? _correctedAt;
  Duration? get target => _target;
  void begin(Duration position) {
    _target = position > Duration.zero ? position : null;
    _correctedAt = null;
  }

  Duration? observe(Duration position, Duration duration) {
    final expected = _target;
    if (expected == null) return null;
    if (position >= expected - const Duration(milliseconds: 500) &&
        position > Duration.zero) {
      _target = null;
      return null;
    }
    if (_correctedAt != null) {
      if ((position - _correctedAt!).abs() > const Duration(seconds: 4)) {
        _target = null;
      }
      return null;
    }
    if (position <= Duration.zero) return null;
    if (duration <= Duration.zero) {
      if (position > const Duration(seconds: 4)) _target = null;
      return null;
    }
    _correctedAt = position;
    if (expected >= duration) {
      _target = null;
      return null;
    }
    return expected;
  }
}
