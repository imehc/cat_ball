import 'dart:convert';

import '../../../protocols/llm_protocol.dart';

/// 会话级推理与采样参数模型（持久化至 `conversations.parameters_json`）
class ConversationParameters {
  const ConversationParameters({
    this.temperature,
    this.topP,
    this.maxOutputTokens,
    this.contextMessageLimit,
    this.thinkingEffort = ThinkingEffort.off,
    this.enableWebSearch = false,
  });

  /// 采样温度（0.0 ~ 2.0；为空时遵循模型服务端默认）
  final double? temperature;

  /// Top-P 核采样参数
  final double? topP;

  /// 单次回复最大输出 Token 上限
  final int? maxOutputTokens;

  /// 携带历史消息条数上限（为空表示携带全部历史）
  final int? contextMessageLimit;

  /// 思考模式推理强度
  final ThinkingEffort thinkingEffort;

  /// 是否开启联网搜索（阶段 5 全面启用）
  final bool enableWebSearch;

  ConversationParameters copyWith({
    double? temperature,
    bool clearTemperature = false,
    double? topP,
    bool clearTopP = false,
    int? maxOutputTokens,
    bool clearMaxOutputTokens = false,
    int? contextMessageLimit,
    bool clearContextMessageLimit = false,
    ThinkingEffort? thinkingEffort,
    bool? enableWebSearch,
  }) {
    return ConversationParameters(
      temperature: clearTemperature ? null : (temperature ?? this.temperature),
      topP: clearTopP ? null : (topP ?? this.topP),
      maxOutputTokens: clearMaxOutputTokens
          ? null
          : (maxOutputTokens ?? this.maxOutputTokens),
      contextMessageLimit: clearContextMessageLimit
          ? null
          : (contextMessageLimit ?? this.contextMessageLimit),
      thinkingEffort: thinkingEffort ?? this.thinkingEffort,
      enableWebSearch: enableWebSearch ?? this.enableWebSearch,
    );
  }

  /// 序列化为 JSON 字符串存入数据库
  String toJsonString() {
    return jsonEncode({
      if (temperature != null) 'temperature': temperature,
      if (topP != null) 'topP': topP,
      if (maxOutputTokens != null) 'maxOutputTokens': maxOutputTokens,
      if (contextMessageLimit != null)
        'contextMessageLimit': contextMessageLimit,
      'thinkingEffort': thinkingEffort.storageValue,
      'enableWebSearch': enableWebSearch,
    });
  }

  /// 从数据库 JSON 字符串反序列化；遇到损坏内容时安全回退默认参数
  factory ConversationParameters.fromJsonString(String raw) {
    if (raw.trim().isEmpty) return const ConversationParameters();
    try {
      final map = jsonDecode(raw);
      if (map is! Map<String, dynamic>) return const ConversationParameters();
      return ConversationParameters(
        temperature: (map['temperature'] as num?)?.toDouble(),
        topP: (map['topP'] as num?)?.toDouble(),
        maxOutputTokens: map['maxOutputTokens'] as int?,
        contextMessageLimit: map['contextMessageLimit'] as int?,
        thinkingEffort: ThinkingEffort.fromStorage(
          map['thinkingEffort'] as String? ?? 'off',
        ),
        enableWebSearch: map['enableWebSearch'] as bool? ?? false,
      );
    } catch (_) {
      return const ConversationParameters();
    }
  }
}
