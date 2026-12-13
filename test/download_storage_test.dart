import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/download_storage.dart';
import 'package:watcher/app_failure.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DownloadStorage.channel, null);
  });
  test(
    'custom desktop directory is created and probe preserves user files',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      final root = await Directory.systemTemp.createTemp(
        'watcher-storage-access-',
      );
      try {
        final target = Directory('${root.path}/custom/downloads');
        await DownloadStorage.ensureAccess(target.path);
        expect(await target.exists(), isTrue);
        final original = File('${target.path}/keep.txt');
        await original.writeAsString('preserved');
        await DownloadStorage.ensureAccess(target.path);
        expect(await original.readAsString(), 'preserved');
        expect(await target.list().length, 1);
        await expectLater(
          DownloadStorage.ensureAccess(original.path),
          throwsA(anything),
        );
        await expectLater(
          DownloadStorage.ensureAccess('relative/path'),
          throwsA(anything),
        );
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
  for (final granted in [true, false]) {
    test(
      'Android asks for read/write access and respects grant=$granted',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final calls = <MethodCall>[];
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(DownloadStorage.channel, (call) async {
              calls.add(call);
              return granted;
            });
        final work = DownloadStorage.ensureAccess(
          '/storage/emulated/0/Movies/Watcher',
        );
        if (granted) {
          await work;
        } else {
          await expectLater(work, throwsA(anything));
        }
        expect(calls.single.method, 'ensureAccess');
        expect(
          (calls.single.arguments as Map)['path'],
          '/storage/emulated/0/Movies/Watcher',
        );
      },
    );
  }
  test(
    'Android directory selection handles cancellation and real local paths',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      String? picked;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            DownloadStorage.channel,
            (call) async => picked,
          );
      expect(await DownloadStorage.chooseDirectory(), isNull);
      picked = '/storage/1234-5678/Watcher';
      expect(await DownloadStorage.chooseDirectory(), picked);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(DownloadStorage.channel, (call) async {
            throw PlatformException(
              code: 'storage_access',
              message: '請選擇本機資料夾',
            );
          });
      await expectLater(
        DownloadStorage.chooseDirectory(),
        throwsA(isA<AppFailure>()),
      );

      await expectLater(
        DownloadStorage.ensureAccess('content://provider/tree/example'),
        throwsA(anything),
      );
    },
  );
}
