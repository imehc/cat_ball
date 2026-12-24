import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/attachments/application/file_processor.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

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
                sizeBytes: attachment.sizeBytes,
                width: attachment.width,
                height: attachment.height,
                onRemove: onRemove,
              );
            } else {
              showDocumentPreviewDialog(
                context,
                fileName: attachment.fileName,
                extractedText: attachment.extractedText,
                sizeBytes: attachment.sizeBytes,
                onRemove: onRemove,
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
    return _buildAttachmentFileIcon(
      tokens: tokens,
      ext: ext,
      isImage: attachment.isImage,
      isPdf: attachment.isPdf,
      imageBytes: attachment.isImage ? attachment.bytes : null,
      size: 18,
    );
  }
}

/// 移动端输入框上方的横向可滚动附件预览条：
/// - 图片以 `64×64` 圆角缩略图呈现（右上角浮钮一键移除，点击进入支持多图切换、双击缩放与下拉关闭的全屏看图器）；
/// - 非图片文档以紧凑卡片展示图标、文件名与体积（点击弹出贴底半屏阅读面板）。
class MobileDraftAttachmentStrip extends StatelessWidget {
  const MobileDraftAttachmentStrip({
    super.key,
    required this.attachments,
    required this.onRemove,
  });

  final List<DraftAttachment> attachments;
  final ValueChanged<String> onRemove;

  @override
  Widget build(BuildContext context) {
    if (attachments.isEmpty) return const SizedBox.shrink();
    final tokens = context.tokens;
    final imageItems = attachments.where((a) => a.isImage).toList();

    return SizedBox(
      height: 76,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(2, 7, 8, 5),
        itemCount: attachments.length,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final att = attachments[index];
          if (att.isImage) {
            final imgIdx = imageItems.indexWhere((e) => e.id == att.id);
            return _MobileImageThumbTile(
              key: ValueKey('m_att_${att.id}'),
              attachment: att,
              onTap: () {
                showImageGalleryLightbox(
                  context,
                  items: [
                    for (final img in imageItems)
                      LightboxImageItem(
                        id: img.id,
                        bytes: img.bytes,
                        fileName: img.fileName,
                        sizeBytes: img.sizeBytes,
                        width: img.width,
                        height: img.height,
                      ),
                  ],
                  initialIndex: imgIdx < 0 ? 0 : imgIdx,
                  onRemoveId: onRemove,
                );
              },
              onRemove: () => onRemove(att.id),
            );
          }

          final ext = p.extension(att.fileName).toLowerCase();
          return _MobileFileThumbTile(
            key: ValueKey('m_att_${att.id}'),
            attachment: att,
            ext: ext,
            tokens: tokens,
            onTap: () {
              showDocumentPreviewDialog(
                context,
                fileName: att.fileName,
                extractedText: att.extractedText,
                sizeBytes: att.sizeBytes,
                onRemove: () => onRemove(att.id),
              );
            },
            onRemove: () => onRemove(att.id),
          );
        },
      ),
    );
  }
}

class _MobileImageThumbTile extends StatelessWidget {
  const _MobileImageThumbTile({
    super.key,
    required this.attachment,
    required this.onTap,
    required this.onRemove,
  });

  final DraftAttachment attachment;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return SizedBox(
      width: 64,
      height: 64,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: GestureDetector(
              onTap: onTap,
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: tokens.border, width: 0.8),
                  color: tokens.surfaceSecondary,
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.memory(
                  attachment.bytes,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Center(
                    child: Icon(
                      CupertinoIcons.photo,
                      size: 22,
                      color: tokens.textTertiary,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: -5,
            right: -5,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: CupertinoColors.black.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: tokens.surface,
                      width: 1.3,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    CupertinoIcons.xmark,
                    size: 11,
                    color: CupertinoColors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileFileThumbTile extends StatelessWidget {
  const _MobileFileThumbTile({
    super.key,
    required this.attachment,
    required this.ext,
    required this.tokens,
    required this.onTap,
    required this.onRemove,
  });

  final DraftAttachment attachment;
  final String ext;
  final AppTokens tokens;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 64,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: Container(
              constraints: const BoxConstraints(minWidth: 132, maxWidth: 184),
              height: 64,
              padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
              decoration: BoxDecoration(
                color: tokens.surfaceSecondary,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: tokens.borderSubtle, width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: tokens.borderSubtle,
                        width: 0.6,
                      ),
                    ),
                    alignment: Alignment.center,
                    child: _buildAttachmentFileIcon(
                      tokens: tokens,
                      ext: ext,
                      isImage: false,
                      isPdf: attachment.isPdf,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 9),
                  Flexible(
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
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          TextUtils.formatFileSize(attachment.sizeBytes),
                          maxLines: 1,
                          style: TextStyle(
                            color: tokens.textTertiary,
                            fontSize: 11,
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
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              child: Padding(
                padding: const EdgeInsets.all(2),
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: CupertinoColors.black.withValues(alpha: 0.72),
                    shape: BoxShape.circle,
                    border: Border.all(color: tokens.surface, width: 1.3),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    CupertinoIcons.xmark,
                    size: 11,
                    color: CupertinoColors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Widget _buildAttachmentFileIcon({
  required AppTokens tokens,
  required String ext,
  required bool isImage,
  required bool isPdf,
  Uint8List? imageBytes,
  double size = 18,
}) {
  if (isImage && imageBytes != null) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Image.memory(
        imageBytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            Icon(CupertinoIcons.photo, size: size * 0.8, color: tokens.accent),
      ),
    );
  }
  if (ext == '.md' || ext == '.markdown') {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF0D9488),
        borderRadius: BorderRadius.circular(4),
      ),
      alignment: Alignment.center,
      child: Text(
        'M',
        style: TextStyle(
          color: CupertinoColors.white,
          fontSize: size * 0.56,
          fontWeight: FontWeight.w800,
          height: 1.0,
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
  if (isPdf) {
    return Icon(
      CupertinoIcons.doc_richtext,
      size: size * 0.85,
      color: const Color(0xFFDC2626),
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
      size: size * 0.82,
      color: tokens.accent,
    );
  }
  return Icon(
    CupertinoIcons.doc_text,
    size: size * 0.85,
    color: tokens.accent,
  );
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
              sizeBytes: block.sizeBytes,
              width: entity?.width,
              height: entity?.height,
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
          sizeBytes: block.sizeBytes,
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

/// 图片灯箱条目元数据（支持内存字节 [bytes] 或网络图片链接 [imageUrl]）
class LightboxImageItem {
  const LightboxImageItem({
    required this.id,
    this.bytes,
    this.imageUrl,
    required this.fileName,
    this.sizeBytes,
    this.width,
    this.height,
  }) : assert(bytes != null || imageUrl != null);

  final String id;
  final Uint8List? bytes;
  final String? imageUrl;
  final String fileName;
  final int? sizeBytes;
  final int? width;
  final int? height;
}

/// 全屏图片缩放灯箱（单图快捷入口，支持内存字节或网络 URL）
Future<void> showImageLightbox(
  BuildContext context, {
  Uint8List? bytes,
  String? imageUrl,
  required String fileName,
  int? sizeBytes,
  int? width,
  int? height,
  VoidCallback? onRemove,
}) {
  if (bytes == null && (imageUrl == null || imageUrl.trim().isEmpty)) {
    return Future.value();
  }
  return showImageGalleryLightbox(
    context,
    items: [
      LightboxImageItem(
        id: 'single',
        bytes: bytes,
        imageUrl: imageUrl,
        fileName: fileName,
        sizeBytes: sizeBytes,
        width: width,
        height: height,
      ),
    ],
    initialIndex: 0,
    onRemoveId: onRemove == null ? null : (_) => onRemove(),
  );
}

/// 全屏多图沉浸式灯箱（支持双指缩放、双击放大/复原、左右翻页、下拉跟手关闭、单击显隐工具栏与可选移除当前附件）
Future<void> showImageGalleryLightbox(
  BuildContext context, {
  required List<LightboxImageItem> items,
  int initialIndex = 0,
  ValueChanged<String>? onRemoveId,
}) {
  if (items.isEmpty) return Future.value();
  FocusManager.instance.primaryFocus?.unfocus();
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'Image preview',
    barrierColor: CupertinoColors.transparent,
    transitionDuration: const Duration(milliseconds: 190),
    pageBuilder: (dialogCtx, _, _) => _ImageLightboxOverlay(
      initialItems: items,
      initialIndex: initialIndex.clamp(0, items.length - 1),
      onRemoveId: onRemoveId,
    ),
    transitionBuilder: (_, animation, _, child) {
      return FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        child: child,
      );
    },
  );
}

class _ImageLightboxOverlay extends StatefulWidget {
  const _ImageLightboxOverlay({
    required this.initialItems,
    required this.initialIndex,
    this.onRemoveId,
  });

  final List<LightboxImageItem> initialItems;
  final int initialIndex;
  final ValueChanged<String>? onRemoveId;

  @override
  State<_ImageLightboxOverlay> createState() => _ImageLightboxOverlayState();
}

class _ImageLightboxOverlayState extends State<_ImageLightboxOverlay>
    with SingleTickerProviderStateMixin {
  late List<LightboxImageItem> _items;
  late int _currentIndex;
  late PageController _pageController;
  late AnimationController _zoomAnimController;
  Animation<Matrix4>? _zoomAnimation;
  final Map<String, TransformationController> _zoomControllers = {};

  bool _showChrome = true;
  bool _isZoomed = false;
  double _dragOffsetY = 0;
  TapDownDetails? _doubleTapDetails;

  @override
  void initState() {
    super.initState();
    _items = List<LightboxImageItem>.from(widget.initialItems);
    _currentIndex = widget.initialIndex.clamp(0, _items.length - 1);
    _pageController = PageController(initialPage: _currentIndex);
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(() {
        final anim = _zoomAnimation;
        if (anim == null || _items.isEmpty) return;
        _controllerFor(_items[_currentIndex].id).value = anim.value;
      });
  }

  @override
  void dispose() {
    _zoomAnimController.dispose();
    _pageController.dispose();
    for (final ctrl in _zoomControllers.values) {
      ctrl.dispose();
    }
    super.dispose();
  }

  TransformationController _controllerFor(String id) {
    return _zoomControllers.putIfAbsent(id, () {
      final ctrl = TransformationController();
      ctrl.addListener(() {
        if (_items.isEmpty) return;
        final currentItem = _items[_currentIndex];
        if (currentItem.id != id) return;
        final zoomed = ctrl.value.getMaxScaleOnAxis() > 1.04;
        if (zoomed != _isZoomed && mounted) {
          setState(() => _isZoomed = zoomed);
        }
      });
      return ctrl;
    });
  }

  void _animateZoomTo(TransformationController ctrl, Matrix4 target) {
    _zoomAnimation = Matrix4Tween(begin: ctrl.value, end: target).animate(
      CurvedAnimation(parent: _zoomAnimController, curve: Curves.easeOutCubic),
    );
    _zoomAnimController.forward(from: 0);
  }

  void _handleDoubleTap(String itemId) {
    final ctrl = _controllerFor(itemId);
    final currentScale = ctrl.value.getMaxScaleOnAxis();
    if (PlatformUtils.isMobile) {
      HapticFeedback.selectionClick();
    }
    if (currentScale > 1.08) {
      _animateZoomTo(ctrl, Matrix4.identity());
      return;
    }
    final tapPos = _doubleTapDetails?.localPosition;
    const targetScale = 2.5;
    final target = Matrix4.identity();
    if (tapPos != null) {
      final dx = -tapPos.dx * (targetScale - 1);
      final dy = -tapPos.dy * (targetScale - 1);
      target
        ..translateByDouble(dx, dy, 0, 1)
        ..scaleByDouble(targetScale, targetScale, 1, 1);
    } else {
      target.scaleByDouble(targetScale, targetScale, 1, 1);
    }
    _animateZoomTo(ctrl, target);
  }

  void _handleRemoveCurrent() {
    if (_items.isEmpty) return;
    if (PlatformUtils.isMobile) {
      HapticFeedback.lightImpact();
    }
    final removed = _items[_currentIndex];
    widget.onRemoveId?.call(removed.id);
    if (_items.length <= 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _items.removeAt(_currentIndex);
      if (_currentIndex >= _items.length) {
        _currentIndex = _items.length - 1;
      }
      _isZoomed = false;
    });
    _pageController.jumpToPage(_currentIndex);
  }

  @override
  Widget build(BuildContext context) {
    final current = _items[_currentIndex];
    final dragRatio = (_dragOffsetY.abs() / 240.0).clamp(0.0, 1.0);
    final bgOpacity = (1.0 - dragRatio * 0.68).clamp(0.28, 1.0);
    final dragScale = (1.0 - dragRatio * 0.14).clamp(0.84, 1.0);
    final metaParts = <String>[
      if (current.width != null &&
          current.height != null &&
          current.width! > 0 &&
          current.height! > 0)
        '${current.width}×${current.height}',
      if (current.sizeBytes != null && current.sizeBytes! > 0)
        TextUtils.formatFileSize(current.sizeBytes!),
    ];
    final chromeVisible = _showChrome && _dragOffsetY == 0;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(context).pop(),
      },
      child: Focus(
        autofocus: true,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle.light,
          child: Stack(
            children: [
              // 护眼深炭黑沉浸背景（下拉跟手关闭时平滑透出底层页面）
              Positioned.fill(
                child: ColoredBox(
                  color: const Color(0xFF0A0C0F).withValues(alpha: bgOpacity),
                ),
              ),

              // 沉浸式图片画布：支持左右翻页、双指捏合、双击缓动缩放、未放大时上下拖拽跟手关闭
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    if (PlatformUtils.isDesktop && !_isZoomed) {
                      Navigator.of(context).pop();
                    } else {
                      setState(() => _showChrome = !_showChrome);
                    }
                  },
                  onDoubleTapDown: (details) => _doubleTapDetails = details,
                  onDoubleTap: () => _handleDoubleTap(current.id),
                  onVerticalDragUpdate: _isZoomed
                      ? null
                      : (details) {
                          setState(() {
                            _dragOffsetY += details.delta.dy;
                          });
                        },
                  onVerticalDragEnd: _isZoomed
                      ? null
                      : (details) {
                          final velocity = details.primaryVelocity ?? 0;
                          if (_dragOffsetY.abs() >= 105 ||
                              velocity.abs() >= 680) {
                            Navigator.of(context).pop();
                          } else {
                            setState(() => _dragOffsetY = 0);
                          }
                        },
                  onVerticalDragCancel: () {
                    if (_dragOffsetY != 0) {
                      setState(() => _dragOffsetY = 0);
                    }
                  },
                  child: AnimatedContainer(
                    duration: _dragOffsetY == 0
                        ? const Duration(milliseconds: 180)
                        : Duration.zero,
                    curve: Curves.easeOutCubic,
                    transform: Matrix4.identity()
                      ..translateByDouble(0, _dragOffsetY, 0, 1)
                      ..scaleByDouble(dragScale, dragScale, 1, 1),
                    transformAlignment: Alignment.center,
                    child: PageView.builder(
                      controller: _pageController,
                      physics: _isZoomed || _items.length <= 1
                          ? const NeverScrollableScrollPhysics()
                          : const BouncingScrollPhysics(),
                      itemCount: _items.length,
                      onPageChanged: (idx) {
                        setState(() {
                          _currentIndex = idx;
                          final ctrl = _zoomControllers[_items[idx].id];
                          _isZoomed =
                              ctrl != null &&
                              ctrl.value.getMaxScaleOnAxis() > 1.04;
                        });
                      },
                      itemBuilder: (_, index) {
                        final item = _items[index];
                        final ctrl = _controllerFor(item.id);
                        return InteractiveViewer(
                          transformationController: ctrl,
                          minScale: 1.0,
                          maxScale: 5.0,
                          panEnabled: _isZoomed,
                          child: Center(
                            child: Padding(
                              padding: EdgeInsets.all(
                                PlatformUtils.isDesktop ? 32 : 0,
                              ),
                              child: item.bytes != null
                                  ? Image.memory(
                                      item.bytes!,
                                      fit: BoxFit.contain,
                                    )
                                  : Image.network(
                                      item.imageUrl!,
                                      fit: BoxFit.contain,
                                      loadingBuilder: (_, child, progress) =>
                                          progress == null
                                          ? child
                                          : const CupertinoActivityIndicator(
                                              color: CupertinoColors.white,
                                            ),
                                      errorBuilder: (_, _, _) => const Icon(
                                        CupertinoIcons.photo,
                                        size: 40,
                                        color: CupertinoColors.systemGrey,
                                      ),
                                    ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),

              // 顶部极简毛玻璃控制栏：左关闭圆钮 · 中页码/标题胶囊 · 右纯图标删除圆钮（对称克制）
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: !chromeVisible,
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 160),
                    opacity: chromeVisible ? 1.0 : 0.0,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
                        child: Row(
                          children: [
                            _LightboxGlassIconButton(
                              icon: CupertinoIcons.xmark,
                              onTap: () => Navigator.of(context).pop(),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Center(
                                child: _LightboxGlassPill(
                                  child: Text(
                                    _items.length > 1
                                        ? '${_currentIndex + 1} / ${_items.length}'
                                        : current.fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: CupertinoColors.white.withValues(
                                        alpha: 0.92,
                                      ),
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      decoration: TextDecoration.none,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (widget.onRemoveId != null)
                              _LightboxGlassIconButton(
                                icon: CupertinoIcons.trash,
                                iconColor: const Color(0xFFFF7A7A),
                                onTap: _handleRemoveCurrent,
                              )
                            else
                              const SizedBox(width: 36, height: 36),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // 底部悬浮极简毛玻璃元信息胶囊（多图时上方附带轻盈分页圆点；放大态点击可一键复原 1×）
              if (metaParts.isNotEmpty || _items.length > 1 || _isZoomed)
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 0,
                  child: IgnorePointer(
                    ignoring: !chromeVisible,
                    child: AnimatedOpacity(
                      duration: const Duration(milliseconds: 160),
                      opacity: chromeVisible ? 1.0 : 0.0,
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: 14),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_items.length > 1) ...[
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (var i = 0; i < _items.length; i++)
                                      AnimatedContainer(
                                        duration: const Duration(
                                          milliseconds: 180,
                                        ),
                                        margin: const EdgeInsets.symmetric(
                                          horizontal: 3,
                                        ),
                                        width: i == _currentIndex ? 14 : 5,
                                        height: 5,
                                        decoration: BoxDecoration(
                                          color: CupertinoColors.white
                                              .withValues(
                                                alpha: i == _currentIndex
                                                    ? 0.92
                                                    : 0.34,
                                              ),
                                          borderRadius: BorderRadius.circular(
                                            3,
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                              ],
                              if (metaParts.isNotEmpty ||
                                  _items.length > 1 ||
                                  _isZoomed)
                                GestureDetector(
                                  onTap: _isZoomed
                                      ? () => _animateZoomTo(
                                          _controllerFor(current.id),
                                          Matrix4.identity(),
                                        )
                                      : null,
                                  child: _LightboxGlassPill(
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (_items.length > 1) ...[
                                          Flexible(
                                            child: Text(
                                              current.fileName,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: CupertinoColors.white
                                                    .withValues(alpha: 0.88),
                                                fontSize: 12,
                                                fontWeight: FontWeight.w500,
                                                decoration: TextDecoration.none,
                                              ),
                                            ),
                                          ),
                                          if (metaParts.isNotEmpty)
                                            Text(
                                              ' · ',
                                              style: TextStyle(
                                                color: CupertinoColors.white
                                                    .withValues(alpha: 0.45),
                                                fontSize: 12,
                                                decoration: TextDecoration.none,
                                              ),
                                            ),
                                        ],
                                        if (metaParts.isNotEmpty)
                                          Text(
                                            metaParts.join(' · '),
                                            maxLines: 1,
                                            style: TextStyle(
                                              color: CupertinoColors.white
                                                  .withValues(alpha: 0.76),
                                              fontSize: 12,
                                              fontWeight: FontWeight.w400,
                                              decoration: TextDecoration.none,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        if (_isZoomed) ...[
                                          if (metaParts.isNotEmpty ||
                                              _items.length > 1)
                                            const SizedBox(width: 8),
                                          Icon(
                                            CupertinoIcons.fullscreen_exit,
                                            size: 13.5,
                                            color: CupertinoColors.white
                                                .withValues(alpha: 0.88),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 灯箱极简毛玻璃圆形图标按钮（与 iOS 原生相册及 Gomao 克制质感统一）
class _LightboxGlassIconButton extends StatelessWidget {
  const _LightboxGlassIconButton({
    required this.icon,
    required this.onTap,
    this.iconColor,
  });

  final IconData icon;
  final VoidCallback onTap;
  final Color? iconColor;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: const Color(0xFF1C2026).withValues(alpha: 0.62),
              shape: BoxShape.circle,
              border: Border.all(
                color: CupertinoColors.white.withValues(alpha: 0.14),
                width: 0.7,
              ),
            ),
            alignment: Alignment.center,
            child: Icon(
              icon,
              size: 16.5,
              color: iconColor ?? CupertinoColors.white.withValues(alpha: 0.92),
            ),
          ),
        ),
      ),
    );
  }
}

/// 灯箱极简毛玻璃信息胶囊
class _LightboxGlassPill extends StatelessWidget {
  const _LightboxGlassPill({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppTokens.radiusPill),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 280),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6.5),
          decoration: BoxDecoration(
            color: const Color(0xFF1C2026).withValues(alpha: 0.62),
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            border: Border.all(
              color: CupertinoColors.white.withValues(alpha: 0.14),
              width: 0.7,
            ),
          ),
          child: child,
        ),
      ),
    );
  }
}

/// 文档/代码附件文本内容预览（桌面端居中卡片弹窗，移动端贴底 85% 高度半屏抽屉，支持一键复制与移除）
Future<void> showDocumentPreviewDialog(
  BuildContext context, {
  required String fileName,
  String? extractedText,
  int? sizeBytes,
  VoidCallback? onRemove,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  final tokens = context.tokens;
  final l10n = context.l10n;
  final hasText = extractedText != null && extractedText.trim().isNotEmpty;
  final content = hasText ? extractedText : l10n.noExtractedText;
  final ext = p.extension(fileName).toLowerCase();
  final isMobileCompact = !PlatformUtils.isDesktop && context.isCompactLayout;

  Widget buildPreviewBody(BuildContext dialogCtx) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _buildAttachmentFileIcon(
              tokens: tokens,
              ext: ext,
              isImage: false,
              isPdf: ext == '.pdf',
              size: 20,
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  if (sizeBytes != null && sizeBytes > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 1.5),
                      child: Text(
                        TextUtils.formatFileSize(sizeBytes),
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w400,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            if (hasText)
              CupertinoButton(
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(34, 34),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: content));
                  if (dialogCtx.mounted) {
                    GomaoToast.show(
                      dialogCtx,
                      l10n.copied,
                      icon: CupertinoIcons.checkmark_alt,
                    );
                  }
                },
                child: Icon(
                  CupertinoIcons.doc_on_doc,
                  size: 16.5,
                  color: tokens.textSecondary,
                ),
              ),
            if (onRemove != null)
              CupertinoButton(
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(34, 34),
                onPressed: () {
                  onRemove();
                  Navigator.of(dialogCtx).pop();
                },
                child: Icon(
                  CupertinoIcons.trash,
                  size: 16.5,
                  color: tokens.danger,
                ),
              ),
            CupertinoButton(
              padding: const EdgeInsets.all(6),
              minimumSize: const Size(34, 34),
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
            padding: const EdgeInsets.only(bottom: 12),
            child: Text(
              content,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 13,
                height: 1.55,
                fontFamily: AppTheme.monoFontFamily,
                fontFamilyFallback: AppTheme.monoFontFamilyFallback,
                decoration: TextDecoration.none,
                fontWeight: FontWeight.w400,
              ),
            ),
          ),
        ),
      ],
    );
  }

  if (isMobileCompact) {
    final sheetHeight = math.min(
      MediaQuery.sizeOf(context).height * 0.84,
      680.0,
    );
    return showCupertinoModalPopup<void>(
      context: context,
      barrierDismissible: true,
      builder: (sheetCtx) => Container(
        width: double.infinity,
        height: sheetHeight,
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border(
            top: BorderSide(color: tokens.borderSubtle, width: 0.7),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 12, 8),
            child: Column(
              children: [
                Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: tokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Expanded(child: buildPreviewBody(sheetCtx)),
              ],
            ),
          ),
        ),
      ),
    );
  }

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
            child: buildPreviewBody(dialogCtx),
          ),
        ),
      ),
    ),
  );
}
