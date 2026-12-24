import 'dart:convert';

import 'package:cat_ball/core/network/dio_factory.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/network/sse_transformer.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:dio/dio.dart';

/// Google Gemini 原生 API（`v1beta`）协议适配器
///
/// 完整适配 Gemini 生态能力：
/// - 鉴权优先通过 `x-goog-api-key` 请求头传递，避免密钥暴露在 URL 查询参数日志中；
/// - 流式接口调用 `:streamGenerateContent?alt=sse`，自动拆分 `part['thought'] == true` 思考块与正文；
/// - 原生支持图片与 PDF 的 `inlineData` Base64 多模态输入；
/// - 支持 Google Search Grounding（`google_search`）并自动提取 `groundingChunks` 引用来源；
/// - 支持 `GET /v1beta/models` 自动发现可用模型。
class GeminiAdapter extends LlmProtocolAdapter {
  GeminiAdapter({Dio? dio}) : _dio = dio ?? DioFactory.create();

  final Dio _dio;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.gemini;

  Map<String, String> _buildHeaders(LlmProviderConfig config) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      ...config.customHeaders,
    };
    final apiKey = config.apiKey?.trim();
    if (apiKey != null && apiKey.isNotEmpty) {
      headers['x-goog-api-key'] = apiKey;
    }
    return headers;
  }

  String _apiRoot(LlmProviderConfig config) {
    final base = config.normalizedBaseUrl;
    if (base.endsWith('/v1beta') || base.endsWith('/v1')) {
      return base;
    }
    return '$base/v1beta';
  }

  /// 将推理档位映射为 Gemini `thinkingConfig.thinkingBudget`
  static int? _thinkingBudget(ThinkingEffort effort) {
    return switch (effort) {
      ThinkingEffort.off => null,
      ThinkingEffort.low => 2048,
      ThinkingEffort.medium => 8192,
      ThinkingEffort.high => 24576,
    };
  }

  /// 构建 Gemini `generateContent` 请求体
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final contents = <Map<String, dynamic>>[];

    void appendTurn(String geminiRole, List<Map<String, dynamic>> parts) {
      if (parts.isEmpty) return;
      // Gemini 要求同角色连续片段（如并行工具调用的多个 functionResponse 或紧随其后的 user 指令）合并到同一 turn 中
      if (contents.isNotEmpty && contents.last['role'] == geminiRole) {
        (contents.last['parts'] as List<Map<String, dynamic>>).addAll(parts);
      } else {
        contents.add({'role': geminiRole, 'parts': parts});
      }
    }

    for (final msg in request.messages) {
      if (msg.role == 'system') continue;
      final geminiRole = msg.role == 'assistant' ? 'model' : 'user';
      final parts = <Map<String, dynamic>>[];

      if (msg.role == 'tool') {
        parts.add({
          'functionResponse': {
            'name': msg.toolName ?? 'tool',
            'response': {'content': msg.text},
          },
        });
        appendTurn('user', parts);
        continue;
      }

      for (final att in msg.attachments) {
        if ((att.isImage || att.isPdf) && att.bytes != null) {
          parts.add({
            'inlineData': {
              'mimeType': att.mimeType,
              'data': base64Encode(att.bytes!),
            },
          });
        } else if (att.extractedText != null &&
            att.extractedText!.trim().isNotEmpty) {
          parts.add({
            'text':
                '--- 附件：${att.fileName} ---\n${att.extractedText!.trim()}\n--- 附件结束 ---',
          });
        }
      }

      if (msg.text.isNotEmpty) {
        parts.add({'text': msg.text});
      }

      if (msg.role == 'assistant' && msg.toolCalls.isNotEmpty) {
        for (final tc in msg.toolCalls) {
          dynamic args = <String, dynamic>{};
          try {
            args = jsonDecode(tc.argumentsJson);
          } catch (_) {
            args = <String, dynamic>{};
          }
          parts.add({
            'functionCall': {'name': tc.name, 'args': args},
          });
        }
      }

      appendTurn(geminiRole, parts);
    }

    final budget = _thinkingBudget(request.thinkingEffort);
    final generationConfig = <String, dynamic>{
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.topP != null) 'topP': request.topP,
      if (request.maxOutputTokens != null)
        'maxOutputTokens': request.maxOutputTokens,
      if (budget != null)
        'thinkingConfig': {'includeThoughts': true, 'thinkingBudget': budget},
    };

    final tools = <Map<String, dynamic>>[];
    if (request.enableWebSearch) {
      tools.add({'google_search': <String, dynamic>{}});
    }
    if (request.tools.isNotEmpty) {
      tools.add({
        'functionDeclarations': request.tools
            .map(
              (t) => {
                'name': t.name,
                'description': t.description,
                'parameters': t.parametersSchema,
              },
            )
            .toList(),
      });
    }

    final systemPrompt = request.systemPrompt?.trim();
    final toolChoiceMode = switch (request.toolChoice) {
      'none' => 'NONE',
      'auto' => 'AUTO',
      'required' => 'ANY',
      _ => null,
    };
    return {
      'contents': contents,
      if (systemPrompt != null && systemPrompt.isNotEmpty)
        'systemInstruction': {
          'parts': [
            {'text': systemPrompt},
          ],
        },
      if (generationConfig.isNotEmpty) 'generationConfig': generationConfig,
      if (tools.isNotEmpty) 'tools': tools,
      if (request.tools.isNotEmpty && toolChoiceMode != null)
        'toolConfig': {
          'functionCallingConfig': {'mode': toolChoiceMode},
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
    final modelPath = request.modelId.startsWith('models/')
        ? request.modelId
        : 'models/${request.modelId}';
    final url = '${_apiRoot(config)}/$modelPath:streamGenerateContent?alt=sse';
    String? finishReason;
    final seenCitationUrls = <String>{};
    var toolIndex = 0;

    try {
      final response = await _dio.post<ResponseBody>(
        url,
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
          message: 'Gemini 接口返回空响应流',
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

        if (decoded['error'] != null) {
          final err = decoded['error'];
          final msg = err is Map
              ? (err['message']?.toString() ?? err.toString())
              : err.toString();
          throw LlmException(kind: LlmErrorKind.serverError, message: msg);
        }

        // Token 用量统计
        final usage = decoded['usageMetadata'];
        if (usage is Map<String, dynamic>) {
          yield UsageEvent(
            promptTokens: usage['promptTokenCount'] as int?,
            completionTokens: usage['candidatesTokenCount'] as int?,
            reasoningTokens: usage['thoughtsTokenCount'] as int?,
          );
        }

        final candidates = decoded['candidates'];
        if (candidates is! List || candidates.isEmpty) continue;
        final candidate = candidates.first;
        if (candidate is! Map<String, dynamic>) continue;

        final reason = candidate['finishReason'] as String?;
        if (reason != null && reason.isNotEmpty) {
          finishReason = reason;
        }

        // 提取内容块（思考文本 / 正文文本 / 工具调用）
        final content = candidate['content'];
        if (content is Map<String, dynamic> && content['parts'] is List) {
          for (final part in content['parts'] as List<dynamic>) {
            if (part is! Map<String, dynamic>) continue;
            final text = part['text'] as String?;
            if (text != null && text.isNotEmpty) {
              if (part['thought'] == true) {
                yield ThinkingDeltaEvent(text);
              } else {
                yield ContentDeltaEvent(text);
              }
            }
            final fnCall = part['functionCall'];
            if (fnCall is Map<String, dynamic>) {
              final name = fnCall['name'] as String? ?? '';
              final args = fnCall['args'];
              yield ToolCallDeltaEvent(
                index: toolIndex++,
                id: 'gemini_call_$toolIndex',
                name: name,
                argumentsDelta: jsonEncode(args ?? const <String, dynamic>{}),
              );
            }
          }
        }

        // 提取 Google Search Grounding 联网参考来源并去重
        final grounding = candidate['groundingMetadata'];
        if (grounding is Map<String, dynamic> &&
            grounding['groundingChunks'] is List) {
          for (final chunk in grounding['groundingChunks'] as List<dynamic>) {
            if (chunk is! Map<String, dynamic>) continue;
            final web = chunk['web'];
            if (web is Map<String, dynamic> && web['uri'] is String) {
              final uri = web['uri'] as String;
              if (seenCitationUrls.add(uri)) {
                yield CitationEvent(
                  title: web['title'] as String? ?? uri,
                  url: uri,
                );
              }
            }
          }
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
  }) async {
    try {
      final response = await _dio.get<dynamic>(
        '${_apiRoot(config)}/models',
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
          message: '无法解析 Gemini 返回的模型列表',
        );
      }

      final models = <RemoteModelInfo>[];
      for (final item in data['models'] as List<dynamic>) {
        if (item is! Map<String, dynamic>) continue;
        final methods = item['supportedGenerationMethods'];
        // 仅保留支持 generateContent 对话能力的模型，过滤纯 embedding 等模型
        if (methods is List && !methods.contains('generateContent')) {
          continue;
        }
        final rawName = item['name'] as String? ?? '';
        final modelId = rawName.startsWith('models/')
            ? rawName.substring('models/'.length)
            : rawName;
        if (modelId.isEmpty) continue;
        models.add(
          inferModelCapabilities(
            modelId,
            displayName: item['displayName'] as String?,
            contextWindow: item['inputTokenLimit'] as int? ?? 1000000,
          ),
        );
      }
      return models;
    } on DioException catch (error) {
      throw LlmException.fromDio(error);
    }
  }
}
