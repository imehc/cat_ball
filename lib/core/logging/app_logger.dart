import 'package:flutter/foundation.dart';
import 'package:logger/logger.dart';

/// 全局统一日志工具
///
/// 在调试模式下输出详细追踪日志，在发布模式下仅保留 warning 及以上级别，
/// 并提供敏感信息（如 API Key、Bearer Token）自动脱敏能力，防止密钥泄露到控制台或日志文件。
class AppLogger {
  AppLogger._();

  static final Logger _logger = Logger(
    level: kDebugMode ? Level.debug : Level.warning,
    printer: PrettyPrinter(
      methodCount: 0,
      errorMethodCount: 6,
      lineLength: 100,
      colors: true,
      printEmojis: false,
      dateTimeFormat: DateTimeFormat.onlyTimeAndSinceStart,
    ),
  );

  /// 匹配常见 API Key 前缀或 Bearer 凭据的正则，用于日志脱敏
  static final RegExp _secretPattern = RegExp(
    r'(sk-[A-Za-z0-9\-_]{8,}|Bearer\s+[A-Za-z0-9\-_\.]{8,}|AIza[0-9A-Za-z\-_]{16,})',
  );

  /// 对日志文本中的敏感密钥进行打码脱敏
  static String redact(String message) {
    return message.replaceAllMapped(_secretPattern, (match) {
      final raw = match.group(0)!;
      if (raw.length <= 10) return '***';
      return '${raw.substring(0, 6)}***${raw.substring(raw.length - 4)}';
    });
  }

  /// 输出调试日志
  static void debug(String message) {
    _logger.d(redact(message));
  }

  /// 输出常规信息日志
  static void info(String message) {
    _logger.i(redact(message));
  }

  /// 输出警告日志
  static void warning(String message, [Object? error, StackTrace? stackTrace]) {
    _logger.w(redact(message), error: error, stackTrace: stackTrace);
  }

  /// 输出错误日志
  static void error(String message, [Object? error, StackTrace? stackTrace]) {
    _logger.e(redact(message), error: error, stackTrace: stackTrace);
  }
}
