import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/text_utils.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../chat/domain/message_block.dart';
import '../application/file_processor.dart';

/// 待发送附件列表状态（供输入框按钮、桌面拖拽区与剪贴板贴图共享写入）
class PendingAttachmentsNotifier extends Notifier<List<DraftAttachment>> {
  @override
  List<DraftAttachment> build() => const [];

  /// 追加一批新附件
  void addAll(List<DraftAttachment> items) {
    if (items.isEmpty) return;
    state = [...state, ...items];
  }

  /// 移除指定 ID 的待发送附件
  void removeById(String id) {
    state = state.where((e) => e.id != id).toList();
  }

  /// 清空待发送列表并返回被取出的附件集合
  List<DraftAttachment> takeAll() {
    final current = state;
    state = const [];
    return current;
  }

  void clear() {
    state = const [];
  }
}

final pendingAttachmentsProvider =
    NotifierProvider<PendingAttachmentsNotifier, List<DraftAttachment>>(
      PendingAttachmentsNotifier.new,
    );

/// 输入框上方的待发送附件预览条（图片缩略图 + 文档芯片，点击可预览大图/文本或一键移除）
class DraftAttachmentStrip extends StatelessWidget {
  const DraftAttachmentStrip({
    super.key,
    required this.attachments,
    required this.onRemove,
  });

  final List<DraftAttachment> attachments;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();

    return SizedBox(
      height: 68,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.only(bottom: 8),
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final item = attachments[index];
          return _DraftAttachmentItem(
            attachment: item,
            onRemove: () => onRemove(item.id),
          );
        },
      ),
    );
  }
}

class _DraftAttachmentItem extends StatelessWidget {
  const _DraftAttachmentItem({
    required this.attachment,
    required this.onRemove,
  });

  final DraftAttachment attachment;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        GestureDetector(
          onTap: () {
            if (attachment.isImage) {
              showImageLightbox(
                context,
                bytes: attachment.bytes,
                fileName: attachment.fileName,
              );
            } else {
              showDocumentPreviewDialog(
                context,
                fileName: attachment.fileName,
                extractedText: attachment.extractedText,
              );
            }
          },
          child: attachment.isImage
              ? ClipRRect(
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  child: Image.memory(
                    attachment.bytes,
                    width: 60,
                    height: 60,
                    fit: BoxFit.cover,
                    errorBuilder: (_, _, _) => _fallbackTile(tokens),
                  ),
                )
              : Container(
                  width: 156,
                  height: 60,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceSecondary,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    border: Border.all(color: tokens.borderSubtle, width: 0.8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        attachment.isPdf
                            ? CupertinoIcons.doc_richtext
                            : CupertinoIcons.doc_text,
                        size: 20,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              attachment.fileName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              TextUtils.formatFileSize(attachment.sizeBytes),
                              style: TextStyle(
                                color: tokens.textTertiary,
                                fontSize: 10.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
        ),
        Positioned(
          top: -5,
          right: -5,
          child: GestureDetector(
            onTap: onRemove,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: tokens.textPrimary.withValues(alpha: 0.85),
                shape: BoxShape.circle,
              ),
              alignment: Alignment.center,
              child: Icon(CupertinoIcons.xmark, size: 11, color: tokens.canvas),
            ),
          ),
        ),
      ],
    );
  }

  Widget _fallbackTile(AppTokens tokens) {
    return Container(
      width: 60,
      height: 60,
      color: tokens.surfaceSecondary,
      alignment: Alignment.center,
      child: Icon(CupertinoIcons.photo, size: 22, color: tokens.textTertiary),
    );
  }
}

/// 已发送消息中的附件展示网格（自动从本地沙盒加载缩略图与文档元数据）
class MessageAttachmentGrid extends HookConsumerWidget {
  const MessageAttachmentGrid({
    super.key,
    required this.messageId,
    required this.blocks,
  });

  final String messageId;
  final List<AttachmentBlock> blocks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (blocks.isEmpty) return const SizedBox.shrink();

    final db = ref.watch(appDatabaseProvider);
    final storage = ref.watch(attachmentStorageProvider);

    final entitiesFuture = useMemoized(
      () => db.attachmentDao.getAttachmentsByMessage(messageId),
      [messageId, blocks.length],
    );
    final entitiesSnap = useFuture(entitiesFuture);
    final entityMap = {
      for (final item in (entitiesSnap.data ?? const <AttachmentEntity>[]))
        item.id: item,
    };

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final block in blocks)
          _PersistedAttachmentCard(
            block: block,
            entity: entityMap[block.attachmentId],
            resolveFile: storage.resolveFile,
          ),
      ],
    );
  }
}

class _PersistedAttachmentCard extends HookWidget {
  const _PersistedAttachmentCard({
    required this.block,
    required this.entity,
    required this.resolveFile,
  });

  final AttachmentBlock block;
  final AttachmentEntity? entity;
  final Future<File> Function(String relativePath) resolveFile;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fileFuture = useMemoized(() async {
      if (entity == null) return null;
      final file = await resolveFile(entity!.relativePath);
      return await file.exists() ? file : null;
    }, [entity?.relativePath]);
    final fileSnap = useFuture(fileFuture);
    final file = fileSnap.data;

    if (block.isImage && file != null) {
      return GestureDetector(
        onTap: () async {
          final bytes = await file.readAsBytes();
          if (context.mounted) {
            await showImageLightbox(
              context,
              bytes: bytes,
              fileName: block.fileName,
            );
          }
        },
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          child: Image.file(
            file,
            width: 140,
            height: 110,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _buildFileChip(context, tokens),
          ),
        ),
      );
    }

    return GestureDetector(
      onTap: () {
        showDocumentPreviewDialog(
          context,
          fileName: block.fileName,
          extractedText: entity?.extractedText,
        );
      },
      child: _buildFileChip(context, tokens),
    );
  }

  Widget _buildFileChip(BuildContext context, AppTokens tokens) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 220),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tokens.surface.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle, width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            block.isImage
                ? CupertinoIcons.photo
                : block.mimeType == 'application/pdf'
                ? CupertinoIcons.doc_richtext
                : CupertinoIcons.doc_text,
            size: 16,
            color: tokens.accent,
          ),
          const SizedBox(width: 7),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  block.fileName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textPrimary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  TextUtils.formatFileSize(block.sizeBytes),
                  style: TextStyle(color: tokens.textTertiary, fontSize: 10.5),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 全屏图片缩放灯箱（桌面端支持滚轮/Esc 关闭，移动端支持双指捏合缩放与点击关闭）
Future<void> showImageLightbox(
  BuildContext context, {
  required Uint8List bytes,
  required String fileName,
}) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(dialogCtx).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.of(dialogCtx).pop(),
                child: Container(
                  color: CupertinoColors.black.withValues(alpha: 0.88),
                ),
              ),
            ),
            Positioned.fill(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 5.0,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Image.memory(bytes, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 16,
              left: 16,
              right: 16,
              child: SafeArea(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: CupertinoColors.white,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    CupertinoButton(
                      padding: const EdgeInsets.all(8),
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                      child: const Icon(
                        CupertinoIcons.xmark_circle_fill,
                        color: CupertinoColors.white,
                        size: 26,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// 文档/代码附件文本内容预览弹窗
Future<void> showDocumentPreviewDialog(
  BuildContext context, {
  required String fileName,
  String? extractedText,
}) {
  final tokens = context.tokens;
  final l10n = context.l10n;
  final content = (extractedText == null || extractedText.trim().isEmpty)
      ? l10n.noExtractedText
      : extractedText;

  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) => Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: tokens.border, width: 0.9),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      CupertinoIcons.doc_text,
                      size: 18,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    CupertinoButton(
                      padding: const EdgeInsets.all(4),
                      minimumSize: const Size(28, 28),
                      onPressed: () => Navigator.of(dialogCtx).pop(),
                      child: Icon(
                        CupertinoIcons.xmark_circle_fill,
                        size: 20,
                        color: tokens.textTertiary,
                      ),
                    ),
                  ],
                ),
                Container(
                  height: 0.6,
                  margin: const EdgeInsets.symmetric(vertical: 10),
                  color: tokens.borderSubtle,
                ),
                Expanded(
                  child: SingleChildScrollView(
                    child: Text(
                      content,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 13,
                        height: 1.55,
                        fontFamily: 'monospace',
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
