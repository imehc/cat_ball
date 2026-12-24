import 'dart:async';
import 'dart:convert';

import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/attachments/presentation/attachment_widgets.dart';
import 'package:cat_ball/features/chat/presentation/markdown/latex_syntax.dart';
import 'package:cat_ball/features/chat/presentation/preview/artifact_preview_panel.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/file_diff_preview.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

/// Gomao（戈矛）增强型 Markdown 渲染组件（内置 AST 解析结果缓存，避免悬浮/滚动父级重建时重复解析）
///
/// 统一封装浅色/深色排版令牌、完整 4 种 LaTeX 公式语法（`$`、`$$`、`\(...\)`、`\[...\]`）、
/// 可点击外部链接、横向可滚表格，以及带语言标题栏与一键复制按钮的现代代码块卡片。
class GomaoMarkdownBody extends StatefulWidget {
  const GomaoMarkdownBody({
    super.key,
    required this.data,
    this.textStyle,
    this.compact = false,
    this.isStreaming = false,
  });

  /// 待渲染的 Markdown 源码文本
  final String data;

  /// 可选覆盖基础正文样式（如思考卡片内使用稍小字号与弱化前景色）
  final TextStyle? textStyle;

  /// 是否使用紧凑字号与行距（常用于思考过程折叠卡片内部）
  final bool compact;

  /// 是否处于流式输出中（用于识别末尾尚未闭合的代码块，避免用户点预览拿到半截代码）
  final bool isStreaming;

  @override
  State<GomaoMarkdownBody> createState() => _GomaoMarkdownBodyState();
}

class _GomaoMarkdownBodyState extends State<GomaoMarkdownBody> {
  static final MarkdownGenerator _generator = MarkdownGenerator(
    generators: [gomaoLatexGenerator],
    inlineSyntaxList: [GomaoLatexSyntax()],
  );
  static final RegExp _fenceLineRe = RegExp(r'^\s*```', multiLine: true);

  List<Widget>? _cachedWidgets;
  String? _cachedData;
  bool? _cachedCompact;
  bool? _cachedIsStreaming;
  TextStyle? _cachedTextStyle;
  bool? _cachedIsDark;
  Color? _cachedAccent;

  List<Widget> _resolveWidgets(BuildContext context) {
    final tokens = context.tokens;
    final isDark = context.isDark;
    if (_cachedWidgets != null &&
        _cachedData == widget.data &&
        _cachedCompact == widget.compact &&
        _cachedIsStreaming == widget.isStreaming &&
        _cachedTextStyle == widget.textStyle &&
        _cachedIsDark == isDark &&
        _cachedAccent == tokens.accent) {
      return _cachedWidgets!;
    }

    final fenceCount = widget.isStreaming
        ? _fenceLineRe.allMatches(widget.data).length
        : 0;
    final hasUnclosedFence = widget.isStreaming && fenceCount.isOdd;
    final unclosedBlockOrdinal = hasUnclosedFence ? (fenceCount ~/ 2) : -1;
    var renderedCodeBlockIdx = 0;

    final baseStyle =
        widget.textStyle ??
        TextStyle(
          color: tokens.textPrimary,
          fontSize: widget.compact ? 13.5 : 15,
          height: widget.compact ? 1.55 : 1.65,
        );

    final baseConfig = isDark
        ? MarkdownConfig.darkConfig
        : MarkdownConfig.defaultConfig;

    final config = baseConfig.copy(
      configs: [
        PConfig(textStyle: baseStyle),
        H1Config(
          style: baseStyle.copyWith(
            fontSize: widget.compact ? 16.5 : 21,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        H2Config(
          style: baseStyle.copyWith(
            fontSize: widget.compact ? 15.5 : 18.5,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        H3Config(
          style: baseStyle.copyWith(
            fontSize: widget.compact ? 14.5 : 16.5,
            fontWeight: FontWeight.w600,
            height: 1.35,
          ),
        ),
        LinkConfig(
          style: baseStyle.copyWith(
            color: tokens.accent,
            decoration: TextDecoration.underline,
            decorationColor: tokens.accent.withValues(alpha: 0.5),
          ),
          onTap: (url) async {
            final uri = Uri.tryParse(url);
            if (uri != null) {
              await launchUrl(uri, mode: LaunchMode.externalApplication);
            }
          },
        ),
        CodeConfig(
          style: TextStyle(
            fontFamily: AppTheme.monoFontFamily,
            fontFamilyFallback: AppTheme.monoFontFamilyFallback,
            fontSize: widget.compact ? 12.5 : 13.5,
            color: tokens.textPrimary,
            backgroundColor: tokens.surfaceSecondary,
          ),
        ),
        BlockquoteConfig(
          sideColor: tokens.accent.withValues(alpha: 0.6),
          textColor: tokens.textSecondary,
        ),
        PreConfig(
          decoration: BoxDecoration(
            color: tokens.codeBackground,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          padding: const EdgeInsets.all(12),
          theme: isDark ? PreConfig.darkConfig.theme : const PreConfig().theme,
          textStyle: TextStyle(
            fontFamily: AppTheme.monoFontFamily,
            fontFamilyFallback: AppTheme.monoFontFamilyFallback,
            fontSize: widget.compact ? 12.5 : 13.2,
            height: 1.5,
          ),
          styleNotMatched: TextStyle(color: tokens.textPrimary),
          wrapper: (child, code, language) {
            final myIdx = renderedCodeBlockIdx++;
            final isIncomplete =
                hasUnclosedFence && myIdx == unclosedBlockOrdinal;
            return _GomaoCodeBlockWrapper(
              code: code,
              language: language,
              isIncomplete: isIncomplete,
              child: child,
            );
          },
        ),
        TableConfig(
          wrapper: (table) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: table,
          ),
        ),
        ImgConfig(
          builder: (url, attributes) => _GomaoMarkdownImage(
            url: url,
            alt: attributes['alt'] ?? '',
          ),
        ),
      ],
    );

    final built = _generator.buildWidgets(widget.data, config: config);
    _cachedWidgets = built;
    _cachedData = widget.data;
    _cachedCompact = widget.compact;
    _cachedIsStreaming = widget.isStreaming;
    _cachedTextStyle = widget.textStyle;
    _cachedIsDark = isDark;
    _cachedAccent = tokens.accent;
    return built;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.data.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: _resolveWidgets(context),
    );
  }
}

/// 代码块包装器：展示顶部语言标识栏、可预览产物的「预览」按钮与一键复制按钮（带成功勾选动画反馈）
class _GomaoCodeBlockWrapper extends StatefulWidget {
  const _GomaoCodeBlockWrapper({
    required this.code,
    required this.language,
    required this.child,
    this.isIncomplete = false,
  });

  final String code;
  final String language;
  final Widget child;
  final bool isIncomplete;

  @override
  State<_GomaoCodeBlockWrapper> createState() => _GomaoCodeBlockWrapperState();
}

class _GomaoCodeBlockWrapperState extends State<_GomaoCodeBlockWrapper> {
  bool _copied = false;
  bool _codeExpanded = false;
  bool _cardHovered = false;
  Timer? _resetTimer;

  @override
  void dispose() {
    _resetTimer?.cancel();
    super.dispose();
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (!mounted) return;
    setState(() => _copied = true);
    GomaoToast.show(
      context,
      context.l10n.codeCopied,
      icon: CupertinoIcons.checkmark_alt,
    );
    _resetTimer?.cancel();
    _resetTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final langLabel = widget.language.trim().isEmpty
        ? 'code'
        : widget.language.trim().toLowerCase();
    final isDiffBlock = langLabel == 'diff' || langLabel == 'patch';
    final parsedDiff = isDiffBlock
        ? LineDiffEngine.parseUnifiedDiffText(widget.code)
        : null;
    final previewPayload = isDiffBlock
        ? null
        : ArtifactPreviewPayload.tryFromCodeBlock(
            widget.code,
            widget.language,
          );

    // 可预览产物（HTML / Mermaid / SVG）默认以 ChatGPT Canvas 风格紧凑折叠卡片呈现，
    // 既避免数百行 HTML 刷屏卡顿，也支持点击整卡打开右侧分栏预览，或展开查看代码（右下角附悬浮「预览」按钮）
    if (previewPayload != null) {
      return _buildArtifactCard(context, previewPayload);
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: tokens.codeBackground,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: tokens.surfaceSecondary.withValues(alpha: 0.75),
              border: Border(
                bottom: BorderSide(color: tokens.borderSubtle, width: 0.6),
              ),
            ),
            child: Row(
              children: [
                Text(
                  langLabel,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    fontFamily: AppTheme.monoFontFamily,
                    fontFamilyFallback: AppTheme.monoFontFamilyFallback,
                  ),
                ),
                if (parsedDiff != null && parsedDiff.hasChanges) ...[
                  const SizedBox(width: 8),
                  DiffStatsBadge(
                    added: parsedDiff.addedCount,
                    removed: parsedDiff.removedCount,
                  ),
                ],
                const Spacer(),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: CupertinoButton(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    minimumSize: const Size(24, 24),
                    onPressed: _copyCode,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _copied
                              ? CupertinoIcons.checkmark_alt
                              : CupertinoIcons.doc_on_doc,
                          size: 13,
                          color: _copied
                              ? tokens.success
                              : tokens.textSecondary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          _copied ? l10n.copied : l10n.copy,
                          style: TextStyle(
                            color: _copied
                                ? tokens.success
                                : tokens.textSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (parsedDiff != null)
            UnifiedDiffCodeView(
              diffData: parsedDiff,
              forceSyntaxHighlight: true,
            )
          else
            widget.child,
        ],
      ),
    );
  }

  Widget _buildArtifactCard(
    BuildContext context,
    ArtifactPreviewPayload payload,
  ) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isDark = context.isDark;
    final lineCount = widget.code.trim().split('\n').length;

    final badgeColor = switch (payload.kind) {
      ArtifactPreviewKind.html => const Color(0xFFEA580C),
      ArtifactPreviewKind.mermaid => const Color(0xFF7C3AED),
      ArtifactPreviewKind.svg => const Color(0xFF0D9488),
    };
    final kindIcon = switch (payload.kind) {
      ArtifactPreviewKind.html => CupertinoIcons.play_rectangle_fill,
      ArtifactPreviewKind.mermaid => CupertinoIcons.flowchart,
      ArtifactPreviewKind.svg => CupertinoIcons.sparkles,
    };

    return Consumer(
      builder: (consumerCtx, ref, _) {
        if (!widget.isIncomplete) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!consumerCtx.mounted) return;
            ref
                .read(activeArtifactPreviewProvider.notifier)
                .syncIfMatching(payload);
          });
        }

        final artState = ref.watch(activeArtifactPreviewProvider);
        final isActivePreview =
            artState.isOpen && artState.payload == payload;

        void handleOpenPreview() {
          if (widget.isIncomplete) return;
          final width = MediaQuery.sizeOf(consumerCtx).width;
          if (PlatformUtils.isDesktop && width >= 720) {
            if (isActivePreview) {
              ref.read(activeArtifactPreviewProvider.notifier).collapse();
            } else {
              ref.read(activeArtifactPreviewProvider.notifier).open(payload);
            }
          } else {
            showArtifactPreviewModal(consumerCtx, payload);
          }
        }

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isActivePreview
                  ? tokens.accent.withValues(alpha: 0.6)
                  : _cardHovered
                  ? tokens.border
                  : tokens.borderSubtle,
              width: isActivePreview ? 1.2 : 0.85,
            ),
            boxShadow: [
              BoxShadow(
                color: CupertinoColors.black.withValues(
                  alpha: isDark ? 0.18 : 0.035,
                ),
                blurRadius: 10,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MouseRegion(
                cursor: widget.isIncomplete
                    ? SystemMouseCursors.basic
                    : SystemMouseCursors.click,
                onEnter: (_) => setState(() => _cardHovered = true),
                onExit: (_) => setState(() => _cardHovered = false),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.isIncomplete ? null : handleOpenPreview,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 120),
                    padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
                    color: isActivePreview
                        ? tokens.accentSoft.withValues(alpha: 0.45)
                        : _cardHovered
                        ? tokens.surfaceHover.withValues(alpha: 0.55)
                        : tokens.surface,
                    child: Row(
                      children: [
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(
                              alpha: isDark ? 0.18 : 0.11,
                            ),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: badgeColor.withValues(
                                alpha: isDark ? 0.36 : 0.22,
                              ),
                              width: 0.7,
                            ),
                          ),
                          alignment: Alignment.center,
                          child: widget.isIncomplete
                              ? const CupertinoActivityIndicator(radius: 7)
                              : Icon(kindIcon, size: 17.5, color: badgeColor),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                payload.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                widget.isIncomplete
                                    ? '${payload.badgeLabel} · ${l10n.streamingStatusGenerating} · ${l10n.artifactLinesCount(lineCount)}'
                                    : '${payload.badgeLabel} · ${l10n.artifactLinesCount(lineCount)} · ${l10n.artifactCardHint}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textTertiary,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w400,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _copyCode,
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                _copied
                                    ? CupertinoIcons.checkmark_alt
                                    : CupertinoIcons.doc_on_doc,
                                size: 14.5,
                                color: _copied
                                    ? tokens.success
                                    : tokens.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () =>
                                setState(() => _codeExpanded = !_codeExpanded),
                            child: Padding(
                              padding: const EdgeInsets.all(6),
                              child: Icon(
                                _codeExpanded
                                    ? CupertinoIcons.chevron_up
                                    : CupertinoIcons.chevron_down,
                                size: 14,
                                color: tokens.textSecondary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        if (!widget.isIncomplete)
                          MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: handleOpenPreview,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 5,
                                ),
                                decoration: BoxDecoration(
                                  color: isActivePreview
                                      ? tokens.accent
                                      : tokens.accentSoft,
                                  borderRadius: BorderRadius.circular(
                                    AppTokens.radiusPill,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      isActivePreview
                                          ? CupertinoIcons.sidebar_right
                                          : (payload.kind ==
                                                    ArtifactPreviewKind.html
                                                ? CupertinoIcons.play_fill
                                                : CupertinoIcons.eye),
                                      size: 11.5,
                                      color: isActivePreview
                                          ? tokens.onAccent
                                          : tokens.accent,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      isActivePreview
                                          ? l10n.artifactPreviewing
                                          : l10n.artifactPreviewButton,
                                      style: TextStyle(
                                        color: isActivePreview
                                            ? tokens.onAccent
                                            : tokens.accent,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_codeExpanded)
                Container(
                  decoration: BoxDecoration(
                    color: tokens.codeBackground,
                    border: Border(
                      top: BorderSide(color: tokens.borderSubtle, width: 0.6),
                    ),
                  ),
                  constraints: const BoxConstraints(maxHeight: 360),
                  child: Stack(
                    children: [
                      SingleChildScrollView(child: widget.child),
                      if (!widget.isIncomplete)
                        Positioned(
                          right: 12,
                          bottom: 12,
                          child: MouseRegion(
                            cursor: SystemMouseCursors.click,
                            child: GestureDetector(
                              behavior: HitTestBehavior.opaque,
                              onTap: handleOpenPreview,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 11,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: tokens.accent,
                                  borderRadius: BorderRadius.circular(
                                    AppTokens.radiusPill,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: CupertinoColors.black.withValues(
                                        alpha: 0.18,
                                      ),
                                      blurRadius: 10,
                                      offset: const Offset(0, 3),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      payload.kind == ArtifactPreviewKind.html
                                          ? CupertinoIcons.play_fill
                                          : CupertinoIcons.eye,
                                      size: 11.5,
                                      color: tokens.onAccent,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      l10n.artifactPreviewButton,
                                      style: TextStyle(
                                        color: tokens.onAccent,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// 增强型 Markdown 图片渲染组件（支持网络 URL 与 `data:image/...;base64,...` 内联图，点击呼出全屏毛玻璃灯箱）
class _GomaoMarkdownImage extends StatelessWidget {
  const _GomaoMarkdownImage({required this.url, this.alt = ''});

  final String url;
  final String alt;

  static Uint8List? _tryDecodeDataUri(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.toLowerCase().startsWith('data:image/')) return null;
    final commaIdx = trimmed.indexOf(',');
    if (commaIdx <= 0) return null;
    final meta = trimmed.substring(0, commaIdx).toLowerCase();
    if (!meta.contains(';base64')) return null;
    try {
      final b64 = trimmed.substring(commaIdx + 1).replaceAll(RegExp(r'\s+'), '');
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final trimmedUrl = url.trim();
    final dataBytes = _tryDecodeDataUri(trimmedUrl);
    final label = alt.trim().isNotEmpty ? alt.trim() : 'image';

    Widget buildErrorPlaceholder() {
      return Container(
        constraints: const BoxConstraints(maxWidth: 320),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: tokens.surfaceSecondary,
          borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          border: Border.all(color: tokens.borderSubtle, width: 0.7),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(CupertinoIcons.photo, size: 16, color: tokens.textTertiary),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                alt.trim().isNotEmpty
                    ? '${alt.trim()} (${l10n.artifactImageLoadFailed})'
                    : l10n.artifactImageLoadFailed,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: tokens.textSecondary, fontSize: 12.5),
              ),
            ),
          ],
        ),
      );
    }

    final Widget imageWidget;
    if (dataBytes != null) {
      imageWidget = Image.memory(
        dataBytes,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => buildErrorPlaceholder(),
      );
    } else if (trimmedUrl.startsWith('http://') ||
        trimmedUrl.startsWith('https://')) {
      imageWidget = Image.network(
        trimmedUrl,
        fit: BoxFit.contain,
        loadingBuilder: (_, child, progress) {
          if (progress == null) return child;
          return Container(
            width: 220,
            height: 140,
            color: tokens.surfaceSecondary,
            alignment: Alignment.center,
            child: const CupertinoActivityIndicator(),
          );
        },
        errorBuilder: (_, _, _) => buildErrorPlaceholder(),
      );
    } else {
      return buildErrorPlaceholder();
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () {
            if (dataBytes != null) {
              showImageLightbox(
                context,
                bytes: dataBytes,
                fileName: label,
                sizeBytes: dataBytes.length,
              );
            } else {
              showImageLightbox(
                context,
                imageUrl: trimmedUrl,
                fileName: label,
              );
            }
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 340),
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: tokens.borderSubtle, width: 0.7),
              ),
              clipBehavior: Clip.antiAlias,
              child: imageWidget,
            ),
          ),
        ),
      ),
    );
  }
}
