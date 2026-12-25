import 'dart:math' as math;

import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// 常见大模型品牌标识分类
enum ModelBrand {
  openai,
  claude,
  deepseek,
  gemini,
  qwen,
  kimi,
  ollama,
  generic;

  /// 根据模型 ID 或展示名智能识别所属模型品牌
  static ModelBrand detect(String? modelIdOrName) {
    final lower = (modelIdOrName ?? '').toLowerCase();
    if (lower.isEmpty) return ModelBrand.generic;

    if (lower.contains('deepseek')) return ModelBrand.deepseek;
    if (lower.contains('claude') ||
        lower.contains('anthropic') ||
        lower.contains('sonnet') ||
        lower.contains('opus') ||
        lower.contains('haiku') ||
        lower.contains('fable')) {
      return ModelBrand.claude;
    }
    if (lower.contains('gpt') ||
        lower.contains('openai') ||
        lower.contains('chatgpt') ||
        RegExp(r'(^|[/\-_])o[134]($|[\-_])').hasMatch(lower)) {
      return ModelBrand.openai;
    }
    if (lower.contains('gemini') ||
        lower.contains('gemma') ||
        lower.contains('google')) {
      return ModelBrand.gemini;
    }
    if (lower.contains('qwen') ||
        lower.contains('qwq') ||
        lower.contains('tongyi')) {
      return ModelBrand.qwen;
    }
    if (lower.contains('kimi') || lower.contains('moonshot')) {
      return ModelBrand.kimi;
    }
    if (lower.contains('ollama') || lower.contains('llama')) {
      return ModelBrand.ollama;
    }
    return ModelBrand.generic;
  }
}

/// 大模型品牌 SVG 图标组件（适配 GPT / Claude / DeepSeek / Gemini / Qwen / Kimi / Ollama 等常用厂商）
class ModelBrandIcon extends StatelessWidget {
  const ModelBrandIcon({
    super.key,
    required this.modelId,
    this.size = 15,
    this.colorOverride,
  });

  final String? modelId;
  final double size;
  final Color? colorOverride;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isDark = context.isDark;
    final brand = ModelBrand.detect(modelId);

    final Color brandColor =
        colorOverride ??
        switch (brand) {
          ModelBrand.openai =>
            isDark ? const Color(0xFFE5E7EB) : const Color(0xFF111827),
          ModelBrand.claude => const Color(0xFFD97757),
          ModelBrand.deepseek => const Color(0xFF4D6BFE),
          ModelBrand.gemini => const Color(0xFF4285F4),
          ModelBrand.qwen => const Color(0xFF6366F1),
          ModelBrand.kimi =>
            isDark ? const Color(0xFFF3F4F6) : const Color(0xFF18181B),
          ModelBrand.ollama =>
            isDark ? const Color(0xFFE5E7EB) : const Color(0xFF1F2937),
          ModelBrand.generic => tokens.accent,
        };

    final svgString = switch (brand) {
      ModelBrand.openai => _openaiSvg,
      ModelBrand.claude => _claudeSvg,
      ModelBrand.deepseek => _deepseekSvg,
      ModelBrand.gemini => _geminiSvg,
      ModelBrand.qwen => _qwenSvg,
      ModelBrand.kimi => _kimiSvg,
      ModelBrand.ollama => _ollamaSvg,
      ModelBrand.generic => _genericSvg,
    };

    return SvgPicture.string(
      svgString,
      width: size,
      height: size,
      colorFilter: brand == ModelBrand.gemini && colorOverride == null
          ? null
          : ColorFilter.mode(brandColor, BlendMode.srcIn),
    );
  }

  /// 品牌对应的柔和底色（用于消息气泡头像徽章）
  static Color badgeBackground(BuildContext context, String? modelId) {
    final tokens = context.tokens;
    final isDark = context.isDark;
    final brand = ModelBrand.detect(modelId);
    final alpha = isDark ? 0.2 : 0.12;
    return switch (brand) {
      ModelBrand.openai =>
        isDark
            ? const Color(0xFFFFFFFF).withValues(alpha: 0.12)
            : const Color(0xFF111827).withValues(alpha: 0.08),
      ModelBrand.claude => const Color(0xFFD97757).withValues(alpha: alpha),
      ModelBrand.deepseek => const Color(0xFF4D6BFE).withValues(alpha: alpha),
      ModelBrand.gemini => const Color(0xFF4285F4).withValues(alpha: alpha),
      ModelBrand.qwen => const Color(0xFF6366F1).withValues(alpha: alpha),
      ModelBrand.kimi =>
        isDark
            ? const Color(0xFFFFFFFF).withValues(alpha: 0.12)
            : const Color(0xFF18181B).withValues(alpha: 0.08),
      ModelBrand.ollama =>
        isDark
            ? const Color(0xFFFFFFFF).withValues(alpha: 0.12)
            : const Color(0xFF1F2937).withValues(alpha: 0.08),
      ModelBrand.generic => tokens.accentSoft,
    };
  }

  /// 品牌对应的光晕强调色（流式回答时的轻量呼吸光环）
  static Color accentGlowColor(BuildContext context, String? modelId) {
    final tokens = context.tokens;
    final brand = ModelBrand.detect(modelId);
    return switch (brand) {
      ModelBrand.openai =>
        context.isDark ? const Color(0xFF9CA3AF) : const Color(0xFF374151),
      ModelBrand.claude => const Color(0xFFD97757),
      ModelBrand.deepseek => const Color(0xFF4D6BFE),
      ModelBrand.gemini => const Color(0xFF4285F4),
      ModelBrand.qwen => const Color(0xFF6366F1),
      ModelBrand.kimi =>
        context.isDark ? const Color(0xFF9CA3AF) : const Color(0xFF3F3F46),
      ModelBrand.ollama =>
        context.isDark ? const Color(0xFF9CA3AF) : const Color(0xFF4B5563),
      ModelBrand.generic => tokens.accent,
    };
  }
}

/// 消息头部 AI 头像徽章（展示品牌 SVG 图标；流式输出期间带轻微呼吸光晕，不再用转圈菊花替代品牌图标）
class ModelBrandAvatar extends StatefulWidget {
  const ModelBrandAvatar({
    super.key,
    required this.modelId,
    this.size = 24,
    this.isStreaming = false,
  });

  final String? modelId;
  final double size;
  final bool isStreaming;

  @override
  State<ModelBrandAvatar> createState() => _ModelBrandAvatarState();
}

class _ModelBrandAvatarState extends State<ModelBrandAvatar>
    with SingleTickerProviderStateMixin {
  AnimationController? _pulseCtrl;

  @override
  void initState() {
    super.initState();
    _syncPulse();
  }

  @override
  void didUpdateWidget(covariant ModelBrandAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isStreaming != widget.isStreaming) {
      _syncPulse();
    }
  }

  void _syncPulse() {
    if (widget.isStreaming) {
      _pulseCtrl ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1600),
      )..repeat();
    } else {
      _pulseCtrl?.dispose();
      _pulseCtrl = null;
    }
  }

  @override
  void dispose() {
    _pulseCtrl?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bg = ModelBrandIcon.badgeBackground(context, widget.modelId);
    final glow = ModelBrandIcon.accentGlowColor(context, widget.modelId);
    final iconSize = widget.size * 0.62;

    if (!widget.isStreaming || _pulseCtrl == null) {
      return Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(7),
        ),
        alignment: Alignment.center,
        child: ModelBrandIcon(modelId: widget.modelId, size: iconSize),
      );
    }

    return AnimatedBuilder(
      animation: _pulseCtrl!,
      builder: (_, child) {
        final wave = (math.sin(_pulseCtrl!.value * 2 * math.pi) + 1) / 2;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: glow.withValues(alpha: 0.22 + wave * 0.35),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: glow.withValues(alpha: 0.12 + wave * 0.22),
                blurRadius: 4 + wave * 5,
                spreadRadius: wave * 0.8,
              ),
            ],
          ),
          alignment: Alignment.center,
          child: child,
        );
      },
      child: ModelBrandIcon(modelId: widget.modelId, size: iconSize),
    );
  }
}

// --- 精简矢量品牌 SVG 图标 ---

/// OpenAI / GPT 经典六瓣交织徽标
const String _openaiSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M22.282 9.821a5.985 5.985 0 0 0-.516-4.91 6.046 6.046 0 0 0-6.51-2.9A6.065 6.065 0 0 0 4.981 4.18a5.985 5.985 0 0 0-3.998 2.9 6.046 6.046 0 0 0 .743 7.097 5.98 5.98 0 0 0 .51 4.911 6.051 6.051 0 0 0 6.515 2.9A5.985 5.985 0 0 0 13.26 24a6.056 6.056 0 0 0 5.772-4.206 5.99 5.99 0 0 0 3.997-2.9 6.056 6.056 0 0 0-.747-7.073zM13.26 22.43a4.476 4.476 0 0 1-2.876-1.04l.141-.081 4.779-2.758a.795.795 0 0 0 .392-.681v-6.737l2.02 1.168a.071.071 0 0 1 .038.052v5.583a4.504 4.504 0 0 1-4.494 4.494zM3.6 18.304a4.47 4.47 0 0 1-.535-3.014l.142.085 4.783 2.759a.771.771 0 0 0 .78 0l5.843-3.369v2.332a.08.08 0 0 1-.033.062L9.74 19.95a4.5 4.5 0 0 1-6.14-1.646zM2.34 7.896a4.485 4.485 0 0 1 2.366-1.973V11.6a.766.766 0 0 0 .388.676l5.815 3.355-2.02 1.168a.076.076 0 0 1-.071 0l-4.83-2.786A4.504 4.504 0 0 1 2.34 7.872zm16.597 3.855l-5.833-3.387L15.119 7.2a.076.076 0 0 1 .071 0l4.83 2.791a4.494 4.494 0 0 1-.676 8.105v-5.678a.79.79 0 0 0-.407-.667zm2.01-3.023l-.141-.085-4.774-2.782a.776.776 0 0 0-.785 0L9.409 9.23V6.897a.066.066 0 0 1 .028-.061l4.83-2.787a4.5 4.5 0 0 1 6.68 4.66zm-12.64 4.135l-2.02-1.164a.08.08 0 0 1-.038-.057V6.075a4.5 4.5 0 0 1 7.375-3.453l-.142.08L8.704 5.46a.795.795 0 0 0-.393.681zm1.097-2.365l2.602-1.5 2.607 1.5v2.999l-2.597 1.5-2.607-1.5z"/>
</svg>
''';

/// Claude / Anthropic 经典放射星芒徽标
const String _claudeSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M12 2.2c.55 0 1 .45 1 1v5.15l3.64-3.64a1 1 0 1 1 1.41 1.41L14.41 9.76l4.97-1.33a1 1 0 0 1 .52 1.93L14.93 11.7h5.87a1 1 0 1 1 0 2h-5.87l4.97 1.33a1 1 0 1 1-.52 1.93l-4.97-1.33 3.64 3.64a1 1 0 1 1-1.41 1.41L13 17.04v4.76a1 1 0 1 1-2 0v-4.76l-3.64 3.64a1 1 0 1 1-1.41-1.41l3.64-3.64-4.97 1.33a1 1 0 1 1-.52-1.93l4.97-1.33H3.2a1 1 0 1 1 0-2h5.87L4.1 10.36a1 1 0 1 1 .52-1.93l4.97 1.33-3.64-3.64a1 1 0 1 1 1.41-1.41L11 8.35V3.2c0-.55.45-1 1-1z"/>
</svg>
''';

/// DeepSeek 经典鲸鱼轮廓徽标
const String _deepseekSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M21.4 8.6c-.9-.6-2.2-.3-3.1.5-.6.5-1.1 1.2-1.5 1.9-.6-1.8-2.2-3.4-4.5-4.3-2.9-1.1-6.2-.5-8.4 1.4C1.8 10 1.2 12.7 2 15.1c.9 2.7 3.6 4.7 7 5 3.6.3 6.8-1 8.6-3.4.9-1.2 1.5-2.6 1.8-4.1.7-.3 1.5-.6 2.1-1.2.8-.8.7-2.2-.1-2.8zM8.5 13.6a1.1 1.1 0 1 1 0-2.2 1.1 1.1 0 0 1 0 2.2zm5.6 3.5c-2.2.8-4.6.6-6.5-.5-.4-.2-.1-.9.4-.7 1.7.7 3.6.7 5.4.1.5-.2.9-.5 1.2-.8.3-.3.9.1.6.5-.3.5-.7 1-1.1 1.4z"/>
</svg>
''';

/// Gemini 经典四角星渐变徽标
const String _geminiSvg = '''
<svg viewBox="0 0 24 24" fill="none" xmlns="http://www.w3.org/2000/svg">
  <defs>
    <linearGradient id="gm" x1="2" y1="2" x2="22" y2="22" gradientUnits="userSpaceOnUse">
      <stop offset="0%" stop-color="#4285F4"/>
      <stop offset="50%" stop-color="#8B5CF6"/>
      <stop offset="100%" stop-color="#EC4899"/>
    </linearGradient>
  </defs>
  <path d="M12 2C12 7.523 16.477 12 22 12C16.477 12 12 16.477 12 22C12 16.477 7.523 12 2 12C7.523 12 12 7.523 12 2Z" fill="url(#gm)"/>
</svg>
''';

/// Qwen / 通义千问 几何棱镜星标
const String _qwenSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M12 2.5 20.2 7.25v9.5L12 21.5l-8.2-4.75v-9.5L12 2.5zm0 3.1L6.5 8.8v6.4l5.5 3.2 5.5-3.2V8.8L12 5.6zm0 2.6 3.2 1.85v3.7L12 15.6l-3.2-1.85v-3.7L12 8.2z"/>
</svg>
''';

/// Kimi / Moonshot 极简 K 圆标
const String _kimiSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm-3.2 5.5h2v4.3l4.1-4.3h2.6l-4.3 4.4 4.6 4.6h-2.7l-3.4-3.5-.9.9v2.6h-2v-9z"/>
</svg>
''';

/// Ollama 经典极简圆廓标
const String _ollamaSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M8.5 3.5c-1.1 0-2 .9-2 2v3.3A6.5 6.5 0 0 0 5.5 12c0 4.4 2.9 8 6.5 8s6.5-3.6 6.5-8c0-1.2-.4-2.3-1-3.2V5.5c0-1.1-.9-2-2-2s-2 .9-2 2v.7a6.6 6.6 0 0 0-3 0v-.7c0-1.1-.9-2-2-2zm1 9a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 0 1 0-2.2zm5 0a1.1 1.1 0 1 1 0 2.2 1.1 1.1 0 0 1 0-2.2z"/>
</svg>
''';

/// 通用 AI 星芒图标
const String _genericSvg = '''
<svg viewBox="0 0 24 24" fill="currentColor" xmlns="http://www.w3.org/2000/svg">
  <path d="M12 2.5c.6 4.6 4.9 8.9 9.5 9.5-4.6.6-8.9 4.9-9.5 9.5-.6-4.6-4.9-8.9-9.5-9.5 4.6-.6 8.9-4.9 9.5-9.5z"/>
</svg>
''';
