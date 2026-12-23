import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class LanBackground {
  static const _channel = MethodChannel('duanju/device');
  static Future<void> setActive(bool active) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _channel.invokeMethod<void>('lanBackground', {'enabled': active});
      } on MissingPluginException {
        return;
      }
    }
  }

  static Future<void> setMode({
    required bool streaming,
    required bool discovering,
  }) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        await _channel.invokeMethod<void>('lanMode', {
          'streaming': streaming,
          'discovering': discovering,
        });
      } on MissingPluginException {
        return;
      }
    }
  }

  static Future<Map<String, dynamic>> snapshot() async {
    if (defaultTargetPlatform != TargetPlatform.android) return {};
    try {
      return Map<String, dynamic>.from(
        await _channel.invokeMapMethod<String, dynamic>('lanStatus') ?? {},
      );
    } on MissingPluginException {
      return {};
    }
  }
}
