import 'dart:convert';

import 'package:cat_ball/core/network/dio_factory.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/network/sse_transformer.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/parsers/think_tag_parser.dart';
import 'package:dio/dio.dart';

/// Ollama 本地大模型协议适配器
///
/// 针对本地离线/局域网私有部署场景：
/// - 无需强制填写 API Key（仍支持用户自定义认证头，如反向代理保护场景）；
/// - 调用 `/api/chat` 并使用 [NdjsonTransformer] 解析按行返回的 JSON 流；
/// - 同时兼容新版 Ollama 原生 `message.thinking` 字段与开源模型内嵌 `<think>` 标签；
/// - 通过 `GET /api/tags` 自动发现本机已拉取的全部模型。
class OllamaAdapter extends LlmProtocolAdapter {
  OllamaAdapter({Dio? dio}) : _dio = dio ?? DioFactory.create();

  final Dio _dio;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.ollama;

  Map<String, String> _buildHeaders(LlmProviderConfig config) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      ...config.customHeaders,
    };
    final apiKey = config.apiKey?.trim();
    if (apiKey != null && apiKey.isNotEmpty) {
      headers['Authorization'] = 'Bearer $apiKey';
    }
    return headers;
  }

  /// 构建 Ollama `/api/chat` 请求体
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final messages = <Map<String, dynamic>>[];
    final systemPrompt = request.systemPrompt?.trim();
    if (systemPrompt != null && systemPrompt.isNotEmpty) {
      messages.add({'role': 'system', 'content': systemPrompt});
    }

    for (final msg in request.messages) {
      if (msg.role == 'tool') {
        messages.add({
          'role': 'tool',
          'content': msg.text,
          if (msg.toolName != null && msg.toolName!.isNotEmpty)
            'tool_name': msg.toolName,
        });
        continue;
      }

      final images = <String>[];
      final docTexts = <String>[];

      for (final att in msg.attachments) {
        if (att.isImage && att.bytes != null) {
          images.add(base64Encode(att.bytes!));
        } else if (att.extractedText != null &&
            att.extractedText!.trim().isNotEmpty) {
          docTexts.add(
            '--- 附件：${att.fileName} ---\n${att.extractedText!.trim()}\n--- 附件结束 ---',
          );
        }
      }

      final combinedText = [
        ...docTexts,
        if (msg.text.isNotEmpty) msg.text,
      ].join('\n\n');

      final encoded = <String, dynamic>{
        'role': msg.role,
        'content': combinedText,
        if (images.isNotEmpty) 'images': images,
      };
      if (msg.role == 'assistant' && msg.toolCalls.isNotEmpty) {
        encoded['tool_calls'] = [
          for (final tc in msg.toolCalls)
            {
              'function': {
                'name': tc.name,
                'arguments': _tryDecodeArgs(tc.argumentsJson),
              },
            },
        ];
      }
      messages.add(encoded);
    }

    final options = <String, dynamic>{
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.topP != null) 'top_p': request.topP,
      if (request.maxOutputTokens != null)
        'num_predict': request.maxOutputTokens,
    };

    return {
      'model': request.modelId,
      'messages': messages,
      'stream': true,
      if (request.thinkingEffort != ThinkingEffort.off) 'think': true,
      if (options.isNotEmpty) 'options': options,
      if (request.tools.isNotEmpty && request.toolChoice != 'none')
        'tools': request.tools
            .map(
              (t) => {
                'type': 'function',
                'function': {
                  'name': t.name,
                  'description': t.description,
                  'parameters': t.parametersSchema,
                },
              },
            )
            .toList(),
      ...request.extraBody,
    };
  }

  static Map<String, dynamic> _tryDecodeArgs(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {}
    return const {};
  }

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) async* {
    final thinkParser = ThinkTagParser();
    String? finishReason;
    var toolIndex = 0;

    try {
      final response = await _dio.post<ResponseBody>(
        '${config.normalizedBaseUrl}/api/chat',
        data: buildRequestBody(request),
        options: Options(
          headers: {
            'Cache-Control': 'no-cache',
            ..._buildHeaders(config),
          },
          responseType: ResponseType.stream,
        ),
        cancelToken: cancelToken,
      );

      final body = response.data;
      if (body == null) {
        throw const LlmException(
          kind: LlmErrorKind.invalidResponse,
          message: 'Ollama 返回空响应流',
        );
      }

      await for (final obj in body.stream.transform(
        const NdjsonTransformer(),
      )) {
        if (obj['error'] is String) {
          throw LlmException(
            kind: LlmErrorKind.serverError,
            message: obj['error'] as String,
          );
        }

        final message = obj['message'];
        if (message is Map<String, dynamic>) {
          final thinking = message['thinking'] as String?;
          if (thinking != null && thinking.isNotEmpty) {
            yield ThinkingDeltaEvent(thinking);
          }

          final content = message['content'] as String?;
          if (content != null && content.isNotEmpty) {
            for (final event in thinkParser.addChunk(content)) {
              yield event;
            }
          }

          final toolCalls = message['tool_calls'];
          if (toolCalls is List) {
            for (final tc in toolCalls) {
              if (tc is! Map<String, dynamic>) continue;
              final fn = tc['function'] as Map<String, dynamic>?;
              if (fn == null) continue;
              yield ToolCallDeltaEvent(
                index: toolIndex++,
                id: 'ollama_call_$toolIndex',
                name: fn['name'] as String?,
                argumentsDelta: jsonEncode(
                  fn['arguments'] ?? const <String, dynamic>{},
                ),
              );
            }
          }
        }

        if (obj['done'] == true) {
          finishReason = obj['done_reason'] as String? ?? 'stop';
          final promptTokens = obj['prompt_eval_count'] as int?;
          final completionTokens = obj['eval_count'] as int?;
          if (promptTokens != null || completionTokens != null) {
            yield UsageEvent(
              promptTokens: promptTokens,
              completionTokens: completionTokens,
            );
          }
          break;
        }
      }

      for (final event in thinkParser.flush()) {
        yield event;
      }
      yield DoneEvent(finishReason: finishReason);
    } on DioException catch (error) {
      final unwrapped = await DioFactory.unwrapStreamError(error);
      throw LlmException.fromDio(unwrapped);
    }
  }

  @override
  Future<List<RemoteModelInfo>> listModels({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '${config.normalizedBaseUrl}/api/tags',
        options: Options(
          headers: _buildHeaders(config),
          receiveTimeout: const Duration(seconds: 25),
        ),
        cancelToken: cancelToken,
      );
      final data = response.data;
      if (data is! Map<String, dynamic> || data['models'] is! List) {
        throw const LlmException(
          kind: LlmErrorKind.invalidResponse,
          message: '无法解析 Ollama 本地模型列表（请确认 Ollama 服务已启动）',
        );
      }

      final models = <RemoteModelInfo>[];
      for (final item in data['models'] as List<dynamic>) {
        if (item is! Map<String, dynamic>) continue;
        final name = (item['name'] as String? ?? '').trim();
        if (name.isEmpty) continue;
        models.add(inferModelCapabilities(name, displayName: name));
      }
      return models;
    } on DioException catch (error) {
      throw LlmException.fromDio(error);
    }
  }
}
