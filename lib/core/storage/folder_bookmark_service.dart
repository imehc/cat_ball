import 'dart:convert';

import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

/// macOS 沙盒目录安全书签（Security-Scoped Bookmark）持久化与自动恢复服务
///
/// 在 macOS App Sandbox 下，通过系统文件选择器选中的文件夹仅在当前进程生命周期内可读；
/// 本服务在用户选中文件夹后立即向原生端申请 App-Scoped Security Bookmark 并持久化于
/// `SharedPreferences`，下次启动应用时自动恢复读写权限，避免工作区目录重启后报 `Operation not permitted`。
/// 在非 macOS 平台上为安全空操作。
class FolderBookmarkService {
  FolderBookmarkService(this._ref);

  static const MethodChannel _channel = MethodChannel('gomao/folder_bookmarks');
  static const String _prefKey = 'gomao_macos_folder_bookmarks_v1';

  final Ref _ref;
  final Set<String> _restoredPaths = {};

  /// 为指定目录保存 macOS 安全书签（仅 macOS 生效）
  Future<void> saveBookmarkForPath(String directoryPath) async {
    if (!PlatformUtils.isMacOS) return;
    final canonical = p.canonicalize(directoryPath.trim());
    if (canonical.isEmpty) return;
    try {
      final base64Bookmark = await _channel.invokeMethod<String>(
        'createBookmark',
        {'path': canonical},
      );
      if (base64Bookmark == null || base64Bookmark.isEmpty) return;
      final map = _readStoredMap();
      map[canonical] = base64Bookmark;
      await _writeStoredMap(map);
      _restoredPaths.add(canonical);
    } on MissingPluginException {
      // 旧原生二进制尚未包含该通道或运行在测试环境时静默忽略
    } catch (err) {
      AppLogger.debug('保存目录安全书签失败 ($canonical): $err');
    }
  }

  /// 尝试恢复单个目录的安全书签访问权限（已恢复过则直接返回）
  Future<bool> ensureAccess(String directoryPath) async {
    if (!PlatformUtils.isMacOS) return true;
    final canonical = p.canonicalize(directoryPath.trim());
    if (canonical.isEmpty) return false;
    if (_restoredPaths.contains(canonical)) return true;

    final map = _readStoredMap();
    final bookmark = map[canonical];
    if (bookmark == null || bookmark.isEmpty) return false;

    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'restoreBookmark',
        {'bookmark': bookmark},
      );
      final ok = result?['ok'] == true;
      if (ok) {
        _restoredPaths.add(canonical);
        final refreshed = result?['refreshedBookmark'] as String?;
        if (refreshed != null &&
            refreshed.isNotEmpty &&
            refreshed != bookmark) {
          map[canonical] = refreshed;
          await _writeStoredMap(map);
        }
      }
      return ok;
    } on MissingPluginException {
      return false;
    } catch (err) {
      AppLogger.debug('恢复目录安全书签失败 ($canonical): $err');
      return false;
    }
  }

  /// 批量恢复多个目录的安全书签
  Future<void> ensureAccessAll(Iterable<String> directoryPaths) async {
    if (!PlatformUtils.isMacOS) return;
    for (final dir in directoryPaths) {
      await ensureAccess(dir);
    }
  }

  Map<String, String> _readStoredMap() {
    try {
      final prefs = _ref.read(sharedPreferencesProvider);
      final raw = prefs.getString(_prefKey);
      if (raw == null || raw.isEmpty) return {};
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return {
          for (final entry in decoded.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
        };
      }
    } catch (_) {}
    return {};
  }

  Future<void> _writeStoredMap(Map<String, String> map) async {
    try {
      final prefs = _ref.read(sharedPreferencesProvider);
      await prefs.setString(_prefKey, jsonEncode(map));
    } catch (_) {}
  }
}

final folderBookmarkServiceProvider = Provider<FolderBookmarkService>(
  (ref) => FolderBookmarkService(ref),
);
