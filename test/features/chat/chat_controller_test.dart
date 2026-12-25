import 'dart:async';

import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/application/conversation_providers.dart';
import 'package:cat_ball/features/chat/domain/conversation_branch.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 可编排流式事件与取消行为的测试协议适配器
class _ScriptedAdapter extends LlmProtocolAdapter {
  _ScriptedAdapter(this.onStream);

  final Stream<LlmStreamEvent> Function(
    LlmChatRequest request,
    CancelToken? cancelToken,
  )
  onStream;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.openaiChat;

  @override
  Future<List<RemoteModelInfo>> listModels({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) async => const [];

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) {
    return onStream(request, cancelToken);
  }
}

void main() {
  late AppDatabase db;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    db = AppDatabase.inMemory();
  });

  tearDown(() async {
    await db.close();
  });

  Future<ProviderContainer> createContainer(_ScriptedAdapter adapter) async {
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
        appDatabaseProvider.overrideWithValue(db),
        secureKeyStorageProvider.overrideWithValue(InMemorySecureKeyStorage()),
        llmProtocolRegistryProvider.overrideWithValue(
          LlmProtocolRegistry(adapters: {LlmProtocolType.openaiChat: adapter}),
        ),
      ],
    );

    // 预置一个启用中的服务商与支持思考的模型
    final providerService = container.read(providerServiceProvider);
    final pid = await providerService.saveProvider(
      name: 'MockProvider',
      protocolType: LlmProtocolType.openaiChat,
      baseUrl: 'https://mock.local/v1',
      apiKey: 'sk-mock',
    );
    await providerService.saveModel(
      providerId: pid,
      modelId: 'mock-reasoner',
      displayName: 'Mock Reasoner',
      supportsReasoning: true,
      isDefault: true,
    );
    return container;
  }

  test('sendMessage 完成流式思考与正文落库，并在首轮结束后自动更新标题', () async {
    var callCount = 0;
    final adapter = _ScriptedAdapter((req, _) async* {
      callCount++;
      if (callCount == 1) {
        yield const ThinkingDeltaEvent('先拆解问题');
        yield const ContentDeltaEvent('这是最终回答');
        yield const UsageEvent(promptTokens: 10, completionTokens: 25);
        yield const DoneEvent(finishReason: 'stop');
      } else {
        // 第二次调用为自动总结标题
        yield const ContentDeltaEvent('戈矛流式测试');
        yield const DoneEvent(finishReason: 'stop');
      }
    });

    final container = await createContainer(adapter);
    addTearDown(container.dispose);

    await container
        .read(chatControllerProvider.notifier)
        .sendMessage(text: '帮我测试流式思考与回答');

    // 等待异步标题总结任务执行完成
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final activeId = container.read(activeConversationIdProvider)!;
    final conv = await db.conversationDao.getConversationById(activeId);
    expect(conv?.title, '戈矛流式测试');

    final msgs = await db.messageDao.getMessagesByConversation(activeId);
    expect(msgs.length, 2);
    expect(msgs[0].role, 'user');
    expect(msgs[1].role, 'assistant');
    expect(msgs[1].status, 'completed');
    expect(msgs[1].promptTokens, 10);
    expect(msgs[1].completionTokens, 25);

    final blocks = decodeMessageBlocks(msgs[1].blocksJson);
    expect(blocks.whereType<ThinkingBlock>().single.text, '先拆解问题');
    expect(blocks.whereType<TextBlock>().single.text, '这是最终回答');
  });

  test('stopGeneration 主动取消流式生成并保留已输出内容落库，支持原地继续生成', () async {
    final gate = Completer<void>();
    var callCount = 0;
    final adapter = _ScriptedAdapter((req, cancelToken) async* {
      callCount++;
      if (callCount == 1) {
        yield const ThinkingDeltaEvent('部分思考');
        yield const ContentDeltaEvent('已经输出的前半段');
        await gate.future;
        if (cancelToken?.isCancelled ?? false) {
          throw const LlmException(
            kind: LlmErrorKind.cancelled,
            message: '已取消生成',
          );
        }
      } else {
        yield const ContentDeltaEvent('——续写的后半段');
        yield const DoneEvent(finishReason: 'stop');
      }
    });

    final container = await createContainer(adapter);
    addTearDown(container.dispose);

    final sendFuture = container
        .read(chatControllerProvider.notifier)
        .sendMessage(text: '生成一段长文');

    // 等待进入流式态后主动停止
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final activeId = container.read(activeConversationIdProvider)!;
    expect(
      container.read(chatControllerProvider.notifier).isStreaming(activeId),
      isTrue,
    );

    container.read(chatControllerProvider.notifier).stopGeneration(activeId);
    gate.complete();
    await sendFuture;

    final msgs = await db.messageDao.getMessagesByConversation(activeId);
    expect(msgs.length, 2);
    expect(msgs[1].status, 'cancelled');
    expect(msgs[1].plainText, contains('已经输出的前半段'));

    // 点击「继续」原地无缝续写未完成的 AI 回复，不插入额外“继续”用户气泡
    await container
        .read(chatControllerProvider.notifier)
        .continueLastAssistantMessage(activeId);
    final afterContinue = await db.messageDao.getMessagesByConversation(
      activeId,
    );
    expect(afterContinue.length, 2);
    expect(afterContinue[1].status, 'completed');
    expect(afterContinue[1].plainText, contains('已经输出的前半段——续写的后半段'));
  });

  test(
    'editAndResendUserMessage 与 regenerateMessage 完整保留历史版本分支并支持来回切换',
    () async {
      var replyIndex = 0;
      final adapter = _ScriptedAdapter((req, _) async* {
        // 跳过自动标题请求
        if (req.systemPrompt?.contains('对话标题') == true) {
          yield const ContentDeltaEvent('测试对话');
          return;
        }
        replyIndex++;
        yield ContentDeltaEvent('回复 #$replyIndex: ${req.messages.last.text}');
        yield const DoneEvent(finishReason: 'stop');
      });

      final container = await createContainer(adapter);
      addTearDown(container.dispose);

      final ctrl = container.read(chatControllerProvider.notifier);
      await ctrl.sendMessage(text: '原始提问');
      await Future<void>.delayed(const Duration(milliseconds: 40));

      final activeId = container.read(activeConversationIdProvider)!;
      Future<List<BranchMessageNode>> readActivePath() async {
        final conv = (await db.conversationDao.getConversationById(activeId))!;
        final all = await db.messageDao.getMessagesByConversation(activeId);
        final branch = ConversationParameters.fromJsonString(
          conv.parametersJson,
        ).branchState;
        return ConversationBranchTree.resolveActivePath(
          allMessages: all,
          branchState: branch,
        );
      }

      var path = await readActivePath();
      expect(path.length, 2);
      expect(path[1].message.plainText, '回复 #1: 原始提问');

      // 重新生成 AI 回复：保留回复 #1，新增回复 #2，且当前分支为 2 / 2
      await ctrl.regenerateMessage(path[1].message);
      path = await readActivePath();
      expect(path.length, 2);
      expect(path[1].message.plainText, '回复 #2: 原始提问');
      expect(path[1].siblingCount, 2);
      expect(path[1].siblingIndex, 1);

      // 切回 AI 回复的 1 / 2 分支，旧回答仍然完整存在
      await ctrl.switchBranch(
        conversationId: activeId,
        parentKey: path[1].parentKey,
        targetMessageId: path[1].previousSiblingId!,
      );
      path = await readActivePath();
      expect(path[1].message.plainText, '回复 #1: 原始提问');
      expect(path[1].siblingIndex, 0);

      // 编辑用户消息并重发：原提问及其历史回复均保留，生成新用户分支 2 / 2
      await ctrl.editAndResendUserMessage(path[0].message, '修改后的提问');
      path = await readActivePath();
      expect(path.length, 2);
      expect(path[0].message.plainText, '修改后的提问');
      expect(path[0].siblingCount, 2);
      expect(path[0].siblingIndex, 1);
      expect(path[1].message.plainText, '回复 #3: 修改后的提问');

      // 切回用户消息的 1 / 2 分支，原始提问与原始回答同时恢复
      await ctrl.switchBranch(
        conversationId: activeId,
        parentKey: path[0].parentKey,
        targetMessageId: path[0].previousSiblingId!,
      );
      path = await readActivePath();
      expect(path[0].message.plainText, '原始提问');
      expect(path[1].message.plainText, '回复 #1: 原始提问');
    },
  );

  test('sanitizeGeneratedTitle 正确清洗思考标签、Markdown 与前缀，并支持手动重新生成标题', () async {
    expect(
      ChatController.sanitizeGeneratedTitle(
        '<think>分析一下</think>\n**标题：《Flutter 工作区优化》！**\n补充说明',
      ),
      'Flutter 工作区优化',
    );
    expect(
      ChatController.sanitizeGeneratedTitle(
        'Title: "Fix Streaming Smoothness."',
      ),
      'Fix Streaming Smoothness',
    );
    expect(
      ChatController.sanitizeGeneratedTitle(
        '根据用户的提问，首先分析一下上下文和意图……\n综合来看，最合适的标题是：\n<title>Flutter 桌面端窗口拖拽优化</title>',
      ),
      'Flutter 桌面端窗口拖拽优化',
    );

    var callCount = 0;
    final adapter = _ScriptedAdapter((req, _) async* {
      callCount++;
      if (callCount == 1) {
        yield const ContentDeltaEvent('这是一段关于 Flutter 流式输出的解答');
        yield const DoneEvent(finishReason: 'stop');
      } else if (callCount == 2) {
        yield const ContentDeltaEvent('流式输出优化');
        yield const DoneEvent(finishReason: 'stop');
      } else {
        yield const ContentDeltaEvent('标题：平滑打字机流式方案');
        yield const DoneEvent(finishReason: 'stop');
      }
    });

    final container = await createContainer(adapter);
    addTearDown(container.dispose);

    final ctrl = container.read(chatControllerProvider.notifier);
    await ctrl.sendMessage(text: '如何让流式输出像打字机一样平滑？');
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final activeId = container.read(activeConversationIdProvider)!;
    final afterAuto = await db.conversationDao.getConversationById(activeId);
    expect(afterAuto?.title, '流式输出优化');

    final regenerated = await ctrl.regenerateConversationTitle(activeId);
    expect(regenerated, '平滑打字机流式方案');
    final afterRegen = await db.conversationDao.getConversationById(activeId);
    expect(afterRegen?.title, '平滑打字机流式方案');
  });

  test(
    'canonicalizeToolCallSignature 与 hasRepeatingToolCycle 正确识别语义等价与多步周期环路',
    () {
      // JSON 键序、空格与默认参数归一化
      expect(
        ChatController.canonicalizeToolCallSignature(
          'workspace_read_file',
          '{"relative_path":"./docs/DESKTOP_PRODUCT_ANALYSIS.md","start_line":1,"max_lines":500}',
        ),
        ChatController.canonicalizeToolCallSignature(
          'workspace_read_file',
          '{ "relative_path" : "docs/DESKTOP_PRODUCT_ANALYSIS.md" }',
        ),
      );
      expect(
        ChatController.canonicalizeToolCallSignature(
          'workspace_list_files',
          '{"relative_path": ".", "max_depth": 2}',
        ),
        ChatController.canonicalizeToolCallSignature(
          'workspace_list_files',
          '{}',
        ),
      );
      expect(
        ChatController.canonicalizeToolCallSignature(
          'workspace_search_files',
          '{"relative_path": "./", "query": "DESKTOP_PRODUCT_ANALYSIS"}',
        ),
        ChatController.canonicalizeToolCallSignature(
          'workspace_search_files',
          '{"query": "DESKTOP_PRODUCT_ANALYSIS"}',
        ),
      );

      // 1~3 步周期循环检测
      expect(ChatController.hasRepeatingToolCycle(['A', 'A']), isTrue);
      expect(
        ChatController.hasRepeatingToolCycle(['A', 'B', 'A', 'B']),
        isTrue,
      );
      expect(
        ChatController.hasRepeatingToolCycle(['A', 'B', 'C', 'A', 'B', 'C']),
        isTrue,
      );
      expect(
        ChatController.hasRepeatingToolCycle(['A', 'B', 'C', 'A']),
        isFalse,
      );
    },
  );

  test('多步跨轮重复只读工具调用（A→B→A→B）被去重拦截并在二次重复时硬熔断强制总结', () async {
    var turn = 0;
    final observedToolChoices = <String?>[];
    final observedToolPayloads = <List<String>>[];

    final adapter = _ScriptedAdapter((req, _) async* {
      if (req.systemPrompt?.contains('对话标题') == true) {
        yield const ContentDeltaEvent('工具去重测试');
        yield const DoneEvent(finishReason: 'stop');
        return;
      }
      turn++;
      observedToolChoices.add(req.toolChoice);
      observedToolPayloads.add([
        for (final m in req.messages)
          if (m.role == 'tool') m.text,
      ]);

      if (turn == 1) {
        // 第 1 步：调用 list_skills
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'call_0',
          name: 'list_skills',
          argumentsDelta: '{}',
        );
        yield const DoneEvent(finishReason: 'tool_calls');
      } else if (turn == 2) {
        // 第 2 步：调用 list_mcp_servers（特意复用相同 id: call_0 验证跨轮 ID 去重）
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'call_0',
          name: 'list_mcp_servers',
          argumentsDelta: '{}',
        );
        yield const DoneEvent(finishReason: 'tool_calls');
      } else if (turn == 3) {
        // 第 3 步：思考后跨步重调第 1 步的 list_skills（旧版相邻签名比对会漏掉！）
        yield const ThinkingDeltaEvent('重新想了一分钟');
        yield const ContentDeltaEvent('让我再查一次技能列表');
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'call_0',
          name: 'list_skills',
          argumentsDelta: '{ }',
        );
        yield const DoneEvent(finishReason: 'tool_calls');
      } else if (turn == 4) {
        // 第 4 步：顽固模型仍再次重调 list_mcp_servers -> 应触发硬熔断，不再重跑工具
        yield const ContentDeltaEvent('让我再查一次 MCP');
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'call_0',
          name: 'list_mcp_servers',
          argumentsDelta: '{}',
        );
        yield const DoneEvent(finishReason: 'tool_calls');
      } else {
        // 第 5 步：硬熔断后强制总结（toolChoice == 'none'）
        yield const ContentDeltaEvent('基于已有工具结果的最终建议');
        yield const DoneEvent(finishReason: 'stop');
      }
    });

    final container = await createContainer(adapter);
    addTearDown(container.dispose);

    await container
        .read(chatControllerProvider.notifier)
        .sendMessage(text: '帮我检查当前技能与 MCP 配置');
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final activeId = container.read(activeConversationIdProvider)!;
    final msgs = await db.messageDao.getMessagesByConversation(activeId);
    final assistantMsg = msgs.last;
    final blocks = decodeMessageBlocks(assistantMsg.blocksJson);
    final toolCalls = blocks.whereType<ToolCallBlock>().toList();

    // 全程仅展示 2 个真实执行的工具调用（list_skills、list_mcp_servers 各一次），不出现重复卡片
    expect(toolCalls.length, 2);
    expect(toolCalls.map((t) => t.toolName).toList(), [
      'list_skills',
      'list_mcp_servers',
    ]);
    // 跨步复用 "call_0" 被自动改写为唯一 callId
    expect(toolCalls[0].callId, isNot(toolCalls[1].callId));

    // 第 3 步软拦截应回传 already_executed 紧凑提示；第 5 步硬熔断应下发 toolChoice: 'none'
    expect(observedToolPayloads[3].last, contains('already_executed'));
    expect(observedToolChoices.last, 'none');

    // 被拦截/熔断的过渡旁白已回滚，最终正文干净无重复
    final finalText = blocks.whereType<TextBlock>().map((b) => b.text).join();
    expect(finalText, '基于已有工具结果的最终建议');
  });

  test('中转接口省略并行工具 index 且混合重复/新工具时，参数正确归槽且仅执行新工具', () async {
    var turn = 0;
    final adapter = _ScriptedAdapter((req, _) async* {
      if (req.systemPrompt?.contains('对话标题') == true) {
        yield const ContentDeltaEvent('并行工具测试');
        yield const DoneEvent(finishReason: 'stop');
        return;
      }
      turn++;
      if (turn == 1) {
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'c1',
          name: 'list_skills',
          argumentsDelta: '{}',
        );
        yield const DoneEvent(finishReason: 'tool_calls');
      } else if (turn == 2) {
        // 模拟省略 index（全为 0）的并行调用：第 1 个为重复的 list_skills，第 2 个为新的 list_mcp_servers（且参数分片到达且不含 id）
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'c2',
          name: 'list_skills',
          argumentsDelta: '{',
        );
        yield const ToolCallDeltaEvent(index: 0, argumentsDelta: '}');
        yield const ToolCallDeltaEvent(
          index: 0,
          id: 'c3',
          name: 'list_mcp_servers',
          argumentsDelta: '{',
        );
        yield const ToolCallDeltaEvent(index: 0, argumentsDelta: '}');
        yield const DoneEvent(finishReason: 'tool_calls');
      } else {
        yield const ContentDeltaEvent('全部检查完毕');
        yield const DoneEvent(finishReason: 'stop');
      }
    });

    final container = await createContainer(adapter);
    addTearDown(container.dispose);

    await container
        .read(chatControllerProvider.notifier)
        .sendMessage(text: '并行查一下工具');
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final activeId = container.read(activeConversationIdProvider)!;
    final msgs = await db.messageDao.getMessagesByConversation(activeId);
    final blocks = decodeMessageBlocks(msgs.last.blocksJson);
    final toolCalls = blocks.whereType<ToolCallBlock>().toList();

    // 混合批次中重复的 list_skills 未重复入列 UI，仅展示 2 个唯一工具调用，且参数 JSON 均完整未串台
    expect(toolCalls.map((t) => t.toolName).toList(), [
      'list_skills',
      'list_mcp_servers',
    ]);
    expect(toolCalls[0].argumentsJson, '{}');
    expect(toolCalls[1].argumentsJson, '{}');
    expect(msgs.last.plainText, contains('全部检查完毕'));
  });
}
