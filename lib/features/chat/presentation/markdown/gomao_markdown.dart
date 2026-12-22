import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/gomao_toast.dart';
import 'latex_syntax.dart';

/// Gomao（戈矛）增强型 Markdown 渲染组件
///
/// 统一封装浅色/深色排版令牌、完整 4 种 LaTeX 公式语法（`$`、`$$`、`\(...\)`、`\[...\]`）、
/// 可点击外部链接、横向可滚表格，以及带语言标题栏与一键复制按钮的现代代码块卡片。
class GomaoMarkdownBody extends StatelessWidget {
  const GomaoMarkdownBody({
    super.key,
    required this.data,
    this.textStyle,
    this.compact = false,
  });

  /// 待渲染的 Markdown 源码文本
  final String data;

  /// 可选覆盖基础正文样式（如思考卡片内使用稍小字号与弱化前景色）
  final TextStyle? textStyle;

  /// 是否使用紧凑字号与行距（常用于思考过程折叠卡片内部）
  final bool compact;

  @override
  Widget build(BuildContext context) {
    if (data.isEmpty) return const SizedBox.shrink();

    final tokens = context.tokens;
    final baseStyle =
        textStyle ??
        TextStyle(
          color: tokens.textPrimary,
          fontSize: compact ? 13.5 : 15,
          height: compact ? 1.55 : 1.65,
        );

    final baseConfig = context.isDark
        ? MarkdownConfig.darkConfig
        : MarkdownConfig.defaultConfig;

    final config = baseConfig.copy(
      configs: [
        PConfig(textStyle: baseStyle),
        H1Config(
          style: baseStyle.copyWith(
            fontSize: compact ? 16.5 : 21,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        H2Config(
          style: baseStyle.copyWith(
            fontSize: compact ? 15.5 : 18.5,
            fontWeight: FontWeight.w700,
            height: 1.35,
          ),
        ),
        H3Config(
          style: baseStyle.copyWith(
            fontSize: compact ? 14.5 : 16.5,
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
            fontFamily: 'monospace',
            fontSize: compact ? 12.5 : 13.5,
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
          textStyle: TextStyle(
            fontFamily: 'monospace',
            fontSize: compact ? 12.5 : 13.2,
            height: 1.5,
            color: tokens.textPrimary,
          ),
          wrapper: (child, code, language) => _GomaoCodeBlockWrapper(
            code: code,
            language: language,
            child: child,
          ),
        ),
        TableConfig(
          wrapper: (table) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: table,
          ),
        ),
      ],
    );

    final widgets = MarkdownGenerator(
      generators: [gomaoLatexGenerator],
      inlineSyntaxList: [GomaoLatexSyntax()],
    ).buildWidgets(data, config: config);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: widgets,
    );
  }
}

/// 代码块包装器：展示顶部语言标识栏与一键复制按钮（带成功勾选动画反馈）
class _GomaoCodeBlockWrapper extends StatefulWidget {
  const _GomaoCodeBlockWrapper({
    required this.code,
    required this.language,
    required this.child,
  });

  final String code;
  final String language;
  final Widget child;

  @override
  State<_GomaoCodeBlockWrapper> createState() => _GomaoCodeBlockWrapperState();
}

class _GomaoCodeBlockWrapperState extends State<_GomaoCodeBlockWrapper> {
  bool _copied = false;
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
                    fontFamily: 'monospace',
                  ),
                ),
                const Spacer(),
                CupertinoButton(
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
                        color: _copied ? tokens.success : tokens.textSecondary,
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
              ],
            ),
          ),
          widget.child,
        ],
      ),
    );
  }
}
