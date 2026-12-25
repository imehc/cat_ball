import 'dart:convert';

import 'package:cat_ball/features/chat/domain/conversation_branch.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';

/// Agent 执行权限模式（对应底部操作栏权限选择器）
enum AgentPermissionMode {
  /// 请求批准：调用外部工具/修改操作时始终询问用户
  askApproval('ask'),

  /// 帮我批准：自动放行只读安全操作，仅对风险操作请求批准
  autoSafe('smart'),

  /// 完全访问权限：免询问直接执行工具与联网操作
  fullAccess('full');

  const AgentPermissionMode(this.storageValue);

  final String storageValue;

  static AgentPermissionMode fromStorage(String value) {
    return AgentPermissionMode.values.firstWhere(
      (e) => e.storageValue == value,
      orElse: () => AgentPermissionMode.askApproval,
    );
  }
}

/// 对话响应模式
enum ChatResponseMode {
  /// 默认模式：正常对话并按权限调用工具
  normal('normal'),

  /// 仅回答：禁用外部工具调用，专注直接回答
  answerOnly('answer_only'),

  /// 计划模式：先拆解分析并输出分步计划，不执行变更类操作
  plan('plan');

  const ChatResponseMode(this.storageValue);

  final String storageValue;

  static ChatResponseMode fromStorage(String value) {
    return ChatResponseMode.values.firstWhere(
      (e) => e.storageValue == value,
      orElse: () => ChatResponseMode.normal,
    );
  }
}

/// 会话级上下文、权限、模式与分支状态模型（持久化至 `conversations.parameters_json`）
class ConversationParameters {
  const ConversationParameters({
    this.temperature,
    this.topP,
    this.maxOutputTokens,
    this.contextMessageLimit,
    this.contextTokenLimit,
    this.autoCompactContext = true,
    this.compressedContextSummary,
    this.compressedUpToMessageId,
    this.permissionMode = AgentPermissionMode.askApproval,
    this.responseMode = ChatResponseMode.normal,
    this.activeSkillIds = const [],
    this.thinkingEffort = ThinkingEffort.off,
    this.enableWebSearch = true,
    this.branchState = const ConversationBranchState(),
  });

  final double? temperature;
  final double? topP;
  final int? maxOutputTokens;
  final int? contextMessageLimit;

  /// 会话级上下文 Token 上限覆盖（为空时自动跟随当前模型 `contextWindow`）
  final int? contextTokenLimit;

  /// 接近上下文上限（80%）时是否自动压缩早期对话
  final bool autoCompactContext;

  /// 早期对话自动/手动压缩后的摘要文本（不删除原始消息记录）
  final String? compressedContextSummary;

  /// 压缩摘要覆盖到的最后一条消息 ID
  final String? compressedUpToMessageId;

  /// 工具调用权限模式
  final AgentPermissionMode permissionMode;

  /// 响应模式（默认 / 仅回答 / 计划模式）
  final ChatResponseMode responseMode;

  /// 当前在输入框显式选中的 Skill ID 列表
  final List<String> activeSkillIds;

  final ThinkingEffort thinkingEffort;
  final bool enableWebSearch;
  final ConversationBranchState branchState;

  /// 计算当前生效的上下文 Token 上限
  int effectiveContextLimit(int? modelContextWindow) {
    return contextTokenLimit ?? modelContextWindow ?? 128000;
  }

  ConversationParameters copyWith({
    double? temperature,
    bool clearTemperature = false,
    double? topP,
    bool clearTopP = false,
    int? maxOutputTokens,
    bool clearMaxOutputTokens = false,
    int? contextMessageLimit,
    bool clearContextMessageLimit = false,
    int? contextTokenLimit,
    bool clearContextTokenLimit = false,
    bool? autoCompactContext,
    String? compressedContextSummary,
    bool clearCompressedContext = false,
    String? compressedUpToMessageId,
    AgentPermissionMode? permissionMode,
    ChatResponseMode? responseMode,
    List<String>? activeSkillIds,
    ThinkingEffort? thinkingEffort,
    bool? enableWebSearch,
    ConversationBranchState? branchState,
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
      contextTokenLimit: clearContextTokenLimit
          ? null
          : (contextTokenLimit ?? this.contextTokenLimit),
      autoCompactContext: autoCompactContext ?? this.autoCompactContext,
      compressedContextSummary: clearCompressedContext
          ? null
          : (compressedContextSummary ?? this.compressedContextSummary),
      compressedUpToMessageId: clearCompressedContext
          ? null
          : (compressedUpToMessageId ?? this.compressedUpToMessageId),
      permissionMode: permissionMode ?? this.permissionMode,
      responseMode: responseMode ?? this.responseMode,
      activeSkillIds: activeSkillIds ?? this.activeSkillIds,
      thinkingEffort: thinkingEffort ?? this.thinkingEffort,
      enableWebSearch: enableWebSearch ?? this.enableWebSearch,
      branchState: branchState ?? this.branchState,
    );
  }

  String toJsonString() {
    return jsonEncode({
      if (temperature != null) 'temperature': temperature,
      if (topP != null) 'topP': topP,
      if (maxOutputTokens != null) 'maxOutputTokens': maxOutputTokens,
      if (contextMessageLimit != null)
        'contextMessageLimit': contextMessageLimit,
      if (contextTokenLimit != null) 'contextTokenLimit': contextTokenLimit,
      'autoCompactContext': autoCompactContext,
      if (compressedContextSummary != null &&
          compressedContextSummary!.isNotEmpty)
        'compressedContextSummary': compressedContextSummary,
      if (compressedUpToMessageId != null &&
          compressedUpToMessageId!.isNotEmpty)
        'compressedUpToMessageId': compressedUpToMessageId,
      'permissionMode': permissionMode.storageValue,
      'responseMode': responseMode.storageValue,
      if (activeSkillIds.isNotEmpty) 'activeSkillIds': activeSkillIds,
      'thinkingEffort': thinkingEffort.storageValue,
      'enableWebSearch': enableWebSearch,
      if (!branchState.isEmpty) 'branch': branchState.toJson(),
    });
  }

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
        contextTokenLimit: map['contextTokenLimit'] as int?,
        autoCompactContext: map['autoCompactContext'] as bool? ?? true,
        compressedContextSummary: map['compressedContextSummary'] as String?,
        compressedUpToMessageId: map['compressedUpToMessageId'] as String?,
        permissionMode: AgentPermissionMode.fromStorage(
          map['permissionMode'] as String? ?? 'ask',
        ),
        responseMode: ChatResponseMode.fromStorage(
          map['responseMode'] as String? ?? 'normal',
        ),
        activeSkillIds: (map['activeSkillIds'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList(),
        thinkingEffort: ThinkingEffort.fromStorage(
          map['thinkingEffort'] as String? ?? 'off',
        ),
        enableWebSearch: map['enableWebSearch'] as bool? ?? true,
        branchState: ConversationBranchState.fromJson(map['branch']),
      );
    } catch (_) {
      return const ConversationParameters();
    }
  }
}
