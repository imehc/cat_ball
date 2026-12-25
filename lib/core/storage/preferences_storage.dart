import 'package:shared_preferences/shared_preferences.dart';

/// 应用普通偏好设置键值存储封装
///
/// 负责持久化非敏感的用户界面偏好（外观主题、语言、侧边栏状态、发送键习惯、
/// 更新策略等）。敏感密钥（如 API Key）禁止写入此处，请使用 `SecureKeyStorage`。
class PreferencesStorage {
  PreferencesStorage(this._prefs);

  final SharedPreferences _prefs;

  // 键名集中管理，防止硬编码字符串散落引发拼写不一致
  static const String _keyThemeMode = 'gomao_theme_mode';
  static const String _keyLocaleCode = 'gomao_locale_code';
  static const String _keySidebarWidth = 'gomao_sidebar_width';
  static const String _keySidebarCollapsed = 'gomao_sidebar_collapsed';
  static const String _keySendWithEnter = 'gomao_send_with_enter';
  static const String _keyAutoCollapseThinking = 'gomao_auto_collapse_thinking';
  static const String _keyActiveConversationId = 'gomao_active_conversation_id';
  static const String _keyIgnoredUpdateVersion = 'gomao_ignored_update_version';
  static const String _keyTitleModelConfigId = 'gomao_title_model_config_id';

  /// 读取主题模式索引（0: system, 1: light, 2: dark）
  int get themeModeIndex => _prefs.getInt(_keyThemeMode) ?? 0;

  /// 保存主题模式索引
  Future<void> setThemeModeIndex(int index) =>
      _prefs.setInt(_keyThemeMode, index);

  /// 读取界面语言代码（`null` 表示跟随系统，`'zh'` / `'en'`）
  String? get localeCode => _prefs.getString(_keyLocaleCode);

  /// 保存界面语言代码；传 `null` 表示恢复跟随系统
  Future<void> setLocaleCode(String? code) async {
    if (code == null || code.isEmpty) {
      await _prefs.remove(_keyLocaleCode);
    } else {
      await _prefs.setString(_keyLocaleCode, code);
    }
  }

  /// 读取桌面端侧边栏宽度（默认 264.0，限制在 220~360 之间）
  double get sidebarWidth =>
      (_prefs.getDouble(_keySidebarWidth) ?? 264.0).clamp(220.0, 360.0);

  /// 保存桌面端侧边栏宽度
  Future<void> setSidebarWidth(double width) =>
      _prefs.setDouble(_keySidebarWidth, width.clamp(220.0, 360.0));

  /// 读取桌面端侧边栏是否处于折叠状态
  bool get sidebarCollapsed => _prefs.getBool(_keySidebarCollapsed) ?? false;

  /// 保存桌面端侧边栏折叠状态
  Future<void> setSidebarCollapsed(bool collapsed) =>
      _prefs.setBool(_keySidebarCollapsed, collapsed);

  /// 读取桌面端是否按 Enter 直接发送（`false` 时为 Ctrl/Cmd+Enter 发送）
  bool get sendWithEnter => _prefs.getBool(_keySendWithEnter) ?? true;

  /// 保存桌面端发送键行为
  Future<void> setSendWithEnter(bool enabled) =>
      _prefs.setBool(_keySendWithEnter, enabled);

  /// 读取思考过程在正文开始输出后是否自动折叠
  bool get autoCollapseThinking =>
      _prefs.getBool(_keyAutoCollapseThinking) ?? true;

  /// 保存思考过程自动折叠开关
  Future<void> setAutoCollapseThinking(bool enabled) =>
      _prefs.setBool(_keyAutoCollapseThinking, enabled);

  /// 读取上次打开的会话 ID
  String? get activeConversationId =>
      _prefs.getString(_keyActiveConversationId);

  /// 保存当前激活的会话 ID
  Future<void> setActiveConversationId(String? id) async {
    if (id == null || id.isEmpty) {
      await _prefs.remove(_keyActiveConversationId);
    } else {
      await _prefs.setString(_keyActiveConversationId, id);
    }
  }

  /// 读取用户选择忽略的新版本号（用于应用内更新提示）
  String? get ignoredUpdateVersion =>
      _prefs.getString(_keyIgnoredUpdateVersion);

  /// 保存用户忽略的新版本号
  Future<void> setIgnoredUpdateVersion(String? version) async {
    if (version == null || version.isEmpty) {
      await _prefs.remove(_keyIgnoredUpdateVersion);
    } else {
      await _prefs.setString(_keyIgnoredUpdateVersion, version);
    }
  }

  /// 读取对话标题生成专用模型配置 ID（`null` 表示跟随当前对话模型）
  String? get titleModelConfigId => _prefs.getString(_keyTitleModelConfigId);

  /// 保存对话标题生成专用模型配置 ID（传 `null` 恢复跟随当前对话模型）
  Future<void> setTitleModelConfigId(String? modelConfigId) async {
    if (modelConfigId == null || modelConfigId.isEmpty) {
      await _prefs.remove(_keyTitleModelConfigId);
    } else {
      await _prefs.setString(_keyTitleModelConfigId, modelConfigId);
    }
  }
}
