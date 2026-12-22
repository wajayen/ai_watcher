import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import 'package:watcher/skip_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferencesAsyncPlatform.instance =
      InMemorySharedPreferencesAsync.empty();
  test('decideSkip jumps to intro end inside the marked range', () {
    const plan = EpisodeSkipPlan(introStart: 5, introEnd: 65);
    expect(decideSkip(plan, 4.9, 300), isNull);
    expect(decideSkip(plan, 5, 300)?.targetSeconds, 65);
    expect(decideSkip(plan, 64.9, 300)?.targetSeconds, 65);
    expect(decideSkip(plan, 65, 300), isNull);
  });

  test('decideSkip clamps outro end to episode duration', () {
    const plan = EpisodeSkipPlan(outroStart: 240, outroEnd: 400);
    expect(decideSkip(plan, 240, 300)?.targetSeconds, 300);
    expect(decideSkip(plan, 250, 500)?.targetSeconds, 400);
    expect(decideSkip(plan, 241, 0), isNull);
  });

  test('decideSkip respects the auto toggle', () {
    const plan = EpisodeSkipPlan(introStart: 0, introEnd: 30, auto: false);
    expect(decideSkip(plan, 10, 120), isNull);
  });

  test('plan rejects invalid ranges and round-trips JSON', () {
    const plan = EpisodeSkipPlan(introStart: 10, introEnd: 40, auto: false);
    expect(EpisodeSkipPlan.fromJson(plan.toJson()), plan);
    expect(
      () => EpisodeSkipPlan.fromJson({'introStart': 40, 'introEnd': 10}),
      throwsFormatException,
    );
    expect(
      () => EpisodeSkipPlan.fromJson({'outroStart': -1, 'outroEnd': 30}),
      throwsFormatException,
    );
  });

  test('DramaSkipStore persists per drama and clears', () async {
    SharedPreferences.setMockInitialValues({});
    await DramaSkipStore.save(
      'drama-1',
      const EpisodeSkipPlan(introStart: 2, introEnd: 12),
    );
    expect((await DramaSkipStore.load('drama-1'))?.introStart, 2);
    expect(await DramaSkipStore.load('drama-2'), isNull);
    await DramaSkipStore.clear('drama-1');
    expect(await DramaSkipStore.load('drama-1'), isNull);
  });
}
