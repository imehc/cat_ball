import 'package:cat_ball/app/theme/app_breakpoints.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/l10n/app_localizations.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// [BuildContext] 常用快捷扩展，统一精简多语言、设计令牌与响应式断点的访问代码
extension GomaoContextExtension on BuildContext {
  /// 读取当前语言环境的本地化文案对象
  AppLocalizations get l10n => AppLocalizations.of(this)!;

  /// 读取当前主题对应的语义化设计令牌
  AppTokens get tokens => AppTokens.of(this);

  /// 判断当前是否处于深色主题
  bool get isDark => tokens.brightness == Brightness.dark;

  /// 读取当前窗口宽度对应的响应式布局档位
  AppLayoutSize get layoutSize => AppBreakpoints.of(this);

  /// 当前是否处于紧凑（移动端）布局
  bool get isCompactLayout => layoutSize == AppLayoutSize.compact;

  /// 当前是否处于宽屏（桌面端）布局
  bool get isExpandedLayout => layoutSize == AppLayoutSize.expanded;
}
