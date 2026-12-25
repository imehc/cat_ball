import 'dart:typed_data';

import 'package:dio/dio.dart';

/// 支持的大模型通信协议类型
///
/// 新增协议时只需在此枚举追加一项，并在 `LlmProtocolRegistry` 注册对应适配器即可，
/// 上层会话控制器与 UI 零侵入感知。
enum LlmProtocolType {
  /// OpenAI Chat Completions 及所有兼容中转/国产厂商（DeepSeek / Kimi / Qwen / OpenRouter 等）
  openaiChat(
    storageValue: 'openai_chat',
    label: 'OpenAI Chat 兼容',
    defaultBaseUrl: 'https://api.openai.com/v1',
    requiresApiKey: true,
  ),

  /// OpenAI 新一代 Responses API（`/responses`）
  openaiResponses(
    storageValue: 'openai_responses',
    label: 'OpenAI Responses',
    defaultBaseUrl: 'https://api.openai.com/v1',
    requiresApiKey: true,
  ),

  /// Anthropic 原生 Messages API（Claude 系列，支持 Extended Thinking 与原生 PDF）
  anthropic(
    storageValue: 'anthropic',
    label: 'Anthropic (Claude)',
    defaultBaseUrl: 'https://api.anthropic.com',
    requiresApiKey: true,
  ),

  /// Google Gemini 原生 API（支持原生多模态、思考块与 Search Grounding）
  gemini(
    storageValue: 'gemini',
    label: 'Google Gemini',
    defaultBaseUrl: 'https://generativelanguage.googleapis.com',
    requiresApiKey: true,
  ),

  /// Ollama 本地部署模型协议（无需 API Key，支持 `/api/tags` 自动发现）
  ollama(
    storageValue: 'ollama',
    label: 'Ollama (本地)',
    defaultBaseUrl: 'http://127.0.0.1:11434',
    requiresApiKey: false,
  );

  const LlmProtocolType({
    required this.storageValue,
    required this.label,
    required this.defaultBaseUrl,
    required this.requiresApiKey,
  });

  /// 持久化到数据库 `providers.protocol_type` 的稳定字符串值
  final String storageValue;

  /// 面向用户的协议名称
  final String label;

  /// 默认服务地址
  final String defaultBaseUrl;

  /// 该协议默认是否需要配置 API Key
  final bool requiresApiKey;

  /// 根据数据库存储字符串还原枚举（未知值安全回退为 `openaiChat`）
  static LlmProtocolType fromStorage(String value) {
    return LlmProtocolType.values.firstWhere(
      (item) => item.storageValue == value,
      orElse: () => LlmProtocolType.openaiChat,
    );
  }
}

/// 深度思考 / 推理强度档位
enum ThinkingEffort {
  /// 跟随模型默认行为（不覆写服务端默认思考配置；底层存储值保留 `off` 以兼容旧库）
  off('off'),

  /// 轻量思考（更快响应，较低推理预算）
  low('low'),

  /// 均衡思考（推荐默认档位）
  medium('medium'),

  /// 深度思考（最大推理预算，适合复杂编程/数学）
  high('high');

  const ThinkingEffort(this.storageValue);

  final String storageValue;

  static ThinkingEffort fromStorage(String value) {
    return ThinkingEffort.values.firstWhere(
      (item) => item.storageValue == value,
      orElse: () => ThinkingEffort.off,
    );
  }
}

/// 发送给协议适配器的服务商运行时配置
class LlmProviderConfig {
  const LlmProviderConfig({
    required this.id,
    required this.name,
    required this.protocolType,
    required this.baseUrl,
    this.apiKey,
    this.customHeaders = const {},
  });

  final String id;
  final String name;
  final LlmProtocolType protocolType;
  final String baseUrl;
  final String? apiKey;
  final Map<String, String> customHeaders;

  /// 去除末尾多余斜杠后的规范化 Base URL，便于各适配器拼接路径
  String get normalizedBaseUrl => baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
}

/// 发送给模型的单个附件输入载荷
class LlmAttachmentInput {
  const LlmAttachmentInput({
    required this.fileName,
    required this.mimeType,
    this.bytes,
    this.extractedText,
  });

  /// 原始文件名
  final String fileName;

  /// MIME 类型（如 `image/png`、`application/pdf`、`text/plain`）
  final String mimeType;

  /// 原始文件二进制数据（图片或原生 PDF 直传时使用）
  final Uint8List? bytes;

  /// 已提取的纯文本内容（文档/代码文件降级拼接时使用）
  final String? extractedText;

  bool get isImage => mimeType.startsWith('image/');
  bool get isPdf => mimeType == 'application/pdf';
}

/// 历史消息中的工具调用快照（用于多轮 Tool Calling 回传）
class LlmToolCallInput {
  const LlmToolCallInput({
    required this.id,
    required this.name,
    required this.argumentsJson,
  });

  final String id;
  final String name;
  final String argumentsJson;
}

/// 统一的多轮对话消息输入结构
class LlmMessageInput {
  const LlmMessageInput({
    required this.role,
    required this.text,
    this.thinkingText,
    this.thinkingSignature,
    this.attachments = const [],
    this.toolCalls = const [],
    this.toolCallId,
    this.toolName,
  });

  /// 角色：`user` | `assistant` | `system` | `tool`
  final String role;

  /// 正文文本
  final String text;

  /// 思考文本（部分协议多轮回传时需要）
  final String? thinkingText;

  /// Anthropic Extended Thinking 多轮回传签名
  final String? thinkingSignature;

  /// 该条消息携带的多模态附件列表
  final List<LlmAttachmentInput> attachments;

  /// 该条 assistant 消息发起的工具调用
  final List<LlmToolCallInput> toolCalls;

  /// 当 `role == 'tool'` 时对应的调用 ID
  final String? toolCallId;

  /// 当 `role == 'tool'` 时对应的工具名称
  final String? toolName;
}

/// 工具定义（供 Function Calling / MCP 协议透传）
class LlmToolDefinition {
  const LlmToolDefinition({
    required this.name,
    required this.description,
    required this.parametersSchema,
  });

  final String name;
  final String description;
  final Map<String, dynamic> parametersSchema;
}

/// 统一的大模型对话请求参数
class LlmChatRequest {
  const LlmChatRequest({
    required this.modelId,
    required this.messages,
    this.systemPrompt,
    this.temperature,
    this.topP,
    this.maxOutputTokens,
    this.thinkingEffort = ThinkingEffort.off,
    this.enableWebSearch = false,
    this.tools = const [],
    this.toolChoice,
    this.extraBody = const {},
  });

  final String modelId;
  final List<LlmMessageInput> messages;
  final String? systemPrompt;
  final double? temperature;
  final double? topP;
  final int? maxOutputTokens;
  final ThinkingEffort thinkingEffort;
  final bool enableWebSearch;
  final List<LlmToolDefinition> tools;

  /// 工具调用策略（如 `'auto'`、`'none'`；为 `null` 时由服务端默认决定）
  final String? toolChoice;
  final Map<String, dynamic> extraBody;
}

/// 从远端服务商 `/models` 或 `/api/tags` 拉取到的模型元数据
class RemoteModelInfo {
  const RemoteModelInfo({
    required this.modelId,
    required this.displayName,
    this.contextWindow = 128000,
    this.supportsVision = false,
    this.supportsReasoning = false,
    this.supportsTools = false,
    this.supportsWebSearch = false,
  });

  final String modelId;
  final String displayName;
  final int contextWindow;
  final bool supportsVision;
  final bool supportsReasoning;
  final bool supportsTools;
  final bool supportsWebSearch;
}

/// 统一流式输出事件（Dart 3 `sealed class`，支持穷尽模式匹配）
sealed class LlmStreamEvent {
  const LlmStreamEvent();
}

/// 深度思考增量片段（来自 `reasoning_content`、`<think>`、`thinking_delta` 或 Gemini `thought`）
final class ThinkingDeltaEvent extends LlmStreamEvent {
  const ThinkingDeltaEvent(this.delta, {this.signature});

  final String delta;
  final String? signature;
}

/// 最终回答正文增量片段
final class ContentDeltaEvent extends LlmStreamEvent {
  const ContentDeltaEvent(this.delta);

  final String delta;
}

/// 工具调用增量片段（支持流式拼接参数 JSON）
final class ToolCallDeltaEvent extends LlmStreamEvent {
  const ToolCallDeltaEvent({
    required this.index,
    this.id,
    this.name,
    this.argumentsDelta = '',
  });

  final int index;
  final String? id;
  final String? name;
  final String argumentsDelta;
}

/// 联网搜索或知识库参考引用来源事件
final class CitationEvent extends LlmStreamEvent {
  const CitationEvent({required this.title, required this.url, this.snippet});

  final String title;
  final String url;
  final String? snippet;
}

/// Token 消耗统计事件
final class UsageEvent extends LlmStreamEvent {
  const UsageEvent({
    this.promptTokens,
    this.completionTokens,
    this.reasoningTokens,
  });

  final int? promptTokens;
  final int? completionTokens;
  final int? reasoningTokens;
}

/// 流式生成正常结束事件
final class DoneEvent extends LlmStreamEvent {
  const DoneEvent({this.finishReason});

  final String? finishReason;
}

/// 大模型协议适配器统一抽象接口
///
/// 每种通信协议（OpenAI Chat / OpenAI Responses / Anthropic / Gemini / Ollama）
/// 各自提供独立实现类，对外暴露完全一致的流式对话、模型发现与连通性测试契约。
abstract class LlmProtocolAdapter {
  /// 该适配器负责处理的协议类型
  LlmProtocolType get protocolType;

  /// 发起流式对话请求并产出统一的 [LlmStreamEvent] 事件流
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  });

  /// 拉取该服务商下当前可用的模型列表
  Future<List<RemoteModelInfo>> listModels({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  });

  /// 执行一键连通性测试（通过则返回耗时毫秒，失败抛出 [LlmException]）
  Future<int> testConnection({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) async {
    final stopwatch = Stopwatch()..start();
    await listModels(config: config, cancelToken: cancelToken);
    stopwatch.stop();
    return stopwatch.elapsedMilliseconds;
  }
}

/// 根据模型 ID 关键词启发式推断常见能力标签（供拉取远端模型列表时自动填充默认值）
RemoteModelInfo inferModelCapabilities(
  String modelId, {
  String? displayName,
  int? contextWindow,
}) {
  final lower = modelId.toLowerCase();

  final supportsReasoning =
      lower.contains('reasoner') ||
      lower.contains('-r1') ||
      lower.contains('qwq') ||
      lower.contains('thinking') ||
      lower.contains('claude-3-7') ||
      lower.contains('claude-sonnet-4') ||
      lower.contains('claude-opus-4') ||
      lower.contains('claude-sonnet-5') ||
      lower.contains('claude-opus-5') ||
      lower.contains('claude-fable') ||
      lower.contains('gemini-2.5') ||
      lower.contains('gemini-3') ||
      lower.contains('gpt-5') ||
      RegExp(r'(^|[-/])o[134]([-]|$)').hasMatch(lower);

  final supportsVision =
      lower.contains('vision') ||
      lower.contains('-vl') ||
      lower.contains('gpt-4o') ||
      lower.contains('gpt-4.1') ||
      lower.contains('gpt-5') ||
      lower.contains('claude-3') ||
      lower.contains('claude-sonnet') ||
      lower.contains('claude-opus') ||
      lower.contains('claude-haiku') ||
      lower.contains('claude-fable') ||
      lower.contains('gemini') ||
      lower.contains('kimi-k2') ||
      lower.contains('qwen2.5-vl') ||
      lower.contains('qwen3-vl') ||
      lower.contains('llava');

  final supportsTools =
      !lower.contains('embedding') &&
      !lower.contains('whisper') &&
      !lower.contains('tts') &&
      !lower.contains('dall-e');

  final supportsWebSearch =
      lower.contains('gemini') ||
      lower.contains('gpt-5') ||
      lower.contains('gpt-4o-search') ||
      lower.contains('claude-sonnet') ||
      lower.contains('claude-opus') ||
      lower.contains('sonar');

  return RemoteModelInfo(
    modelId: modelId,
    displayName: (displayName != null && displayName.trim().isNotEmpty)
        ? displayName.trim()
        : modelId,
    contextWindow: contextWindow ?? 128000,
    supportsVision: supportsVision,
    supportsReasoning: supportsReasoning,
    supportsTools: supportsTools,
    supportsWebSearch: supportsWebSearch,
  );
}
