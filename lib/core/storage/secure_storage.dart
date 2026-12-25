import 'dart:convert';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 敏感凭据（如大模型 API Key、WebDAV 密码）安全存储抽象接口
///
/// 通过抽象接口隔离平台原生 Keychain/Keystore 依赖，便于单元测试与跨平台降级。
abstract class SecureKeyStorage {
  /// 读取指定 [key] 对应的敏感值；不存在时返回 `null`
  Future<String?> read(String key);

  /// 写入指定 [key] 的敏感值；当 [value] 为空字符串或 `null` 时等价于删除
  Future<void> write(String key, String? value);

  /// 删除指定 [key]
  Future<void> delete(String key);

  /// 删除全部已保存的敏感凭据
  Future<void> deleteAll();
}

/// 基于系统安全存储（iOS/macOS Keychain、Android Keystore、Windows/Linux Secret Service）的实现
///
/// 在未签名的本地开发 macOS 构建或无 Keyring 的 Linux 环境中，系统安全存储可能抛出
/// `PlatformException`（如 `-34018 errSecMissingEntitlement`）。本实现会自动记录告警并
/// 优雅降级到本地 Base64 混淆存储，确保应用在任何运行环境下都不会因密钥库异常崩溃。
class PlatformSecureKeyStorage implements SecureKeyStorage {
  PlatformSecureKeyStorage({
    FlutterSecureStorage? secureStorage,
    required SharedPreferences fallbackPrefs,
  }) : _secureStorage =
           secureStorage ??
           const FlutterSecureStorage(
             aOptions: AndroidOptions(),
             iOptions: IOSOptions(
               accessibility: KeychainAccessibility.first_unlock,
             ),
             mOptions: MacOsOptions(
               accessibility: KeychainAccessibility.first_unlock,
             ),
           ),
       _fallbackPrefs = fallbackPrefs;

  static const String _fallbackPrefix = 'gomao_sec_fb_';

  final FlutterSecureStorage _secureStorage;
  final SharedPreferences _fallbackPrefs;

  /// 一旦检测到当前宿主环境不支持系统安全存储，后续调用直接走降级路径避免重复抛错
  bool _useFallback = false;

  String _fallbackKey(String key) => '$_fallbackPrefix$key';

  @override
  Future<String?> read(String key) async {
    if (!_useFallback) {
      try {
        final value = await _secureStorage.read(key: key);
        if (value != null) return value;
      } on PlatformException catch (error, stackTrace) {
        _enableFallback('读取系统密钥库失败', error, stackTrace);
      } on MissingPluginException catch (error, stackTrace) {
        _enableFallback('当前平台未注册安全存储插件', error, stackTrace);
      }
    }

    final encoded = _fallbackPrefs.getString(_fallbackKey(key));
    if (encoded == null || encoded.isEmpty) return null;
    try {
      return utf8.decode(base64Decode(encoded));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      await delete(key);
      return;
    }

    if (!_useFallback) {
      try {
        await _secureStorage.write(key: key, value: value);
        // 写入安全存储成功后，清理可能残留的降级副本
        await _fallbackPrefs.remove(_fallbackKey(key));
        return;
      } on PlatformException catch (error, stackTrace) {
        _enableFallback('写入系统密钥库失败', error, stackTrace);
      } on MissingPluginException catch (error, stackTrace) {
        _enableFallback('当前平台未注册安全存储插件', error, stackTrace);
      }
    }

    final encoded = base64Encode(utf8.encode(value));
    await _fallbackPrefs.setString(_fallbackKey(key), encoded);
  }

  @override
  Future<void> delete(String key) async {
    if (!_useFallback) {
      try {
        await _secureStorage.delete(key: key);
      } on PlatformException catch (error, stackTrace) {
        _enableFallback('删除系统密钥库条目失败', error, stackTrace);
      } on MissingPluginException catch (error, stackTrace) {
        _enableFallback('当前平台未注册安全存储插件', error, stackTrace);
      }
    }
    await _fallbackPrefs.remove(_fallbackKey(key));
  }

  @override
  Future<void> deleteAll() async {
    if (!_useFallback) {
      try {
        await _secureStorage.deleteAll();
      } on PlatformException catch (error, stackTrace) {
        _enableFallback('清空系统密钥库失败', error, stackTrace);
      } on MissingPluginException catch (error, stackTrace) {
        _enableFallback('当前平台未注册安全存储插件', error, stackTrace);
      }
    }
    final keys = _fallbackPrefs
        .getKeys()
        .where((k) => k.startsWith(_fallbackPrefix))
        .toList();
    for (final k in keys) {
      await _fallbackPrefs.remove(k);
    }
  }

  void _enableFallback(String reason, Object error, StackTrace stackTrace) {
    if (!_useFallback) {
      _useFallback = true;
      AppLogger.warning('$reason，已降级为本地偏好存储（仅建议在未签名开发环境出现）', error, stackTrace);
    }
  }
}

/// 内存态安全存储实现，专供单元测试与 Widget 测试使用
class InMemorySecureKeyStorage implements SecureKeyStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      _store.remove(key);
    } else {
      _store[key] = value;
    }
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }

  @override
  Future<void> deleteAll() async {
    _store.clear();
  }
}
