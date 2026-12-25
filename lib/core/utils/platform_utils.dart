import 'dart:io';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

/// 平台判断与窗口/系统栏适配工具
///
/// 统一收口平台检测逻辑，避免业务层直接散落 `Platform.is*` 判断导致 Web 或测试环境异常。
/// 注意：布局断点切换请优先使用 `AppBreakpoints`（基于窗口宽度），
/// 本工具仅用于平台原生能力差异（如窗口标题栏、红绿灯安全区、系统状态栏、键鼠快捷键修饰键）。
class PlatformUtils {
  PlatformUtils._();

  /// 是否为 Web 环境
  static bool get isWeb => kIsWeb;

  /// 是否为 macOS 平台
  static bool get isMacOS => !kIsWeb && Platform.isMacOS;

  /// 是否为 Windows 平台
  static bool get isWindows => !kIsWeb && Platform.isWindows;

  /// 是否为 Linux 平台
  static bool get isLinux => !kIsWeb && Platform.isLinux;

  /// 是否为 Android 平台
  static bool get isAndroid => !kIsWeb && Platform.isAndroid;

  /// 是否为 iOS 平台
  static bool get isIOS => !kIsWeb && Platform.isIOS;

  /// 是否为桌面平台（macOS / Windows / Linux）
  static bool get isDesktop => isMacOS || isWindows || isLinux;

  /// 是否为移动平台（iOS / Android）
  static bool get isMobile => isIOS || isAndroid;

  /// 是否为 Apple 生态平台（影响快捷键主修饰键：Cmd vs Ctrl）
  static bool get isApple => isMacOS || isIOS;

  /// 桌面端默认初始窗口尺寸（与 Windows/Linux 原生 Runner 保持一致，避免启动缩放跳变）
  static const Size desktopInitialWindowSize = Size(1180, 760);

  /// 桌面端最小窗口尺寸约束
  static const Size desktopMinimumWindowSize = Size(720, 520);

  /// 初始化桌面端窗口配置（标题、最小尺寸、隐藏系统默认标题栏以支持原生融合顶栏）
  ///
  /// 基于 `window_manager 0.7+` 的同步 FFI `WindowManager` API 实现，
  /// macOS / Windows 隐藏原生标题栏并由 Flutter 绘制自定义拖拽区，
  /// Linux 保留系统标题栏以兼容 GNOME/KDE/平铺窗口管理器；
  /// 各原生属性独立容错，避免 Linux Wayland 不支持 `center()` 等接口时中断后续 `show()`/`focus()`。
  static Future<void> initDesktopWindow() async {
    if (!isDesktop) return;
    void safeNative(String step, void Function() action) {
      try {
        action();
      } catch (error) {
        AppLogger.debug('桌面窗口初始化步骤 [$step] 已忽略: $error');
      }
    }

    try {
      if (isMacOS) {
        // 非 Mac App Store 分发（关闭 App Sandbox）下跳过 file_picker 的沙盒 entitlement 校验
        await FilePicker.skipEntitlementsChecks();
      }
      final window = WindowManager.instance.getCurrent();
      if (window == null) return;
      safeNative(
        'minimumSize',
        () => window.minimumSize = desktopMinimumWindowSize.toNative(),
      );
      safeNative(
        'size',
        () => window.setSize(desktopInitialWindowSize.toNative(), false),
      );
      if (isMacOS) {
        // window_manager 0.7+ 中 TitleBarStyle.hidden 默认会一并隐藏红绿灯，需显式恢复窗口控制按钮
        safeNative('titleBarStyle', () {
          window.titleBarStyle = TitleBarStyle.hidden;
          window.isWindowControlButtonsVisible = true;
        });
      } else if (isWindows) {
        safeNative(
          'titleBarStyle',
          () => window.titleBarStyle = TitleBarStyle.hidden,
        );
      }
      safeNative('center', window.center);
      safeNative('show', window.show);
      safeNative('focus', window.focus);
    } catch (error, stackTrace) {
      AppLogger.warning('初始化桌面窗口失败，已回退默认窗口配置', error, stackTrace);
    }
  }

  /// 动态同步桌面端窗口标题（随应用内语言设置切换「戈矛 / Gomao」）
  static void setDesktopWindowTitle(String title) {
    if (!isDesktop) return;
    try {
      final window = WindowManager.instance.getCurrent();
      if (window != null && window.title != title) {
        window.title = title;
      }
    } catch (_) {}
  }

  /// 初始化移动端 Edge-to-Edge 系统状态栏与导航栏
  static void initMobileSystemUI() {
    if (!isMobile) return;
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    applySystemUIOverlayStyle(Brightness.light);
  }

  /// 根据当前明暗主题同步移动端状态栏与导航栏图标前景色
  static void applySystemUIOverlayStyle(Brightness brightness) {
    if (!isMobile) return;
    final iconBrightness = brightness == Brightness.dark
        ? Brightness.light
        : Brightness.dark;
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: CupertinoColors.transparent,
        statusBarIconBrightness: iconBrightness,
        statusBarBrightness: brightness,
        systemNavigationBarColor: CupertinoColors.transparent,
        systemNavigationBarDividerColor: CupertinoColors.transparent,
        systemNavigationBarIconBrightness: iconBrightness,
        systemNavigationBarContrastEnforced: false,
      ),
    );
  }
}
