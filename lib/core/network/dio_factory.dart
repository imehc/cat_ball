import 'dart:convert';
import 'dart:io';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';

/// 统一的 `Dio` HTTP 客户端构造工厂
///
/// 针对大模型流式响应（SSE / NDJSON）配置了合理的连接、空闲与读取超时时间，
/// 避免默认 3 秒 `idleTimeout` 在多步工具调用或长流式生成期间提前断开连接，
/// 并在读取错误流（当 `ResponseType.stream` 接口返回 4xx/5xx 时）提供响应体文本解包工具。
class DioFactory {
  DioFactory._();

  /// 创建面向大模型接口的默认 [Dio] 实例
  static Dio create({
    Duration connectTimeout = const Duration(seconds: 30),
    Duration sendTimeout = const Duration(minutes: 2),
    // 推理模型在首字输出或工具衔接期间可能停顿较长，接收超时放宽至 10 分钟
    Duration receiveTimeout = const Duration(minutes: 10),
  }) {
    final dio = Dio(
      BaseOptions(
        connectTimeout: connectTimeout,
        sendTimeout: sendTimeout,
        receiveTimeout: receiveTimeout,
        responseType: ResponseType.json,
        validateStatus: (status) =>
            status != null && status >= 200 && status < 300,
      ),
    );
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.connectionTimeout = connectTimeout;
        // Dio 默认仅 3 秒 idleTimeout，极易在长对话/代理环境下触发半关闭断流；放宽至 60 秒
        client.idleTimeout = const Duration(seconds: 60);
        return client;
      },
    );
    return dio;
  }

  /// 当以 `ResponseType.stream` 请求发生 HTTP 错误时，将错误响应流读成字符串以便解析报错详情
  static Future<DioException> unwrapStreamError(DioException error) async {
    final data = error.response?.data;
    if (data is! ResponseBody) return error;

    try {
      final chunks = <int>[];
      await for (final chunk in data.stream) {
        chunks.addAll(chunk);
        // 限制最大错误体读取量为 64KB，避免异常大响应拖垮内存
        if (chunks.length > 64 * 1024) break;
      }
      final bodyText = utf8.decode(chunks, allowMalformed: true);
      AppLogger.warning(
        '流式接口返回异常 HTTP ${error.response?.statusCode}: $bodyText',
      );
      return DioException(
        requestOptions: error.requestOptions,
        response: Response<dynamic>(
          requestOptions: error.requestOptions,
          statusCode: error.response?.statusCode,
          statusMessage: error.response?.statusMessage,
          headers: error.response?.headers,
          data: bodyText,
        ),
        type: error.type,
        error: error.error,
        stackTrace: error.stackTrace,
        message: error.message,
      );
    } catch (_) {
      return error;
    }
  }
}
