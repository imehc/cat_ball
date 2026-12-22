import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:path/path.dart' as p;

import '../../../core/logging/app_logger.dart';
import 'file_processor.dart';

/// 附件选择结果封装（包含成功处理的附件列表与因超限被跳过的数量）
class PickAttachmentsResult {
  const PickAttachmentsResult({
    this.attachments = const [],
    this.skippedTooLarge = 0,
  });

  final List<DraftAttachment> attachments;
  final int skippedTooLarge;
}

/// 跨平台多模态附件拾取服务
///
/// 统一封装 4 种输入渠道：
/// 1. 移动端相册 / 相机拍照（`image_picker`）；
/// 2. 全平台多文件选择（`file_picker`）；
/// 3. 桌面端与移动端剪贴板图片粘贴（`pasteboard`）；
/// 4. 桌面端拖拽文件路径批量导入（配合 `desktop_drop`）。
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

      for (final file in files) {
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
      }

      return PickAttachmentsResult(
        attachments: attachments,
        skippedTooLarge: skipped,
      );
    } catch (err, stackTrace) {
      AppLogger.warning('打开文件选择器失败', err, stackTrace);
      return const PickAttachmentsResult();
    }
  }

  /// 读取系统剪贴板中的图片（桌面端 `Cmd/Ctrl + V` 或手动点击“粘贴图片”）
  Future<DraftAttachment?> readClipboardImage() async {
    try {
      final bytes = await Pasteboard.image;
      if (bytes == null || bytes.isEmpty) return null;
      if (bytes.length > AttachmentFileProcessor.maxRawFileBytes) return null;
      final stamp = DateTime.now().millisecondsSinceEpoch;
      return AttachmentFileProcessor.processBytes(
        rawBytes: bytes,
        fileName: 'clipboard_$stamp.png',
        explicitMimeType: 'image/png',
      );
    } catch (err) {
      AppLogger.debug('读取剪贴板图片不可用或为空: $err');
      return null;
    }
  }

  /// 批量处理桌面端拖拽进窗口的本地文件路径
  Future<PickAttachmentsResult> processFilePaths(List<String> paths) async {
    final attachments = <DraftAttachment>[];
    var skipped = 0;

    for (final filePath in paths) {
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
    }

    return PickAttachmentsResult(
      attachments: attachments,
      skippedTooLarge: skipped,
    );
  }

  Future<PickAttachmentsResult> _processXFiles(List<XFile> files) async {
    final attachments = <DraftAttachment>[];
    var skipped = 0;

    for (final xf in files) {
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
    }

    return PickAttachmentsResult(
      attachments: attachments,
      skippedTooLarge: skipped,
    );
  }
}

/// 附件拾取服务 Provider
final attachmentPickerServiceProvider = Provider<AttachmentPickerService>(
  (_) => AttachmentPickerService(),
);
