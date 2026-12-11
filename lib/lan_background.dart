import 'dart:io';
import 'package:flutter/services.dart';

class LanBackground {
  static const _channel = MethodChannel('duanju/device');
  static Future<void> setActive(bool active) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('lanBackground', {'enabled': active});
    }
  }
}
