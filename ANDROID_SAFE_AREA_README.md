# 安卓底部安全栏适配

## 概述

本项目已经完成了对安卓底部安全栏的适配，确保应用在有安全栏的设备上能够正确显示。所有安全区域相关的设置都只在移动平台应用，桌面平台不受影响。

## 主要更改

### 1. Flutter 代码更改

#### `lib/main.dart`
- 简化了入口文件，使用 `initSystemUI()` 函数初始化系统UI设置
- 添加了主题切换时的系统UI样式更新

#### `lib/utils.dart`
- 添加了 `initSystemUI()` 函数来初始化系统UI设置（仅移动平台）
- 添加了 `setSystemUIOverlayStyle` 函数来动态设置系统UI样式
- 包含平台检测，确保只在移动平台应用系统UI设置
- 添加了 `conditionalSafeArea` 函数，只在移动平台使用SafeArea

**系统UI设置说明**：
- `SystemUiMode.edgeToEdge`：启用边缘到边缘模式，应用内容可以延伸到系统栏区域
- `statusBarColor: Colors.transparent`：状态栏背景透明
- `systemNavigationBarColor: Colors.transparent`：导航栏背景透明
- `statusBarIconBrightness` 和 `systemNavigationBarIconBrightness`：根据主题设置图标颜色

#### `lib/theme.dart`
- 更新了主题配置，添加了透明的AppBar样式
- 设置了正确的系统UI覆盖样式

#### `lib/widgets/home_screen.dart` 和 `lib/widgets/settings_screen.dart`
- 使用 `conditionalSafeArea` 包装主要页面内容（仅移动平台）

#### `lib/widgets/chat_history.dart`
- 使用 `conditionalSafeArea` 包装聊天历史页面内容（仅移动平台）

### 2. Android 配置更改

#### 主题文件更新
- `android/app/src/main/res/values/styles.xml`
- `android/app/src/main/res/values-night/styles.xml`
- `android/app/src/main/res/values-v31/styles.xml`
- `android/app/src/main/res/values-night-v31/styles.xml`

所有主题文件都更新了 `NormalTheme`，添加了：
- `android:windowDrawsSystemBarBackgrounds="true"`
- `android:statusBarColor="@android:color/transparent"`
- `android:navigationBarColor="@android:color/transparent"`
- `android:windowLayoutInDisplayCutoutMode="shortEdges"`

#### 启动屏幕配置
- `flutter_native_splash.yaml` 中设置 `fullscreen: false`

## 功能特性

1. **透明系统栏**: 状态栏和导航栏都是透明的，应用内容可以延伸到系统栏区域
2. **条件性安全区域**: 使用 `conditionalSafeArea` 确保重要内容不会被系统栏遮挡（仅移动平台）
3. **主题适配**: 根据应用主题自动调整系统UI图标的颜色
4. **边缘到边缘**: 应用使用整个屏幕空间，包括系统栏区域
5. **平台兼容**: 所有安全区域相关设置只在移动平台应用，桌面平台不受影响
6. **代码简洁**: 入口文件保持简洁，系统UI逻辑封装在工具函数中

## 平台支持

- **Android**: 完全支持，包括底部安全栏适配
- **iOS**: 支持状态栏适配
- **桌面平台** (Windows/macOS/Linux): 跳过所有安全区域设置，保持原生窗口体验

## 核心函数

### `initSystemUI()`
```dart
void initSystemUI()
```
初始化系统UI设置，只在移动平台应用。

### `conditionalSafeArea()`
```dart
Widget conditionalSafeArea({
  required Widget child,
  bool maintainBottomViewPadding = false,
  EdgeInsets minimum = EdgeInsets.zero,
})
```

这个函数会根据平台自动决定是否使用SafeArea：
- **移动平台**: 返回 `SafeArea(child: child)`
- **桌面平台**: 直接返回 `child`

### `setSystemUIOverlayStyle()`
```dart
void setSystemUIOverlayStyle(Brightness brightness)
```
根据主题动态设置系统UI样式，只在移动平台应用。

## 测试

要测试安全区域适配，可以在有底部安全栏的安卓设备上运行应用，确保：
- 应用内容不会被底部安全栏遮挡
- 系统栏图标清晰可见
- 主题切换时系统UI样式正确更新

## 注意事项

- 启动屏幕仍然使用全屏模式以提供更好的用户体验
- 应用启动后会自动切换到边缘到边缘模式
- 所有主要页面都使用了 `conditionalSafeArea` 来确保内容安全显示（仅移动平台）
- 系统UI设置只在移动平台应用，桌面平台会跳过这些设置
- 桌面平台保持原生窗口体验，不受安全区域设置影响
- 入口文件保持简洁，系统UI逻辑封装在工具函数中 