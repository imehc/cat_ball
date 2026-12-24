import 'dart:convert';

import 'package:cat_ball/core/network/dio_factory.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/network/sse_transformer.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/parsers/think_tag_parser.dart';
import 'package:dio/dio.dart';

/// OpenAI Chat Completions 兼容协议适配器
///
/// 覆盖 OpenAI 官方接口以及 DeepSeek、Moonshot (Kimi)、通义千问 (Qwen)、OpenRouter、
/// 硅基流动、vLLM、One-API 等兼容服务商：
/// - 同时解析 `delta.reasoning_content` / `delta.reasoning` 思维链字段，以及正文中的 `<think>` 标签；
/// - 支持图片多模态（`image_url` data URI）与文档纯文本降级拼接；
/// - 支持 Function Calling 工具定义与流式 `tool_calls` 增量事件；
/// - 支持 `GET /models` 自动拉取远端可用模型列表。
class OpenAiChatAdapter extends LlmProtocolAdapter {
  OpenAiChatAdapter({Dio? dio}) : _dio = dio ?? DioFactory.create();

  final Dio _dio;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.openaiChat;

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

  String _endpoint(LlmProviderConfig config, String path) {
    final base = config.normalizedBaseUrl;
    return '$base$path';
  }

  /// 构建 OpenAI Chat Completions 请求体（供单元测试与实际请求共用）
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final messages = <Map<String, dynamic>>[];
    final systemPrompt = request.systemPrompt?.trim();
    if (systemPrompt != null && systemPrompt.isNotEmpty) {
      messages.add({'role': 'system', 'content': systemPrompt});
    }

    for (final msg in request.messages) {
      messages.add(_encodeMessage(msg));
    }

    final body = <String, dynamic>{
      'model': request.modelId,
      'messages': messages,
      'stream': true,
      'stream_options': {'include_usage': true},
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.topP != null) 'top_p': request.topP,
      if (request.maxOutputTokens != null)
        'max_tokens': request.maxOutputTokens,
      if (request.thinkingEffort != ThinkingEffort.off)
        'reasoning_effort': request.thinkingEffort.storageValue,
      if (request.enableWebSearch) 'web_search_options': <String, dynamic>{},
      if (request.tools.isNotEmpty) ...{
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
        if (request.toolChoice != null) 'tool_choice': request.toolChoice,
      },
      ...request.extraBody,
    };
    return body;
  }

  Map<String, dynamic> _encodeMessage(LlmMessageInput msg) {
    if (msg.role == 'tool') {
      return {
        'role': 'tool',
        if (msg.toolCallId != null) 'tool_call_id': msg.toolCallId,
        'content': msg.text,
      };
    }

    if (msg.role == 'assistant' && msg.toolCalls.isNotEmpty) {
      return {
        'role': 'assistant',
        'content': msg.text.isEmpty ? '' : msg.text,
        if (msg.thinkingText != null && msg.thinkingText!.isNotEmpty)
          'reasoning_content': msg.thinkingText,
        'tool_calls': msg.toolCalls
            .map(
              (tc) => {
                'id': tc.id,
                'type': 'function',
                'function': {'name': tc.name, 'arguments': tc.argumentsJson},
              },
            )
            .toList(),
      };
    }

    final hasImage = msg.attachments.any((a) => a.isImage && a.bytes != null);
    final docTexts = <String>[];
    for (final att in msg.attachments) {
      if (!att.isImage &&
          att.extractedText != null &&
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

    // 无图片时使用最简字符串 content，最大限度兼容不支持数组格式的第三方兼容接口
    if (!hasImage) {
      return {'role': msg.role, 'content': combinedText};
    }

    final parts = <Map<String, dynamic>>[];
    if (combinedText.isNotEmpty) {
      parts.add({'type': 'text', 'text': combinedText});
    }
    for (final att in msg.attachments) {
      if (att.isImage && att.bytes != null) {
        final b64 = base64Encode(att.bytes!);
        parts.add({
          'type': 'image_url',
          'image_url': {'url': 'data:${att.mimeType};base64,$b64'},
        });
      }
    }
    return {'role': msg.role, 'content': parts};
  }

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) async* {
    final thinkParser = ThinkTagParser();
    final seenCitationUrls = <String>{};
    String? finishReason;

    try {
      final response = await _dio.post<ResponseBody>(
        _endpoint(config, '/chat/completions'),
        data: buildRequestBody(request),
        options: Options(
          headers: {
            'Accept': 'text/event-stream',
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
          message: '模型服务端返回空响应流',
        );
      }

      await for (final sse in body.stream.transform(const SseTransformer())) {
        final payload = sse.data.trim();
        if (payload.isEmpty) continue;
        if (payload == '[DONE]') {
          break;
        }

        final dynamic decoded;
        try {
          decoded = jsonDecode(payload);
        } catch (_) {
          continue;
        }
        if (decoded is! Map<String, dynamic>) continue;

        // 兼容流中直接返回 error 对象的情况
        if (decoded['error'] != null) {
          final errObj = decoded['error'];
          final errMsg = errObj is Map
              ? (errObj['message']?.toString() ?? errObj.toString())
              : errObj.toString();
          throw LlmException(kind: LlmErrorKind.serverError, message: errMsg);
        }

        // 解析 Token 用量统计
        final usage = decoded['usage'];
        if (usage is Map<String, dynamic>) {
          final completionDetails = usage['completion_tokens_details'];
          final reasoningTokens = completionDetails is Map
              ? completionDetails['reasoning_tokens'] as int?
              : null;
          yield UsageEvent(
            promptTokens: usage['prompt_tokens'] as int?,
            completionTokens: usage['completion_tokens'] as int?,
            reasoningTokens: reasoningTokens,
          );
        }

        // 解析顶级 citations（兼容 Perplexity / OpenRouter 等模型原生联网返回）
        final topCitations = decoded['citations'];
        if (topCitations is List) {
          for (final item in topCitations) {
            if (item is String &&
                item.trim().isNotEmpty &&
                seenCitationUrls.add(item.trim())) {
              yield CitationEvent(title: item.trim(), url: item.trim());
            } else if (item is Map<String, dynamic> && item['url'] is String) {
              final url = (item['url'] as String).trim();
              if (url.isNotEmpty && seenCitationUrls.add(url)) {
                yield CitationEvent(
                  title: (item['title'] as String?)?.trim().isNotEmpty == true
                      ? (item['title'] as String).trim()
                      : url,
                  url: url,
                );
              }
            }
          }
        }

        final choices = decoded['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final first = choices.first;
        if (first is! Map<String, dynamic>) continue;

        final reason = first['finish_reason'] as String?;
        if (reason != null && reason.isNotEmpty) {
          finishReason = reason;
        }

        final delta = first['delta'];
        if (delta is! Map<String, dynamic>) continue;

        // 解析 OpenAI Chat Completions 原生联网引用注释（annotations[].url_citation）
        final annotations = delta['annotations'];
        if (annotations is List) {
          for (final ann in annotations) {
            if (ann is! Map<String, dynamic>) continue;
            final urlCit = ann['url_citation'];
            if (urlCit is Map<String, dynamic> && urlCit['url'] is String) {
              final url = (urlCit['url'] as String).trim();
              if (url.isNotEmpty && seenCitationUrls.add(url)) {
                yield CitationEvent(
                  title:
                      (urlCit['title'] as String?)?.trim().isNotEmpty == true
                      ? (urlCit['title'] as String).trim()
                      : url,
                  url: url,
                );
              }
            }
          }
        }

        // 1. 优先解析 DeepSeek / OpenRouter / 硅基流动等独立思考字段
        final reasoningChunk =
            (delta['reasoning_content'] ?? delta['reasoning']) as String?;
        if (reasoningChunk != null && reasoningChunk.isNotEmpty) {
          yield ThinkingDeltaEvent(reasoningChunk);
        }

        // 2. 解析正文内容并通过 <think> 状态机拆分内嵌思维链
        final content = delta['content'];
        if (content is String && content.isNotEmpty) {
          for (final event in thinkParser.addChunk(content)) {
            yield event;
          }
        } else if (content is List) {
          for (final item in content) {
            if (item is Map && item['text'] is String) {
              final text = item['text'] as String;
              if (text.isNotEmpty) {
                for (final event in thinkParser.addChunk(text)) {
                  yield event;
                }
              }
            }
          }
        }

        // 3. 解析流式工具调用增量
        final toolCalls = delta['tool_calls'];
        if (toolCalls is List) {
          for (final tc in toolCalls) {
            if (tc is! Map<String, dynamic>) continue;
            final fn = tc['function'] as Map<String, dynamic>?;
            yield ToolCallDeltaEvent(
              index: tc['index'] as int? ?? 0,
              id: tc['id'] as String?,
              name: fn?['name'] as String?,
              argumentsDelta: fn?['arguments'] as String? ?? '',
            );
          }
        }
      }

      // 冲刷 <think> 解析器残留缓冲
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
        _endpoint(config, '/models'),
        options: Options(
          headers: _buildHeaders(config),
          receiveTimeout: const Duration(seconds: 25),
        ),
        cancelToken: cancelToken,
      );
      final data = response.data;
      final List<dynamic> rawList;
      if (data is Map<String, dynamic> && data['data'] is List) {
        rawList = data['data'] as List<dynamic>;
      } else if (data is List) {
        rawList = data;
      } else {
        throw const LlmException(
          kind: LlmErrorKind.invalidResponse,
          message: '无法解析服务商返回的模型列表格式',
        );
      }

      final models = <RemoteModelInfo>[];
      for (final item in rawList) {
        if (item is Map<String, dynamic> && item['id'] is String) {
          final id = (item['id'] as String).trim();
          if (id.isEmpty) continue;
          final contextLen = item['context_length'] as int?;
          final name = item['name'] as String?;
          models.add(
            inferModelCapabilities(
              id,
              displayName: name,
              contextWindow: contextLen,
            ),
          );
        }
      }
      models.sort((a, b) => a.modelId.compareTo(b.modelId));
      return models;
    } on DioException catch (error) {
      throw LlmException.fromDio(error);
    }
  }
}
