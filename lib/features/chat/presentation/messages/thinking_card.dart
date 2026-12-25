import 'dart:async';

import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/chat/presentation/markdown/gomao_markdown.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cupertino_ui/cupertino_ui.dart';

/// 深度思考 / 思维链（Thinking / Reasoning）可折叠展示卡片
///
/// 交互细节：
/// - 正在思考时默认展开，头部展示脉冲转圈指示器与实时跳动的耗时秒表；
/// - 当正文开始流式输出且用户开启“思考完成后自动折叠”时，平滑自动收起（若用户手动点击过则尊重用户操作）；
/// - 展开状态下内部采用柔和次级排版渲染 Markdown 思维链，左侧配细强调竖线区分于最终回答。
class ThinkingCard extends StatefulWidget {
  const ThinkingCard({
    super.key,
    required this.thinkingText,
    required this.isThinkingActive,
    required this.autoCollapse,
    this.durationMs,
    this.thinkingStartedAt,
  });

  /// 思考过程文本
  final String thinkingText;

  /// 当前是否仍在流式思考阶段（正文尚未开始输出）
  final bool isThinkingActive;

  /// 思考完成后是否自动折叠
  final bool autoCollapse;

  /// 已知的思考耗时（毫秒）
  final int? durationMs;

  /// 思考开始时间（用于流式思考期间实时刷新秒表）
  final DateTime? thinkingStartedAt;

  @override
  State<ThinkingCard> createState() => _ThinkingCardState();
}

class _ThinkingCardState extends State<ThinkingCard> {
  late bool _expanded;
  bool _userToggled = false;
  Timer? _elapsedTimer;
  int _liveElapsedMs = 0;

  @override
  void initState() {
    super.initState();
    _expanded = widget.isThinkingActive;
    _syncTimer();
  }

  @override
  void didUpdateWidget(covariant ThinkingCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 当状态由“正在思考”切换为“思考完成”且用户未手动干预时，按设置自动折叠
    if (oldWidget.isThinkingActive &&
        !widget.isThinkingActive &&
        widget.autoCollapse &&
        !_userToggled) {
      _expanded = false;
    }
    if (oldWidget.isThinkingActive != widget.isThinkingActive) {
      _syncTimer();
    }
  }

  void _syncTimer() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    if (widget.isThinkingActive && widget.thinkingStartedAt != null) {
      _liveElapsedMs = DateTime.now()
          .difference(widget.thinkingStartedAt!)
          .inMilliseconds;
      _elapsedTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
        if (!mounted || widget.thinkingStartedAt == null) return;
        setState(() {
          _liveElapsedMs = DateTime.now()
              .difference(widget.thinkingStartedAt!)
              .inMilliseconds;
        });
      });
    }
  }

  @override
  void dispose() {
    _elapsedTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.thinkingText.trim().isEmpty) return const SizedBox.shrink();

    final tokens = context.tokens;
    final l10n = context.l10n;
    final displayMs = widget.isThinkingActive
        ? (_liveElapsedMs > 0 ? _liveElapsedMs : (widget.durationMs ?? 0))
        : (widget.durationMs ?? _liveElapsedMs);
    final formattedDuration = TextUtils.formatDurationMs(displayMs);

    final headerLabel = widget.isThinkingActive
        ? l10n.thinkingInProgress(formattedDuration)
        : displayMs > 0
        ? l10n.thinkingCompleted(formattedDuration)
        : l10n.thinkingLabel;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: tokens.thinkingBackground,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              setState(() {
                _userToggled = true;
                _expanded = !_expanded;
              });
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              child: Row(
                children: [
                  if (widget.isThinkingActive)
                    const CupertinoActivityIndicator(radius: 7)
                  else
                    Icon(
                      CupertinoIcons.lightbulb,
                      size: 14,
                      color: tokens.accent,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      headerLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.isThinkingActive
                            ? tokens.accent
                            : tokens.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    _expanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 13,
                    color: tokens.textTertiary,
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: Container(
                padding: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(
                  border: Border(
                    left: BorderSide(
                      color: widget.isThinkingActive
                          ? tokens.accent.withValues(alpha: 0.65)
                          : tokens.thinkingBorder,
                      width: 2.0,
                    ),
                  ),
                ),
                child: GomaoMarkdownBody(
                  data: widget.thinkingText,
                  compact: true,
                  textStyle: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 13.2,
                    height: 1.55,
                  ),
                ),
              ),
            ),
            crossFadeState: _expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 180),
          ),
        ],
      ),
    );
  }
}
