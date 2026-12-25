import 'dart:convert';

import 'package:cat_ball/core/network/dio_factory.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/network/sse_transformer.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:dio/dio.dart';

/// Anthropic Messages API（Claude 系列）原生协议适配器
///
/// 完整适配 Claude 原生能力：
/// - 鉴权头使用 `x-api-key` + `anthropic-version: 2023-06-01`；
/// - 原生 Extended Thinking：`thinking: {type: 'enabled', budget_tokens: ...}`，
///   并自动满足 Anthropic 约束（`max_tokens > budget_tokens` 且开启思考时不传 `temperature`）；
/// - 流式解析 `thinking_delta`、`signature_delta`、`text_delta`、`input_json_delta` 与用量统计；
/// - 支持图片 Base64 与原生 PDF 文档块（`type: 'document'`）。
class AnthropicAdapter extends LlmProtocolAdapter {
  AnthropicAdapter({Dio? dio}) : _dio = dio ?? DioFactory.create();

  static const String _anthropicVersion = '2023-06-01';

  final Dio _dio;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.anthropic;

  Map<String, String> _buildHeaders(LlmProviderConfig config) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'anthropic-version': _anthropicVersion,
      ...config.customHeaders,
    };
    final apiKey = config.apiKey?.trim();
    if (apiKey != null && apiKey.isNotEmpty) {
      headers['x-api-key'] = apiKey;
    }
    return headers;
  }

  String _endpoint(LlmProviderConfig config, String path) {
    final base = config.normalizedBaseUrl;
    if (base.endsWith('/v1')) {
      return '$base$path';
    }
    return '$base/v1$path';
  }

  /// 将推理档位映射为 Anthropic Extended Thinking 的 `budget_tokens`
  static int? _thinkingBudget(ThinkingEffort effort) {
    return switch (effort) {
      ThinkingEffort.off => null,
      ThinkingEffort.low => 2048,
      ThinkingEffort.medium => 8192,
      ThinkingEffort.high => 16384,
    };
  }

  /// 构建 Anthropic Messages API 请求体
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final messages = <Map<String, dynamic>>[];

    for (final msg in request.messages) {
      if (msg.role == 'system') continue;
      final encoded = _encodeMessage(msg);
      final encodedContent = encoded['content'] as List<Map<String, dynamic>>;
      if (encodedContent.isEmpty) continue;
      // Anthropic 协议严格要求 user/assistant 交替：并行工具返回的多个 tool_result 及紧随其后的 user 提示须合并至同一条 user 消息
      if (messages.isNotEmpty && messages.last['role'] == encoded['role']) {
        final prevContent =
            messages.last['content'] as List<Map<String, dynamic>>;
        prevContent.addAll(encodedContent);
      } else {
        messages.add(encoded);
      }
    }

    final budget = _thinkingBudget(request.thinkingEffort);
    // Anthropic 要求 max_tokens 必填且必须严格大于 thinking.budget_tokens
    var maxTokens = request.maxOutputTokens ?? 8192;
    if (budget != null && maxTokens <= budget) {
      maxTokens = budget + 4096;
    }

    final tools = <Map<String, dynamic>>[
      if (request.enableWebSearch)
        {'type': 'web_search_20250305', 'name': 'web_search', 'max_uses': 5},
      for (final t in request.tools)
        {
          'name': t.name,
          'description': t.description,
          'input_schema': t.parametersSchema,
        },
    ];

    final systemPrompt = request.systemPrompt?.trim();
    return {
      'model': request.modelId,
      'max_tokens': maxTokens,
      'stream': true,
      'messages': messages,
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        'system': systemPrompt,
      // 开启 Extended Thinking 时 Anthropic 协议禁止设置自定义 temperature / top_p
      if (budget == null && request.temperature != null)
        'temperature': request.temperature,
      if (budget == null && request.topP != null) 'top_p': request.topP,
      if (budget != null)
        'thinking': {'type': 'enabled', 'budget_tokens': budget},
      if (tools.isNotEmpty) ...{
        'tools': tools,
        if (request.toolChoice == 'none')
          'tool_choice': {'type': 'none'}
        else if (request.toolChoice == 'auto')
          'tool_choice': {'type': 'auto'},
      },
      ...request.extraBody,
    };
  }

  Map<String, dynamic> _encodeMessage(LlmMessageInput msg) {
    if (msg.role == 'tool') {
      return {
        'role': 'user',
        'content': <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'tool_result',
            'tool_use_id': msg.toolCallId ?? '',
            'content': msg.text,
          },
        ],
      };
    }

    final blocks = <Map<String, dynamic>>[];

    // 历史 assistant 消息携带有效 signature 时回传 thinking 块以保持推理连续性
    if (msg.role == 'assistant' &&
        msg.thinkingText != null &&
        msg.thinkingText!.isNotEmpty &&
        msg.thinkingSignature != null &&
        msg.thinkingSignature!.isNotEmpty) {
      blocks.add({
        'type': 'thinking',
        'thinking': msg.thinkingText,
        'signature': msg.thinkingSignature,
      });
    }

    for (final att in msg.attachments) {
      if (att.isImage && att.bytes != null) {
        blocks.add({
          'type': 'image',
          'source': {
            'type': 'base64',
            'media_type': att.mimeType,
            'data': base64Encode(att.bytes!),
          },
        });
      } else if (att.isPdf && att.bytes != null) {
        blocks.add({
          'type': 'document',
          'source': {
            'type': 'base64',
            'media_type': 'application/pdf',
            'data': base64Encode(att.bytes!),
          },
        });
      } else if (att.extractedText != null &&
          att.extractedText!.trim().isNotEmpty) {
        blocks.add({
          'type': 'text',
          'text':
              '--- 附件：${att.fileName} ---\n${att.extractedText!.trim()}\n--- 附件结束 ---',
        });
      }
    }

    if (msg.text.isNotEmpty) {
      blocks.add({'type': 'text', 'text': msg.text});
    }

    if (msg.role == 'assistant' && msg.toolCalls.isNotEmpty) {
      for (final tc in msg.toolCalls) {
        dynamic parsedInput = <String, dynamic>{};
        try {
          parsedInput = jsonDecode(tc.argumentsJson);
        } catch (_) {
          parsedInput = <String, dynamic>{};
        }
        blocks.add({
          'type': 'tool_use',
          'id': tc.id,
          'name': tc.name,
          'input': parsedInput,
        });
      }
    }

    return {'role': msg.role, 'content': blocks};
  }

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) async* {
    String? stopReason;
    int? promptTokens;
    int? completionTokens;
    final toolIndexMap = <int, ({String id, String name})>{};

    try {
      final response = await _dio.post<ResponseBody>(
        _endpoint(config, '/messages'),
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
          message: 'Anthropic 接口返回空响应流',
        );
      }

      await for (final sse in body.stream.transform(const SseTransformer())) {
        final payload = sse.data.trim();
        if (payload.isEmpty) continue;

        final dynamic decoded;
        try {
          decoded = jsonDecode(payload);
        } catch (_) {
          continue;
        }
        if (decoded is! Map<String, dynamic>) continue;

        final eventType = sse.event ?? decoded['type'] as String? ?? '';
        switch (eventType) {
          case 'message_start':
            final message = decoded['message'];
            if (message is Map<String, dynamic>) {
              final usage = message['usage'];
              if (usage is Map<String, dynamic>) {
                promptTokens = usage['input_tokens'] as int?;
              }
            }
          case 'content_block_start':
            final index = decoded['index'] as int? ?? 0;
            final block = decoded['content_block'];
            if (block is Map<String, dynamic> && block['type'] == 'tool_use') {
              final id = block['id'] as String? ?? '';
              final name = block['name'] as String? ?? '';
              toolIndexMap[index] = (id: id, name: name);
              yield ToolCallDeltaEvent(index: index, id: id, name: name);
            }
          case 'content_block_delta':
            final index = decoded['index'] as int? ?? 0;
            final delta = decoded['delta'];
            if (delta is! Map<String, dynamic>) continue;
            final deltaType = delta['type'] as String? ?? '';
            switch (deltaType) {
              case 'thinking_delta':
                final thinking = delta['thinking'] as String? ?? '';
                if (thinking.isNotEmpty) {
                  yield ThinkingDeltaEvent(thinking);
                }
              case 'signature_delta':
                final sig = delta['signature'] as String? ?? '';
                if (sig.isNotEmpty) {
                  yield ThinkingDeltaEvent('', signature: sig);
                }
              case 'text_delta':
                final text = delta['text'] as String? ?? '';
                if (text.isNotEmpty) {
                  yield ContentDeltaEvent(text);
                }
              case 'input_json_delta':
                final partial = delta['partial_json'] as String? ?? '';
                final mapped = toolIndexMap[index];
                yield ToolCallDeltaEvent(
                  index: index,
                  id: mapped?.id,
                  name: mapped?.name,
                  argumentsDelta: partial,
                );
              case 'citations_delta':
                final citation = delta['citation'];
                if (citation is Map<String, dynamic> &&
                    citation['url'] is String) {
                  yield CitationEvent(
                    title:
                        citation['title'] as String? ??
                        citation['url'] as String,
                    url: citation['url'] as String,
                    snippet: citation['cited_text'] as String?,
                  );
                }
              default:
                break;
            }
          case 'message_delta':
            final delta = decoded['delta'];
            if (delta is Map<String, dynamic>) {
              stopReason = delta['stop_reason'] as String? ?? stopReason;
            }
            final usage = decoded['usage'];
            if (usage is Map<String, dynamic>) {
              completionTokens =
                  usage['output_tokens'] as int? ?? completionTokens;
            }
          case 'error':
            final err = decoded['error'];
            final msg = err is Map
                ? (err['message']?.toString() ?? err.toString())
                : 'Anthropic 流式接口报错';
            throw LlmException(kind: LlmErrorKind.serverError, message: msg);
          case 'message_stop':
            break;
          default:
            break;
        }
      }

      if (promptTokens != null || completionTokens != null) {
        yield UsageEvent(
          promptTokens: promptTokens,
          completionTokens: completionTokens,
        );
      }
      yield DoneEvent(finishReason: stopReason);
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
      if (data is Map<String, dynamic> && data['data'] is List) {
        final rawList = data['data'] as List<dynamic>;
        final models = <RemoteModelInfo>[];
        for (final item in rawList) {
          if (item is Map<String, dynamic> && item['id'] is String) {
            final id = (item['id'] as String).trim();
            if (id.isEmpty) continue;
            models.add(
              inferModelCapabilities(
                id,
                displayName: item['display_name'] as String?,
                contextWindow: 200000,
              ),
            );
          }
        }
        return models;
      }
      throw const LlmException(
        kind: LlmErrorKind.invalidResponse,
        message: '无法解析 Anthropic 返回的模型列表',
      );
    } on DioException catch (error) {
      throw LlmException.fromDio(error);
    }
  }
}
