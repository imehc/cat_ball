import 'dart:async';
import 'dart:convert';

import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/storage/folder_bookmark_service.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/attachments/application/file_processor.dart';
import 'package:cat_ball/features/chat/application/conversation_providers.dart';
import 'package:cat_ball/features/chat/domain/conversation_branch.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/settings/domain/app_settings.dart';
import 'package:cat_ball/features/tools/application/builtin_agent_tools.dart';
import 'package:cat_ball/features/tools/application/mcp_client.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 工具权限审批决策
enum ToolApprovalDecision {
  /// 拒绝本次工具执行
  deny,

  /// 仅允许本次执行
  allowOnce,

  /// 本会话内后续调用该工具均自动放行
  allowSession,
}

/// 挂起中的单条内联工具权限申请（在输入框上方以 ChatGPT 桌面端风格呈现，不阻塞窗口）
class PendingToolApproval {
  const PendingToolApproval({
    required this.id,
    required this.conversationId,
    required this.toolName,
    required this.argumentsJson,
  });

  final String id;
  final String conversationId;
  final String toolName;
  final String argumentsJson;
}

/// 按会话 ID 管理当前等待用户确认的工具权限申请
class PendingToolApprovalNotifier
    extends Notifier<Map<String, PendingToolApproval>> {
  final Map<String, Completer<ToolApprovalDecision>> _completers = {};

  @override
  Map<String, PendingToolApproval> build() {
    ref.onDispose(() {
      for (final completer in _completers.values) {
        if (!completer.isCompleted) {
          completer.complete(ToolApprovalDecision.deny);
        }
      }
      _completers.clear();
    });
    return const {};
  }

  /// 发起一次工具权限确认并异步等待用户选择
  Future<ToolApprovalDecision> request({
    required String conversationId,
    required String toolName,
    required String argumentsJson,
  }) {
    // 若该会话此前存在未完成审批，先安全取消
    cancelForConversation(conversationId);
    final req = PendingToolApproval(
      id: _uuid.v4(),
      conversationId: conversationId,
      toolName: toolName,
      argumentsJson: argumentsJson,
    );
    final completer = Completer<ToolApprovalDecision>();
    _completers[conversationId] = completer;
    state = {...state, conversationId: req};
    return completer.future;
  }

  /// 用户点击「拒绝 / 允许 / 本会话始终允许」后回填结果
  void resolve(String conversationId, ToolApprovalDecision decision) {
    final completer = _completers.remove(conversationId);
    if (state.containsKey(conversationId)) {
      final next = Map<String, PendingToolApproval>.from(state)
        ..remove(conversationId);
      state = next;
    }
    if (completer != null && !completer.isCompleted) {
      completer.complete(decision);
    }
  }

  /// 中止生成或销毁时取消等待中的审批
  void cancelForConversation(String conversationId) {
    resolve(conversationId, ToolApprovalDecision.deny);
  }
}

final pendingToolApprovalProvider =
    NotifierProvider<
      PendingToolApprovalNotifier,
      Map<String, PendingToolApproval>
    >(PendingToolApprovalNotifier.new);

/// AI 生成中用户提交的待发送排队消息（默认等待当前回复结束自动发送；多步工具循环间隙自动注入；支持一键立即插队）
class QueuedUserMessage {
  const QueuedUserMessage({
    required this.id,
    required this.conversationId,
    required this.text,
    this.attachments = const [],
    this.skillIds = const [],
    required this.createdAt,
  });

  final String id;
  final String conversationId;
  final String text;
  final List<DraftAttachment> attachments;
  final List<String> skillIds;
  final DateTime createdAt;
}

/// 按会话 ID 管理待发送排队消息列表
class QueuedMessagesNotifier
    extends Notifier<Map<String, List<QueuedUserMessage>>> {
  @override
  Map<String, List<QueuedUserMessage>> build() => const {};

  /// 向指定会话的待发队列尾部追加一条消息
  void enqueue(QueuedUserMessage item) {
    final list = [...(state[item.conversationId] ?? const []), item];
    state = {...state, item.conversationId: List.unmodifiable(list)};
  }

  /// 移除并返回指定 ID 的排队消息
  QueuedUserMessage? remove(String conversationId, String itemId) {
    final current = state[conversationId];
    if (current == null || current.isEmpty) return null;
    QueuedUserMessage? removed;
    final next = <QueuedUserMessage>[];
    for (final item in current) {
      if (item.id == itemId && removed == null) {
        removed = item;
      } else {
        next.add(item);
      }
    }
    if (removed == null) return null;
    final nextMap = Map<String, List<QueuedUserMessage>>.from(state);
    if (next.isEmpty) {
      nextMap.remove(conversationId);
    } else {
      nextMap[conversationId] = List.unmodifiable(next);
    }
    state = nextMap;
    return removed;
  }

  /// 取出并清空指定会话的全部排队消息
  List<QueuedUserMessage> takeAll(String conversationId) {
    final current = state[conversationId];
    if (current == null || current.isEmpty) return const [];
    final nextMap = Map<String, List<QueuedUserMessage>>.from(state)
      ..remove(conversationId);
    state = nextMap;
    return current;
  }

  /// 清空指定会话的待发队列
  void clearForConversation(String conversationId) {
    if (!state.containsKey(conversationId)) return;
    final nextMap = Map<String, List<QueuedUserMessage>>.from(state)
      ..remove(conversationId);
    state = nextMap;
  }
}

final queuedMessagesProvider =
    NotifierProvider<
      QueuedMessagesNotifier,
      Map<String, List<QueuedUserMessage>>
    >(QueuedMessagesNotifier.new);

/// 正在执行 AI 标题生成的会话 ID 集合（用于侧边栏实时展示加载反馈并防止重复点击）
class GeneratingTitleIdsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  bool isGenerating(String conversationId) => state.contains(conversationId);

  void start(String conversationId) {
    if (!ref.mounted || state.contains(conversationId)) return;
    state = {...state, conversationId};
  }

  void finish(String conversationId) {
    if (!ref.mounted || !state.contains(conversationId)) return;
    state = state.where((id) => id != conversationId).toSet();
  }
}

final generatingTitleIdsProvider =
    NotifierProvider<GeneratingTitleIdsNotifier, Set<String>>(
      GeneratingTitleIdsNotifier.new,
    );

/// 工具执行前权限审批回调签名（返回 `true` 允许执行，`false` 拒绝；主要用于测试注入）
typedef ToolApprovalHandler =
    Future<bool> Function({
      required String toolName,
      required String argumentsJson,
    });

/// 可由 UI 壳层或测试注册的工具权限审批处理器（默认 `null` 表示使用内联 [pendingToolApprovalProvider]）
class ToolApprovalHandlerNotifier extends Notifier<ToolApprovalHandler?> {
  @override
  ToolApprovalHandler? build() => null;

  void setHandler(ToolApprovalHandler? handler) {
    if (!ref.mounted) return;
    state = handler;
  }
}

final toolApprovalHandlerProvider =
    NotifierProvider<ToolApprovalHandlerNotifier, ToolApprovalHandler?>(
      ToolApprovalHandlerNotifier.new,
    );

/// 标记是否已有前端 UI 挂载内联审批卡片（无头测试环境未挂载时自动放行，避免测试挂起）
class InlineApprovalUiAttachedNotifier extends Notifier<bool> {
  int _attachedCount = 0;

  @override
  bool build() => false;

  /// 记录一个内联审批宿主组件已挂载（支持多实例切换时不闪烁掉线）
  void attach() {
    if (!ref.mounted) return;
    _attachedCount++;
    if (!state) state = true;
  }

  /// 记录一个内联审批宿主组件已卸载
  void detach() {
    if (!ref.mounted) return;
    if (_attachedCount > 0) _attachedCount--;
    final next = _attachedCount > 0;
    if (state != next) state = next;
  }

  void setAttached(bool attached) {
    if (!ref.mounted) return;
    _attachedCount = attached ? 1 : 0;
    if (state != attached) state = attached;
  }
}

final inlineApprovalUiAttachedProvider =
    NotifierProvider<InlineApprovalUiAttachedNotifier, bool>(
      InlineApprovalUiAttachedNotifier.new,
    );

/// 估算当前会话激活分支的上下文 Token 占用（自动计入历史压缩摘要）
int estimateConversationContextTokens({
  required List<MessageEntity> allMessages,
  required ConversationParameters parameters,
  String? systemPrompt,
}) {
  var total = 0;
  if (systemPrompt != null && systemPrompt.trim().isNotEmpty) {
    total += TextUtils.estimateTokens(systemPrompt);
  }
  final activeNodes = ConversationBranchTree.resolveActivePath(
    allMessages: allMessages,
    branchState: parameters.branchState,
  );
  final activeMessages = activeNodes.map((n) => n.message).toList();

  var startIdx = 0;
  final summary = parameters.compressedContextSummary?.trim();
  final upToId = parameters.compressedUpToMessageId;
  if (summary != null &&
      summary.isNotEmpty &&
      upToId != null &&
      upToId.isNotEmpty) {
    final hitIdx = activeMessages.indexWhere((m) => m.id == upToId);
    if (hitIdx != -1) {
      total += TextUtils.estimateTokens(summary);
      startIdx = hitIdx + 1;
    }
  }

  for (var i = startIdx; i < activeMessages.length; i++) {
    final msg = activeMessages[i];
    if (msg.status == 'error') continue;
    total += TextUtils.estimateTokens(msg.plainText) + 12;
  }
  return total;
}

/// 按会话 ID 实时监听已落库的消息列表
final conversationMessagesProvider =
    StreamProvider.family<List<MessageEntity>, String>((ref, conversationId) {
      final db = ref.watch(appDatabaseProvider);
      return db.messageDao.watchMessagesByConversation(conversationId);
    });

/// 正在流式生成中的内存态消息快照（流结束后统一落库并从内存移除）
///
/// 流式输出期间仅在内存中高频更新，彻底杜绝旧版“每个 token 写一次 SQLite”引发的卡顿。
class StreamingMessageState {
  const StreamingMessageState({
    required this.conversationId,
    required this.messageId,
    required this.modelId,
    required this.providerId,
    required this.startedAt,
    this.parentMessageId,
    this.thinkingText = '',
    this.thinkingSignature,
    this.contentText = '',
    this.orderedBlocks = const [],
    this.toolCalls = const [],
    this.toolResults = const [],
    this.toolCallStartedAt = const {},
    this.citations = const [],
    this.thinkingStartedAt,
    this.thinkingDurationMs,
    this.isCurrentStepThinking = false,
    this.promptTokens,
    this.completionTokens,
  });

  final String conversationId;
  final String messageId;
  final String modelId;
  final String providerId;
  final DateTime startedAt;
  final String? parentMessageId;
  final String thinkingText;
  final String? thinkingSignature;
  final String contentText;

  /// 严格按时间先后排列的内容块（支持“思考 → 文本 → 工具调用 → 文本 → 工具调用”交错渲染）
  final List<MessageBlock> orderedBlocks;
  final List<ToolCallBlock> toolCalls;
  final List<ToolResultBlock> toolResults;

  /// 各工具调用的实际开始执行时间（用于执行中实时跳动耗时）
  final Map<String, DateTime> toolCallStartedAt;
  final List<CitationBlock> citations;
  final DateTime? thinkingStartedAt;
  final int? thinkingDurationMs;
  final bool isCurrentStepThinking;
  final int? promptTokens;
  final int? completionTokens;

  /// 当前是否正处于“思考中（本轮正文/工具尚未开始）”阶段
  bool get isThinkingActive =>
      isCurrentStepThinking ||
      (thinkingText.isNotEmpty &&
          contentText.isEmpty &&
          toolCalls.isEmpty &&
          thinkingDurationMs == null);

  /// 当前已累计的思考耗时（毫秒）
  int get currentThinkingElapsedMs {
    if (thinkingDurationMs != null) return thinkingDurationMs!;
    if (thinkingStartedAt == null) return 0;
    return DateTime.now().difference(thinkingStartedAt!).inMilliseconds;
  }

  /// 将当前内存态转为可渲染的 [MessageBlock] 列表
  List<MessageBlock> toBlocks() {
    if (orderedBlocks.isNotEmpty) {
      return [...orderedBlocks, ...citations];
    }
    return [
      if (thinkingText.isNotEmpty)
        ThinkingBlock(
          text: thinkingText,
          durationMs: currentThinkingElapsedMs,
          signature: thinkingSignature,
        ),
      if (contentText.isNotEmpty) TextBlock(text: contentText),
      ...citations,
    ];
  }

  StreamingMessageState copyWith({
    String? thinkingText,
    String? thinkingSignature,
    String? contentText,
    List<MessageBlock>? orderedBlocks,
    List<ToolCallBlock>? toolCalls,
    List<ToolResultBlock>? toolResults,
    Map<String, DateTime>? toolCallStartedAt,
    List<CitationBlock>? citations,
    DateTime? thinkingStartedAt,
    bool clearThinkingStartedAt = false,
    int? thinkingDurationMs,
    bool clearThinkingDurationMs = false,
    bool? isCurrentStepThinking,
    int? promptTokens,
    int? completionTokens,
  }) {
    return StreamingMessageState(
      conversationId: conversationId,
      messageId: messageId,
      modelId: modelId,
      providerId: providerId,
      startedAt: startedAt,
      parentMessageId: parentMessageId,
      thinkingText: thinkingText ?? this.thinkingText,
      thinkingSignature: thinkingSignature ?? this.thinkingSignature,
      contentText: contentText ?? this.contentText,
      orderedBlocks: orderedBlocks ?? this.orderedBlocks,
      toolCalls: toolCalls ?? this.toolCalls,
      toolResults: toolResults ?? this.toolResults,
      toolCallStartedAt: toolCallStartedAt ?? this.toolCallStartedAt,
      citations: citations ?? this.citations,
      thinkingStartedAt: clearThinkingStartedAt
          ? null
          : (thinkingStartedAt ?? this.thinkingStartedAt),
      thinkingDurationMs: clearThinkingDurationMs
          ? null
          : (thinkingDurationMs ?? this.thinkingDurationMs),
      isCurrentStepThinking:
          isCurrentStepThinking ?? this.isCurrentStepThinking,
      promptTokens: promptTokens ?? this.promptTokens,
      completionTokens: completionTokens ?? this.completionTokens,
    );
  }
}

/// 草稿态（新建空白会话前）的临时选择状态：待用模型、思考强度、关联助手与系统提示词
class ChatDraftState {
  const ChatDraftState({
    this.modelConfigId,
    this.assistantId,
    this.systemPromptOverride,
    this.parameters = const ConversationParameters(),
  });

  final String? modelConfigId;
  final String? assistantId;
  final String? systemPromptOverride;
  final ConversationParameters parameters;

  ChatDraftState copyWith({
    String? modelConfigId,
    bool clearModel = false,
    String? assistantId,
    bool clearAssistant = false,
    String? systemPromptOverride,
    bool clearSystemPrompt = false,
    ConversationParameters? parameters,
  }) {
    return ChatDraftState(
      modelConfigId: clearModel ? null : (modelConfigId ?? this.modelConfigId),
      assistantId: clearAssistant ? null : (assistantId ?? this.assistantId),
      systemPromptOverride: clearSystemPrompt
          ? null
          : (systemPromptOverride ?? this.systemPromptOverride),
      parameters: parameters ?? this.parameters,
    );
  }
}

/// 新建会话草稿配置管理器
class ChatDraftNotifier extends Notifier<ChatDraftState> {
  @override
  ChatDraftState build() => const ChatDraftState();

  void setModel(String? modelConfigId) {
    state = state.copyWith(
      modelConfigId: modelConfigId,
      clearModel: modelConfigId == null,
    );
  }

  void setThinkingEffort(ThinkingEffort effort) {
    state = state.copyWith(
      parameters: state.parameters.copyWith(thinkingEffort: effort),
    );
  }

  void setParameters(ConversationParameters parameters) {
    state = state.copyWith(parameters: parameters);
  }

  void setSystemPrompt(String? prompt) {
    final trimmed = prompt?.trim();
    state = state.copyWith(
      systemPromptOverride: trimmed,
      clearSystemPrompt: trimmed == null || trimmed.isEmpty,
    );
  }

  void applyAssistant(AssistantEntity assistant) {
    state = state.copyWith(
      assistantId: assistant.id,
      systemPromptOverride: assistant.systemPrompt,
      parameters: state.parameters.copyWith(
        temperature: assistant.temperature,
        clearTemperature: assistant.temperature == null,
        contextMessageLimit: assistant.contextMessageLimit,
        clearContextMessageLimit: assistant.contextMessageLimit == null,
        thinkingEffort: ThinkingEffort.fromStorage(assistant.thinkingEffort),
      ),
    );
  }

  void resetForNewChat() {
    state = ChatDraftState(
      modelConfigId: state.modelConfigId,
      parameters: ConversationParameters(
        thinkingEffort: state.parameters.thinkingEffort,
      ),
    );
  }
}

final chatDraftProvider = NotifierProvider<ChatDraftNotifier, ChatDraftState>(
  ChatDraftNotifier.new,
);

/// 全局对话流式调度控制器
///
/// 管理多会话并发流式生成状态（`Map<conversationId, StreamingMessageState>`）与取消令牌：
/// - 支持随时点击停止生成并保留已输出内容落库；
/// - 支持流式节流刷新（~32ms）避免超高速模型拖慢 UI 帧率；
/// - 支持重新生成、换模型重试、编辑历史用户消息并截断后续分支重发；
/// - 支持首轮对话完成后异步静默总结简短会话标题。
class ChatController extends Notifier<Map<String, StreamingMessageState>> {
  final Map<String, CancelToken> _cancelTokens = {};
  final Map<String, Timer> _throttleTimers = {};
  final Map<String, Future<void>> _activeInferences = {};
  final Map<String, int> _sendEpoch = {};
  final Map<String, Set<String>> _sessionApprovedTools = {};

  @override
  Map<String, StreamingMessageState> build() {
    ref.onDispose(() {
      for (final token in _cancelTokens.values) {
        if (!token.isCancelled) token.cancel('disposed');
      }
      _cancelTokens.clear();
      for (final timer in _throttleTimers.values) {
        timer.cancel();
      }
      _throttleTimers.clear();
      _activeInferences.clear();
      _sendEpoch.clear();
      _sessionApprovedTools.clear();
    });
    return const {};
  }

  /// 判断指定会话当前是否正在生成
  bool isStreaming(String? conversationId) =>
      conversationId != null && state.containsKey(conversationId);

  /// 主动中止指定会话的流式生成（并同步取消任何挂起中的工具权限审批）
  void stopGeneration(String conversationId) {
    final token = _cancelTokens[conversationId];
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
    ref
        .read(pendingToolApprovalProvider.notifier)
        .cancelForConversation(conversationId);
  }

  /// 解析当前会话生效的模型配置（优先会话绑定 -> 草稿选择 -> 全局默认模型）
  Future<ModelConfigEntity?> resolveActiveModel({
    ConversationEntity? conversation,
  }) async {
    final db = ref.read(appDatabaseProvider);
    final candidateIds = <String?>[
      conversation?.modelConfigId,
      ref.read(chatDraftProvider).modelConfigId,
    ];
    for (final id in candidateIds) {
      if (id == null || id.isEmpty) continue;
      final model = await db.providerDao.getModelById(id);
      if (model != null && model.enabled) {
        final provider = await db.providerDao.getProviderById(model.providerId);
        if (provider != null && provider.enabled) {
          return model;
        }
      }
    }
    return db.providerDao.getDefaultModel();
  }

  /// 切换当前会话的模型（或更新草稿模型）
  Future<void> selectModel(String modelConfigId) async {
    final activeId = ref.read(activeConversationIdProvider);
    ref.read(chatDraftProvider.notifier).setModel(modelConfigId);
    if (activeId != null) {
      await ref
          .read(appDatabaseProvider)
          .conversationDao
          .updateModelConfig(activeId, modelConfigId);
    }
  }

  /// 更新当前会话的系统提示词、关联助手或采样参数
  Future<void> updateConversationSettings({
    String? conversationId,
    String? systemPromptOverride,
    bool clearSystemPrompt = false,
    String? assistantId,
    required ConversationParameters parameters,
  }) async {
    if (conversationId == null) {
      final draft = ref.read(chatDraftProvider.notifier);
      draft.setParameters(parameters);
      if (clearSystemPrompt) {
        draft.setSystemPrompt(null);
      } else if (systemPromptOverride != null) {
        draft.setSystemPrompt(systemPromptOverride);
      }
      return;
    }

    final db = ref.read(appDatabaseProvider);
    final current = await db.conversationDao.getConversationById(
      conversationId,
    );
    if (current == null) return;

    await db.conversationDao.upsertConversation(
      current
          .toCompanion(true)
          .copyWith(
            assistantId: assistantId != null
                ? Value(assistantId)
                : const Value.absent(),
            systemPromptOverride: clearSystemPrompt
                ? const Value(null)
                : systemPromptOverride != null
                ? Value(
                    systemPromptOverride.trim().isEmpty
                        ? null
                        : systemPromptOverride.trim(),
                  )
                : const Value.absent(),
            parametersJson: Value(parameters.toJsonString()),
            updatedAt: Value(DateTime.now()),
          ),
    );
  }

  /// 发送用户消息（可附带多模态图片/PDF/文档附件）并流式请求模型回复
  ///
  /// - 若当前无激活会话则自动创建会话；发送失败（如未配置模型）抛出 [LlmException]；
  /// - 当当前会话正在生成且 [interrupt] 为 `false`（默认）时，新消息先进入 [queuedMessagesProvider] 排队，
  ///   在多步工具间隙自动中途注入，或在纯文本回复结束后自动依次发送；
  /// - 当 [interrupt] 为 `true`（点击「立即插队」或按 `Cmd/Ctrl+Shift+Enter`）时，立即中止旧流并马上发送。
  Future<void> sendMessage({
    required String text,
    List<DraftAttachment> attachments = const [],
    List<String> skillIds = const [],
    bool interrupt = false,
  }) async {
    final trimmed = text.trim();
    final allSkills = ref.read(skillsProvider);
    final resolvedSkills = <SkillConfig>[
      for (final s in allSkills)
        if (s.enabled && skillIds.contains(s.id)) s,
    ];
    if (trimmed.isEmpty && attachments.isEmpty && resolvedSkills.isEmpty) {
      return;
    }

    final db = ref.read(appDatabaseProvider);
    final attachmentStorage = ref.read(attachmentStorageProvider);
    var activeId = ref.read(activeConversationIdProvider);
    ConversationEntity? conversation = activeId == null
        ? null
        : await db.conversationDao.getConversationById(activeId);

    final model = await resolveActiveModel(conversation: conversation);
    if (model == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '尚未配置可用模型，请先前往设置添加服务商并启用模型',
      );
    }

    // 若当前会话正在生成中：默认入队等待，仅在用户显式“插队”时立即中止并等待旧流收尾
    if (activeId != null &&
        (isStreaming(activeId) || _activeInferences.containsKey(activeId))) {
      if (!interrupt) {
        ref
            .read(queuedMessagesProvider.notifier)
            .enqueue(
              QueuedUserMessage(
                id: _uuid.v4(),
                conversationId: activeId,
                text: trimmed,
                attachments: List.unmodifiable(attachments),
                skillIds: List.unmodifiable(resolvedSkills.map((s) => s.id)),
                createdAt: DateTime.now(),
              ),
            );
        return;
      }
      final epoch = (_sendEpoch[activeId] ?? 0) + 1;
      _sendEpoch[activeId] = epoch;
      stopGeneration(activeId);
      final prevInference = _activeInferences[activeId];
      if (prevInference != null) {
        try {
          await prevInference;
        } catch (_) {}
      }
      conversation = await db.conversationDao.getConversationById(activeId);
    }

    final initialTitleSource = trimmed.isNotEmpty
        ? trimmed
        : attachments.isNotEmpty
        ? attachments.first.fileName
        : '/${resolvedSkills.first.name}';
    final initialPlaceholder = _buildPlaceholderTitle(initialTitleSource);

    var isFirstRound = false;
    String? expectedAutoTitlePlaceholder;
    if (conversation == null) {
      isFirstRound = true;
      expectedAutoTitlePlaceholder = initialPlaceholder;
      final draft = ref.read(chatDraftProvider);
      final activeWorkspaceId = ref.read(activeWorkspaceIdProvider);
      final newId = _uuid.v4();
      final now = DateTime.now();
      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(
          id: newId,
          title: initialPlaceholder,
          modelConfigId: Value(model.id),
          assistantId: Value(draft.assistantId),
          systemPromptOverride: Value(draft.systemPromptOverride),
          parametersJson: Value(draft.parameters.toJsonString()),
          folderName: Value(activeWorkspaceId),
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );
      await ref.read(activeConversationIdProvider.notifier).select(newId);
      activeId = newId;
      conversation = await db.conversationDao.getConversationById(newId);
    } else {
      final existingMsgs = await db.messageDao.getMessagesByConversation(
        conversation.id,
      );
      isFirstRound = existingMsgs.isEmpty;
      if (isFirstRound &&
          (conversation.title == '新对话' || conversation.title == 'New Chat')) {
        expectedAutoTitlePlaceholder = conversation.title;
      }
      // 确保会话记录当前使用的模型 ID
      if (conversation.modelConfigId != model.id) {
        await db.conversationDao.updateModelConfig(conversation.id, model.id);
        conversation = await db.conversationDao.getConversationById(
          conversation.id,
        );
      }
    }

    // 1. 落盘附件到应用沙盒并写入用户消息与附件索引表，同时挂载到当前激活分支末尾
    final existingBeforeSend = await db.messageDao.getMessagesByConversation(
      conversation!.id,
    );
    var convParams = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    var branchState = convParams.branchState.materializeLinearParents(
      existingBeforeSend,
    );
    final activePathBefore = ConversationBranchTree.resolveActivePath(
      allMessages: existingBeforeSend,
      branchState: branchState,
    );
    final userParentId = activePathBefore.isEmpty
        ? null
        : activePathBefore.last.message.id;

    final userMessageId = _uuid.v4();
    final attachmentBlocks = <AttachmentBlock>[];
    final attachmentCompanions = <AttachmentsCompanion>[];
    for (final att in attachments) {
      final relativePath = await attachmentStorage.saveBytes(
        bytes: att.bytes,
        originalFileName: att.fileName,
      );
      attachmentBlocks.add(
        AttachmentBlock(
          attachmentId: att.id,
          fileName: att.fileName,
          mimeType: att.mimeType,
          sizeBytes: att.sizeBytes,
        ),
      );
      attachmentCompanions.add(
        AttachmentsCompanion.insert(
          id: att.id,
          messageId: userMessageId,
          fileName: att.fileName,
          mimeType: att.mimeType,
          sizeBytes: att.sizeBytes,
          relativePath: relativePath,
          extractedText: Value(att.extractedText),
          width: Value(att.width),
          height: Value(att.height),
        ),
      );
    }

    final skillBlocks = [
      for (final s in resolvedSkills)
        SkillBlock(skillId: s.id, skillName: s.name),
    ];

    final userBlocks = <MessageBlock>[
      ...attachmentBlocks,
      ...skillBlocks,
      if (trimmed.isNotEmpty) TextBlock(text: trimmed),
    ];
    await db.messageDao.upsertMessage(
      MessagesCompanion.insert(
        id: userMessageId,
        conversationId: conversation.id,
        role: 'user',
        blocksJson: Value(encodeMessageBlocks(userBlocks)),
        plainText: Value(extractPlainTextFromBlocks(userBlocks)),
        status: const Value('completed'),
        createdAt: Value(DateTime.now()),
      ),
    );
    if (attachmentCompanions.isNotEmpty) {
      await db.attachmentDao.upsertAttachments(attachmentCompanions);
    }

    branchState = branchState.attachMessage(
      messageId: userMessageId,
      parentId: userParentId,
    );
    conversation = await _saveBranchState(conversation, branchState);

    final convId = conversation.id;
    final myEpoch = (_sendEpoch[convId] ?? 0) + 1;
    _sendEpoch[convId] = myEpoch;

    // 若用户刚刚连续发送了多条消息，先等待前一条推理彻底退出，再由最新一条触发统一推理
    if (_activeInferences.containsKey(convId)) {
      stopGeneration(convId);
      try {
        await _activeInferences[convId];
      } catch (_) {}
      if (_sendEpoch[convId] != myEpoch) {
        return;
      }
      conversation =
          await db.conversationDao.getConversationById(convId) ?? conversation;
    }

    // 2. 启动流式推理（回复挂载在该用户消息节点下）
    final succeeded = await _runStreamingInference(
      conversation: conversation,
      model: model,
      parentMessageId: userMessageId,
    );

    // 3. 首轮对话结束后异步生成精简 AI 标题（仅当当前仍为默认占位标题时触发，保留用户提前自定义的标题）
    if (isFirstRound && expectedAutoTitlePlaceholder != null) {
      final fallbackTitle = TextUtils.truncate(
        initialTitleSource.replaceAll(RegExp(r'\s+'), ' ').trim(),
        24,
      );
      if (succeeded) {
        unawaited(
          _autoGenerateTitle(
            conversationId: conversation.id,
            fallbackModel: model,
            expectedCurrentTitle: expectedAutoTitlePlaceholder,
            fallbackTitle: fallbackTitle,
          ),
        );
      } else if (fallbackTitle.isNotEmpty) {
        // 若首轮请求失败/被取消，避免侧边栏长期停留在“新对话”，平滑回退为精简首句
        final latest = await db.conversationDao.getConversationById(
          conversation.id,
        );
        if (latest != null && latest.title == expectedAutoTitlePlaceholder) {
          await db.conversationDao.renameConversation(
            conversation.id,
            fallbackTitle,
          );
        }
      }
    }

    // 4. 若当前回复自然完成且排队队列中仍有待发消息，自动合并后继续发送
    if (succeeded) {
      final pendingQueued = ref
          .read(queuedMessagesProvider.notifier)
          .takeAll(convId);
      if (pendingQueued.isNotEmpty) {
        final mergedText = pendingQueued
            .map((e) => e.text.trim())
            .where((t) => t.isNotEmpty)
            .join('\n\n');
        final mergedAttachments = [
          for (final item in pendingQueued) ...item.attachments,
        ];
        final mergedSkillIds = {
          for (final item in pendingQueued) ...item.skillIds,
        }.toList();
        if (mergedText.isNotEmpty ||
            mergedAttachments.isNotEmpty ||
            mergedSkillIds.isNotEmpty) {
          unawaited(
            sendMessage(
              text: mergedText,
              attachments: mergedAttachments,
              skillIds: mergedSkillIds,
            ),
          );
        }
      }
    }
  }

  /// 将队列中的指定消息立即插队发送（中止当前生成并立刻发起新一轮推理）
  Future<void> sendQueuedMessageNow(
    String conversationId,
    String itemId,
  ) async {
    final removed = ref
        .read(queuedMessagesProvider.notifier)
        .remove(conversationId, itemId);
    if (removed == null) return;
    if (ref.read(activeConversationIdProvider) != conversationId) {
      await ref
          .read(activeConversationIdProvider.notifier)
          .select(conversationId);
    }
    await sendMessage(
      text: removed.text,
      attachments: removed.attachments,
      skillIds: removed.skillIds,
      interrupt: true,
    );
  }

  /// 手动触发 AI 重新生成指定会话的标题（供侧边栏右键/`...` 菜单调用），成功返回新标题；正在生成中时忽略重复触发
  Future<String?> regenerateConversationTitle(String conversationId) async {
    if (ref
        .read(generatingTitleIdsProvider.notifier)
        .isGenerating(conversationId)) {
      return null;
    }
    final db = ref.read(appDatabaseProvider);
    final conv = await db.conversationDao.getConversationById(conversationId);
    if (conv == null) return null;
    final fallbackModel = await resolveActiveModel(conversation: conv);
    if (fallbackModel == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '未找到可用模型，请先配置模型服务商',
      );
    }
    return _autoGenerateTitle(
      conversationId: conversationId,
      fallbackModel: fallbackModel,
      throwOnError: true,
    );
  }

  /// 切换指定分叉点到目标兄弟分支（保留全部历史版本，支持 `< 1 / 2 >` 自由来回切换）
  Future<void> switchBranch({
    required String conversationId,
    required String parentKey,
    required String targetMessageId,
  }) async {
    if (isStreaming(conversationId)) return;
    final db = ref.read(appDatabaseProvider);
    final conversation = await db.conversationDao.getConversationById(
      conversationId,
    );
    if (conversation == null) return;
    final allMessages = await db.messageDao.getMessagesByConversation(
      conversationId,
    );
    final params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    final nextBranch = params.branchState
        .materializeLinearParents(allMessages)
        .selectBranch(parentKey: parentKey, targetMessageId: targetMessageId);
    await _saveBranchState(conversation, nextBranch);
  }

  /// 重新生成指定的 AI 回复（保留旧版本作为兄弟分支，支持 `< 1 / 2 >` 切换及“换模型重试”）
  Future<void> regenerateMessage(
    MessageEntity assistantMessage, {
    ModelConfigEntity? overrideModel,
  }) async {
    final conversationId = assistantMessage.conversationId;
    if (isStreaming(conversationId)) return;

    final db = ref.read(appDatabaseProvider);
    var conversation = await db.conversationDao.getConversationById(
      conversationId,
    );
    if (conversation == null) return;

    final model =
        overrideModel ?? await resolveActiveModel(conversation: conversation);
    if (model == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '未找到可用模型，请检查服务商设置',
      );
    }

    // 固化已有分支树并找到该 AI 回复的父节点（不删除旧回复）
    final allMessages = await db.messageDao.getMessagesByConversation(
      conversationId,
    );
    final params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    final materialized = params.branchState.materializeLinearParents(
      allMessages,
    );
    final parentId = ConversationBranchTree.resolveParentId(
      allMessages: allMessages,
      branchState: materialized,
      messageId: assistantMessage.id,
    );
    conversation = await _saveBranchState(conversation, materialized);

    if (overrideModel != null && conversation.modelConfigId != model.id) {
      await db.conversationDao.updateModelConfig(conversationId, model.id);
      conversation =
          await db.conversationDao.getConversationById(conversationId) ??
          conversation;
    }

    await _runStreamingInference(
      conversation: conversation,
      model: model,
      parentMessageId: parentId,
    );
  }

  /// 编辑某条历史用户消息并重发（完整保留原消息及其历史回答分支，创建新兄弟版本 `< 2 / 2 >`）
  ///
  /// [keptAttachmentIds] 为 `null` 时默认保留原消息全部附件；传入列表时仅保留用户勾选保留的附件 ID。
  Future<void> editAndResendUserMessage(
    MessageEntity userMessage,
    String newText, {
    List<String>? keptAttachmentIds,
    List<String>? keptSkillIds,
  }) async {
    final trimmed = newText.trim();
    final oldAttachments = await ref
        .read(appDatabaseProvider)
        .attachmentDao
        .getAttachmentsByMessage(userMessage.id);
    final retainedAttachments = keptAttachmentIds == null
        ? oldAttachments
        : oldAttachments
              .where((a) => keptAttachmentIds.contains(a.id))
              .toList();
    final oldSkillBlocks = decodeMessageBlocks(
      userMessage.blocksJson,
    ).whereType<SkillBlock>().toList();
    final retainedSkills = keptSkillIds == null
        ? oldSkillBlocks
        : oldSkillBlocks
              .where((s) => keptSkillIds.contains(s.skillId))
              .toList();
    if (trimmed.isEmpty &&
        retainedAttachments.isEmpty &&
        retainedSkills.isEmpty) {
      return;
    }

    final conversationId = userMessage.conversationId;
    if (isStreaming(conversationId)) return;

    final db = ref.read(appDatabaseProvider);
    var conversation = await db.conversationDao.getConversationById(
      conversationId,
    );
    if (conversation == null) return;

    final model = await resolveActiveModel(conversation: conversation);
    if (model == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '未找到可用模型，请检查服务商设置',
      );
    }

    final allMessages = await db.messageDao.getMessagesByConversation(
      conversationId,
    );
    final params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    var branchState = params.branchState.materializeLinearParents(allMessages);
    final originalParentId = ConversationBranchTree.resolveParentId(
      allMessages: allMessages,
      branchState: branchState,
      messageId: userMessage.id,
    );

    // 创建全新用户消息兄弟节点，并按用户编辑状态复用保留的附件元数据
    final newUserMessageId = _uuid.v4();
    final clonedAttachmentBlocks = <AttachmentBlock>[];
    final clonedAttachmentCompanions = <AttachmentsCompanion>[];
    for (final att in retainedAttachments) {
      final clonedAttId = _uuid.v4();
      clonedAttachmentBlocks.add(
        AttachmentBlock(
          attachmentId: clonedAttId,
          fileName: att.fileName,
          mimeType: att.mimeType,
          sizeBytes: att.sizeBytes,
        ),
      );
      clonedAttachmentCompanions.add(
        AttachmentsCompanion.insert(
          id: clonedAttId,
          messageId: newUserMessageId,
          fileName: att.fileName,
          mimeType: att.mimeType,
          sizeBytes: att.sizeBytes,
          relativePath: att.relativePath,
          extractedText: Value(att.extractedText),
          width: Value(att.width),
          height: Value(att.height),
        ),
      );
    }

    final newBlocks = <MessageBlock>[
      ...clonedAttachmentBlocks,
      ...retainedSkills,
      if (trimmed.isNotEmpty) TextBlock(text: trimmed),
    ];
    await db.messageDao.upsertMessage(
      MessagesCompanion.insert(
        id: newUserMessageId,
        conversationId: conversationId,
        role: 'user',
        blocksJson: Value(encodeMessageBlocks(newBlocks)),
        plainText: Value(extractPlainTextFromBlocks(newBlocks)),
        status: const Value('completed'),
        createdAt: Value(DateTime.now()),
      ),
    );
    if (clonedAttachmentCompanions.isNotEmpty) {
      await db.attachmentDao.upsertAttachments(clonedAttachmentCompanions);
    }

    // 将新编辑的用户消息挂在同一父节点下并切换为激活分支（原用户消息与原 AI 回答完整保留）
    branchState = branchState.attachMessage(
      messageId: newUserMessageId,
      parentId: originalParentId,
    );
    conversation = await _saveBranchState(conversation, branchState);

    await _runStreamingInference(
      conversation: conversation,
      model: model,
      parentMessageId: newUserMessageId,
    );
  }

  /// 删除单条消息并同步清理其关联的沙盒附件文件与分支树节点
  Future<void> deleteMessage(String messageId) async {
    final db = ref.read(appDatabaseProvider);
    final storage = ref.read(attachmentStorageProvider);
    final existing = await db.messageDao.getMessageById(messageId);
    final attachments = await db.attachmentDao.getAttachmentsByMessage(
      messageId,
    );
    await db.messageDao.deleteMessage(messageId);

    // 仅清理不再被任何兄弟分支引用的沙盒附件文件
    final stillReferenced = await db.attachmentDao
        .getAllReferencedRelativePaths();
    for (final item in attachments) {
      if (!stillReferenced.contains(item.relativePath)) {
        await storage.deleteByRelativePath(item.relativePath);
      }
    }

    if (existing != null) {
      final conv = await db.conversationDao.getConversationById(
        existing.conversationId,
      );
      if (conv != null) {
        final params = ConversationParameters.fromJsonString(
          conv.parametersJson,
        );
        if (!params.branchState.isEmpty) {
          await _saveBranchState(
            conv,
            params.branchState.removeMessage(messageId),
          );
        }
      }
    }
  }

  /// 将最新分支树状态持久化到会话 `parametersJson`
  Future<ConversationEntity> _saveBranchState(
    ConversationEntity conversation,
    ConversationBranchState branchState,
  ) async {
    final db = ref.read(appDatabaseProvider);
    final latest =
        await db.conversationDao.getConversationById(conversation.id) ??
        conversation;
    final params = ConversationParameters.fromJsonString(
      latest.parametersJson,
    ).copyWith(branchState: branchState);
    await db.conversationDao.upsertConversation(
      latest
          .toCompanion(true)
          .copyWith(
            parametersJson: Value(params.toJsonString()),
            updatedAt: Value(DateTime.now()),
          ),
    );
    return await db.conversationDao.getConversationById(conversation.id) ??
        latest;
  }

  /// 将当前会话较早的对话轮次压缩为紧凑摘要（保留最近 4 条原始消息，不删除历史记录）
  ///
  /// 返回 `true` 表示已成功生成并写入压缩摘要；若消息过短无需压缩则返回 `false`。
  Future<bool> compactConversationContext(String conversationId) async {
    final db = ref.read(appDatabaseProvider);
    final conversation = await db.conversationDao.getConversationById(
      conversationId,
    );
    if (conversation == null) return false;

    final model = await resolveActiveModel(conversation: conversation);
    if (model == null) return false;
    final provider = await db.providerDao.getProviderById(model.providerId);
    if (provider == null) return false;

    final allMessages = await db.messageDao.getMessagesByConversation(
      conversationId,
    );
    final params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    final activeMessages =
        ConversationBranchTree.resolveActivePath(
              allMessages: allMessages,
              branchState: params.branchState,
            )
            .map((n) => n.message)
            .where((m) => m.status != 'error' && m.role != 'system')
            .toList();

    const keepRecentCount = 4;
    if (activeMessages.length <= keepRecentCount) return false;

    final toCompact = activeMessages.sublist(
      0,
      activeMessages.length - keepRecentCount,
    );
    final lastCompactedId = toCompact.last.id;

    // 拼接已有摘要与待压缩的历史对话
    final prevSummary = params.compressedContextSummary?.trim();
    var startIdx = 0;
    if (params.compressedUpToMessageId != null) {
      final hit = toCompact.indexWhere(
        (m) => m.id == params.compressedUpToMessageId,
      );
      if (hit != -1) startIdx = hit + 1;
    }
    if (startIdx >= toCompact.length) return false;

    final transcript = StringBuffer();
    if (prevSummary != null && prevSummary.isNotEmpty) {
      transcript.writeln('已有历史摘要：\n$prevSummary\n');
    }
    transcript.writeln('需要继续压缩的对话片段：');
    for (var i = startIdx; i < toCompact.length; i++) {
      final m = toCompact[i];
      final roleLabel = m.role == 'user' ? 'User' : 'Assistant';
      transcript.writeln(
        '$roleLabel: ${TextUtils.truncate(m.plainText, 1200)}',
      );
    }

    final runtimeConfig = await ref
        .read(providerServiceProvider)
        .buildRuntimeConfig(provider);
    final summaryRequest = LlmChatRequest(
      modelId: model.modelId,
      systemPrompt:
          '请将以下对话历史压缩为结构化、信息高密度的中文上下文摘要，务必保留：用户目标、关键事实与结论、文件路径/代码符号、约束条件及未完成事项。不要寒暄，直接输出摘要。',
      messages: [LlmMessageInput(role: 'user', text: transcript.toString())],
      maxOutputTokens: 1024,
      thinkingEffort: ThinkingEffort.off,
    );

    final buf = StringBuffer();
    await for (final event
        in ref
            .read(llmProtocolRegistryProvider)
            .streamChat(config: runtimeConfig, request: summaryRequest)) {
      if (event is ContentDeltaEvent) {
        buf.write(event.delta);
      }
    }

    final summaryText = buf.toString().trim();
    if (summaryText.isEmpty) return false;

    final latestConv =
        await db.conversationDao.getConversationById(conversationId) ??
        conversation;
    final latestParams =
        ConversationParameters.fromJsonString(
          latestConv.parametersJson,
        ).copyWith(
          compressedContextSummary: summaryText,
          compressedUpToMessageId: lastCompactedId,
        );
    await db.conversationDao.upsertConversation(
      latestConv
          .toCompanion(true)
          .copyWith(
            parametersJson: Value(latestParams.toJsonString()),
            updatedAt: Value(DateTime.now()),
          ),
    );
    return true;
  }

  /// 续写当前会话末尾未完成（已停止或中途出错）的 AI 回复（原地无缝续写，不产生多余的“继续”用户气泡）
  Future<void> continueLastAssistantMessage(String conversationId) async {
    if (isStreaming(conversationId)) return;

    final db = ref.read(appDatabaseProvider);
    var conversation = await db.conversationDao.getConversationById(
      conversationId,
    );
    if (conversation == null) return;

    final allMessages = await db.messageDao.getMessagesByConversation(
      conversationId,
    );
    if (allMessages.isEmpty) return;

    final params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    final materialized = params.branchState.materializeLinearParents(
      allMessages,
    );
    final activePath = ConversationBranchTree.resolveActivePath(
      allMessages: allMessages,
      branchState: materialized,
    );
    if (activePath.isEmpty) return;

    final lastMsg = activePath.last.message;
    if (lastMsg.role != 'assistant' ||
        (lastMsg.status != 'cancelled' && lastMsg.status != 'error')) {
      return;
    }

    final existingBlocks = decodeMessageBlocks(
      lastMsg.blocksJson,
    ).where((b) => b is! ErrorBlock).toList();
    final hasPartialContent = existingBlocks.any(
      (b) =>
          (b is TextBlock && b.text.trim().isNotEmpty) ||
          (b is ThinkingBlock && b.text.trim().isNotEmpty) ||
          b is ToolCallBlock,
    );

    if (!hasPartialContent) {
      await regenerateMessage(lastMsg);
      return;
    }

    final model = await resolveActiveModel(conversation: conversation);
    if (model == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '未找到可用模型，请检查服务商设置',
      );
    }

    final parentId = ConversationBranchTree.resolveParentId(
      allMessages: allMessages,
      branchState: materialized,
      messageId: lastMsg.id,
    );
    conversation = await _saveBranchState(conversation, materialized);

    await _runStreamingInference(
      conversation: conversation,
      model: model,
      parentMessageId: parentId,
      resumeMessage: lastMsg,
    );
  }

  /// 核心流式推理管线（支持自动压缩上下文、响应模式、显式 Skill、工作区目录工具、内联权限审批与中断续写）
  Future<bool> _runStreamingInference({
    required ConversationEntity conversation,
    required ModelConfigEntity model,
    String? parentMessageId,
    MessageEntity? resumeMessage,
  }) {
    final future = _runStreamingInferenceBody(
      conversation: conversation,
      model: model,
      parentMessageId: parentMessageId,
      resumeMessage: resumeMessage,
    );
    _activeInferences[conversation.id] = future;
    future.whenComplete(() {
      if (identical(_activeInferences[conversation.id], future)) {
        _activeInferences.remove(conversation.id);
      }
    });
    return future;
  }

  Future<bool> _runStreamingInferenceBody({
    required ConversationEntity conversation,
    required ModelConfigEntity model,
    String? parentMessageId,
    MessageEntity? resumeMessage,
  }) async {
    final db = ref.read(appDatabaseProvider);
    final provider = await db.providerDao.getProviderById(model.providerId);
    if (provider == null) {
      throw const LlmException(
        kind: LlmErrorKind.notFound,
        message: '所选模型关联的服务商不存在',
      );
    }

    final runtimeConfig = await ref
        .read(providerServiceProvider)
        .buildRuntimeConfig(provider);
    var params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    final systemPrompt = await _resolveSystemPrompt(conversation);

    // 仅沿当前分支祖先路径组装上下文（不混入其他兄弟分支的历史消息）
    final rawMessages = await db.messageDao.getMessagesByConversation(
      conversation.id,
    );
    final effectiveContextLimit = params.effectiveContextLimit(
      model.contextWindow,
    );

    // 估算上下文用量达到上限 80% 时默认自动静默压缩早期对话（无需额外开关）
    {
      final estimated = estimateConversationContextTokens(
        allMessages: rawMessages,
        parameters: params,
        systemPrompt: systemPrompt,
      );
      if (estimated >= (effectiveContextLimit * 0.80).round()) {
        try {
          final compacted = await compactConversationContext(conversation.id);
          if (compacted) {
            final refreshed = await db.conversationDao.getConversationById(
              conversation.id,
            );
            if (refreshed != null) {
              params = ConversationParameters.fromJsonString(
                refreshed.parametersJson,
              );
            }
          }
        } catch (err) {
          AppLogger.debug('自动压缩上下文失败，将直接继续对话: $err');
        }
      }
    }

    final branchHistory = parentMessageId != null
        ? ConversationBranchTree.resolvePathToMessage(
            allMessages: rawMessages,
            branchState: params.branchState,
            targetMessageId: parentMessageId,
          )
        : ConversationBranchTree.resolveActivePath(
            allMessages: rawMessages,
            branchState: params.branchState,
          ).map((n) => n.message).toList();

    var validHistory = branchHistory
        .where((m) => m.status != 'error' && m.role != 'system')
        .toList();

    // 若存在已压缩的历史上下文摘要，则仅携带摘要之后的增量消息
    String? compressedSummaryBlock;
    final summaryText = params.compressedContextSummary?.trim();
    final upToId = params.compressedUpToMessageId;
    if (summaryText != null &&
        summaryText.isNotEmpty &&
        upToId != null &&
        upToId.isNotEmpty) {
      final hitIdx = validHistory.indexWhere((m) => m.id == upToId);
      if (hitIdx != -1 && hitIdx + 1 < validHistory.length) {
        compressedSummaryBlock = '[历史对话压缩摘要]\n$summaryText';
        validHistory = validHistory.sublist(hitIdx + 1);
      }
    }

    final limit = params.contextMessageLimit;
    if (limit != null && limit > 0 && validHistory.length > limit) {
      validHistory = validHistory.sublist(validHistory.length - limit);
    }

    final llmMessages = <LlmMessageInput>[];
    for (final item in validHistory) {
      final converted = await _toLlmMessageInputAsync(item);
      // 合并连续的多条用户消息，确保支持 Anthropic / Gemini 等要求角色交替的协议
      if (converted.role == 'user' &&
          llmMessages.isNotEmpty &&
          llmMessages.last.role == 'user') {
        final prev = llmMessages.removeLast();
        final mergedText = [
          if (prev.text.isNotEmpty) prev.text,
          if (converted.text.isNotEmpty) converted.text,
        ].join('\n\n');
        llmMessages.add(
          LlmMessageInput(
            role: 'user',
            text: mergedText,
            attachments: [...prev.attachments, ...converted.attachments],
          ),
        );
      } else {
        llmMessages.add(converted);
      }
    }

    // 续写模式：向模型附带已生成半截回复与隐式续写指令（兼容全部 5 种协议，且不向历史插入“继续”用户气泡）
    final resumeBlocks = resumeMessage == null
        ? const <MessageBlock>[]
        : decodeMessageBlocks(
            resumeMessage.blocksJson,
          ).where((b) => b is! ErrorBlock).toList();
    if (resumeMessage != null) {
      final partialText = resumeBlocks
          .whereType<TextBlock>()
          .map((b) => b.text)
          .join('\n\n')
          .trim();
      if (partialText.isNotEmpty) {
        llmMessages.add(LlmMessageInput(role: 'assistant', text: partialText));
      }
      llmMessages.add(
        const LlmMessageInput(
          role: 'user',
          text: '请紧接你上一条未完成的回复继续输出剩余内容，直接从中断处续写，不要重复已经输出的内容。',
        ),
      );
    }

    // 始终尊重用户在模型选择器中设置的思考强度
    final effectiveEffort = params.thinkingEffort;

    final messageId = resumeMessage?.id ?? _uuid.v4();
    final startedAt = DateTime.now();
    final cancelToken = CancelToken();
    _cancelTokens[conversation.id] = cancelToken;
    var effectiveParentMessageId = parentMessageId;

    final thinkingBuf = StringBuffer();
    final contentBuf = StringBuffer();
    final signatureBuf = StringBuffer();
    final citations = <CitationBlock>[];
    final seenCitationUrls = <String>{};
    final allToolCalls = <ToolCallBlock>[];
    final allToolResults = <ToolResultBlock>[];
    final toolStartTimes = <String, DateTime>{};
    final committedBlocks = <MessageBlock>[];

    // 当前推理轮次的临时缓冲（用于保证“思考 → 文本 → 工具调用 → 文本 → 工具调用”严格按时间顺序落块）
    var stepThinkingBuf = StringBuffer();
    var stepSignatureBuf = StringBuffer();
    var stepTextBuf = StringBuffer();
    DateTime? stepThinkingStartedAt;
    int? stepThinkingDurationMs;
    var totalThinkingMs = 0;

    // 续写模式下预填充已有块，并将尾部 TextBlock 接入当前 stepTextBuf 实现无缝拼接
    if (resumeMessage != null && resumeBlocks.isNotEmpty) {
      for (final b in resumeBlocks) {
        switch (b) {
          case ThinkingBlock(:final text, :final durationMs, :final signature):
            thinkingBuf.write(text);
            if (signature != null) signatureBuf.write(signature);
            if (durationMs != null) totalThinkingMs += durationMs;
            committedBlocks.add(b);
          case TextBlock(:final text):
            if (contentBuf.isNotEmpty) contentBuf.write('\n\n');
            contentBuf.write(text);
            committedBlocks.add(b);
          case ToolCallBlock():
            allToolCalls.add(b);
            committedBlocks.add(b);
          case ToolResultBlock():
            allToolResults.add(b);
          case CitationBlock(:final url):
            if (seenCitationUrls.add(url)) citations.add(b);
          case AttachmentBlock() || SkillBlock() || ErrorBlock():
            break;
        }
      }
      if (committedBlocks.isNotEmpty && committedBlocks.last is TextBlock) {
        final tail = committedBlocks.removeLast() as TextBlock;
        stepTextBuf.write(tail.text);
      }
    }

    var draft = StreamingMessageState(
      conversationId: conversation.id,
      messageId: messageId,
      modelId: model.modelId,
      providerId: provider.id,
      startedAt: startedAt,
      parentMessageId: parentMessageId,
      thinkingText: thinkingBuf.toString(),
      thinkingSignature: signatureBuf.isEmpty ? null : signatureBuf.toString(),
      contentText: contentBuf.toString(),
      orderedBlocks: List.unmodifiable([
        ...committedBlocks,
        if (stepTextBuf.isNotEmpty) TextBlock(text: stepTextBuf.toString()),
      ]),
      toolCalls: List.unmodifiable(allToolCalls),
      toolResults: List.unmodifiable(allToolResults),
      citations: List.unmodifiable(citations),
      promptTokens: resumeMessage?.promptTokens,
      completionTokens: resumeMessage?.completionTokens,
    );
    _setStreamingState(conversation.id, draft, immediate: true);

    List<MessageBlock> buildLiveOrderedBlocks() {
      return List.unmodifiable([
        ...committedBlocks,
        if (stepThinkingBuf.isNotEmpty)
          ThinkingBlock(
            text: stepThinkingBuf.toString(),
            durationMs:
                stepThinkingDurationMs ??
                (stepThinkingStartedAt != null
                    ? DateTime.now()
                          .difference(stepThinkingStartedAt!)
                          .inMilliseconds
                    : null),
            signature: stepSignatureBuf.isEmpty
                ? null
                : stepSignatureBuf.toString(),
          ),
        if (stepTextBuf.isNotEmpty) TextBlock(text: stepTextBuf.toString()),
      ]);
    }

    void commitCurrentStepSegments() {
      if (stepThinkingBuf.isNotEmpty) {
        final duration =
            stepThinkingDurationMs ??
            (stepThinkingStartedAt != null
                ? DateTime.now()
                      .difference(stepThinkingStartedAt!)
                      .inMilliseconds
                : null);
        if (duration != null) totalThinkingMs += duration;
        committedBlocks.add(
          ThinkingBlock(
            text: stepThinkingBuf.toString(),
            durationMs: duration,
            signature: stepSignatureBuf.isEmpty
                ? null
                : stepSignatureBuf.toString(),
          ),
        );
      }
      if (stepTextBuf.isNotEmpty) {
        committedBlocks.add(TextBlock(text: stepTextBuf.toString()));
      }
      stepThinkingBuf = StringBuffer();
      stepSignatureBuf = StringBuffer();
      stepTextBuf = StringBuffer();
      stepThinkingStartedAt = null;
      stepThinkingDurationMs = null;
    }

    var finalStatus = 'completed';
    ErrorBlock? errorBlock;

    try {
      // 解析当前会话所属工作区的本地文件夹列表（若会话未绑定特定工作区，兜底使用当前选中的工作区目录，并确保持久书签权限已激活）
      var workspaceDirs = const <String>[];
      final workspaceId =
          (conversation.folderName != null &&
              conversation.folderName!.isNotEmpty)
          ? conversation.folderName
          : ref.read(activeWorkspaceIdProvider);
      if (workspaceId != null && workspaceId.isNotEmpty) {
        for (final ws in ref.read(workspacesProvider)) {
          if (ws.id == workspaceId && ws.hasDirectory) {
            workspaceDirs = ws.directoryPaths;
            break;
          }
        }
      }
      if (workspaceDirs.isNotEmpty) {
        await ref
            .read(folderBookmarkServiceProvider)
            .ensureAccessAll(workspaceDirs);
      }

      String? workspacePromptSection;
      if (workspaceDirs.length == 1) {
        workspacePromptSection =
            '当前工作区本地目录：${workspaceDirs.first}\n'
            '可用文件工具：`workspace_list_files`（广度优先列目录）、`workspace_read_file`（单次默认读 500 行）、`workspace_search_files`（同时匹配文件名与正文）、`workspace_write_file`。\n'
            '执行规范：\n'
            '1. 调用工具前不要输出“Let me check / 让我看看”等冗长英文或中文过程旁白，直接发起工具调用；\n'
            '2. 需要查看多个文件时优先在同一轮并行调用，尽量在 1~4 轮内完成核心信息收集，不要盲目遍历整个仓库；\n'
            '3. 读到目标文档或关键代码后立即停止调用工具，直接用与用户相同的语言给出结构清晰、有深度的最终回答与建议。';
      } else if (workspaceDirs.length > 1) {
        final lines = [
          for (var i = 0; i < workspaceDirs.length; i++)
            '${i + 1}. ${workspaceDirs[i]}',
        ].join('\n');
        workspacePromptSection =
            '当前工作区已关联多个本地目录（首项为默认目录）：\n$lines\n'
            '可用文件工具：`workspace_list_files`、`workspace_read_file`（单次默认读 500 行）、`workspace_search_files`、`workspace_write_file`（可通过可选参数 `workspace_root` 指定目录或传绝对路径）。\n'
            '执行规范：\n'
            '1. 调用工具前不要输出“Let me check / 让我看看”等过程旁白，直接发起工具调用；\n'
            '2. 尽量在 1~4 轮内并行收集核心信息，不要逐个翻遍仓库；\n'
            '3. 获取关键信息后立即停止调工具，用与用户相同的语言输出完整最终结论。';
      }

      // 1. 组装系统提示词：原系统提示词 + 工作区目录 + 压缩历史摘要 + 响应模式指令 + 本轮已选技能正文 + 可用技能目录
      final allSkills = ref.read(skillsProvider);
      final latestUserSkills = <String>{...params.activeSkillIds};
      for (final msg in validHistory.reversed) {
        if (msg.role == 'user') {
          for (final sb in decodeMessageBlocks(
            msg.blocksJson,
          ).whereType<SkillBlock>()) {
            latestUserSkills.add(sb.skillId);
          }
          break;
        }
      }
      final selectedSkills = allSkills
          .where((s) => s.enabled && latestUserSkills.contains(s.id))
          .toList();
      final otherSkills = allSkills
          .where((s) => s.enabled && !latestUserSkills.contains(s.id))
          .toList();

      final promptSections = <String>[
        if (systemPrompt != null && systemPrompt.trim().isNotEmpty)
          systemPrompt.trim(),
        ?workspacePromptSection,
        ?compressedSummaryBlock,
        if (params.responseMode == ChatResponseMode.answerOnly)
          '当前处于【仅回答模式】：请直接基于已有信息清晰作答，不要调用任何外部工具或执行操作。',
        if (params.responseMode == ChatResponseMode.plan)
          '当前处于【计划模式】：请先分析需求、梳理关键约束并输出清晰的分步实施计划，不要执行修改、写入或创建类工具操作。',
        for (final skill in selectedSkills)
          '### 已启用技能：${skill.name}\n${skill.instructions}',
      ];
      if (params.responseMode != ChatResponseMode.answerOnly) {
        final skillsPrompt = BuiltinAgentToolsService.buildSkillsPromptSection(
          otherSkills,
        );
        if (skillsPrompt != null && skillsPrompt.isNotEmpty) {
          promptSections.add(skillsPrompt);
        }
      }
      final effectiveSystemPrompt = promptSections.isEmpty
          ? null
          : promptSections.join('\n\n');

      final enableWebTools =
          params.enableWebSearch &&
          params.responseMode != ChatResponseMode.answerOnly;
      final enableNativeSearch = enableWebTools && model.supportsWebSearch;

      // 2. 组装可用工具列表（仅回答模式禁用工具；计划模式过滤写入/变更类工具；兼容旧库默认 supportsTools=false 的对话模型）
      final builtinToolsService = ref.read(builtinAgentToolsServiceProvider);
      var llmTools = const <LlmToolDefinition>[];
      var toolServerMap = const <String, McpServerConfig>{};

      Future<void> refreshAvailableTools() async {
        final lowerModelId = model.modelId.toLowerCase();
        final isNonChatModel =
            lowerModelId.contains('embedding') ||
            lowerModelId.contains('whisper') ||
            lowerModelId.contains('tts') ||
            lowerModelId.contains('dall-e');
        if (isNonChatModel ||
            params.responseMode == ChatResponseMode.answerOnly) {
          llmTools = const [];
          toolServerMap = const {};
          return;
        }
        var builtinDefs = builtinToolsService.getToolDefinitions(
          enableWebTools: enableWebTools,
          workspaceDirectories: workspaceDirs,
        );
        if (params.responseMode == ChatResponseMode.plan) {
          builtinDefs = builtinDefs
              .where((t) => !_isRiskyOrMutatingTool(t.name))
              .toList();
        }
        final mcpServers = ref.read(mcpServersProvider);
        if (mcpServers.any((s) => s.enabled)) {
          final discovered = await ref
              .read(mcpClientServiceProvider)
              .discoverAllTools(mcpServers, cancelToken: cancelToken);
          toolServerMap = discovered.toolServerMap;
          final mcpDefs = discovered.tools
              .map((t) => t.toLlmToolDefinition())
              .where(
                (t) =>
                    params.responseMode != ChatResponseMode.plan ||
                    !_isRiskyOrMutatingTool(t.name),
              )
              .toList();
          llmTools = [...builtinDefs, ...mcpDefs];
        } else {
          toolServerMap = const {};
          llmTools = builtinDefs;
        }
      }

      await refreshAvailableTools();

      // 3. 流式推理 + 内置/MCP 多步工具调用循环（只读结果去重缓存 + 多步周期环路检测 + 1次软拦截引导 + 硬熔断强制总结 + 空回复兜底）
      final workingMessages = List<LlmMessageInput>.from(llmMessages);
      const maxToolSteps = 10;
      const dedupToolNoticeJson =
          '{"status":"already_executed","note":"该只读工具已在本轮以相同参数执行过且工作区文件未变更，完整结果已在上方上下文中。请勿重复调用，直接复用已有结果回答用户，或仅针对尚未查看的新目标调用工具。"}';
      final executedReadOnlySignatures = <String>{};
      final seenStepSignatures = <String>{};
      final stepSignatureHistory = <String>[];
      final usedCallIds = <String>{};
      var duplicateInterceptCount = 0;
      var forceFinalSynthesis = false;
      var synthesisPromptInjected = false;

      for (var step = 0; step < maxToolSteps; step++) {
        final isFinalSynthesisStep =
            forceFinalSynthesis || step == maxToolSteps - 1;
        // 到达最终总结步且已经执行过工具时，显式告知模型停止查文件并立刻输出最终回答（避免模型继续写“Let me check...”后空手结束）
        if (isFinalSynthesisStep &&
            allToolCalls.isNotEmpty &&
            !synthesisPromptInjected) {
          synthesisPromptInjected = true;
          workingMessages.add(
            const LlmMessageInput(
              role: 'user',
              text:
                  '【系统提示】工具信息收集已结束，现在禁止再调用任何工具或输出“Let me check / 让我继续查看”等过程旁白。请立刻基于以上已获取的全部文件与工具结果，用用户的语言直接输出完整、结构清晰的最终回答与建议。',
            ),
          );
        }

        // 注意：当 workingMessages 已含 role=tool 历史时仍需保留 tools 定义，改用 toolChoice: 'none' 禁用继续调用工具以兼容 OpenAI/DeepSeek/Anthropic 规范
        final request = LlmChatRequest(
          modelId: model.modelId,
          messages: workingMessages,
          systemPrompt: effectiveSystemPrompt,
          temperature: params.temperature,
          topP: params.topP,
          maxOutputTokens: params.maxOutputTokens ?? model.maxOutputTokens,
          thinkingEffort: effectiveEffort,
          enableWebSearch: isFinalSynthesisStep ? false : enableNativeSearch,
          tools: llmTools,
          toolChoice: (isFinalSynthesisStep && llmTools.isNotEmpty)
              ? 'none'
              : null,
        );

        final stepToolBuilders = <int, _ToolCallAccumulator>{};
        final activeSlotByRawIndex = <int, int>{};
        var nextSyntheticToolIndex = 1000;
        String? stepFinishReason;
        final contentLenBeforeStep = contentBuf.length;
        stepThinkingBuf = StringBuffer();
        stepSignatureBuf = StringBuffer();
        if (step > 0 || resumeMessage == null) {
          stepTextBuf = StringBuffer();
        }
        stepThinkingStartedAt = null;
        stepThinkingDurationMs = null;

        // 若尚未收到任何有效流事件即遇到连接断开/重置（常见于复用半关闭长连接），自动静默重试一次
        for (var attempt = 0; attempt < 2; attempt++) {
          var receivedAnyPayload = false;
          try {
            final stream = ref
                .read(llmProtocolRegistryProvider)
                .streamChat(
                  config: runtimeConfig,
                  request: request,
                  cancelToken: cancelToken,
                );

            await for (final event in stream) {
              switch (event) {
                case ThinkingDeltaEvent(:final delta, :final signature):
                  receivedAnyPayload = true;
                  if (delta.isNotEmpty) {
                    stepThinkingStartedAt ??= DateTime.now();
                    thinkingBuf.write(delta);
                    stepThinkingBuf.write(delta);
                  }
                  if (signature != null && signature.isNotEmpty) {
                    signatureBuf.write(signature);
                    stepSignatureBuf.write(signature);
                  }
                  draft = draft.copyWith(
                    thinkingStartedAt: stepThinkingStartedAt,
                    clearThinkingDurationMs: true,
                    isCurrentStepThinking: true,
                    thinkingText: thinkingBuf.toString(),
                    thinkingSignature: signatureBuf.isEmpty
                        ? null
                        : signatureBuf.toString(),
                    orderedBlocks: buildLiveOrderedBlocks(),
                  );
                  _setStreamingState(conversation.id, draft);

                case ContentDeltaEvent(:final delta):
                  if (delta.isEmpty) continue;
                  receivedAnyPayload = true;
                  final transitioned =
                      stepThinkingStartedAt != null &&
                      stepThinkingDurationMs == null;
                  if (transitioned) {
                    stepThinkingDurationMs = DateTime.now()
                        .difference(stepThinkingStartedAt!)
                        .inMilliseconds;
                  }
                  stepTextBuf.write(delta);
                  if (contentBuf.isNotEmpty &&
                      stepTextBuf.length == delta.length) {
                    contentBuf.write('\n\n');
                  }
                  contentBuf.write(delta);
                  draft = draft.copyWith(
                    thinkingDurationMs: stepThinkingDurationMs,
                    isCurrentStepThinking: false,
                    contentText: contentBuf.toString(),
                    orderedBlocks: buildLiveOrderedBlocks(),
                  );
                  _setStreamingState(
                    conversation.id,
                    draft,
                    immediate: transitioned,
                  );

                case CitationEvent(:final title, :final url, :final snippet):
                  if (seenCitationUrls.add(url)) {
                    citations.add(
                      CitationBlock(title: title, url: url, snippet: snippet),
                    );
                    draft = draft.copyWith(
                      citations: List.unmodifiable(citations),
                    );
                    _setStreamingState(conversation.id, draft);
                  }

                case UsageEvent(:final promptTokens, :final completionTokens):
                  draft = draft.copyWith(
                    promptTokens: promptTokens ?? draft.promptTokens,
                    completionTokens:
                        completionTokens ?? draft.completionTokens,
                  );

                case ToolCallDeltaEvent(
                  :final index,
                  :final id,
                  :final name,
                  :final argumentsDelta,
                ):
                  receivedAnyPayload = true;
                  if (stepThinkingStartedAt != null &&
                      stepThinkingDurationMs == null) {
                    stepThinkingDurationMs = DateTime.now()
                        .difference(stepThinkingStartedAt!)
                        .inMilliseconds;
                  }
                  // 兼容部分中转接口并行调用多个工具时省略 index（全落到 0）的情况：
                  // 通过 activeSlotByRawIndex 记住当前 raw index 映射到的独立槽位，确保后续不含 id 的参数分片不会错拼回槽位 0
                  var targetIdx = activeSlotByRawIndex[index] ?? index;
                  final existing = stepToolBuilders[targetIdx];
                  if (existing != null &&
                      id != null &&
                      id.isNotEmpty &&
                      existing.id.isNotEmpty &&
                      existing.id != id) {
                    targetIdx = nextSyntheticToolIndex++;
                    activeSlotByRawIndex[index] = targetIdx;
                  } else {
                    activeSlotByRawIndex.putIfAbsent(index, () => targetIdx);
                  }
                  final acc = stepToolBuilders.putIfAbsent(
                    targetIdx,
                    () => _ToolCallAccumulator(),
                  );
                  if (id != null && id.isNotEmpty) acc.id = id;
                  if (name != null && name.isNotEmpty) acc.name = name;
                  if (argumentsDelta.isNotEmpty) {
                    acc.argumentsBuf.write(argumentsDelta);
                  }

                case DoneEvent(:final finishReason):
                  stepFinishReason = finishReason;
                  break;
              }
            }
            break;
          } on LlmException catch (err) {
            if (attempt == 0 &&
                !receivedAnyPayload &&
                !cancelToken.isCancelled &&
                err.kind == LlmErrorKind.network) {
              AppLogger.warning(
                '流式首包前连接波动，自动重试一次: ${err.rawDetail ?? err.message}',
              );
              await Future<void>.delayed(const Duration(milliseconds: 300));
              continue;
            }
            rethrow;
          }
        }

        AppLogger.debug(
          '[Agent] step=$step toolCalls=${stepToolBuilders.length} textLen=${stepTextBuf.length} thinkingLen=${stepThinkingBuf.length} finish=$stepFinishReason',
        );

        // 若本轮没有工具调用（或已处于强制总结步）：检查是否跑过工具却完全没输出正文，若是则补发一次最终总结请求兜底
        if (stepToolBuilders.isEmpty ||
            isFinalSynthesisStep ||
            llmTools.isEmpty) {
          if (!isFinalSynthesisStep &&
              allToolCalls.isNotEmpty &&
              stepTextBuf.isEmpty &&
              contentBuf.isEmpty &&
              !cancelToken.isCancelled) {
            forceFinalSynthesis = true;
            workingMessages.add(
              const LlmMessageInput(
                role: 'user',
                text: '请基于上述已获取的工具与文件内容，直接给出清晰、完整的最终分析和回答。',
              ),
            );
            continue;
          }
          break;
        }

        final sortedIndexes = stepToolBuilders.keys.toList()..sort();
        final stepCalls = <ToolCallBlock>[];
        for (final idx in sortedIndexes) {
          final acc = stepToolBuilders[idx]!;
          if (acc.name.isEmpty) continue;
          // 保障同一轮多步调用中每个 tool_call_id 全局唯一，防止部分中转接口每轮复用 "call_0" 导致上下文与 UI 错位
          final rawId = acc.id.trim();
          final uniqueCallId = (rawId.isNotEmpty && usedCallIds.add(rawId))
              ? rawId
              : 'call_${step}_${idx}_${_uuid.v4().substring(0, 8)}';
          usedCallIds.add(uniqueCallId);
          stepCalls.add(
            ToolCallBlock(
              callId: uniqueCallId,
              toolName: acc.name,
              argumentsJson: acc.argumentsBuf.isEmpty
                  ? '{}'
                  : acc.argumentsBuf.toString(),
            ),
          );
        }
        if (stepCalls.isEmpty) break;

        // 规范化本轮每个工具调用签名，识别：
        // 1) 已在本轮执行过且期间无写入变更的只读工具重复调用（含同批内部重复）
        // 2) 跨步完整重复（如 A -> B -> C -> A）及周期性循环（如 A -> B -> A -> B）
        final stepCallSignatures = [
          for (final c in stepCalls)
            canonicalizeToolCallSignature(c.toolName, c.argumentsJson),
        ];
        final seenInThisBatch = <String>{};
        final isDuplicateCall = <bool>[];
        for (var i = 0; i < stepCalls.length; i++) {
          final call = stepCalls[i];
          final sig = stepCallSignatures[i];
          final isReadOnly = _isCacheableReadOnlyTool(call.toolName);
          final dup =
              isReadOnly &&
              (executedReadOnlySignatures.contains(sig) ||
                  !seenInThisBatch.add(sig));
          isDuplicateCall.add(dup);
        }
        final allCallsAreCachedDuplicates = isDuplicateCall.every((d) => d);
        final currentStepSignature = ([
          ...stepCallSignatures,
        ]..sort()).join('|');
        final isRepeatedStep = seenStepSignatures.contains(
          currentStepSignature,
        );
        final isCyclicStep = hasRepeatingToolCycle([
          ...stepSignatureHistory,
          currentStepSignature,
        ]);

        if (allCallsAreCachedDuplicates || isRepeatedStep || isCyclicStep) {
          // 清理本轮伴随重复调用产出的过渡旁白，避免污染最终回答
          if (contentBuf.length > contentLenBeforeStep) {
            final prevContent = contentBuf.toString().substring(
              0,
              contentLenBeforeStep,
            );
            contentBuf
              ..clear()
              ..write(prevContent);
          }
          final shouldHardBreak =
              duplicateInterceptCount >= 1 ||
              isCyclicStep ||
              step >= maxToolSteps - 2;
          if (shouldHardBreak) {
            AppLogger.warning(
              '检测到重复/循环工具调用，已触发硬熔断并强制输出最终总结: $currentStepSignature',
            );
            stepTextBuf = StringBuffer();
            stepThinkingBuf = StringBuffer();
            stepSignatureBuf = StringBuffer();
            stepThinkingStartedAt = null;
            stepThinkingDurationMs = null;
            draft = draft.copyWith(
              isCurrentStepThinking: false,
              clearThinkingStartedAt: true,
              clearThinkingDurationMs: true,
              contentText: contentBuf.toString(),
              orderedBlocks: List.unmodifiable(committedBlocks),
            );
            _setStreamingState(conversation.id, draft, immediate: true);
            forceFinalSynthesis = true;
            continue;
          }

          // 首次整步重复只读调用：不重跑磁盘/网络、不渲染重复工具卡片，仅通过紧凑 tool 响应软拦截引导模型直接作答或查询新目标
          duplicateInterceptCount++;
          AppLogger.warning(
            '拦截到重复只读工具调用（第 $duplicateInterceptCount 次，已跳过重跑并提示模型复用上下文）: $currentStepSignature',
          );
          final stepThinkingForContext = stepThinkingBuf.toString();
          final stepSignatureForContext = stepSignatureBuf.toString();
          stepTextBuf = StringBuffer();
          commitCurrentStepSegments();
          draft = draft.copyWith(
            isCurrentStepThinking: false,
            clearThinkingStartedAt: true,
            clearThinkingDurationMs: true,
            contentText: contentBuf.toString(),
            orderedBlocks: List.unmodifiable(committedBlocks),
          );
          _setStreamingState(conversation.id, draft, immediate: true);

          workingMessages.add(
            LlmMessageInput(
              role: 'assistant',
              text: '',
              thinkingText: stepThinkingForContext.isEmpty
                  ? null
                  : stepThinkingForContext,
              thinkingSignature: stepSignatureForContext.isEmpty
                  ? null
                  : stepSignatureForContext,
              toolCalls: [
                for (final tc in stepCalls)
                  LlmToolCallInput(
                    id: tc.callId,
                    name: tc.toolName,
                    argumentsJson: tc.argumentsJson,
                  ),
              ],
            ),
          );
          for (final tc in stepCalls) {
            workingMessages.add(
              LlmMessageInput(
                role: 'tool',
                text: dedupToolNoticeJson,
                toolCallId: tc.callId,
                toolName: tc.toolName,
              ),
            );
          }
          continue;
        }

        // 先将本轮工具调用之前产生的思考/正文文本固化在时间线前部，再仅追加尚未执行过的新工具调用块到 UI
        final visibleCalls = <ToolCallBlock>[
          for (var i = 0; i < stepCalls.length; i++)
            if (!isDuplicateCall[i]) stepCalls[i],
        ];
        final stepTextForContext = stepTextBuf.toString();
        final stepThinkingForContext = stepThinkingBuf.toString();
        final stepSignatureForContext = stepSignatureBuf.toString();
        commitCurrentStepSegments();
        allToolCalls.addAll(visibleCalls);
        committedBlocks.addAll(visibleCalls);
        draft = draft.copyWith(
          isCurrentStepThinking: false,
          clearThinkingStartedAt: true,
          clearThinkingDurationMs: true,
          toolCalls: List.unmodifiable(allToolCalls),
          orderedBlocks: List.unmodifiable(committedBlocks),
        );
        _setStreamingState(conversation.id, draft, immediate: true);

        // 将本轮 assistant 工具调用追加进上下文（同步保留 reasoning_content 与 thinkingSignature，兼容 DeepSeek / Claude 思考模式续写）
        workingMessages.add(
          LlmMessageInput(
            role: 'assistant',
            text: stepTextForContext,
            thinkingText: stepThinkingForContext.isEmpty
                ? null
                : stepThinkingForContext,
            thinkingSignature: stepSignatureForContext.isEmpty
                ? null
                : stepSignatureForContext,
            toolCalls: [
              for (final tc in stepCalls)
                LlmToolCallInput(
                  id: tc.callId,
                  name: tc.toolName,
                  argumentsJson: tc.argumentsJson,
                ),
            ],
          ),
        );

        // 逐个执行内置 Agent 工具或外部 MCP 工具并将结果回填至上下文（遵循当前会话权限模式 + 本会话白名单）
        final mcpClient = ref.read(mcpClientServiceProvider);
        final approvalHandler = ref.read(toolApprovalHandlerProvider);
        final inlineUiAttached = ref.read(inlineApprovalUiAttachedProvider);
        final sessionAllowed = _sessionApprovedTools.putIfAbsent(
          conversation.id,
          () => <String>{},
        );
        var shouldRefreshMcpTools = false;
        var executedMutatingToolInStep = false;
        var allExecutedSucceeded = true;
        for (var callIdx = 0; callIdx < stepCalls.length; callIdx++) {
          if (cancelToken.isCancelled) break;
          final tc = stepCalls[callIdx];
          final callSig = stepCallSignatures[callIdx];

          // 混合并行批次中的重复只读子调用：直接返回去重提示，不重复读写磁盘也不污染上下文
          if (isDuplicateCall[callIdx]) {
            workingMessages.add(
              LlmMessageInput(
                role: 'tool',
                text: dedupToolNoticeJson,
                toolCallId: tc.callId,
                toolName: tc.toolName,
              ),
            );
            continue;
          }

          Map<String, dynamic> parsedArgs = const {};
          try {
            final decoded = jsonDecode(tc.argumentsJson);
            if (decoded is Map<String, dynamic>) parsedArgs = decoded;
          } catch (_) {}

          final isBuiltin = builtinToolsService.isBuiltinTool(tc.toolName);
          final needsApproval =
              !sessionAllowed.contains(tc.toolName) &&
              _requiresUserApproval(
                mode: params.permissionMode,
                toolName: tc.toolName,
                isBuiltin: isBuiltin,
              );

          McpToolExecutionResult execResult;
          if (needsApproval) {
            var allowed = true;
            if (approvalHandler != null) {
              allowed = await approvalHandler(
                toolName: tc.toolName,
                argumentsJson: tc.argumentsJson,
              );
            } else if (inlineUiAttached) {
              final decision = await ref
                  .read(pendingToolApprovalProvider.notifier)
                  .request(
                    conversationId: conversation.id,
                    toolName: tc.toolName,
                    argumentsJson: tc.argumentsJson,
                  );
              if (decision == ToolApprovalDecision.allowSession) {
                sessionAllowed.add(tc.toolName);
                allowed = true;
              } else {
                allowed = decision == ToolApprovalDecision.allowOnce;
              }
            }
            if (cancelToken.isCancelled) break;
            if (!allowed) {
              allExecutedSucceeded = false;
              execResult = const McpToolExecutionResult(
                content: '用户拒绝了该工具的执行请求。',
                isError: true,
              );
              final resultBlock = ToolResultBlock(
                callId: tc.callId,
                toolName: tc.toolName,
                content: execResult.content,
                isError: true,
                durationMs: 0,
              );
              allToolResults.add(resultBlock);
              draft = draft.copyWith(
                toolResults: List.unmodifiable(allToolResults),
              );
              _setStreamingState(conversation.id, draft, immediate: true);
              workingMessages.add(
                LlmMessageInput(
                  role: 'tool',
                  text: execResult.content,
                  toolCallId: tc.callId,
                  toolName: tc.toolName,
                ),
              );
              continue;
            }
          }

          // 记录工具实际开始执行时间，通知 UI 启动实时计时器
          toolStartTimes[tc.callId] = DateTime.now();
          draft = draft.copyWith(
            toolCallStartedAt: Map.unmodifiable(toolStartTimes),
          );
          _setStreamingState(conversation.id, draft, immediate: true);
          final toolStopwatch = Stopwatch()..start();

          String? llmToolText;
          if (isBuiltin) {
            final builtinRes = await builtinToolsService.execute(
              toolName: tc.toolName,
              arguments: parsedArgs,
              cancelToken: cancelToken,
              workspaceDirectories: workspaceDirs,
            );
            if (builtinRes.mcpConfigChanged) {
              shouldRefreshMcpTools = true;
            }
            llmToolText = builtinRes.llmContent;
            execResult = McpToolExecutionResult(
              content: builtinRes.content,
              isError: builtinRes.isError,
            );
          } else {
            final server = toolServerMap[tc.toolName];
            if (server == null) {
              execResult = McpToolExecutionResult(
                content: '未找到工具 ${tc.toolName} 对应的 MCP Server',
                isError: true,
              );
            } else {
              execResult = await mcpClient.callTool(
                server: server,
                toolName: tc.toolName,
                arguments: parsedArgs,
                cancelToken: cancelToken,
              );
            }
          }

          toolStopwatch.stop();
          final resultBlock = ToolResultBlock(
            callId: tc.callId,
            toolName: tc.toolName,
            content: execResult.content,
            isError: execResult.isError,
            durationMs: toolStopwatch.elapsedMilliseconds,
          );
          allToolResults.add(resultBlock);
          draft = draft.copyWith(
            toolResults: List.unmodifiable(allToolResults),
          );
          _setStreamingState(conversation.id, draft, immediate: true);

          if (!execResult.isError) {
            if (_isCacheableReadOnlyTool(tc.toolName)) {
              executedReadOnlySignatures.add(callSig);
            } else {
              // 写入/变更类工具或外部 MCP 工具执行后，清空只读缓存以允许重新读取校验最新状态
              executedMutatingToolInStep = true;
              executedReadOnlySignatures.clear();
              seenStepSignatures.clear();
            }
          } else {
            allExecutedSucceeded = false;
          }

          // 控制回传给模型的单条工具输出上限，避免超长上下文导致模型退化或重复输出
          final rawToolTextForLlm = llmToolText ?? execResult.content;
          final cappedToolTextForLlm = rawToolTextForLlm.length > 16000
              ? '${rawToolTextForLlm.substring(0, 16000)}\n...[输出过长已截断]'
              : rawToolTextForLlm;
          workingMessages.add(
            LlmMessageInput(
              role: 'tool',
              text: cappedToolTextForLlm,
              toolCallId: tc.callId,
              toolName: tc.toolName,
            ),
          );
        }

        stepSignatureHistory.add(currentStepSignature);
        if (!executedMutatingToolInStep && allExecutedSucceeded) {
          seenStepSignatures.add(currentStepSignature);
        }

        // 若本轮 AI 新创建或连接了 MCP 服务，立即刷新工具清单供下一轮直接调用
        if (shouldRefreshMcpTools) {
          await refreshAvailableTools();
        }

        // 工具间隙中途注入（Steer）：若用户在工具执行期间排队发送了补充指令，立即落库并注入上下文，让模型顺着新指示继续执行
        if (!cancelToken.isCancelled) {
          final steeredItems = ref
              .read(queuedMessagesProvider.notifier)
              .takeAll(conversation.id);
          if (steeredItems.isNotEmpty) {
            final steerText = steeredItems
                .map((e) => e.text.trim())
                .where((t) => t.isNotEmpty)
                .join('\n\n');
            final steerAttachments = [
              for (final item in steeredItems) ...item.attachments,
            ];
            if (steerText.isNotEmpty || steerAttachments.isNotEmpty) {
              final steerMsgId = _uuid.v4();
              final attachmentStorage = ref.read(attachmentStorageProvider);
              final steerBlocks = <MessageBlock>[];
              final steerCompanions = <AttachmentsCompanion>[];
              final steerLlmAttachments = <LlmAttachmentInput>[];

              for (final att in steerAttachments) {
                final attId = _uuid.v4();
                final relPath = await attachmentStorage.saveBytes(
                  bytes: att.bytes,
                  originalFileName: att.fileName,
                );
                steerBlocks.add(
                  AttachmentBlock(
                    attachmentId: attId,
                    fileName: att.fileName,
                    mimeType: att.mimeType,
                    sizeBytes: att.sizeBytes,
                  ),
                );
                steerCompanions.add(
                  AttachmentsCompanion.insert(
                    id: attId,
                    messageId: steerMsgId,
                    fileName: att.fileName,
                    mimeType: att.mimeType,
                    sizeBytes: att.sizeBytes,
                    relativePath: relPath,
                    extractedText: Value(att.extractedText),
                    width: Value(att.width),
                    height: Value(att.height),
                  ),
                );
                steerLlmAttachments.add(
                  LlmAttachmentInput(
                    fileName: att.fileName,
                    mimeType: att.mimeType,
                    bytes: att.isImage || att.isPdf ? att.bytes : null,
                    extractedText: att.extractedText,
                  ),
                );
              }
              if (steerText.isNotEmpty) {
                steerBlocks.add(TextBlock(text: steerText));
              }

              await db.messageDao.upsertMessage(
                MessagesCompanion.insert(
                  id: steerMsgId,
                  conversationId: conversation.id,
                  role: 'user',
                  blocksJson: Value(encodeMessageBlocks(steerBlocks)),
                  plainText: Value(extractPlainTextFromBlocks(steerBlocks)),
                  status: const Value('completed'),
                  createdAt: Value(DateTime.now()),
                ),
              );
              if (steerCompanions.isNotEmpty) {
                await db.attachmentDao.upsertAttachments(steerCompanions);
              }

              final latestConv =
                  await db.conversationDao.getConversationById(
                    conversation.id,
                  ) ??
                  conversation;
              final latestParams = ConversationParameters.fromJsonString(
                latestConv.parametersJson,
              );
              final nextBranch = latestParams.branchState.attachMessage(
                messageId: steerMsgId,
                parentId: effectiveParentMessageId,
              );
              await _saveBranchState(latestConv, nextBranch);
              effectiveParentMessageId = steerMsgId;

              workingMessages.add(
                LlmMessageInput(
                  role: 'user',
                  text: steerText,
                  attachments: steerLlmAttachments,
                ),
              );
            }
          }
        }
      }
    } on LlmException catch (err) {
      if (err.isCancelled) {
        finalStatus = 'cancelled';
      } else {
        finalStatus = 'error';
        errorBlock = ErrorBlock(
          message: err.message,
          code: err.statusCode?.toString() ?? err.kind.name,
        );
      }
    } catch (err, stackTrace) {
      AppLogger.error('流式生成过程中发生未预期异常', err, stackTrace);
      finalStatus = 'error';
      errorBlock = ErrorBlock(message: '$err');
    } finally {
      _cancelTokens.remove(conversation.id);
      _throttleTimers.remove(conversation.id)?.cancel();

      // 将最后一轮未固化的思考/正文块按顺序收尾
      commitCurrentStepSegments();

      // 计算最终思考耗时与总延迟（续写时累计耗时）
      final finishedAt = DateTime.now();
      final totalLatencyMs =
          (resumeMessage?.latencyMs ?? 0) +
          finishedAt.difference(startedAt).inMilliseconds;
      final finalThinkingMs = totalThinkingMs > 0 ? totalThinkingMs : null;

      // 保持时间线顺序组装落库块，并将每个 ToolResultBlock 紧随其对应的 ToolCallBlock 存储
      final resultsByCallId = {for (final tr in allToolResults) tr.callId: tr};
      final appendedResultIds = <String>{};
      final finalBlocks = <MessageBlock>[];
      for (final block in committedBlocks) {
        finalBlocks.add(block);
        if (block is ToolCallBlock) {
          final res = resultsByCallId[block.callId];
          if (res != null && appendedResultIds.add(res.callId)) {
            finalBlocks.add(res);
          }
        }
      }
      for (final tr in allToolResults) {
        if (appendedResultIds.add(tr.callId)) {
          finalBlocks.add(tr);
        }
      }
      finalBlocks
        ..addAll(citations)
        ..addAll([?errorBlock]);

      // 只要产生了任意内容、思考或错误就落库保存并挂接到分支树
      if (finalBlocks.isNotEmpty) {
        await db.messageDao.upsertMessage(
          MessagesCompanion.insert(
            id: messageId,
            conversationId: conversation.id,
            role: 'assistant',
            blocksJson: Value(encodeMessageBlocks(finalBlocks)),
            plainText: Value(extractPlainTextFromBlocks(finalBlocks)),
            modelId: Value(model.modelId),
            providerId: Value(provider.id),
            promptTokens: Value(draft.promptTokens),
            completionTokens: Value(draft.completionTokens),
            thinkingDurationMs: Value(finalThinkingMs),
            latencyMs: Value(totalLatencyMs),
            status: Value(finalStatus),
            createdAt: Value(resumeMessage?.createdAt ?? startedAt),
          ),
        );
        if (resumeMessage == null ||
            effectiveParentMessageId != parentMessageId) {
          final latestConv =
              await db.conversationDao.getConversationById(conversation.id) ??
              conversation;
          final latestParams = ConversationParameters.fromJsonString(
            latestConv.parametersJson,
          );
          final updatedBranch = latestParams.branchState.attachMessage(
            messageId: messageId,
            parentId: effectiveParentMessageId,
          );
          await _saveBranchState(latestConv, updatedBranch);
        }
      }

      // 清理内存流式态
      final nextState = Map<String, StreamingMessageState>.from(state)
        ..remove(conversation.id);
      state = nextState;
    }

    return finalStatus == 'completed' && contentBuf.isNotEmpty;
  }

  /// 节流刷新内存流式态（约 30fps），兼顾实时手感与长文渲染流畅度
  void _setStreamingState(
    String conversationId,
    StreamingMessageState snapshot, {
    bool immediate = false,
  }) {
    if (immediate) {
      _throttleTimers.remove(conversationId)?.cancel();
      state = {...state, conversationId: snapshot};
      return;
    }

    // 若尚未排队节流定时器，则延迟 32ms 合并刷新
    if (_throttleTimers.containsKey(conversationId)) {
      // 保留最新快照引用在闭包中通过临时覆盖更新
      _pendingSnapshots[conversationId] = snapshot;
      return;
    }
    _pendingSnapshots[conversationId] = snapshot;
    _throttleTimers[conversationId] = Timer(
      const Duration(milliseconds: 32),
      () {
        _throttleTimers.remove(conversationId);
        final latest = _pendingSnapshots.remove(conversationId);
        if (latest != null && _cancelTokens.containsKey(conversationId)) {
          state = {...state, conversationId: latest};
        }
      },
    );
  }

  final Map<String, StreamingMessageState> _pendingSnapshots = {};

  /// 解析当前会话生效的系统提示词（会话覆盖优先 -> 关联助手预设 -> 所属工作区指令）
  Future<String?> _resolveSystemPrompt(ConversationEntity conversation) async {
    final override = conversation.systemPromptOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    if (conversation.assistantId != null) {
      final assistant = await ref
          .read(appDatabaseProvider)
          .assistantDao
          .getAssistantById(conversation.assistantId!);
      final presetPrompt = assistant?.systemPrompt.trim();
      if (presetPrompt != null && presetPrompt.isNotEmpty) {
        return presetPrompt;
      }
    }
    final workspaceId = conversation.folderName;
    if (workspaceId != null && workspaceId.isNotEmpty) {
      final workspaces = ref.read(workspacesProvider);
      for (final ws in workspaces) {
        if (ws.id == workspaceId && ws.instructions.trim().isNotEmpty) {
          return ws.instructions.trim();
        }
      }
    }
    return null;
  }

  /// 将数据库 [MessageEntity] 及其沙盒附件异步加载为协议层 [LlmMessageInput]
  Future<LlmMessageInput> _toLlmMessageInputAsync(MessageEntity entity) async {
    final blocks = decodeMessageBlocks(entity.blocksJson);
    final textParts = <String>[];
    final skillNames = <String>[];
    String? thinkingText;
    String? thinkingSignature;

    for (final block in blocks) {
      switch (block) {
        case TextBlock(:final text):
          textParts.add(text);
        case ThinkingBlock(:final text, :final signature):
          thinkingText = (thinkingText ?? '') + text;
          if (signature != null) thinkingSignature = signature;
        case SkillBlock(:final skillName):
          if (skillName.trim().isNotEmpty) {
            skillNames.add('/${skillName.trim()}');
          }
        case AttachmentBlock() ||
            ToolCallBlock() ||
            ToolResultBlock() ||
            CitationBlock() ||
            ErrorBlock():
          break;
      }
    }
    if (textParts.isEmpty && skillNames.isNotEmpty) {
      textParts.add('请使用 ${skillNames.join(' ')} 技能协助处理当前请求。');
    }

    final db = ref.read(appDatabaseProvider);
    final storage = ref.read(attachmentStorageProvider);
    final attachmentEntities = await db.attachmentDao.getAttachmentsByMessage(
      entity.id,
    );
    final llmAttachments = <LlmAttachmentInput>[];
    for (final att in attachmentEntities) {
      Uint8List? bytes;
      // 图片与 PDF 需要读取二进制字节（供多模态视觉/原生 PDF 协议编码）
      if (att.mimeType.startsWith('image/') ||
          att.mimeType == 'application/pdf') {
        try {
          final file = await storage.resolveFile(att.relativePath);
          if (await file.exists()) {
            bytes = await file.readAsBytes();
          }
        } catch (err) {
          AppLogger.warning('读取附件文件失败: ${att.relativePath}', err);
        }
      }
      llmAttachments.add(
        LlmAttachmentInput(
          fileName: att.fileName,
          mimeType: att.mimeType,
          bytes: bytes,
          extractedText: att.extractedText,
        ),
      );
    }

    return LlmMessageInput(
      role: entity.role,
      text: textParts.join('\n'),
      thinkingText: thinkingText,
      thinkingSignature: thinkingSignature,
      attachments: llmAttachments,
    );
  }

  /// 新建会话尚未完成 AI 命名时的简洁初始占位标题
  static String _buildPlaceholderTitle(String source) {
    final hasCjk = RegExp(r'[一-鿿]').hasMatch(source);
    final trimmed = source.trim();
    if (trimmed.isNotEmpty &&
        !hasCjk &&
        RegExp(r'^[a-zA-Z0-9\s\p{P}]+$', unicode: true).hasMatch(trimmed)) {
      return 'New Chat';
    }
    return '新对话';
  }

  /// 清洗大模型返回的对话标题（优先提取 `<title>...</title>` 最终结果，彻底剔除思考过程、前导寒暄、Markdown 符号与多余标点）
  static String sanitizeGeneratedTitle(String raw) {
    var cleaned = raw
        .replaceAll(
          RegExp(r'<think>[\s\S]*?</think>', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'<thought>[\s\S]*?</thought>', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'<think>[\s\S]*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'<thought>[\s\S]*$', caseSensitive: false), '')
        .trim();

    if (cleaned.isEmpty) return '';

    // 1. 优先提取最后一个 <title>...</title> 标签中的最终标题（彻底屏蔽任何模型自言自语的思考过程）
    final tagMatches = RegExp(
      r'<title>\s*([\s\S]*?)\s*</title>',
      caseSensitive: false,
    ).allMatches(cleaned).toList();
    if (tagMatches.isNotEmpty) {
      cleaned = tagMatches.last.group(1)?.trim() ?? '';
    } else {
      // 2. 兼容模型未按标签输出但给出显式“最终标题：xxx / 标题：xxx”结论行的场景
      final explicitMatches = RegExp(
        r'(?:最终标题|建议标题|对话标题|会话标题|标题|Title|Topic)\s*[:：]\s*(.+)',
        caseSensitive: false,
      ).allMatches(cleaned).toList();
      if (explicitMatches.isNotEmpty) {
        cleaned = explicitMatches.last.group(1)?.trim() ?? '';
      } else {
        // 3. 过滤分析/寒暄前导行，优先取最后一行简洁候选
        final lines = cleaned
            .split(RegExp(r'\r?\n'))
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList();
        if (lines.isEmpty) return '';
        final preambleReg = RegExp(
          r'^(好的|根据|分析|让我|以下|这是|可以|思考|首先|总结|Sure|Here\s+is|Based\s+on|Let\s+me|Thinking)',
          caseSensitive: false,
        );
        final candidateLines = lines
            .where((line) => !preambleReg.hasMatch(line))
            .toList();
        cleaned = candidateLines.isNotEmpty ? candidateLines.last : lines.last;
      }
    }

    if (cleaned.isEmpty) return '';

    // 仅保留单行文本并清理 Markdown / 前缀 / 引号与句末标点
    final singleLine = cleaned
        .split(RegExp(r'\r?\n'))
        .map((line) => line.trim())
        .firstWhere((line) => line.isNotEmpty, orElse: () => '');
    if (singleLine.isEmpty) return '';

    cleaned = singleLine
        .replaceAll(RegExp(r'</?title>', caseSensitive: false), '')
        .replaceAll(RegExp(r'^[#>\-\*\s`]+'), '')
        .replaceAll(RegExp(r'[\*`]+'), '')
        .replaceFirst(
          RegExp(
            r'^(最终标题|建议标题|对话标题|会话标题|标题|主题|Title|Topic|Summary)\s*[:：\-—]\s*',
            caseSensitive: false,
          ),
          '',
        )
        .replaceAll(
          RegExp(
            r'''^["'“”‘’「」『』《》【】\[\]\(\)\s]+|["'“”‘’「」『』《》【】\[\]\(\)。\.!！?？:：;；\s]+$''',
          ),
          '',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (cleaned.isEmpty) return '';
    return TextUtils.truncate(cleaned, 24);
  }

  /// 调用专用标题模型（或当前会话模型）结合首轮问答与附件信息生成精炼标题
  Future<String?> _autoGenerateTitle({
    required String conversationId,
    required ModelConfigEntity fallbackModel,
    String? expectedCurrentTitle,
    String? fallbackTitle,
    bool throwOnError = false,
  }) async {
    final titleTracker = ref.read(generatingTitleIdsProvider.notifier);
    if (titleTracker.isGenerating(conversationId)) return null;
    titleTracker.start(conversationId);

    try {
      final db = ref.read(appDatabaseProvider);
      final conv = await db.conversationDao.getConversationById(conversationId);
      if (conv == null) return null;

      // 若用户在生成前已经手动重命名，自动流程尊重用户修改不覆盖
      if (expectedCurrentTitle != null && conv.title != expectedCurrentTitle) {
        return null;
      }

      // 优先使用用户在设置中指定的专用标题生成模型
      ModelConfigEntity targetModel = fallbackModel;
      final preferredTitleModelId = ref.read(titleModelConfigIdProvider);
      if (preferredTitleModelId != null && preferredTitleModelId.isNotEmpty) {
        final hit = await db.providerDao.getModelById(preferredTitleModelId);
        if (hit != null && hit.enabled) {
          final hitProvider = await db.providerDao.getProviderById(
            hit.providerId,
          );
          if (hitProvider != null && hitProvider.enabled) {
            targetModel = hit;
          }
        }
      }

      final provider = await db.providerDao.getProviderById(
        targetModel.providerId,
      );
      if (provider == null) return null;
      final config = await ref
          .read(providerServiceProvider)
          .buildRuntimeConfig(provider);

      // 组装首轮用户提问、附件名与首段 AI 回复摘要作为标题上下文
      final allMessages = await db.messageDao.getMessagesByConversation(
        conversationId,
      );
      final params = ConversationParameters.fromJsonString(conv.parametersJson);
      final activePath = ConversationBranchTree.resolveActivePath(
        allMessages: allMessages,
        branchState: params.branchState,
      ).map((n) => n.message).toList();

      String? firstUserText;
      final firstUserFiles = <String>[];
      String? firstAssistantText;

      for (final m in activePath) {
        final blocks = decodeMessageBlocks(m.blocksJson);
        if (m.role == 'user' &&
            firstUserText == null &&
            firstUserFiles.isEmpty) {
          final texts = blocks
              .whereType<TextBlock>()
              .map((b) => b.text.trim())
              .where((t) => t.isNotEmpty)
              .join('\n');
          if (texts.isNotEmpty) firstUserText = texts;
          for (final att in blocks.whereType<AttachmentBlock>()) {
            firstUserFiles.add(att.fileName);
          }
        } else if (m.role == 'assistant' && firstAssistantText == null) {
          final texts = blocks
              .whereType<TextBlock>()
              .map((b) => b.text.trim())
              .where((t) => t.isNotEmpty)
              .join('\n');
          if (texts.isNotEmpty) firstAssistantText = texts;
        }
        if ((firstUserText != null || firstUserFiles.isNotEmpty) &&
            firstAssistantText != null) {
          break;
        }
      }

      if ((firstUserText == null || firstUserText.isEmpty) &&
          firstUserFiles.isEmpty) {
        return null;
      }

      final contextBuf = StringBuffer();
      if (firstUserFiles.isNotEmpty) {
        contextBuf.writeln('用户附带文件：${firstUserFiles.join('、')}');
      }
      if (firstUserText != null && firstUserText.isNotEmpty) {
        contextBuf.writeln('用户提问：${TextUtils.truncate(firstUserText, 320)}');
      }
      if (firstAssistantText != null && firstAssistantText.isNotEmpty) {
        contextBuf.writeln(
          '助手回复摘要：${TextUtils.truncate(firstAssistantText, 260)}',
        );
      }

      final request = LlmChatRequest(
        modelId: targetModel.modelId,
        systemPrompt:
            '你是对话标题生成器。请根据对话内容提炼一个简洁准确的标题，并严格按 `<title>最终标题</title>` 格式输出。\n'
            '规则：\n'
            '1. 与用户提问使用相同语言：中文 4~12 字，英文 3~6 词；\n'
            '2. 禁止输出任何思考过程、分析、寒暄或解释，仅输出 `<title>...</title>`；\n'
            '3. 标题内不要包含引号、书名号、Markdown 符号或句末标点。',
        messages: [
          LlmMessageInput(role: 'user', text: contextBuf.toString().trim()),
        ],
        temperature: 0.2,
        // 推理类模型部分接口可能先消耗内部思考 token，预留充足预算防止正文被截空
        maxOutputTokens: targetModel.supportsReasoning ? 512 : 128,
        thinkingEffort: ThinkingEffort.off,
      );

      final buf = StringBuffer();
      await for (final event
          in ref
              .read(llmProtocolRegistryProvider)
              .streamChat(config: config, request: request)) {
        if (event is ContentDeltaEvent) {
          buf.write(event.delta);
        }
      }

      final cleanTitle = sanitizeGeneratedTitle(buf.toString());
      if (cleanTitle.isNotEmpty) {
        // 写回前二次确认用户期间未手动修改过标题
        if (expectedCurrentTitle != null) {
          final latest = await db.conversationDao.getConversationById(
            conversationId,
          );
          if (latest == null || latest.title != expectedCurrentTitle) {
            return null;
          }
        }
        await db.conversationDao.renameConversation(conversationId, cleanTitle);
        return cleanTitle;
      }

      // 模型返回空内容时按需回退到精简首句，避免一直停留在“新对话”
      if (expectedCurrentTitle != null &&
          fallbackTitle != null &&
          fallbackTitle.isNotEmpty) {
        final latest = await db.conversationDao.getConversationById(
          conversationId,
        );
        if (latest != null && latest.title == expectedCurrentTitle) {
          await db.conversationDao.renameConversation(
            conversationId,
            fallbackTitle,
          );
        }
      }
      return null;
    } catch (err) {
      if (expectedCurrentTitle != null &&
          fallbackTitle != null &&
          fallbackTitle.isNotEmpty) {
        try {
          final db = ref.read(appDatabaseProvider);
          final latest = await db.conversationDao.getConversationById(
            conversationId,
          );
          if (latest != null && latest.title == expectedCurrentTitle) {
            await db.conversationDao.renameConversation(
              conversationId,
              fallbackTitle,
            );
          }
        } catch (_) {}
      }
      if (throwOnError) rethrow;
      AppLogger.debug('自动生成会话标题已跳过: $err');
      return null;
    } finally {
      titleTracker.finish(conversationId);
    }
  }

  /// 判断是否为单轮内幂等可去重的只读内置工具（写入/外部状态变更发生时自动失效）
  static bool _isCacheableReadOnlyTool(String toolName) {
    return BuiltinAgentToolsService.readOnlyBuiltinToolNames.contains(
          toolName,
        ) ||
        toolName == BuiltinAgentToolsService.toolWebSearch ||
        toolName == BuiltinAgentToolsService.toolFetchWebpage ||
        toolName == BuiltinAgentToolsService.toolSearchSkillsSh;
  }

  /// 计算语义等价的工具调用规范化签名（递归排序 JSON 键、归一化默认路径与默认分页参数，防止空格/键序差异逃逸去重）
  static String canonicalizeToolCallSignature(
    String toolName,
    String argumentsJson,
  ) {
    try {
      final decoded = jsonDecode(argumentsJson);
      if (decoded is Map) {
        final normalized = <String, dynamic>{};
        for (final entry in decoded.entries) {
          final key = entry.key.toString();
          final val = _canonicalizeJsonValue(entry.value);
          if (val == null) continue;
          normalized[key] = val;
        }

        // 归一化工作区与搜索工具的等价默认参数
        String? normalizeRelPath(dynamic raw) {
          if (raw is! String) return null;
          var s = raw.trim().replaceAll(r'\', '/');
          while (s.startsWith('./')) {
            s = s.substring(2);
          }
          while (s.length > 1 && s.endsWith('/')) {
            s = s.substring(0, s.length - 1);
          }
          return s;
        }

        if (toolName == BuiltinAgentToolsService.toolWorkspaceListFiles) {
          final rel = normalizeRelPath(normalized['relative_path']);
          if (rel == null || rel.isEmpty || rel == '.') {
            normalized.remove('relative_path');
          } else {
            normalized['relative_path'] = rel;
          }
          if (normalized['max_depth'] == 2) {
            normalized.remove('max_depth');
          }
        } else if (toolName ==
            BuiltinAgentToolsService.toolWorkspaceSearchFiles) {
          final rel = normalizeRelPath(normalized['relative_path']);
          if (rel == null || rel.isEmpty || rel == '.') {
            normalized.remove('relative_path');
          } else {
            normalized['relative_path'] = rel;
          }
        } else if (toolName == BuiltinAgentToolsService.toolWorkspaceReadFile) {
          final rel = normalizeRelPath(normalized['relative_path']);
          if (rel != null) {
            normalized['relative_path'] = rel;
          }
          if (normalized['start_line'] == 1) {
            normalized.remove('start_line');
          }
          if (normalized['max_lines'] == 500) {
            normalized.remove('max_lines');
          }
        } else if (toolName == BuiltinAgentToolsService.toolWebSearch) {
          if (normalized['max_results'] == 6) {
            normalized.remove('max_results');
          }
        }

        final sorted = _canonicalizeJsonValue(normalized);
        return '$toolName:${jsonEncode(sorted)}';
      }
    } catch (_) {}
    return '$toolName:${argumentsJson.trim()}';
  }

  static dynamic _canonicalizeJsonValue(dynamic value) {
    if (value is String) {
      return value.trim();
    }
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      return <String, dynamic>{
        for (final k in keys) k: _canonicalizeJsonValue(value[k]),
      };
    }
    if (value is List) {
      return [for (final item in value) _canonicalizeJsonValue(item)];
    }
    return value;
  }

  /// 检测工具调用步骤序列末尾是否出现周期为 1~3 的重复循环（如 A→A、A→B→A→B、A→B→C→A→B→C）
  static bool hasRepeatingToolCycle(List<String> history) {
    final n = history.length;
    for (var period = 1; period <= 3; period++) {
      if (n < period * 2) continue;
      var matched = true;
      for (var i = 0; i < period; i++) {
        if (history[n - period + i] != history[n - 2 * period + i]) {
          matched = false;
          break;
        }
      }
      if (matched) return true;
    }
    return false;
  }

  /// 判断工具名是否属于可能产生写入、删除、命令执行或外部状态变更的风险操作
  static bool _isRiskyOrMutatingTool(String toolName) {
    final lower = toolName.toLowerCase();
    return lower.contains('write') ||
        lower.contains('edit') ||
        lower.contains('delete') ||
        lower.contains('remove') ||
        lower.contains('create') ||
        lower.contains('save_') ||
        lower.contains('install') ||
        lower.contains('add_mcp') ||
        lower.contains('exec') ||
        lower.contains('run') ||
        lower.contains('shell') ||
        lower.contains('bash') ||
        lower.contains('command') ||
        lower.contains('post') ||
        lower.contains('put') ||
        lower.contains('patch');
  }

  /// 按会话权限模式判定本次工具调用是否需要请求用户批准
  static bool _requiresUserApproval({
    required AgentPermissionMode mode,
    required String toolName,
    required bool isBuiltin,
  }) {
    if (mode == AgentPermissionMode.fullAccess) return false;
    final isReadOnlyBuiltin =
        isBuiltin &&
        BuiltinAgentToolsService.readOnlyBuiltinToolNames.contains(toolName);
    if (isReadOnlyBuiltin) return false;
    if (mode == AgentPermissionMode.askApproval) return true;
    return _isRiskyOrMutatingTool(toolName);
  }
}

/// 用于在单轮流式响应中按 index 拼接分片到达的工具调用名称与参数 JSON
class _ToolCallAccumulator {
  String id = '';
  String name = '';
  final StringBuffer argumentsBuf = StringBuffer();
}

/// 全局对话流式控制器 Provider
final chatControllerProvider =
    NotifierProvider<ChatController, Map<String, StreamingMessageState>>(
      ChatController.new,
    );
