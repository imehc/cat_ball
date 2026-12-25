import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.inMemory();
  });

  tearDown(() async {
    await db.close();
  });

  group('ProviderDao 与外键级联删除', () {
    test('新增服务商、模型、切换默认模型及删除服务商级联清理模型', () async {
      await db.providerDao.upsertProvider(
        ProvidersCompanion.insert(
          id: 'p1',
          name: 'OpenAI',
          protocolType: 'openai_chat',
          baseUrl: 'https://api.openai.com/v1',
          apiKeyRef: const Value('provider_key_p1'),
        ),
      );

      await db.providerDao.upsertModels([
        ModelConfigsCompanion.insert(
          id: 'm1',
          providerId: 'p1',
          modelId: 'gpt-5.2',
          displayName: 'GPT-5.2',
          supportsVision: const Value(true),
          supportsReasoning: const Value(true),
        ),
        ModelConfigsCompanion.insert(
          id: 'm2',
          providerId: 'p1',
          modelId: 'gpt-5-mini',
          displayName: 'GPT-5 Mini',
        ),
      ]);

      await db.providerDao.setDefaultModel('m2');
      final defaultModel = await db.providerDao.getDefaultModel();
      expect(defaultModel?.id, 'm2');

      // 删除服务商后，依赖外键 ON DELETE CASCADE 自动删除其下属全部模型
      await db.providerDao.deleteProvider('p1');
      final remainingM1 = await db.providerDao.getModelById('m1');
      final remainingM2 = await db.providerDao.getModelById('m2');
      expect(remainingM1, isNull);
      expect(remainingM2, isNull);
    });
  });

  group('ConversationDao / MessageDao / AttachmentDao 与 FTS5 全文搜索', () {
    test('置顶会话优先排序，且支持中英文标题与消息正文全文检索', () async {
      final t1 = DateTime(2026, 12, 1, 10, 0);
      final t2 = DateTime(2026, 12, 1, 11, 0);

      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(
          id: 'c1',
          title: 'Flutter 架构重构讨论',
          createdAt: Value(t1),
          updatedAt: Value(t1),
        ),
      );
      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(
          id: 'c2',
          title: 'Rust Async Guide',
          createdAt: Value(t2),
          updatedAt: Value(t2),
        ),
      );

      // c1 置顶后应排在时间更新的 c2 前面
      await db.conversationDao.setPinned('c1', isPinned: true);
      final list = await db.conversationDao.watchAllConversations().first;
      expect(list.map((e) => e.id).toList(), ['c1', 'c2']);

      // 写入包含思考块与正文块的消息
      final blocks = [
        const ThinkingBlock(text: '先分析 SQLite FTS5 的中文检索兼容性', durationMs: 1200),
        const TextBlock(text: 'Gomao 戈矛客户端采用 Drift 配合触发器维护全文索引。'),
      ];
      await db.messageDao.upsertMessage(
        MessagesCompanion.insert(
          id: 'msg1',
          conversationId: 'c1',
          role: 'assistant',
          blocksJson: Value(encodeMessageBlocks(blocks)),
          plainText: Value(extractPlainTextFromBlocks(blocks)),
          createdAt: Value(t1),
        ),
      );

      // 英文关键词检索（命中 FTS5 与 LIKE）
      final enMatches = await db.conversationDao.searchConversations('Drift');
      expect(enMatches.map((e) => e.id), ['c1']);

      // 中文短词检索（验证单字/双字中文不漏召回）
      final zhMatches = await db.conversationDao.searchConversations('戈矛');
      expect(zhMatches.map((e) => e.id), ['c1']);

      // 特殊字符不会触发 FTS5 语法崩溃
      final specialMatches = await db.conversationDao.searchConversations(
        '"unbalanced (query)*',
      );
      expect(specialMatches, isEmpty);
    });

    test('删除会话自动级联清理消息、附件与 FTS5 索引', () async {
      final now = DateTime(2026, 12, 2, 9, 0);
      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(
          id: 'c_del',
          title: '待删除会话',
          createdAt: Value(now),
          updatedAt: Value(now),
        ),
      );
      await db.messageDao.upsertMessage(
        MessagesCompanion.insert(
          id: 'm_del',
          conversationId: 'c_del',
          role: 'user',
          plainText: const Value('unique_token_for_fts_cleanup_test'),
          createdAt: Value(now),
        ),
      );
      await db.attachmentDao.upsertAttachment(
        AttachmentsCompanion.insert(
          id: 'a_del',
          messageId: 'm_del',
          fileName: 'spec.pdf',
          mimeType: 'application/pdf',
          sizeBytes: 2048,
          relativePath: 'attachments/2026-12/spec.pdf',
        ),
      );

      expect(await db.attachmentDao.getAllReferencedRelativePaths(), {
        'attachments/2026-12/spec.pdf',
      });

      await db.conversationDao.deleteConversation('c_del');

      expect(await db.messageDao.getMessagesByConversation('c_del'), isEmpty);
      expect(await db.attachmentDao.getAllReferencedRelativePaths(), isEmpty);
      expect(
        await db.conversationDao.searchConversations(
          'unique_token_for_fts_cleanup_test',
        ),
        isEmpty,
      );
    });

    test('deleteMessagesAfter 精确截断指定时间点之后的分支消息', () async {
      final base = DateTime(2026, 12, 3, 12, 0);
      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(id: 'c_branch', title: '分支测试'),
      );

      for (var i = 0; i < 4; i++) {
        await db.messageDao.upsertMessage(
          MessagesCompanion.insert(
            id: 'msg_$i',
            conversationId: 'c_branch',
            role: i.isEven ? 'user' : 'assistant',
            plainText: Value('content $i'),
            createdAt: Value(base.add(Duration(seconds: i * 10))),
          ),
        );
      }

      // 保留 msg_0 与 msg_1，删除其后的 msg_2 与 msg_3
      await db.messageDao.deleteMessagesAfter(
        conversationId: 'c_branch',
        afterTime: base.add(const Duration(seconds: 10)),
      );

      final remaining = await db.messageDao.getMessagesByConversation(
        'c_branch',
      );
      expect(remaining.map((m) => m.id).toList(), ['msg_0', 'msg_1']);
    });
  });
}
