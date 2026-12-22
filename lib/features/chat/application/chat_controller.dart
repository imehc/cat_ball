import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/network/llm_exception.dart';
import '../../../core/utils/text_utils.dart';
import '../../../protocols/llm_protocol.dart';
import '../../../protocols/llm_registry.dart';
import '../../attachments/application/file_processor.dart';
import '../../providers/application/provider_service.dart';
import '../../tools/application/mcp_client.dart';
import '../../tools/application/web_search_service.dart';
import '../../tools/domain/tool_configs.dart';
import '../domain/conversation_parameters.dart';
import '../domain/message_block.dart';
import 'conversation_providers.dart';

const _uuid = Uuid();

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
    this.thinkingText = '',
    this.thinkingSignature,
    this.contentText = '',
    this.toolCalls = const [],
    this.toolResults = const [],
    this.citations = const [],
    this.thinkingStartedAt,
    this.thinkingDurationMs,
    this.promptTokens,
    this.completionTokens,
  });

  final String conversationId;
  final String messageId;
  final String modelId;
  final String providerId;
  final DateTime startedAt;
  final String thinkingText;
  final String? thinkingSignature;
  final String contentText;
  final List<ToolCallBlock> toolCalls;
  final List<ToolResultBlock> toolResults;
  final List<CitationBlock> citations;
  final DateTime? thinkingStartedAt;
  final int? thinkingDurationMs;
  final int? promptTokens;
  final int? completionTokens;

  /// 当前是否正处于“思考中（正文尚未开始输出）”阶段
  bool get isThinkingActive =>
      thinkingText.isNotEmpty &&
      contentText.isEmpty &&
      thinkingDurationMs == null;

  /// 当前已累计的思考耗时（毫秒）
  int get currentThinkingElapsedMs {
    if (thinkingDurationMs != null) return thinkingDurationMs!;
    if (thinkingStartedAt == null) return 0;
    return DateTime.now().difference(thinkingStartedAt!).inMilliseconds;
  }

  /// 将当前内存态转为可渲染的 [MessageBlock] 列表
  List<MessageBlock> toBlocks() {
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
    List<ToolCallBlock>? toolCalls,
    List<ToolResultBlock>? toolResults,
    List<CitationBlock>? citations,
    DateTime? thinkingStartedAt,
    int? thinkingDurationMs,
    int? promptTokens,
    int? completionTokens,
  }) {
    return StreamingMessageState(
      conversationId: conversationId,
      messageId: messageId,
      modelId: modelId,
      providerId: providerId,
      startedAt: startedAt,
      thinkingText: thinkingText ?? this.thinkingText,
      thinkingSignature: thinkingSignature ?? this.thinkingSignature,
      contentText: contentText ?? this.contentText,
      toolCalls: toolCalls ?? this.toolCalls,
      toolResults: toolResults ?? this.toolResults,
      citations: citations ?? this.citations,
      thinkingStartedAt: thinkingStartedAt ?? this.thinkingStartedAt,
      thinkingDurationMs: thinkingDurationMs ?? this.thinkingDurationMs,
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
    });
    return const {};
  }

  /// 判断指定会话当前是否正在生成
  bool isStreaming(String? conversationId) =>
      conversationId != null && state.containsKey(conversationId);

  /// 主动中止指定会话的流式生成
  void stopGeneration(String conversationId) {
    final token = _cancelTokens[conversationId];
    if (token != null && !token.isCancelled) {
      token.cancel('user_cancelled');
    }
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
  /// 若当前无激活会话则自动创建会话；发送失败（如未配置模型）抛出 [LlmException]。
  Future<void> sendMessage({
    required String text,
    List<DraftAttachment> attachments = const [],
  }) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty && attachments.isEmpty) return;

    final db = ref.read(appDatabaseProvider);
    final attachmentStorage = ref.read(attachmentStorageProvider);
    var activeId = ref.read(activeConversationIdProvider);
    ConversationEntity? conversation = activeId == null
        ? null
        : await db.conversationDao.getConversationById(activeId);

    if (activeId != null && isStreaming(activeId)) return;

    final model = await resolveActiveModel(conversation: conversation);
    if (model == null) {
      throw const LlmException(
        kind: LlmErrorKind.unsupported,
        message: '尚未配置可用模型，请先前往设置添加服务商并启用模型',
      );
    }

    final initialTitleSource = trimmed.isNotEmpty
        ? trimmed
        : attachments.first.fileName;

    var isFirstRound = false;
    if (conversation == null) {
      isFirstRound = true;
      final draft = ref.read(chatDraftProvider);
      final newId = _uuid.v4();
      final now = DateTime.now();
      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(
          id: newId,
          title: TextUtils.truncate(
            initialTitleSource.replaceAll('\n', ' '),
            32,
          ),
          modelConfigId: Value(model.id),
          assistantId: Value(draft.assistantId),
          systemPromptOverride: Value(draft.systemPromptOverride),
          parametersJson: Value(draft.parameters.toJsonString()),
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
      // 确保会话记录当前使用的模型 ID
      if (conversation.modelConfigId != model.id) {
        await db.conversationDao.updateModelConfig(conversation.id, model.id);
        conversation = await db.conversationDao.getConversationById(
          conversation.id,
        );
      }
    }

    // 1. 落盘附件到应用沙盒并写入用户消息与附件索引表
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

    final userBlocks = <MessageBlock>[
      ...attachmentBlocks,
      if (trimmed.isNotEmpty) TextBlock(text: trimmed),
    ];
    await db.messageDao.upsertMessage(
      MessagesCompanion.insert(
        id: userMessageId,
        conversationId: conversation!.id,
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

    // 2. 启动流式推理
    final succeeded = await _runStreamingInference(
      conversation: conversation,
      model: model,
    );

    // 3. 首轮对话成功结束后异步生成精简标题（静默执行，失败不影响主流程）
    if (succeeded && isFirstRound && trimmed.isNotEmpty) {
      unawaited(_autoGenerateTitle(conversation.id, trimmed, model));
    }
  }

  /// 重新生成指定的 AI 回复（可选传入 [overrideModel] 实现“换模型重试”）
  Future<void> regenerateMessage(
    MessageEntity assistantMessage, {
    ModelConfigEntity? overrideModel,
  }) async {
    final conversationId = assistantMessage.conversationId;
    if (isStreaming(conversationId)) return;

    final db = ref.read(appDatabaseProvider);
    final conversation = await db.conversationDao.getConversationById(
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

    // 清理该条 AI 消息及其后续所有分支消息
    await db.messageDao.deleteMessagesFromAnchor(
      conversationId: conversationId,
      anchorMessageId: assistantMessage.id,
      includeAnchor: true,
    );

    if (overrideModel != null && conversation.modelConfigId != model.id) {
      await db.conversationDao.updateModelConfig(conversationId, model.id);
    }

    await _runStreamingInference(conversation: conversation, model: model);
  }

  /// 编辑某条历史用户消息，截断其后的旧分支并重新触发回复
  Future<void> editAndResendUserMessage(
    MessageEntity userMessage,
    String newText,
  ) async {
    final trimmed = newText.trim();
    if (trimmed.isEmpty) return;

    final conversationId = userMessage.conversationId;
    if (isStreaming(conversationId)) return;

    final db = ref.read(appDatabaseProvider);
    final conversation = await db.conversationDao.getConversationById(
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

    // 保留原消息中的附件块，仅替换文本块内容
    final existingBlocks = decodeMessageBlocks(userMessage.blocksJson);
    final preservedAttachments = existingBlocks
        .whereType<AttachmentBlock>()
        .toList();
    final updatedBlocks = <MessageBlock>[
      ...preservedAttachments,
      TextBlock(text: trimmed),
    ];

    await db.messageDao.upsertMessage(
      userMessage
          .toCompanion(true)
          .copyWith(
            blocksJson: Value(encodeMessageBlocks(updatedBlocks)),
            plainText: Value(extractPlainTextFromBlocks(updatedBlocks)),
          ),
    );
    // 截断该用户消息之后的旧回答与追问（按序删除，免疫秒级时间戳碰撞）
    await db.messageDao.deleteMessagesFromAnchor(
      conversationId: conversationId,
      anchorMessageId: userMessage.id,
      includeAnchor: false,
    );

    await _runStreamingInference(conversation: conversation, model: model);
  }

  /// 删除单条消息并同步清理其关联的沙盒附件文件
  Future<void> deleteMessage(String messageId) async {
    final db = ref.read(appDatabaseProvider);
    final storage = ref.read(attachmentStorageProvider);
    final attachments = await db.attachmentDao.getAttachmentsByMessage(
      messageId,
    );
    await db.messageDao.deleteMessage(messageId);
    for (final item in attachments) {
      await storage.deleteByRelativePath(item.relativePath);
    }
  }

  /// 核心流式推理管线（内存节流更新 + 完成/取消/异常统一落库）
  Future<bool> _runStreamingInference({
    required ConversationEntity conversation,
    required ModelConfigEntity model,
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
    final params = ConversationParameters.fromJsonString(
      conversation.parametersJson,
    );
    final systemPrompt = await _resolveSystemPrompt(conversation);

    // 组装多轮历史消息（自动过滤错误占位消息，并按 contextMessageLimit 裁剪）
    final rawMessages = await db.messageDao.getMessagesByConversation(
      conversation.id,
    );
    var validHistory = rawMessages
        .where((m) => m.status != 'error' && m.role != 'system')
        .toList();
    final limit = params.contextMessageLimit;
    if (limit != null && limit > 0 && validHistory.length > limit) {
      validHistory = validHistory.sublist(validHistory.length - limit);
    }

    final llmMessages = <LlmMessageInput>[];
    for (final item in validHistory) {
      llmMessages.add(await _toLlmMessageInputAsync(item));
    }

    // 仅当模型具备推理能力或用户显式开启思考时传递 thinkingEffort
    final effectiveEffort = model.supportsReasoning
        ? params.thinkingEffort
        : ThinkingEffort.off;

    final messageId = _uuid.v4();
    final startedAt = DateTime.now();
    final cancelToken = CancelToken();
    _cancelTokens[conversation.id] = cancelToken;

    var draft = StreamingMessageState(
      conversationId: conversation.id,
      messageId: messageId,
      modelId: model.modelId,
      providerId: provider.id,
      startedAt: startedAt,
    );
    _setStreamingState(conversation.id, draft, immediate: true);

    final thinkingBuf = StringBuffer();
    final contentBuf = StringBuffer();
    final signatureBuf = StringBuffer();
    final citations = <CitationBlock>[];
    final seenCitationUrls = <String>{};
    final allToolCalls = <ToolCallBlock>[];
    final allToolResults = <ToolResultBlock>[];

    var finalStatus = 'completed';
    ErrorBlock? errorBlock;

    try {
      // 1. 联网搜索准备：若启用外置搜索源（Tavily / SearXNG），先检索并注入参考资料与引用来源
      final searchConfig = ref.read(webSearchConfigProvider);
      var effectiveSystemPrompt = systemPrompt;
      var enableNativeSearch = false;

      if (params.enableWebSearch) {
        if (searchConfig.providerType == WebSearchProviderType.nativeOnly) {
          enableNativeSearch = model.supportsWebSearch;
        } else {
          final lastUserText = llmMessages
              .where((m) => m.role == 'user' && m.text.trim().isNotEmpty)
              .lastOrNull
              ?.text;
          if (lastUserText != null) {
            final searchKey = await ref
                .read(webSearchConfigProvider.notifier)
                .readApiKey();
            final results = await ref
                .read(webSearchServiceProvider)
                .searchSafely(
                  query: lastUserText,
                  config: searchConfig,
                  apiKey: searchKey,
                  cancelToken: cancelToken,
                );
            if (results.isNotEmpty) {
              for (final r in results) {
                if (seenCitationUrls.add(r.url)) {
                  citations.add(
                    CitationBlock(
                      title: r.title.isEmpty ? r.url : r.title,
                      url: r.url,
                      snippet: r.snippet.isEmpty ? null : r.snippet,
                    ),
                  );
                }
              }
              draft = draft.copyWith(citations: List.unmodifiable(citations));
              _setStreamingState(conversation.id, draft, immediate: true);

              final searchContext = WebSearchService.formatAsPromptContext(
                results,
              );
              effectiveSystemPrompt =
                  (effectiveSystemPrompt == null ||
                      effectiveSystemPrompt.isEmpty)
                  ? searchContext
                  : '$effectiveSystemPrompt\n\n$searchContext';
            }
          }
        }
      }

      // 2. 发现已启用的 MCP 工具列表（仅当模型支持工具调用时透传）
      final mcpServers = ref.read(mcpServersProvider);
      var llmTools = const <LlmToolDefinition>[];
      var toolServerMap = const <String, McpServerConfig>{};
      if (model.supportsTools && mcpServers.any((s) => s.enabled)) {
        final discovered = await ref
            .read(mcpClientServiceProvider)
            .discoverAllTools(mcpServers, cancelToken: cancelToken);
        llmTools = discovered.tools
            .map((t) => t.toLlmToolDefinition())
            .toList();
        toolServerMap = discovered.toolServerMap;
      }

      // 3. 流式推理 + MCP 多步工具调用循环（最多 5 轮防止死循环）
      final workingMessages = List<LlmMessageInput>.from(llmMessages);
      const maxToolSteps = 5;

      for (var step = 0; step < maxToolSteps; step++) {
        final request = LlmChatRequest(
          modelId: model.modelId,
          messages: workingMessages,
          systemPrompt: effectiveSystemPrompt,
          temperature: params.temperature,
          topP: params.topP,
          maxOutputTokens: params.maxOutputTokens ?? model.maxOutputTokens,
          thinkingEffort: effectiveEffort,
          enableWebSearch: enableNativeSearch,
          tools: llmTools,
        );

        final stepToolBuilders = <int, _ToolCallAccumulator>{};
        final stepTextBuf = StringBuffer();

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
              if (delta.isNotEmpty) {
                draft = draft.copyWith(
                  thinkingStartedAt: draft.thinkingStartedAt ?? DateTime.now(),
                );
                thinkingBuf.write(delta);
              }
              if (signature != null && signature.isNotEmpty) {
                signatureBuf.write(signature);
              }
              draft = draft.copyWith(
                thinkingText: thinkingBuf.toString(),
                thinkingSignature: signatureBuf.isEmpty
                    ? null
                    : signatureBuf.toString(),
              );
              _setStreamingState(conversation.id, draft);

            case ContentDeltaEvent(:final delta):
              if (delta.isEmpty) continue;
              final transitioned =
                  draft.thinkingStartedAt != null &&
                  draft.thinkingDurationMs == null;
              if (transitioned) {
                draft = draft.copyWith(
                  thinkingDurationMs: DateTime.now()
                      .difference(draft.thinkingStartedAt!)
                      .inMilliseconds,
                );
              }
              stepTextBuf.write(delta);
              contentBuf.write(delta);
              draft = draft.copyWith(contentText: contentBuf.toString());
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
                draft = draft.copyWith(citations: List.unmodifiable(citations));
                _setStreamingState(conversation.id, draft);
              }

            case UsageEvent(:final promptTokens, :final completionTokens):
              draft = draft.copyWith(
                promptTokens: promptTokens ?? draft.promptTokens,
                completionTokens: completionTokens ?? draft.completionTokens,
              );

            case ToolCallDeltaEvent(
              :final index,
              :final id,
              :final name,
              :final argumentsDelta,
            ):
              final acc = stepToolBuilders.putIfAbsent(
                index,
                () => _ToolCallAccumulator(),
              );
              if (id != null && id.isNotEmpty) acc.id = id;
              if (name != null && name.isNotEmpty) acc.name = name;
              if (argumentsDelta.isNotEmpty) {
                acc.argumentsBuf.write(argumentsDelta);
              }

            case DoneEvent():
              break;
          }
        }

        // 若本轮没有工具调用（或无对应 MCP Server），则推理结束
        if (stepToolBuilders.isEmpty || toolServerMap.isEmpty) {
          break;
        }

        final sortedIndexes = stepToolBuilders.keys.toList()..sort();
        final stepCalls = <ToolCallBlock>[];
        for (final idx in sortedIndexes) {
          final acc = stepToolBuilders[idx]!;
          if (acc.name.isEmpty) continue;
          stepCalls.add(
            ToolCallBlock(
              callId: acc.id.isEmpty ? _uuid.v4() : acc.id,
              toolName: acc.name,
              argumentsJson: acc.argumentsBuf.isEmpty
                  ? '{}'
                  : acc.argumentsBuf.toString(),
            ),
          );
        }
        if (stepCalls.isEmpty) break;

        allToolCalls.addAll(stepCalls);
        draft = draft.copyWith(toolCalls: List.unmodifiable(allToolCalls));
        _setStreamingState(conversation.id, draft, immediate: true);

        // 将本轮 assistant 工具调用追加进上下文
        workingMessages.add(
          LlmMessageInput(
            role: 'assistant',
            text: stepTextBuf.toString(),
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

        // 逐个执行 MCP 工具并将结果回填至上下文
        final mcpClient = ref.read(mcpClientServiceProvider);
        for (final tc in stepCalls) {
          final server = toolServerMap[tc.toolName];
          McpToolExecutionResult execResult;
          if (server == null) {
            execResult = McpToolExecutionResult(
              content: '未找到工具 ${tc.toolName} 对应的 MCP Server',
              isError: true,
            );
          } else {
            Map<String, dynamic> parsedArgs = const {};
            try {
              final decoded = jsonDecode(tc.argumentsJson);
              if (decoded is Map<String, dynamic>) parsedArgs = decoded;
            } catch (_) {}
            execResult = await mcpClient.callTool(
              server: server,
              toolName: tc.toolName,
              arguments: parsedArgs,
              cancelToken: cancelToken,
            );
          }

          final resultBlock = ToolResultBlock(
            callId: tc.callId,
            toolName: tc.toolName,
            content: execResult.content,
            isError: execResult.isError,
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

      // 计算最终思考耗时与总延迟
      final finishedAt = DateTime.now();
      final totalLatencyMs = finishedAt.difference(startedAt).inMilliseconds;
      final finalThinkingMs =
          draft.thinkingDurationMs ??
          (draft.thinkingStartedAt != null
              ? finishedAt.difference(draft.thinkingStartedAt!).inMilliseconds
              : null);

      final finalBlocks = <MessageBlock>[
        if (thinkingBuf.isNotEmpty)
          ThinkingBlock(
            text: thinkingBuf.toString(),
            durationMs: finalThinkingMs,
            signature: signatureBuf.isEmpty ? null : signatureBuf.toString(),
          ),
        ...allToolCalls,
        ...allToolResults,
        if (contentBuf.isNotEmpty) TextBlock(text: contentBuf.toString()),
        ...citations,
        ?errorBlock,
      ];

      // 只要产生了任意内容、思考或错误就落库保存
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
            createdAt: Value(startedAt),
          ),
        );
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

  /// 解析当前会话生效的系统提示词（会话覆盖优先 -> 关联助手预设）
  Future<String?> _resolveSystemPrompt(ConversationEntity conversation) async {
    final override = conversation.systemPromptOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    if (conversation.assistantId == null) return null;
    final assistant = await ref
        .read(appDatabaseProvider)
        .assistantDao
        .getAssistantById(conversation.assistantId!);
    final presetPrompt = assistant?.systemPrompt.trim();
    return (presetPrompt != null && presetPrompt.isNotEmpty)
        ? presetPrompt
        : null;
  }

  /// 将数据库 [MessageEntity] 及其沙盒附件异步加载为协议层 [LlmMessageInput]
  Future<LlmMessageInput> _toLlmMessageInputAsync(MessageEntity entity) async {
    final blocks = decodeMessageBlocks(entity.blocksJson);
    final textParts = <String>[];
    String? thinkingText;
    String? thinkingSignature;

    for (final block in blocks) {
      switch (block) {
        case TextBlock(:final text):
          textParts.add(text);
        case ThinkingBlock(:final text, :final signature):
          thinkingText = (thinkingText ?? '') + text;
          if (signature != null) thinkingSignature = signature;
        case AttachmentBlock() ||
            ToolCallBlock() ||
            ToolResultBlock() ||
            CitationBlock() ||
            ErrorBlock():
          break;
      }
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

  /// 首轮对话完成后静默调用当前模型生成 4~14 字精炼标题
  Future<void> _autoGenerateTitle(
    String conversationId,
    String firstUserMessage,
    ModelConfigEntity model,
  ) async {
    try {
      final db = ref.read(appDatabaseProvider);
      final provider = await db.providerDao.getProviderById(model.providerId);
      if (provider == null) return;
      final config = await ref
          .read(providerServiceProvider)
          .buildRuntimeConfig(provider);

      final request = LlmChatRequest(
        modelId: model.modelId,
        systemPrompt: '请根据用户的提问总结一个不超过 14 个字的简短对话标题。不要加引号、句号或任何解释，直接输出标题文本。',
        messages: [
          LlmMessageInput(
            role: 'user',
            text: TextUtils.truncate(firstUserMessage, 300),
          ),
        ],
        maxOutputTokens: 48,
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

      final cleanTitle = buf
          .toString()
          .trim()
          .replaceAll(RegExp(r'^["「『《]+|["」』》。.!?！？]+$'), '')
          .replaceAll('\n', ' ')
          .trim();
      if (cleanTitle.isNotEmpty && cleanTitle.length <= 40) {
        await db.conversationDao.renameConversation(conversationId, cleanTitle);
      }
    } catch (err) {
      // 自动生成标题属于增强体验，失败静默忽略即可
      AppLogger.debug('自动生成会话标题已跳过: $err');
    }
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
