import 'dart:io';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/attachments/application/file_processor.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;

/// 附件选择结果封装（包含成功处理的附件列表、因超限跳过数与读取失败数）
class PickAttachmentsResult {
  const PickAttachmentsResult({
    this.attachments = const [],
    this.skippedTooLarge = 0,
    this.failedCount = 0,
  });

  final List<DraftAttachment> attachments;
  final int skippedTooLarge;
  final int failedCount;
}

/// 跨平台多模态附件拾取服务
///
/// 统一封装 4 种输入渠道：
/// 1. 移动端相册 / 相机拍照（`image_picker`）；
/// 2. 全平台多文件选择（`file_picker`）；
/// 3. 桌面端与移动端剪贴板图片粘贴（`pasteboard`）；
/// 4. 桌面端窗口拖拽导入（完整兼容 macOS App Sandbox 安全书签与 File Promise）。
class AttachmentPickerService {
  AttachmentPickerService({ImagePicker? imagePicker})
    : _imagePicker = imagePicker ?? ImagePicker();

  final ImagePicker _imagePicker;

  /// 从系统相册选择一张或多张图片
  Future<PickAttachmentsResult> pickImagesFromGallery() async {
    try {
      final files = await _imagePicker.pickMultiImage();
      if (files.isEmpty) return const PickAttachmentsResult();
      return await _processXFiles(files);
    } catch (err, stackTrace) {
      AppLogger.warning('从相册选择图片失败', err, stackTrace);
      return const PickAttachmentsResult();
    }
  }

  /// 调用移动端相机拍照并生成图片附件
  Future<PickAttachmentsResult> takePhoto() async {
    try {
      final file = await _imagePicker.pickImage(source: ImageSource.camera);
      if (file == null) return const PickAttachmentsResult();
      return await _processXFiles([file]);
    } catch (err, stackTrace) {
      AppLogger.warning('调用相机拍照失败', err, stackTrace);
      return const PickAttachmentsResult();
    }
  }

  /// 打开系统文件选择器（支持图片、PDF、Markdown、代码与各类文档）
  Future<PickAttachmentsResult> pickFiles() async {
    try {
      final files = await FilePicker.pickFiles();
      if (files.isEmpty) {
        return const PickAttachmentsResult();
      }

      final attachments = <DraftAttachment>[];
      var skipped = 0;
      var failed = 0;

      for (final file in files) {
        try {
          final len = await file.length();
          if (len != null && len > AttachmentFileProcessor.maxRawFileBytes) {
            skipped++;
            continue;
          }
          final bytes = await file.readAsBytes();
          if (bytes.length > AttachmentFileProcessor.maxRawFileBytes) {
            skipped++;
            continue;
          }
          attachments.add(
            AttachmentFileProcessor.processBytes(
              rawBytes: bytes,
              fileName: file.name,
            ),
          );
        } catch (err, stackTrace) {
          failed++;
          AppLogger.warning('读取所选文件失败: ${file.name}', err, stackTrace);
        }
      }

      return PickAttachmentsResult(
        attachments: attachments,
        skippedTooLarge: skipped,
        failedCount: failed,
      );
    } catch (err, stackTrace) {
      AppLogger.warning('打开文件选择器失败', err, stackTrace);
      return const PickAttachmentsResult();
    }
  }

  static const Set<String> _imageExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
    '.gif',
    '.bmp',
    '.heic',
    '.heif',
  };

  /// 读取系统剪贴板中的图片（支持截图/网页复制图片以及 Finder/资源管理器复制的图片文件）
  Future<PickAttachmentsResult> readClipboardImages() async {
    try {
      final bytes = await Pasteboard.image;
      if (bytes != null && bytes.isNotEmpty) {
        if (bytes.length > AttachmentFileProcessor.maxRawFileBytes) {
          return const PickAttachmentsResult(skippedTooLarge: 1);
        }
        final stamp = DateTime.now().millisecondsSinceEpoch;
        return PickAttachmentsResult(
          attachments: [
            AttachmentFileProcessor.processBytes(
              rawBytes: bytes,
              fileName: 'clipboard_$stamp.png',
              explicitMimeType: 'image/png',
            ),
          ],
        );
      }

      // 兼容在 Finder / 资源管理器中直接 Cmd/Ctrl+C 复制的图片文件
      final files = await Pasteboard.files();
      if (files.isEmpty) return const PickAttachmentsResult();
      final attachments = <DraftAttachment>[];
      var skipped = 0;
      var failed = 0;
      for (final filePath in files) {
        final ext = p.extension(filePath).toLowerCase();
        if (!_imageExtensions.contains(ext)) continue;
        final single = await processLocalFilePath(filePath);
        attachments.addAll(single.attachments);
        skipped += single.skippedTooLarge;
        failed += single.failedCount;
      }
      return PickAttachmentsResult(
        attachments: attachments,
        skippedTooLarge: skipped,
        failedCount: failed,
      );
    } catch (err) {
      AppLogger.debug('读取剪贴板图片不可用或为空: $err');
      return const PickAttachmentsResult();
    }
  }

  /// 读取系统剪贴板中的单张图片（兼容旧调用方）
  Future<DraftAttachment?> readClipboardImage() async {
    final result = await readClipboardImages();
    return result.attachments.firstOrNull;
  }

  /// 直接读取并处理指定绝对路径的本地文件（供 `@` 快捷选文件或剪贴板文件粘贴复用）
  Future<PickAttachmentsResult> processLocalFilePath(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        return const PickAttachmentsResult(failedCount: 1);
      }
      final len = await file.length();
      if (len > AttachmentFileProcessor.maxRawFileBytes) {
        return const PickAttachmentsResult(skippedTooLarge: 1);
      }
      final bytes = await file.readAsBytes();
      return PickAttachmentsResult(
        attachments: [
          AttachmentFileProcessor.processBytes(
            rawBytes: bytes,
            fileName: p.basename(filePath),
          ),
        ],
      );
    } catch (err, stackTrace) {
      AppLogger.warning('读取本地文件失败: $filePath', err, stackTrace);
      return const PickAttachmentsResult(failedCount: 1);
    }
  }

  /// 批量处理桌面端拖拽进窗口的 [DropItem] 列表
  ///
  /// 在 macOS App Sandbox 下自动对带有 `extraAppleBookmark` 的外部文件申请并释放
  /// security-scoped 访问权限，同时兼容 VS Code / 浏览器等通过 File Promise 提供的文件。
  Future<PickAttachmentsResult> processDroppedItems(
    List<DropItem> items,
  ) async {
    final attachments = <DraftAttachment>[];
    var skipped = 0;
    var failed = 0;

    Future<void> handleSingleItem(DropItem item) async {
      final bookmark = item.extraAppleBookmark;
      var accessedSecurityScope = false;

      try {
        if (PlatformUtils.isMacOS && bookmark != null && bookmark.isNotEmpty) {
          accessedSecurityScope = await DesktopDrop.instance
              .startAccessingSecurityScopedResource(bookmark: bookmark);
        }

        // 若拖入的是文件夹，尝试读取一层直接子文件
        if (item is DropItemDirectory) {
          if (item.children.isNotEmpty) {
            for (final child in item.children) {
              if (child is! DropItemDirectory) {
                await handleSingleItem(child);
              }
            }
            return;
          }
          final dir = Directory(item.path);
          if (await dir.exists()) {
            await for (final entity in dir.list(followLinks: false)) {
              if (entity is! File) continue;
              final len = await entity.length();
              if (len > AttachmentFileProcessor.maxRawFileBytes) {
                skipped++;
                continue;
              }
              final bytes = await entity.readAsBytes();
              attachments.add(
                AttachmentFileProcessor.processBytes(
                  rawBytes: bytes,
                  fileName: p.basename(entity.path),
                ),
              );
            }
          }
          return;
        }

        final filePath = item.path;
        final fileName = item.name.trim().isNotEmpty
            ? item.name.trim()
            : p.basename(filePath);

        if (filePath.isNotEmpty) {
          final file = File(filePath);
          if (await file.exists()) {
            final len = await file.length();
            if (len > AttachmentFileProcessor.maxRawFileBytes) {
              skipped++;
              return;
            }
            final bytes = await file.readAsBytes();
            attachments.add(
              AttachmentFileProcessor.processBytes(
                rawBytes: bytes,
                fileName: fileName,
                explicitMimeType: item.mimeType,
              ),
            );
            return;
          }
        }

        // 兜底直接通过 XFile.readAsBytes 读取（适配 File Promise 或内存数据）
        final bytes = await item.readAsBytes();
        if (bytes.length > AttachmentFileProcessor.maxRawFileBytes) {
          skipped++;
          return;
        }
        attachments.add(
          AttachmentFileProcessor.processBytes(
            rawBytes: bytes,
            fileName: fileName.isEmpty ? 'dropped_file' : fileName,
            explicitMimeType: item.mimeType,
          ),
        );
      } catch (err, stackTrace) {
        failed++;
        AppLogger.warning('读取拖入文件失败: ${item.path}', err, stackTrace);
      } finally {
        if (accessedSecurityScope && bookmark != null && bookmark.isNotEmpty) {
          try {
            await DesktopDrop.instance.stopAccessingSecurityScopedResource(
              bookmark: bookmark,
            );
          } catch (_) {}
        }
      }
    }

    for (final item in items) {
      await handleSingleItem(item);
    }

    return PickAttachmentsResult(
      attachments: attachments,
      skippedTooLarge: skipped,
      failedCount: failed,
    );
  }

  /// 批量处理本地文件路径列表
  Future<PickAttachmentsResult> processFilePaths(List<String> paths) async {
    final attachments = <DraftAttachment>[];
    var skipped = 0;
    var failed = 0;

    for (final filePath in paths) {
      try {
        final file = File(filePath);
        if (!await file.exists()) continue;
        final len = await file.length();
        if (len > AttachmentFileProcessor.maxRawFileBytes) {
          skipped++;
          continue;
        }
        final bytes = await file.readAsBytes();
        attachments.add(
          AttachmentFileProcessor.processBytes(
            rawBytes: bytes,
            fileName: p.basename(filePath),
          ),
        );
      } catch (err, stackTrace) {
        failed++;
        AppLogger.warning('读取本地文件失败: $filePath', err, stackTrace);
      }
    }

    return PickAttachmentsResult(
      attachments: attachments,
      skippedTooLarge: skipped,
      failedCount: failed,
    );
  }

  Future<PickAttachmentsResult> _processXFiles(List<XFile> files) async {
    final attachments = <DraftAttachment>[];
    var skipped = 0;
    var failed = 0;

    for (final xf in files) {
      try {
        final len = await xf.length();
        if (len > AttachmentFileProcessor.maxRawFileBytes) {
          skipped++;
          continue;
        }
        final bytes = await xf.readAsBytes();
        attachments.add(
          AttachmentFileProcessor.processBytes(
            rawBytes: bytes,
            fileName: xf.name,
            explicitMimeType: xf.mimeType,
          ),
        );
      } catch (err, stackTrace) {
        failed++;
        AppLogger.warning('读取附件失败: ${xf.name}', err, stackTrace);
      }
    }

    return PickAttachmentsResult(
      attachments: attachments,
      skippedTooLarge: skipped,
      failedCount: failed,
    );
  }
}

/// 附件拾取服务 Provider
final attachmentPickerServiceProvider = Provider<AttachmentPickerService>(
  (_) => AttachmentPickerService(),
);
