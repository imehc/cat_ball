import 'dart:io';
import 'dart:typed_data';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

/// 本地附件文件沙盒存储管理器
///
/// 统一将用户上传的图片、PDF、代码文件保存到应用文档目录下的 `attachments/<yyyy-MM>/` 中，
/// 数据库只记录相对路径（如 `attachments/2026-12/<uuid>.png`），避免把大体积 Base64
/// 直接塞进 SQLite，也确保跨版本升级或目录迁移时路径可移植。
class AttachmentStorage {
  AttachmentStorage({Future<Directory> Function()? rootDirectoryProvider})
    : _rootDirectoryProvider =
          rootDirectoryProvider ?? getApplicationDocumentsDirectory;

  static const String _attachmentsFolder = 'attachments';
  static const Uuid _uuid = Uuid();

  final Future<Directory> Function() _rootDirectoryProvider;

  /// 获取沙盒根目录路径
  Future<Directory> _getRootDir() async {
    final root = await _rootDirectoryProvider();
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  /// 保存二进制数据到沙盒，并返回用于入库的相对路径（统一使用 `/` 分隔符）
  Future<String> saveBytes({
    required Uint8List bytes,
    required String originalFileName,
  }) async {
    final root = await _getRootDir();
    final now = DateTime.now();
    final monthDir = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final ext = p.extension(originalFileName).toLowerCase();
    final safeExt = ext.length <= 12 ? ext : '';
    final fileName = '${_uuid.v4()}$safeExt';

    final relativePath = p.posix.join(_attachmentsFolder, monthDir, fileName);
    final absolutePath = p.join(
      root.path,
      _attachmentsFolder,
      monthDir,
      fileName,
    );

    final file = File(absolutePath);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes, flush: true);
    return relativePath;
  }

  /// 复制外部文件到应用沙盒，并返回相对路径
  Future<String> copyFile(File sourceFile, {String? fileName}) async {
    final bytes = await sourceFile.readAsBytes();
    return saveBytes(
      bytes: bytes,
      originalFileName: fileName ?? p.basename(sourceFile.path),
    );
  }

  /// 将数据库保存的相对路径解析为当前平台上的绝对 [File] 对象
  Future<File> resolveFile(String relativePath) async {
    final root = await _getRootDir();
    // 使用 posix 拆分后按当前平台规则拼接，兼容 Windows 反斜杠与 Unix 正斜杠
    final segments = p.posix.split(relativePath);
    return File(p.joinAll([root.path, ...segments]));
  }

  /// 删除单个附件文件（若文件已不存在则静默忽略）
  Future<void> deleteByRelativePath(String relativePath) async {
    try {
      final file = await resolveFile(relativePath);
      if (await file.exists()) {
        await file.delete();
      }
    } catch (error, stackTrace) {
      AppLogger.warning('删除本地附件文件失败: $relativePath', error, stackTrace);
    }
  }

  /// 清理孤儿附件文件：删除沙盒中存在、但不在 [referencedRelativePaths] 集合中的残留文件
  ///
  /// 返回本次成功清理的文件数量。
  Future<int> cleanOrphans(Set<String> referencedRelativePaths) async {
    final root = await _getRootDir();
    final attachmentsDir = Directory(p.join(root.path, _attachmentsFolder));
    if (!await attachmentsDir.exists()) return 0;

    var removedCount = 0;
    await for (final entity in attachmentsDir.list(
      recursive: true,
      followLinks: false,
    )) {
      if (entity is! File) continue;
      final relPlatform = p.relative(entity.path, from: root.path);
      final relPosix = p.posix.joinAll(p.split(relPlatform));
      if (!referencedRelativePaths.contains(relPosix)) {
        try {
          await entity.delete();
          removedCount++;
        } catch (error, stackTrace) {
          AppLogger.warning('清理孤儿附件失败: $relPosix', error, stackTrace);
        }
      }
    }
    return removedCount;
  }
}
