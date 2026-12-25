import 'dart:convert';

import 'package:cat_ball/core/network/dio_factory.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/network/sse_transformer.dart';
import 'package:cat_ball/protocols/adapters/openai_chat_adapter.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:dio/dio.dart';

/// OpenAI 新一代 Responses API（`/responses`）协议适配器
///
/// 适配 OpenAI 推理模型、原生内置 Web Search（`web_search_preview`）与结构化事件流：
/// - `response.reasoning_summary_text.delta` -> [ThinkingDeltaEvent]
/// - `response.output_text.delta` -> [ContentDeltaEvent]
/// - `response.output_text.annotation.added` -> [CitationEvent]
/// - `response.function_call_arguments.delta` -> [ToolCallDeltaEvent]
/// - `response.completed` -> [UsageEvent] + [DoneEvent]
class OpenAiResponsesAdapter extends LlmProtocolAdapter {
  OpenAiResponsesAdapter({Dio? dio})
    : _dio = dio ?? DioFactory.create(),
      _chatHelper = OpenAiChatAdapter(dio: dio);

  final Dio _dio;
  final OpenAiChatAdapter _chatHelper;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.openaiResponses;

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

  /// 构建 OpenAI Responses API 请求体
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final inputItems = <Map<String, dynamic>>[];

    for (final msg in request.messages) {
      if (msg.role == 'tool' && msg.toolCallId != null) {
        inputItems.add({
          'type': 'function_call_output',
          'call_id': msg.toolCallId,
          'output': msg.text,
        });
        continue;
      }

      final parts = <Map<String, dynamic>>[];
      for (final att in msg.attachments) {
        if (att.isImage && att.bytes != null) {
          final b64 = base64Encode(att.bytes!);
          parts.add({
            'type': 'input_image',
            'image_url': 'data:${att.mimeType};base64,$b64',
          });
        } else if (att.isPdf && att.bytes != null) {
          final b64 = base64Encode(att.bytes!);
          parts.add({
            'type': 'input_file',
            'filename': att.fileName,
            'file_data': 'data:application/pdf;base64,$b64',
          });
        } else if (att.extractedText != null &&
            att.extractedText!.trim().isNotEmpty) {
          parts.add({
            'type': 'input_text',
            'text':
                '--- 附件：${att.fileName} ---\n${att.extractedText!.trim()}\n--- 附件结束 ---',
          });
        }
      }

      if (msg.text.isNotEmpty) {
        parts.add({
          'type': msg.role == 'assistant' ? 'output_text' : 'input_text',
          'text': msg.text,
        });
      }

      if (parts.isNotEmpty) {
        inputItems.add({'role': msg.role, 'content': parts});
      }

      if (msg.role == 'assistant' && msg.toolCalls.isNotEmpty) {
        for (final tc in msg.toolCalls) {
          inputItems.add({
            'type': 'function_call',
            'call_id': tc.id,
            'name': tc.name,
            'arguments': tc.argumentsJson.isEmpty ? '{}' : tc.argumentsJson,
          });
        }
      }
    }

    final tools = <Map<String, dynamic>>[
      if (request.enableWebSearch) {'type': 'web_search_preview'},
      for (final t in request.tools)
        {
          'type': 'function',
          'name': t.name,
          'description': t.description,
          'parameters': t.parametersSchema,
        },
    ];

    final systemPrompt = request.systemPrompt?.trim();
    return {
      'model': request.modelId,
      'input': inputItems,
      'stream': true,
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        'instructions': systemPrompt,
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.topP != null) 'top_p': request.topP,
      if (request.maxOutputTokens != null)
        'max_output_tokens': request.maxOutputTokens,
      if (request.thinkingEffort != ThinkingEffort.off)
        'reasoning': {
          'effort': request.thinkingEffort.storageValue,
          'summary': 'auto',
        },
      if (tools.isNotEmpty) ...{
        'tools': tools,
        if (request.toolChoice != null) 'tool_choice': request.toolChoice,
      },
      ...request.extraBody,
    };
  }

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) async* {
    String? finishReason;
    // 记录流式工具调用 item_id -> (index, callId, name) 映射
    final toolCallMap = <String, ({int index, String callId, String name})>{};
    var nextToolIndex = 0;

    try {
      final response = await _dio.post<ResponseBody>(
        '${config.normalizedBaseUrl}/responses',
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
          message: 'OpenAI Responses 接口返回空响应流',
        );
      }

      await for (final sse in body.stream.transform(const SseTransformer())) {
        final payload = sse.data.trim();
        if (payload.isEmpty || payload == '[DONE]') continue;

        final dynamic decoded;
        try {
          decoded = jsonDecode(payload);
        } catch (_) {
          continue;
        }
        if (decoded is! Map<String, dynamic>) continue;

        final eventType = sse.event ?? decoded['type'] as String? ?? '';
        switch (eventType) {
          case 'response.reasoning_summary_text.delta':
          case 'response.reasoning_text.delta':
            final delta = decoded['delta'] as String?;
            if (delta != null && delta.isNotEmpty) {
              yield ThinkingDeltaEvent(delta);
            }
          case 'response.output_text.delta':
            final delta = decoded['delta'] as String?;
            if (delta != null && delta.isNotEmpty) {
              yield ContentDeltaEvent(delta);
            }
          case 'response.output_text.annotation.added':
            final ann = decoded['annotation'];
            if (ann is Map<String, dynamic> && ann['url'] is String) {
              yield CitationEvent(
                title: ann['title'] as String? ?? ann['url'] as String,
                url: ann['url'] as String,
              );
            }
          case 'response.output_item.added':
            final item = decoded['item'];
            if (item is Map<String, dynamic> &&
                item['type'] == 'function_call') {
              final itemId = item['id'] as String? ?? '';
              final callId = item['call_id'] as String? ?? itemId;
              final name = item['name'] as String? ?? '';
              final idx = nextToolIndex++;
              toolCallMap[itemId] = (index: idx, callId: callId, name: name);
              yield ToolCallDeltaEvent(index: idx, id: callId, name: name);
            }
          case 'response.function_call_arguments.delta':
            final itemId = decoded['item_id'] as String? ?? '';
            final delta = decoded['delta'] as String? ?? '';
            final mapped = toolCallMap[itemId];
            yield ToolCallDeltaEvent(
              index: mapped?.index ?? 0,
              id: mapped?.callId,
              name: mapped?.name,
              argumentsDelta: delta,
            );
          case 'response.completed':
            final resp = decoded['response'];
            if (resp is Map<String, dynamic>) {
              finishReason = resp['status'] as String?;
              final usage = resp['usage'];
              if (usage is Map<String, dynamic>) {
                final outDetails = usage['output_tokens_details'];
                yield UsageEvent(
                  promptTokens: usage['input_tokens'] as int?,
                  completionTokens: usage['output_tokens'] as int?,
                  reasoningTokens: outDetails is Map
                      ? outDetails['reasoning_tokens'] as int?
                      : null,
                );
              }
            }
          case 'error' || 'response.failed':
            final err =
                decoded['error'] ??
                (decoded['response'] is Map
                    ? (decoded['response'] as Map)['error']
                    : null);
            final msg = err is Map
                ? (err['message']?.toString() ?? err.toString())
                : (decoded['message']?.toString() ?? 'OpenAI Responses 请求失败');
            throw LlmException(kind: LlmErrorKind.serverError, message: msg);
          default:
            break;
        }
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
  }) {
    // Responses API 复用相同的 OpenAI `/models` 模型列表端点
    return _chatHelper.listModels(config: config, cancelToken: cancelToken);
  }
}
