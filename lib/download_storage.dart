import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'app_failure.dart';

class DownloadStorage {
  static const channel = MethodChannel('duanju/storage');
  static bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<String?> chooseDirectory() async {
    try {
      if (android) return await channel.invokeMethod<String>('chooseDirectory');
      return await FilePicker.getDirectoryPath(dialogTitle: '選擇實際下載目錄');
    } on PlatformException catch (error) {
      throw AppFailure(error.message ?? '無法開啟資料夾選擇器，請改用輸入完整路徑');
    } on MissingPluginException {
      throw AppFailure('此裝置沒有資料夾選擇器，請改用輸入完整路徑');
    }
  }

  static Future<void> ensureAccess(String path) async {
    if (path.trim().isEmpty || path.startsWith('content:')) {
      throw AppFailure('請選擇本機資料夾或輸入完整檔案路徑');
    }
    if (android) {
      try {
        if (await channel.invokeMethod<bool>('ensureAccess', {'path': path}) !=
            true) {
          throw AppFailure('目錄沒有完整讀寫權限。請允許檔案存取，或選擇其他可寫入的位置；原下載位置未變更。');
        }
      } on PlatformException catch (error) {
        throw AppFailure(error.message ?? '無法取得下載目錄權限');
      } on MissingPluginException {
        throw AppFailure('目錄授權服務尚未就緒，請重新開啟應用');
      }
      return;
    }
    File? probe;
    try {
      final directory = Directory(path);
      if (!directory.isAbsolute) throw AppFailure('請輸入完整的絕對路徑');
      await directory.create(recursive: true);
      final random = Random.secure();
      final token = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      probe = File('${directory.path}/.watcher-access-$token');
      await probe.create(exclusive: true);
      await probe.writeAsString('watcher', flush: true);
      if (await probe.readAsString() != 'watcher') throw AppFailure('目錄讀寫核對失敗');
    } on FileSystemException {
      throw AppFailure('無法讀寫此目錄，請檢查權限、磁碟連線及儲存空間');
    } finally {
      if (probe != null && await probe.exists()) await probe.delete();
    }
  }
}
