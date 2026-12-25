/// 文本、Token 估算与人类可读格式化工具
class TextUtils {
  TextUtils._();

  /// 轻量级多语言 Token 估算（无需加载重型 BPE 词表）
  ///
  /// 经验估算规则：
  /// - CJK 汉字/日韩文字符约占 1.5~2 字符/Token（保守按 0.7 Token/字计）；
  /// - ASCII 英文/代码字符约 4 字符/Token（0.25 Token/字符）；
  /// 仅用于上下文裁剪预估与发送前参考，精确统计优先使用接口返回的 usage 字段。
  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    var estimated = 0.0;
    for (final rune in text.runes) {
      if (_isCjkRune(rune)) {
        estimated += 0.7;
      } else {
        estimated += 0.25;
      }
    }
    return estimated.ceil();
  }

  /// 判断 Unicode 码点是否落入常见中日韩表意文字区间
  static bool _isCjkRune(int rune) {
    return (rune >= 0x4E00 && rune <= 0x9FFF) ||
        (rune >= 0x3400 && rune <= 0x4DBF) ||
        (rune >= 0x3040 && rune <= 0x30FF) ||
        (rune >= 0xAC00 && rune <= 0xD7AF);
  }

  /// 将字节数格式化为人类可读大小（如 `1.4 MB`、`320 KB`）
  static String formatFileSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  /// 将 Token 数量格式化为紧凑易读形式（如 `850`、`1.2k`、`128k`、`1.5m`）
  static String formatCompactTokens(int tokens) {
    if (tokens >= 1000000) {
      final m = tokens / 1000000;
      return m >= 100 || m == m.roundToDouble()
          ? '${m.round()}m'
          : '${m.toStringAsFixed(1)}m';
    }
    if (tokens >= 1000) {
      final k = tokens / 1000;
      return k >= 100 || k == k.roundToDouble()
          ? '${k.round()}k'
          : '${k.toStringAsFixed(1)}k';
    }
    return '$tokens';
  }

  /// 计算并格式化输出吞吐速率（如 `48.2 tok/s`、`142 tok/s`）；数据不足时返回 `null`
  static String? formatTokensPerSecond({
    required int outputTokens,
    required int durationMs,
  }) {
    if (outputTokens <= 0 || durationMs <= 0) return null;
    final tps = outputTokens / (durationMs / 1000.0);
    if (!tps.isFinite || tps <= 0) return null;
    return tps >= 100
        ? '${tps.round()} tok/s'
        : '${tps.toStringAsFixed(1)} tok/s';
  }

  /// 将毫秒时长格式化为简洁文本（如 `850ms`、`4.2s`、`1m 12s`）
  static String formatDurationMs(int milliseconds) {
    if (milliseconds < 1000) return '${milliseconds}ms';
    final seconds = milliseconds / 1000;
    if (seconds < 60) {
      return '${seconds.toStringAsFixed(1)}s';
    }
    final mins = milliseconds ~/ 60000;
    final remSec = (milliseconds % 60000) ~/ 1000;
    return '${mins}m ${remSec}s';
  }

  /// 将过长文本按字符数安全截断并追加省略号，同时避免截断代理对（Emoji 等）
  static String truncate(String text, int maxChars) {
    final trimmed = text.trim();
    final runes = trimmed.runes.toList();
    if (runes.length <= maxChars) return trimmed;
    return '${String.fromCharCodes(runes.take(maxChars))}…';
  }
}
