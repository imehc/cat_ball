import 'package:cat_ball/core/network/dio_factory.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/protocols/adapters/anthropic_adapter.dart';
import 'package:cat_ball/protocols/adapters/gemini_adapter.dart';
import 'package:cat_ball/protocols/adapters/ollama_adapter.dart';
import 'package:cat_ball/protocols/adapters/openai_chat_adapter.dart';
import 'package:cat_ball/protocols/adapters/openai_responses_adapter.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:dio/dio.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'llm_registry.g.dart';

/// 多协议大模型适配器注册中心
///
/// 按 [LlmProtocolType] 分发对应的 [LlmProtocolAdapter] 实例。
/// 支持构造注入自定义映射，便于未来零侵入扩展新协议或在测试中注入 Mock 适配器。
class LlmProtocolRegistry {
  LlmProtocolRegistry({
    Dio? dio,
    Map<LlmProtocolType, LlmProtocolAdapter>? adapters,
  }) : _adapters = Map.unmodifiable(
         adapters ?? _buildDefaultAdapters(dio ?? DioFactory.create()),
       );

  final Map<LlmProtocolType, LlmProtocolAdapter> _adapters;

  static Map<LlmProtocolType, LlmProtocolAdapter> _buildDefaultAdapters(
    Dio dio,
  ) {
    final list = <LlmProtocolAdapter>[
      OpenAiChatAdapter(dio: dio),
      OpenAiResponsesAdapter(dio: dio),
      AnthropicAdapter(dio: dio),
      GeminiAdapter(dio: dio),
      OllamaAdapter(dio: dio),
    ];
    return {for (final adapter in list) adapter.protocolType: adapter};
  }

  /// 获取指定协议对应的适配器实现
  LlmProtocolAdapter adapterFor(LlmProtocolType type) {
    final adapter = _adapters[type];
    if (adapter == null) {
      throw LlmException(
        kind: LlmErrorKind.unsupported,
        message: '暂不支持的协议类型：${type.label}',
      );
    }
    return adapter;
  }

  /// 便捷流式对话转发入口
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) {
    return adapterFor(
      config.protocolType,
    ).streamChat(config: config, request: request, cancelToken: cancelToken);
  }

  /// 便捷模型列表拉取入口
  Future<List<RemoteModelInfo>> listModels({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) {
    return adapterFor(
      config.protocolType,
    ).listModels(config: config, cancelToken: cancelToken);
  }

  /// 便捷连通性测试入口（返回往返延迟毫秒）
  Future<int> testConnection({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) {
    return adapterFor(
      config.protocolType,
    ).testConnection(config: config, cancelToken: cancelToken);
  }
}

/// 全局共享 Dio 实例 Provider
@Riverpod(keepAlive: true)
Dio llmDio(Ref ref) {
  final dio = DioFactory.create();
  ref.onDispose(dio.close);
  return dio;
}

/// 全局多协议注册中心 Provider
@Riverpod(keepAlive: true)
LlmProtocolRegistry llmProtocolRegistry(Ref ref) {
  final dio = ref.watch(llmDioProvider);
  return LlmProtocolRegistry(dio: dio);
}
