import 'package:flutter/material.dart';

IconData lanDeviceIcon(String kind) => switch (kind) {
  'tv' => Icons.tv_rounded,
  'computer' => Icons.computer_rounded,
  _ => Icons.smartphone_rounded,
};
