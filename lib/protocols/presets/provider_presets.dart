import '../llm_protocol.dart';

/// 预设大模型服务商模板
///
/// 帮助用户一键填入主流厂商的标准协议类型、默认 Base URL 与常用起步模型，
/// 仍允许用户随时覆盖地址（如中转/企业网关）与增删模型。
class ProviderPreset {
  const ProviderPreset({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.protocolType,
    required this.defaultBaseUrl,
    required this.badgeText,
    this.recommendedModels = const [],
  });

  final String id;
  final String name;
  final String subtitle;
  final LlmProtocolType protocolType;
  final String defaultBaseUrl;
  final String badgeText;

  /// 新建服务商时可选预置的常用模型列表
  final List<RemoteModelInfo> recommendedModels;
}

/// 内置主流大模型服务商预设列表
const List<ProviderPreset> kProviderPresets = [
  ProviderPreset(
    id: 'openai',
    name: 'OpenAI',
    subtitle: 'GPT-5 / o3 / GPT-4.1 系列',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://api.openai.com/v1',
    badgeText: 'OA',
    recommendedModels: [
      RemoteModelInfo(
        modelId: 'gpt-5.2',
        displayName: 'GPT-5.2',
        contextWindow: 400000,
        supportsVision: true,
        supportsReasoning: true,
        supportsTools: true,
        supportsWebSearch: true,
      ),
      RemoteModelInfo(
        modelId: 'gpt-5-mini',
        displayName: 'GPT-5 Mini',
        contextWindow: 256000,
        supportsVision: true,
        supportsReasoning: true,
        supportsTools: true,
      ),
    ],
  ),
  ProviderPreset(
    id: 'anthropic',
    name: 'Anthropic',
    subtitle: 'Claude 5 / 4.5 原生协议与深度思考',
    protocolType: LlmProtocolType.anthropic,
    defaultBaseUrl: 'https://api.anthropic.com',
    badgeText: 'CL',
    recommendedModels: [
      RemoteModelInfo(
        modelId: 'claude-sonnet-5-5',
        displayName: 'Claude Sonnet 5.5',
        contextWindow: 200000,
        supportsVision: true,
        supportsReasoning: true,
        supportsTools: true,
        supportsWebSearch: true,
      ),
      RemoteModelInfo(
        modelId: 'claude-opus-5-5',
        displayName: 'Claude Opus 5.5',
        contextWindow: 200000,
        supportsVision: true,
        supportsReasoning: true,
        supportsTools: true,
        supportsWebSearch: true,
      ),
    ],
  ),
  ProviderPreset(
    id: 'gemini',
    name: 'Google Gemini',
    subtitle: '原生多模态、思考块与联网搜索',
    protocolType: LlmProtocolType.gemini,
    defaultBaseUrl: 'https://generativelanguage.googleapis.com',
    badgeText: 'GM',
    recommendedModels: [
      RemoteModelInfo(
        modelId: 'gemini-2.5-pro',
        displayName: 'Gemini 2.5 Pro',
        contextWindow: 1000000,
        supportsVision: true,
        supportsReasoning: true,
        supportsTools: true,
        supportsWebSearch: true,
      ),
      RemoteModelInfo(
        modelId: 'gemini-2.5-flash',
        displayName: 'Gemini 2.5 Flash',
        contextWindow: 1000000,
        supportsVision: true,
        supportsReasoning: true,
        supportsTools: true,
        supportsWebSearch: true,
      ),
    ],
  ),
  ProviderPreset(
    id: 'deepseek',
    name: 'DeepSeek',
    subtitle: 'DeepSeek Chat & Reasoner 思维链',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://api.deepseek.com/v1',
    badgeText: 'DS',
    recommendedModels: [
      RemoteModelInfo(
        modelId: 'deepseek-chat',
        displayName: 'DeepSeek Chat',
        contextWindow: 128000,
        supportsTools: true,
      ),
      RemoteModelInfo(
        modelId: 'deepseek-reasoner',
        displayName: 'DeepSeek Reasoner',
        contextWindow: 128000,
        supportsReasoning: true,
        supportsTools: true,
      ),
    ],
  ),
  ProviderPreset(
    id: 'moonshot',
    name: 'Moonshot (Kimi)',
    subtitle: 'Kimi K2 长上下文与思考模式',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://api.moonshot.cn/v1',
    badgeText: 'KM',
    recommendedModels: [
      RemoteModelInfo(
        modelId: 'kimi-k2-thinking',
        displayName: 'Kimi K2 Thinking',
        contextWindow: 256000,
        supportsReasoning: true,
        supportsTools: true,
      ),
    ],
  ),
  ProviderPreset(
    id: 'qwen',
    name: '通义千问 (DashScope)',
    subtitle: 'Qwen3 / QwQ 兼容模式',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    badgeText: 'QW',
    recommendedModels: [
      RemoteModelInfo(
        modelId: 'qwen-plus',
        displayName: 'Qwen Plus',
        contextWindow: 128000,
        supportsReasoning: true,
        supportsTools: true,
      ),
    ],
  ),
  ProviderPreset(
    id: 'openrouter',
    name: 'OpenRouter',
    subtitle: '聚合全球主流模型统一入口',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://openrouter.ai/api/v1',
    badgeText: 'OR',
  ),
  ProviderPreset(
    id: 'siliconflow',
    name: '硅基流动 (SiliconFlow)',
    subtitle: '开源大模型高速推理托管',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://api.siliconflow.cn/v1',
    badgeText: 'SF',
  ),
  ProviderPreset(
    id: 'ollama',
    name: 'Ollama (本地模型)',
    subtitle: '无需 API Key，自动发现本地模型',
    protocolType: LlmProtocolType.ollama,
    defaultBaseUrl: 'http://127.0.0.1:11434',
    badgeText: 'OL',
  ),
  ProviderPreset(
    id: 'custom',
    name: '自定义兼容接口',
    subtitle: '任意自建中转、One-API 或 vLLM 端点',
    protocolType: LlmProtocolType.openaiChat,
    defaultBaseUrl: 'https://api.openai.com/v1',
    badgeText: 'CU',
  ),
];
