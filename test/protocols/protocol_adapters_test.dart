import 'dart:convert';
import 'dart:typed_data';

import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/protocols/adapters/anthropic_adapter.dart';
import 'package:cat_ball/protocols/adapters/gemini_adapter.dart';
import 'package:cat_ball/protocols/adapters/ollama_adapter.dart';
import 'package:cat_ball/protocols/adapters/openai_chat_adapter.dart';
import 'package:cat_ball/protocols/adapters/openai_responses_adapter.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 轻量级内存 Mock HttpClientAdapter，用于零网络验证全部 5 套协议适配器
class _MockHttpAdapter implements HttpClientAdapter {
  _MockHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return handler(options);
  }
}

Dio _createMockDio(Future<ResponseBody> Function(RequestOptions) handler) {
  final dio = Dio();
  dio.httpClientAdapter = _MockHttpAdapter(handler);
  return dio;
}

ResponseBody _sseResponse(String sseText, {int statusCode = 200}) {
  final bytes = Uint8List.fromList(utf8.encode(sseText));
  return ResponseBody(
    Stream.value(bytes),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream; charset=utf-8'],
    },
  );
}

ResponseBody _jsonResponse(Object jsonObj, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(jsonObj),
    statusCode,
    headers: {
      Headers.contentTypeHeader: ['application/json; charset=utf-8'],
    },
  );
}

void main() {
  const sampleRequest = LlmChatRequest(
    modelId: 'test-model',
    systemPrompt: '你是戈矛助手',
    messages: [LlmMessageInput(role: 'user', text: '你好')],
    thinkingEffort: ThinkingEffort.medium,
  );

  group('OpenAiChatAdapter', () {
    test('解析 reasoning_content、正文、tool_calls 与 usage，并拉取模型列表', () async {
      RequestOptions? captured;
      final dio = _createMockDio((options) async {
        captured = options;
        if (options.path.endsWith('/models')) {
          return _jsonResponse({
            'data': [
              {'id': 'deepseek-reasoner'},
              {'id': 'gpt-5.2'},
            ],
          });
        }
        return _sseResponse(
          'data: {"choices":[{"delta":{"reasoning_content":"先想一想"}}]}\n\n'
          'data: {"choices":[{"delta":{"content":"你好，我是戈矛"}}]}\n\n'
          'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_1","function":{"name":"search","arguments":"{\\"q\\":\\"ai\\"}"}}]},"finish_reason":"tool_calls"}]}\n\n'
          'data: {"usage":{"prompt_tokens":12,"completion_tokens":34,"completion_tokens_details":{"reasoning_tokens":10}}}\n\n'
          'data: [DONE]\n\n',
        );
      });

      final adapter = OpenAiChatAdapter(dio: dio);
      const config = LlmProviderConfig(
        id: 'p1',
        name: 'OpenAI',
        protocolType: LlmProtocolType.openaiChat,
        baseUrl: 'https://api.example.com/v1/',
        apiKey: 'sk-test',
      );

      final events = await adapter
          .streamChat(config: config, request: sampleRequest)
          .toList();

      expect(captured?.headers['Authorization'], 'Bearer sk-test');
      expect(
        events.whereType<ThinkingDeltaEvent>().map((e) => e.delta).join(),
        '先想一想',
      );
      expect(
        events.whereType<ContentDeltaEvent>().map((e) => e.delta).join(),
        '你好，我是戈矛',
      );
      expect(events.whereType<ToolCallDeltaEvent>().single.name, 'search');
      expect(events.whereType<UsageEvent>().single.reasoningTokens, 10);
      expect(events.whereType<DoneEvent>().single.finishReason, 'tool_calls');

      final models = await adapter.listModels(config: config);
      expect(models.length, 2);
      expect(
        models
            .firstWhere((m) => m.modelId == 'deepseek-reasoner')
            .supportsReasoning,
        isTrue,
      );
    });

    test('开启模型原生联网时透传 web_search_options 并解析 url_citation 引用', () async {
      Map<String, dynamic>? sentBody;
      final dio = _createMockDio((options) async {
        sentBody = options.data as Map<String, dynamic>?;
        return _sseResponse(
          'data: {"choices":[{"delta":{"content":"最新动态","annotations":[{"type":"url_citation","url_citation":{"title":"Flutter Docs","url":"https://docs.flutter.dev"}}]}}]}\n\n'
          'data: [DONE]\n\n',
        );
      });

      final adapter = OpenAiChatAdapter(dio: dio);
      const config = LlmProviderConfig(
        id: 'p1',
        name: 'OpenAI',
        protocolType: LlmProtocolType.openaiChat,
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk-test',
      );
      const webReq = LlmChatRequest(
        modelId: 'gpt-4o-search-preview',
        messages: [LlmMessageInput(role: 'user', text: 'Flutter 最新版本')],
        enableWebSearch: true,
      );

      final events = await adapter
          .streamChat(config: config, request: webReq)
          .toList();
      expect(sentBody?.containsKey('web_search_options'), isTrue);
      expect(
        events.whereType<CitationEvent>().single.url,
        'https://docs.flutter.dev',
      );
    });

    test('HTTP 401 响应正确解包为 LlmException.unauthorized', () async {
      final dio = _createMockDio((_) async {
        return _jsonResponse({
          'error': {'message': 'Invalid API key provided'},
        }, statusCode: 401);
      });
      final adapter = OpenAiChatAdapter(dio: dio);
      const config = LlmProviderConfig(
        id: 'p1',
        name: 'OpenAI',
        protocolType: LlmProtocolType.openaiChat,
        baseUrl: 'https://api.example.com/v1',
        apiKey: 'sk-bad',
      );

      await expectLater(
        adapter.streamChat(config: config, request: sampleRequest).toList(),
        throwsA(
          isA<LlmException>()
              .having((e) => e.kind, 'kind', LlmErrorKind.unauthorized)
              .having((e) => e.message, 'message', 'Invalid API key provided'),
        ),
      );
    });
  });

  group('OpenAiResponsesAdapter', () {
    test('解析推理摘要、正文、联网引用与 completed 用量', () async {
      final dio = _createMockDio((_) async {
        return _sseResponse(
          'event: response.reasoning_summary_text.delta\n'
          'data: {"delta":"推理步骤"}\n\n'
          'event: response.output_text.delta\n'
          'data: {"delta":"最终回答"}\n\n'
          'event: response.output_text.annotation.added\n'
          'data: {"annotation":{"title":"Dart","url":"https://dart.dev"}}\n\n'
          'event: response.completed\n'
          'data: {"response":{"status":"completed","usage":{"input_tokens":15,"output_tokens":40}}}\n\n',
        );
      });

      final adapter = OpenAiResponsesAdapter(dio: dio);
      const config = LlmProviderConfig(
        id: 'p2',
        name: 'OpenAI Responses',
        protocolType: LlmProtocolType.openaiResponses,
        baseUrl: 'https://api.openai.com/v1',
        apiKey: 'sk-test',
      );

      final events = await adapter
          .streamChat(config: config, request: sampleRequest)
          .toList();

      expect(
        events.whereType<ThinkingDeltaEvent>().map((e) => e.delta).join(),
        '推理步骤',
      );
      expect(
        events.whereType<ContentDeltaEvent>().map((e) => e.delta).join(),
        '最终回答',
      );
      expect(events.whereType<CitationEvent>().single.url, 'https://dart.dev');
      expect(events.whereType<UsageEvent>().single.promptTokens, 15);
    });

    test('工具调用续写时在 input 中成对写入 function_call 与 function_call_output', () {
      final adapter = OpenAiResponsesAdapter();
      const req = LlmChatRequest(
        modelId: 'gpt-5.2',
        messages: [
          LlmMessageInput(role: 'user', text: '查看天气'),
          LlmMessageInput(
            role: 'assistant',
            text: '',
            toolCalls: [
              LlmToolCallInput(
                id: 'call_123',
                name: 'web_search',
                argumentsJson: '{"query":"weather"}',
              ),
            ],
          ),
          LlmMessageInput(
            role: 'tool',
            text: '{"results":[]}',
            toolCallId: 'call_123',
            toolName: 'web_search',
          ),
        ],
      );

      final body = adapter.buildRequestBody(req);
      final input = body['input'] as List<dynamic>;
      final callItem = input
          .whereType<Map<String, dynamic>>()
          .where((m) => m['type'] == 'function_call')
          .single;
      final outItem = input
          .whereType<Map<String, dynamic>>()
          .where((m) => m['type'] == 'function_call_output')
          .single;
      expect(callItem['call_id'], 'call_123');
      expect(callItem['name'], 'web_search');
      expect(outItem['call_id'], 'call_123');
      expect(outItem['output'], '{"results":[]}');
    });
  });

  group('AnthropicAdapter', () {
    test('开启思考时自动保障 max_tokens > budget_tokens 且省略 temperature，并解析流事件', () async {
      RequestOptions? captured;
      final dio = _createMockDio((options) async {
        captured = options;
        return _sseResponse(
          'event: message_start\n'
          'data: {"type":"message_start","message":{"usage":{"input_tokens":20}}}\n\n'
          'event: content_block_delta\n'
          'data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"深度推演"}}\n\n'
          'event: content_block_delta\n'
          'data: {"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig_abc"}}\n\n'
          'event: content_block_delta\n'
          'data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"Claude 回复"}}\n\n'
          'event: message_delta\n'
          'data: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":55}}\n\n'
          'event: message_stop\n'
          'data: {"type":"message_stop"}\n\n',
        );
      });

      final adapter = AnthropicAdapter(dio: dio);
      const req = LlmChatRequest(
        modelId: 'claude-sonnet-5-5',
        messages: [LlmMessageInput(role: 'user', text: '测试')],
        temperature: 0.7,
        maxOutputTokens: 4096,
        thinkingEffort: ThinkingEffort.medium,
      );
      final body = adapter.buildRequestBody(req);
      expect(body.containsKey('temperature'), isFalse);
      expect(body['max_tokens'] as int, greaterThan(8192));

      const config = LlmProviderConfig(
        id: 'p3',
        name: 'Anthropic',
        protocolType: LlmProtocolType.anthropic,
        baseUrl: 'https://api.anthropic.com',
        apiKey: 'sk-ant-test',
      );
      final events = await adapter
          .streamChat(config: config, request: req)
          .toList();

      expect(captured?.headers['x-api-key'], 'sk-ant-test');
      expect(captured?.headers['anthropic-version'], '2023-06-01');
      expect(
        events.whereType<ThinkingDeltaEvent>().map((e) => e.delta).join(),
        '深度推演',
      );
      expect(
        events
            .whereType<ThinkingDeltaEvent>()
            .map((e) => e.signature)
            .whereType<String>()
            .single,
        'sig_abc',
      );
      expect(
        events.whereType<ContentDeltaEvent>().map((e) => e.delta).join(),
        'Claude 回复',
      );
      expect(events.whereType<UsageEvent>().single.completionTokens, 55);
    });

    test('并行工具返回与后续 user 提示合并为单条 user 消息，保持角色严格交替', () {
      final adapter = AnthropicAdapter();
      const req = LlmChatRequest(
        modelId: 'claude-sonnet-5-5',
        messages: [
          LlmMessageInput(role: 'user', text: '查看文件'),
          LlmMessageInput(
            role: 'assistant',
            text: '',
            toolCalls: [
              LlmToolCallInput(id: 't1', name: 'search', argumentsJson: '{}'),
              LlmToolCallInput(id: 't2', name: 'list', argumentsJson: '{}'),
            ],
          ),
          LlmMessageInput(
            role: 'tool',
            text: 'res1',
            toolCallId: 't1',
            toolName: 'search',
          ),
          LlmMessageInput(
            role: 'tool',
            text: 'res2',
            toolCallId: 't2',
            toolName: 'list',
          ),
          LlmMessageInput(role: 'user', text: '请直接总结'),
        ],
      );
      final body = adapter.buildRequestBody(req);
      final msgs = (body['messages'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(msgs.map((m) => m['role']).toList(), [
        'user',
        'assistant',
        'user',
      ]);
      final mergedBlocks = (msgs[2]['content'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(mergedBlocks.map((b) => b['type']).toList(), [
        'tool_result',
        'tool_result',
        'text',
      ]);
    });
  });

  group('GeminiAdapter', () {
    test('使用 x-goog-api-key 请求头并解析 thought 思考块、正文与 Grounding 引用', () async {
      RequestOptions? captured;
      final dio = _createMockDio((options) async {
        captured = options;
        if (options.method == 'GET') {
          return _jsonResponse({
            'models': [
              {
                'name': 'models/gemini-2.5-pro',
                'displayName': 'Gemini 2.5 Pro',
                'inputTokenLimit': 1048576,
                'supportedGenerationMethods': ['generateContent'],
              },
              {
                'name': 'models/text-embedding-004',
                'supportedGenerationMethods': ['embedContent'],
              },
            ],
          });
        }
        return _sseResponse(
          'data: {"candidates":[{"content":{"parts":[{"text":"思考链","thought":true},{"text":"Gemini 答案"}]},"groundingMetadata":{"groundingChunks":[{"web":{"uri":"https://flutter.dev","title":"Flutter"}}]},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":18,"candidatesTokenCount":42,"thoughtsTokenCount":12}}\n\n',
        );
      });

      final adapter = GeminiAdapter(dio: dio);
      const config = LlmProviderConfig(
        id: 'p4',
        name: 'Gemini',
        protocolType: LlmProtocolType.gemini,
        baseUrl: 'https://generativelanguage.googleapis.com',
        apiKey: 'AIzaTestKey',
      );

      final events = await adapter
          .streamChat(config: config, request: sampleRequest)
          .toList();

      expect(captured?.headers['x-goog-api-key'], 'AIzaTestKey');
      expect(
        events.whereType<ThinkingDeltaEvent>().map((e) => e.delta).join(),
        '思考链',
      );
      expect(
        events.whereType<ContentDeltaEvent>().map((e) => e.delta).join(),
        'Gemini 答案',
      );
      expect(events.whereType<CitationEvent>().single.title, 'Flutter');
      expect(events.whereType<UsageEvent>().single.reasoningTokens, 12);

      final models = await adapter.listModels(config: config);
      expect(models.map((m) => m.modelId).toList(), ['gemini-2.5-pro']);
    });

    test(
      '合并并行 functionResponse 到同一 user turn，并将 toolChoice=none 映射为 toolConfig.NONE',
      () {
        final adapter = GeminiAdapter();
        const req = LlmChatRequest(
          modelId: 'gemini-2.5-pro',
          messages: [
            LlmMessageInput(role: 'user', text: '读取文档'),
            LlmMessageInput(
              role: 'assistant',
              text: '',
              toolCalls: [
                LlmToolCallInput(id: 'g1', name: 'search', argumentsJson: '{}'),
                LlmToolCallInput(id: 'g2', name: 'read', argumentsJson: '{}'),
              ],
            ),
            LlmMessageInput(
              role: 'tool',
              text: 'hit',
              toolCallId: 'g1',
              toolName: 'search',
            ),
            LlmMessageInput(
              role: 'tool',
              text: 'doc',
              toolCallId: 'g2',
              toolName: 'read',
            ),
            LlmMessageInput(role: 'user', text: '请直接输出结论'),
          ],
          tools: [
            LlmToolDefinition(
              name: 'search',
              description: 'search',
              parametersSchema: {'type': 'object'},
            ),
          ],
          toolChoice: 'none',
        );
        final body = adapter.buildRequestBody(req);
        final contents = (body['contents'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(contents.map((c) => c['role']).toList(), [
          'user',
          'model',
          'user',
        ]);
        expect((contents[2]['parts'] as List<dynamic>).length, 3);
        expect(
          (body['toolConfig'] as Map<String, dynamic>)['functionCallingConfig'],
          {'mode': 'NONE'},
        );
      },
    );
  });

  group('OllamaAdapter', () {
    test('解析 NDJSON 本地流式思考与正文，并自动发现 /api/tags 模型', () async {
      final dio = _createMockDio((options) async {
        if (options.path.endsWith('/api/tags')) {
          return _jsonResponse({
            'models': [
              {'name': 'deepseek-r1:14b'},
              {'name': 'qwen3:8b'},
            ],
          });
        }
        return _sseResponse(
          '{"message":{"role":"assistant","thinking":"本地思考","content":""},"done":false}\n'
          '{"message":{"role":"assistant","content":"本地回复"},"done":false}\n'
          '{"message":{"role":"assistant","content":""},"done":true,"done_reason":"stop","prompt_eval_count":9,"eval_count":21}\n',
        );
      });

      final adapter = OllamaAdapter(dio: dio);
      const config = LlmProviderConfig(
        id: 'p5',
        name: 'Ollama',
        protocolType: LlmProtocolType.ollama,
        baseUrl: 'http://127.0.0.1:11434',
      );

      final events = await adapter
          .streamChat(config: config, request: sampleRequest)
          .toList();

      expect(
        events.whereType<ThinkingDeltaEvent>().map((e) => e.delta).join(),
        '本地思考',
      );
      expect(
        events.whereType<ContentDeltaEvent>().map((e) => e.delta).join(),
        '本地回复',
      );
      expect(events.whereType<UsageEvent>().single.completionTokens, 21);

      final models = await adapter.listModels(config: config);
      expect(models.map((m) => m.modelId).toList(), [
        'deepseek-r1:14b',
        'qwen3:8b',
      ]);
    });

    test('回传 assistant tool_calls 与 tool_name，且 toolChoice=none 时省略 tools', () {
      final adapter = OllamaAdapter();
      const req = LlmChatRequest(
        modelId: 'qwen3:8b',
        messages: [
          LlmMessageInput(role: 'user', text: '查文件'),
          LlmMessageInput(
            role: 'assistant',
            text: '',
            toolCalls: [
              LlmToolCallInput(
                id: 'o1',
                name: 'workspace_read_file',
                argumentsJson: '{"relative_path":"README.md"}',
              ),
            ],
          ),
          LlmMessageInput(
            role: 'tool',
            text: 'file content',
            toolCallId: 'o1',
            toolName: 'workspace_read_file',
          ),
        ],
        tools: [
          LlmToolDefinition(
            name: 'workspace_read_file',
            description: 'read',
            parametersSchema: {'type': 'object'},
          ),
        ],
        toolChoice: 'none',
      );
      final body = adapter.buildRequestBody(req);
      final msgs = (body['messages'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(msgs[1]['tool_calls'], isA<List<dynamic>>());
      expect(msgs[2]['tool_name'], 'workspace_read_file');
      expect(body.containsKey('tools'), isFalse);
    });
  });
}
