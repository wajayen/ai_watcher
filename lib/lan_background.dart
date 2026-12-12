import 'dart:io';
import 'package:flutter/services.dart';

class LanBackground {
  static const _channel = MethodChannel('duanju/device');
  static Future<void> setActive(bool active) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('lanBackground', {'enabled': active});
    }
  }

  static Future<void> setMode({
    required bool streaming,
    required bool discovering,
  }) async {
    if (Platform.isAndroid) {
      await _channel.invokeMethod<void>('lanMode', {
        'streaming': streaming,
        'discovering': discovering,
      });
    }
  }

  static Future<Map<String, dynamic>> snapshot() async {
    if (!Platform.isAndroid) return {};
    return Map<String, dynamic>.from(
      await _channel.invokeMapMethod<String, dynamic>('lanStatus') ?? {},
    );
  }
}
