import 'dart:io';

import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 本地存储与缓存统计快照
class CacheInspectResult {
  const CacheInspectResult({
    required this.tempCacheBytes,
    required this.tempFileCount,
    required this.tempDirPath,
    required this.attachmentsBytes,
    required this.attachmentsFileCount,
    required this.orphanAttachmentsBytes,
    required this.orphanAttachmentsCount,
    required this.attachmentsDirPath,
    required this.databaseBytes,
    required this.databaseDirPath,
    required this.exportsBytes,
    required this.exportsFileCount,
  });

  final int tempCacheBytes;
  final int tempFileCount;
  final String tempDirPath;

  final int attachmentsBytes;
  final int attachmentsFileCount;
  final int orphanAttachmentsBytes;
  final int orphanAttachmentsCount;
  final String attachmentsDirPath;

  final int databaseBytes;
  final String databaseDirPath;

  final int exportsBytes;
  final int exportsFileCount;

  /// 总磁盘占用（数据库 + 附件 + 临时缓存 + 导出临时文件）
  int get totalBytes =>
      databaseBytes + attachmentsBytes + tempCacheBytes + exportsBytes;

  /// 可安全清理的缓存字节数（临时缓存 + 孤儿附件 + 导出临时文件）
  int get clearableBytes =>
      tempCacheBytes + orphanAttachmentsBytes + exportsBytes;
}

/// 应用本地缓存与存储空间查看/清理服务
///
/// 精确统计 SQLite 对话数据库、本地附件沙盒（含未引用孤儿附件）、临时更新包/拖拽/语音缓存，
/// 支持一键安全清理可释放空间，并在桌面端提供直达本地存储目录的原生文件管理器入口。
class CacheService {
  CacheService(
    this._ref, {
    Future<Directory> Function()? documentsDirProvider,
    Future<Directory> Function()? tempDirProvider,
  }) : _documentsDirProvider =
           documentsDirProvider ?? getApplicationDocumentsDirectory,
       _tempDirProvider = tempDirProvider ?? getTemporaryDirectory;

  final Ref _ref;
  final Future<Directory> Function() _documentsDirProvider;
  final Future<Directory> Function() _tempDirProvider;

  /// 扫描统计当前本地存储与缓存占用
  Future<CacheInspectResult> inspect() async {
    final docDir = await _documentsDirProvider();
    final tempDir = await _tempDirProvider();

    // 1. 统计 SQLite 数据库及 WAL/SHM 伴随文件
    var dbBytes = 0;
    for (final name in const [
      'gomao.sqlite',
      'gomao.sqlite-wal',
      'gomao.sqlite-shm',
      'gomao.db',
    ]) {
      final f = File(p.join(docDir.path, name));
      if (await f.exists()) {
        dbBytes += await _safeFileLength(f);
      }
    }

    // 2. 统计本地附件目录，并与数据库引用表比对识别可清理孤儿附件
    final attachmentsDir = Directory(p.join(docDir.path, 'attachments'));
    final referencedPaths = await _ref
        .read(appDatabaseProvider)
        .attachmentDao
        .getAllReferencedRelativePaths();

    var attachmentsBytes = 0;
    var attachmentsCount = 0;
    var orphanBytes = 0;
    var orphanCount = 0;

    if (await attachmentsDir.exists()) {
      await for (final entity in attachmentsDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final size = await _safeFileLength(entity);
        attachmentsBytes += size;
        attachmentsCount++;

        final relPlatform = p.relative(entity.path, from: docDir.path);
        final relPosix = p.posix.joinAll(p.split(relPlatform));
        if (!referencedPaths.contains(relPosix)) {
          orphanBytes += size;
          orphanCount++;
        }
      }
    }

    // 3. 统计临时目录中的应用缓存（更新包、拖拽临时文件、语音录音临时文件等）
    final tempStats = await _scanTempCache(tempDir);

    // 4. 统计移动端分享导出目录
    final exportsDir = Directory(p.join(docDir.path, 'exports'));
    final exportsStats = await _scanDirectory(exportsDir);

    return CacheInspectResult(
      tempCacheBytes: tempStats.bytes,
      tempFileCount: tempStats.count,
      tempDirPath: tempDir.path,
      attachmentsBytes: attachmentsBytes,
      attachmentsFileCount: attachmentsCount,
      orphanAttachmentsBytes: orphanBytes,
      orphanAttachmentsCount: orphanCount,
      attachmentsDirPath: attachmentsDir.path,
      databaseBytes: dbBytes,
      databaseDirPath: docDir.path,
      exportsBytes: exportsStats.bytes,
      exportsFileCount: exportsStats.count,
    );
  }

  /// 安全清理所有可释放缓存（临时缓存 + 孤儿附件 + 导出临时文件），返回释放字节数
  Future<int> clearCache() async {
    final before = await inspect();
    final docDir = await _documentsDirProvider();
    final tempDir = await _tempDirProvider();

    // 1. 清理临时目录中的应用子目录和临时文件
    for (final subName in const ['gomao_updates', 'Drops']) {
      final sub = Directory(p.join(tempDir.path, subName));
      if (await sub.exists()) {
        try {
          await sub.delete(recursive: true);
        } catch (err) {
          AppLogger.warning('清理临时缓存目录失败: ${sub.path}', err);
        }
      }
    }
    if (await tempDir.exists()) {
      await for (final entity in tempDir.list(followLinks: false)) {
        if (entity is File &&
            p.basename(entity.path).startsWith('gomao_voice_')) {
          try {
            await entity.delete();
          } catch (_) {}
        }
      }
    }

    // 2. 清理导出临时目录
    final exportsDir = Directory(p.join(docDir.path, 'exports'));
    if (await exportsDir.exists()) {
      try {
        await exportsDir.delete(recursive: true);
      } catch (err) {
        AppLogger.warning('清理导出缓存目录失败: ${exportsDir.path}', err);
      }
    }

    // 3. 清理孤儿附件
    final referenced = await _ref
        .read(appDatabaseProvider)
        .attachmentDao
        .getAllReferencedRelativePaths();
    await _ref.read(attachmentStorageProvider).cleanOrphans(referenced);

    final after = await inspect();
    final freed = before.clearableBytes - after.clearableBytes;
    return freed > 0 ? freed : 0;
  }

  /// 桌面端在系统文件管理器中打开指定目录（若目录尚未创建则自动创建或回退到上级）
  Future<void> openDirectory(String dirPath) async {
    if (!PlatformUtils.isDesktop) return;
    final dir = Directory(dirPath);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    if (PlatformUtils.isMacOS) {
      await Process.run('open', [dir.path]);
    } else if (PlatformUtils.isWindows) {
      await Process.run('explorer', [dir.path.replaceAll('/', r'\')]);
    } else if (PlatformUtils.isLinux) {
      await Process.run('xdg-open', [dir.path]);
    }
  }

  Future<({int bytes, int count})> _scanTempCache(Directory tempDir) async {
    var totalBytes = 0;
    var totalCount = 0;
    if (!await tempDir.exists()) return (bytes: 0, count: 0);

    for (final subName in const ['gomao_updates', 'Drops']) {
      final sub = Directory(p.join(tempDir.path, subName));
      final stats = await _scanDirectory(sub);
      totalBytes += stats.bytes;
      totalCount += stats.count;
    }

    await for (final entity in tempDir.list(followLinks: false)) {
      if (entity is File &&
          p.basename(entity.path).startsWith('gomao_voice_')) {
        totalBytes += await _safeFileLength(entity);
        totalCount++;
      }
    }
    return (bytes: totalBytes, count: totalCount);
  }

  Future<({int bytes, int count})> _scanDirectory(Directory dir) async {
    if (!await dir.exists()) return (bytes: 0, count: 0);
    var bytes = 0;
    var count = 0;
    try {
      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          bytes += await _safeFileLength(entity);
          count++;
        }
      }
    } catch (err) {
      AppLogger.debug('扫描目录失败 ${dir.path}: $err');
    }
    return (bytes: bytes, count: count);
  }

  Future<int> _safeFileLength(File file) async {
    try {
      return await file.length();
    } catch (_) {
      return 0;
    }
  }
}

final cacheServiceProvider = Provider<CacheService>((ref) => CacheService(ref));
