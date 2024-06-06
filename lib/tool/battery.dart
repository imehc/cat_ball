import 'package:flutter/services.dart';

/// 电池相关信息
/// [平台特定代码](https://docs.flutter.dev/reference/supported-platforms)
class Battery {
  static const _platform = MethodChannel('cat_ball.example.com/battery');

  /// 当前剩余电量，仅获取一次
  /// Android ✅
  ///
  /// IOS ❓ 待验证
  ///
  /// MacOS ❓ 待验证
  ///
  /// Windows ❓ 待验证
  ///
  /// Linux ❓ 待验证
  static Future<int?> get level =>
      _platform.invokeMethod<int>('getBatteryLevel');
}
