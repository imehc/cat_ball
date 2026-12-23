import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/utils/text_utils.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/desktop_popup_menu.dart';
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

/// 输入框上方的紧凑待发送附件胶囊条（参考现代桌面端轻量胶囊形态，点击预览、右侧一键移除）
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

    return Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final item in attachments)
            DraftAttachmentPill(
              key: ValueKey(item.id),
              attachment: item,
              onRemove: () => onRemove(item.id),
            ),
        ],
      ),
    );
  }
}

/// 单个待发送附件的紧凑胶囊标签（支持行内与输入框同行混排或独立 Wrap 排布）
class DraftAttachmentPill extends HookWidget {
  const DraftAttachmentPill({
    super.key,
    required this.attachment,
    required this.onRemove,
  });

  final DraftAttachment attachment;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;
    final ext = p.extension(attachment.fileName).toLowerCase();

    final pillBg = hovered.value
        ? Color.alphaBlend(
            tokens.accent.withValues(alpha: context.isDark ? 0.2 : 0.14),
            tokens.surfaceSecondary,
          )
        : Color.alphaBlend(
            tokens.accent.withValues(alpha: context.isDark ? 0.13 : 0.08),
            tokens.surfaceSecondary,
          );

    return DesktopTooltip(
      message:
          '${attachment.fileName} (${TextUtils.formatFileSize(attachment.sizeBytes)})',
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => hovered.value = true,
        onExit: (_) => hovered.value = false,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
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
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            constraints: const BoxConstraints(maxWidth: 224),
            padding: const EdgeInsets.fromLTRB(7, 4, 5, 4),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(AppTokens.radiusPill),
              border: Border.all(
                color: tokens.accent.withValues(
                  alpha: context.isDark ? 0.24 : 0.16,
                ),
                width: 0.7,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildLeadingIcon(tokens, ext),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    attachment.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onRemove,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Icon(
                      CupertinoIcons.xmark,
                      size: 11.5,
                      color: tokens.textTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeadingIcon(AppTokens tokens, String ext) {
    if (attachment.isImage) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Image.memory(
          attachment.bytes,
          width: 18,
          height: 18,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) =>
              Icon(CupertinoIcons.photo, size: 14, color: tokens.accent),
        ),
      );
    }
    if (ext == '.md' || ext == '.markdown') {
      return Container(
        width: 17,
        height: 17,
        decoration: BoxDecoration(
          color: const Color(0xFF0D9488),
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.center,
        child: const Text(
          'M',
          style: TextStyle(
            color: CupertinoColors.white,
            fontSize: 10,
            fontWeight: FontWeight.w800,
            height: 1.0,
            decoration: TextDecoration.none,
          ),
        ),
      );
    }
    if (attachment.isPdf) {
      return const Icon(
        CupertinoIcons.doc_richtext,
        size: 14.5,
        color: Color(0xFFDC2626),
      );
    }
    const codeExts = {
      '.dart',
      '.ts',
      '.tsx',
      '.js',
      '.jsx',
      '.py',
      '.rs',
      '.go',
      '.swift',
      '.kt',
      '.java',
      '.json',
      '.yaml',
      '.yml',
      '.sh',
      '.css',
      '.html',
    };
    if (codeExts.contains(ext)) {
      return Icon(
        CupertinoIcons.chevron_left_slash_chevron_right,
        size: 14,
        color: tokens.accent,
      );
    }
    return Icon(CupertinoIcons.doc_text, size: 14.5, color: tokens.accent);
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
