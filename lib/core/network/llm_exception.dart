import 'dart:convert';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:dio/dio.dart';

/// 大模型请求结构化错误分类
enum LlmErrorKind {
  /// API Key 无效或权限不足（HTTP 401 / 403）
  unauthorized,

  /// 触发频率限制或额度耗尽（HTTP 429 / 402）
  rateLimited,

  /// 请求参数或模型名不合法（HTTP 400 / 422）
  badRequest,

  /// 接口路径或模型不存在（HTTP 404）
  notFound,

  /// 服务端内部故障或过载（HTTP 5xx）
  serverError,

  /// 网络连接超时、断网或 DNS/TLS 异常
  network,

  /// 用户主动取消流式生成
  cancelled,

  /// 响应数据格式不符合协议预期
  invalidResponse,

  /// 当前协议或模型不支持该特性
  unsupported,

  /// 其他未知错误
  unknown,
}

/// 统一的多协议大模型异常封装
///
/// 将 `DioException`、各厂商（OpenAI / Anthropic / Gemini / Ollama）的异构错误响应
/// 归约为统一的可读错误模型，便于 UI 层精准提示与重试策略判断。
class LlmException implements Exception {
  const LlmException({
    required this.kind,
    required this.message,
    this.statusCode,
    this.rawDetail,
    this.cause,
  });

  /// 错误类型
  final LlmErrorKind kind;

  /// 面向用户的可读错误描述
  final String message;

  /// HTTP 状态码（如有）
  final int? statusCode;

  /// 服务端返回的原始错误详情（用于排查）
  final String? rawDetail;

  /// 底层原始异常对象
  final Object? cause;

  /// 是否属于用户主动取消（取消通常不当作错误气泡展示）
  bool get isCancelled => kind == LlmErrorKind.cancelled;

  /// 从 [DioException] 转换为结构化的 [LlmException]
  factory LlmException.fromDio(DioException error) {
    if (error.type == DioExceptionType.cancel) {
      return LlmException(
        kind: LlmErrorKind.cancelled,
        message: '已取消生成',
        cause: error,
      );
    }

    final rawUri = error.requestOptions.uri;
    final reqUri = rawUri.hasQuery ? rawUri.replace(query: '') : rawUri;
    final diagSummary =
        '[${error.type.name}] ${error.requestOptions.method} $reqUri'
        '${error.response?.statusCode != null ? ' (HTTP ${error.response!.statusCode})' : ''}'
        '${error.error != null ? ' · ${error.error}' : (error.message != null ? ' · ${error.message}' : '')}';
    AppLogger.warning('[LLM HTTP] $diagSummary');

    if (error.type == DioExceptionType.connectionTimeout) {
      return LlmException(
        kind: LlmErrorKind.network,
        message: '连接服务端超时，请检查网络、服务地址与代理设置',
        rawDetail: diagSummary,
        cause: error,
      );
    }

    if (error.type == DioExceptionType.sendTimeout) {
      return LlmException(
        kind: LlmErrorKind.network,
        message: '请求发送超时（可能是附件较大或网络波动），请重试',
        rawDetail: diagSummary,
        cause: error,
      );
    }

    if (error.type == DioExceptionType.receiveTimeout) {
      return LlmException(
        kind: LlmErrorKind.network,
        message: '等待模型流式响应超时，服务端长时间未返回新数据，请重试',
        rawDetail: diagSummary,
        cause: error,
      );
    }

    if (error.type == DioExceptionType.connectionError ||
        (error.type == DioExceptionType.unknown &&
            error.response == null &&
            error.error != null)) {
      final detail = error.error?.toString() ?? error.message ?? '';
      final isStreamDrop =
          detail.contains('Connection closed') ||
          detail.contains('Connection reset') ||
          detail.contains('broken pipe');
      return LlmException(
        kind: LlmErrorKind.network,
        message: isStreamDrop
            ? '服务端提前断开了流式连接，请重试（若频繁出现可能是代理/网关超时限制）'
            : '网络连接失败，请检查网络、服务地址与代理设置',
        rawDetail: diagSummary,
        cause: error,
      );
    }

    final statusCode = error.response?.statusCode;
    final extracted = _extractErrorMessage(error.response?.data);

    final kind = switch (statusCode) {
      401 || 403 => LlmErrorKind.unauthorized,
      402 || 429 => LlmErrorKind.rateLimited,
      400 || 422 => LlmErrorKind.badRequest,
      404 => LlmErrorKind.notFound,
      final code? when code >= 500 => LlmErrorKind.serverError,
      _ => LlmErrorKind.unknown,
    };

    final fallbackMsg = switch (kind) {
      LlmErrorKind.unauthorized => '鉴权失败，请检查 API Key 是否正确或具备权限',
      LlmErrorKind.rateLimited => '请求过于频繁或账户额度不足，请稍后重试',
      LlmErrorKind.badRequest => '请求参数有误，请检查模型 ID 或参数配置',
      LlmErrorKind.notFound => '未找到接口路径或指定模型，请检查 Base URL 与模型 ID',
      LlmErrorKind.serverError => '模型服务端异常（HTTP $statusCode），请稍后重试',
      _ => error.message ?? '请求失败',
    };

    return LlmException(
      kind: kind,
      message: extracted != null && extracted.isNotEmpty
          ? extracted
          : fallbackMsg,
      statusCode: statusCode,
      rawDetail: extracted ?? error.message,
      cause: error,
    );
  }

  /// 尝试从 OpenAI / Anthropic / Gemini / Ollama 的错误体中提取可读信息
  static String? _extractErrorMessage(dynamic data) {
    if (data == null) return null;

    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      try {
        final parsed = jsonDecode(trimmed);
        return _extractErrorMessage(parsed) ?? trimmed;
      } catch (_) {
        return trimmed;
      }
    }

    if (data is Map) {
      // OpenAI / Anthropic / Gemini 常见格式：{"error": {"message": "..."}} 或 {"error": "..."}
      final err = data['error'];
      if (err is Map && err['message'] is String) {
        return err['message'] as String;
      }
      if (err is String && err.isNotEmpty) {
        return err;
      }
      if (data['message'] is String && (data['message'] as String).isNotEmpty) {
        return data['message'] as String;
      }
      if (data['detail'] is String && (data['detail'] as String).isNotEmpty) {
        return data['detail'] as String;
      }
    }

    if (data is List && data.isNotEmpty) {
      return _extractErrorMessage(data.first);
    }

    return null;
  }

  @override
  String toString() =>
      'LlmException(kind: $kind, statusCode: $statusCode, message: $message)';
}
