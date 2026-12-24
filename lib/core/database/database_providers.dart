import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/storage/attachment_storage.dart';
import 'package:cat_ball/core/storage/preferences_storage.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

part 'database_providers.g.dart';

/// `SharedPreferences` 根依赖 Provider
///
/// 需在 `main.dart` 启动阶段异步初始化后通过 `ProviderScope.overrides` 注入，
/// 避免业务代码在同步构建期等待异步实例。
@Riverpod(keepAlive: true)
SharedPreferences sharedPreferences(Ref ref) {
  throw UnimplementedError(
    'sharedPreferencesProvider 必须在 ProviderScope 中通过 override 注入',
  );
}

/// 普通偏好设置存储 Provider
@Riverpod(keepAlive: true)
PreferencesStorage preferencesStorage(Ref ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return PreferencesStorage(prefs);
}

/// 敏感凭据安全存储 Provider
@Riverpod(keepAlive: true)
SecureKeyStorage secureKeyStorage(Ref ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return PlatformSecureKeyStorage(fallbackPrefs: prefs);
}

/// 本地沙盒附件存储管理器 Provider
@Riverpod(keepAlive: true)
AttachmentStorage attachmentStorage(Ref ref) {
  return AttachmentStorage();
}

/// 全局 Drift 主数据库 Provider（应用关闭或容器销毁时自动释放连接）
@Riverpod(keepAlive: true)
AppDatabase appDatabase(Ref ref) {
  final db = AppDatabase();
  ref.onDispose(db.close);
  return db;
}
