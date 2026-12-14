import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/cast_controller.dart';

void main() {
  test('CastController.current remains usable after reset()', () async {
    var notifications = 0;
    void listener() => notifications++;
    CastController.current.addListener(listener);
    addTearDown(() => CastController.current.removeListener(listener));

    await CastController.current.reset();
    expect(notifications, greaterThanOrEqualTo(1));
    expect(CastController.current.phase, CastPhase.idle);
    expect(CastController.current.isCasting, isFalse);

    final sub = CastController.current.mediaCompleted.listen((_) {});
    await sub.cancel();
  });
}
