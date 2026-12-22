import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

enum SkipTarget { introStart, introEnd, outroStart, outroEnd }

class EpisodeSkipPlan {
  const EpisodeSkipPlan({
    this.introStart,
    this.introEnd,
    this.outroStart,
    this.outroEnd,
    this.auto = true,
  });

  final double? introStart;
  final double? introEnd;
  final double? outroStart;
  final double? outroEnd;
  final bool auto;

  @override
  bool operator ==(Object other) =>
      other is EpisodeSkipPlan &&
      other.introStart == introStart &&
      other.introEnd == introEnd &&
      other.outroStart == outroStart &&
      other.outroEnd == outroEnd &&
      other.auto == auto;

  @override
  int get hashCode =>
      Object.hash(introStart, introEnd, outroStart, outroEnd, auto);

  bool get hasIntro =>
      introStart != null && introEnd != null && introEnd! > introStart!;
  bool get hasOutro =>
      outroStart != null && outroEnd != null && outroEnd! > outroStart!;

  EpisodeSkipPlan copyWith({
    double? introStart,
    double? introEnd,
    double? outroStart,
    double? outroEnd,
    bool? auto,
  }) => EpisodeSkipPlan(
    introStart: introStart ?? this.introStart,
    introEnd: introEnd ?? this.introEnd,
    outroStart: outroStart ?? this.outroStart,
    outroEnd: outroEnd ?? this.outroEnd,
    auto: auto ?? this.auto,
  );

  Map<String, dynamic> toJson() => {
    'introStart': introStart,
    'introEnd': introEnd,
    'outroStart': outroStart,
    'outroEnd': outroEnd,
    'auto': auto,
  };

  factory EpisodeSkipPlan.fromJson(Map<String, dynamic> value) {
    double? read(String key) {
      final raw = value[key];
      if (raw == null) return null;
      if (raw is! num || raw < 0 || raw > 7200) {
        throw const FormatException('跳過設定無效');
      }
      return raw.toDouble();
    }

    final plan = EpisodeSkipPlan(
      introStart: read('introStart'),
      introEnd: read('introEnd'),
      outroStart: read('outroStart'),
      outroEnd: read('outroEnd'),
      auto: value['auto'] as bool? ?? true,
    );
    if (plan.introStart != null &&
        plan.introEnd != null &&
        plan.introEnd! <= plan.introStart!) {
      throw const FormatException('跳過設定無效');
    }
    if (plan.outroStart != null &&
        plan.outroEnd != null &&
        plan.outroEnd! <= plan.outroStart!) {
      throw const FormatException('跳過設定無效');
    }
    return plan;
  }
}

class SkipDecision {
  const SkipDecision(this.targetSeconds);
  final double targetSeconds;
}

SkipDecision? decideSkip(
  EpisodeSkipPlan plan,
  double positionSeconds,
  double durationSeconds,
) {
  if (!plan.auto || durationSeconds <= 0) return null;
  if (plan.hasIntro &&
      positionSeconds >= plan.introStart! &&
      positionSeconds < plan.introEnd!) {
    return SkipDecision(plan.introEnd!);
  }
  if (plan.hasOutro &&
      positionSeconds >= plan.outroStart! &&
      positionSeconds < plan.outroEnd!) {
    return SkipDecision(
      plan.outroEnd! > durationSeconds ? durationSeconds : plan.outroEnd!,
    );
  }
  return null;
}

class DramaSkipStore {
  static const _prefix = 'watcher.skip.';

  static Future<EpisodeSkipPlan?> load(String dramaId) async {
    String? raw;
    try {
      raw = await SharedPreferencesAsync().getString('$_prefix$dramaId');
    } catch (_) {
      return null;
    }
    if (raw == null) return null;
    try {
      return EpisodeSkipPlan.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(String dramaId, EpisodeSkipPlan plan) async {
    await SharedPreferencesAsync().setString(
      '$_prefix$dramaId',
      jsonEncode(plan.toJson()),
    );
  }

  static Future<void> clear(String dramaId) async {
    await SharedPreferencesAsync().remove('$_prefix$dramaId');
  }
}
