import 'dart:io';

import 'package:bitsdojo_window/bitsdojo_window.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';

/// 是否是桌面端
bool isDesktop() {
  return Platform.isLinux || Platform.isMacOS || Platform.isWindows;
}

void initWindow() {
  if (!isDesktop()) return;
  doWhenWindowReady(() {
    const initialSize = Size(800, 600);
    appWindow.minSize = initialSize;
    appWindow.size = initialSize;
    appWindow.alignment = Alignment.center;
    appWindow.show();
  });
}

/// 初始化系统UI设置
void initSystemUI() {
  if (isDesktop()) return;
  
  // 启用系统UI，包括状态栏和导航栏
  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.edgeToEdge,
  );
  
  // 设置系统UI样式
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: CupertinoColors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: CupertinoColors.transparent,
      systemNavigationBarDividerColor: CupertinoColors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
    ),
  );
}

/// 设置系统UI样式
void setSystemUIOverlayStyle(Brightness brightness) {
  if (isDesktop()) return;

  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: CupertinoColors.transparent,
      statusBarIconBrightness: brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
      statusBarBrightness: brightness,
      systemNavigationBarColor: CupertinoColors.transparent,
      systemNavigationBarDividerColor: CupertinoColors.transparent,
      systemNavigationBarIconBrightness: brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark,
    ),
  );
}

/// 条件性SafeArea，只在移动平台使用
Widget conditionalSafeArea({
  required Widget child,
  bool maintainBottomViewPadding = false,
  EdgeInsets minimum = EdgeInsets.zero,
}) {
  if (isDesktop()) {
    return child;
  }
  return SafeArea(
    maintainBottomViewPadding: maintainBottomViewPadding,
    minimum: minimum,
    child: child,
  );
}
