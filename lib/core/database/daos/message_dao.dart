import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/tables/conversations_table.dart';
import 'package:cat_ball/core/database/tables/messages_table.dart';
import 'package:drift/drift.dart';

part 'message_dao.g.dart';

/// 对话消息数据访问对象（DAO）
///
/// 负责按会话按需加载与监听消息列表（不再全库一次性读入内存），
/// 支持流式完成后的统一落库、单条删除以及“编辑后截断后续分支”操作。
@DriftAccessor(tables: [Messages, Conversations])
class MessageDao extends DatabaseAccessor<AppDatabase> with _$MessageDaoMixin {
  MessageDao(super.db);

  /// 按会话 ID 实时监听消息列表（按时间升序排列）
  Stream<List<MessageEntity>> watchMessagesByConversation(
    String conversationId,
  ) {
    return (select(messages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  /// 一次性查询指定会话的全部消息（用于组装大模型上下文或导出会话）
  Future<List<MessageEntity>> getMessagesByConversation(String conversationId) {
    return (select(messages)
          ..where((t) => t.conversationId.equals(conversationId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  /// 按 ID 查询单条消息
  Future<MessageEntity?> getMessageById(String id) {
    return (select(messages)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 新增或更新消息，并在同一事务内刷新所属会话的 `updatedAt` 时间戳
  Future<void> upsertMessage(MessagesCompanion entry) {
    return transaction(() async {
      await into(messages).insertOnConflictUpdate(entry);
      if (entry.conversationId.present) {
        await (update(conversations)
              ..where((t) => t.id.equals(entry.conversationId.value)))
            .write(ConversationsCompanion(updatedAt: Value(DateTime.now())));
      }
    });
  }

  /// 删除单条消息
  Future<int> deleteMessage(String id) {
    return (delete(messages)..where((t) => t.id.equals(id))).go();
  }

  /// 删除指定会话中在 [afterTime] 之后（严格大于）产生的所有消息
  Future<int> deleteMessagesAfter({
    required String conversationId,
    required DateTime afterTime,
  }) {
    return (delete(messages)..where(
          (t) =>
              t.conversationId.equals(conversationId) &
              t.createdAt.isBiggerThanValue(afterTime),
        ))
        .go();
  }

  /// 按会话内消息顺序精确删除指定 [anchorMessageId] 之后的所有消息
  ///
  /// 相比纯时间戳比较，可彻底避免同一秒内连续生成的用户/AI 消息因秒级精度碰撞导致的截断漏删；
  /// 当 [includeAnchor] 为 `true` 时同时删除锚点消息本身（常用于“重新生成当前 AI 回复”）。
  Future<int> deleteMessagesFromAnchor({
    required String conversationId,
    required String anchorMessageId,
    bool includeAnchor = false,
  }) async {
    final all = await getMessagesByConversation(conversationId);
    final index = all.indexWhere((m) => m.id == anchorMessageId);
    if (index == -1) return 0;

    final startIndex = includeAnchor ? index : index + 1;
    if (startIndex >= all.length) return 0;

    final idsToDelete = all.sublist(startIndex).map((m) => m.id).toList();
    return (delete(messages)..where((t) => t.id.isIn(idsToDelete))).go();
  }

  /// 清空指定会话下的全部消息（保留会话壳子）
  Future<int> clearConversationMessages(String conversationId) {
    return (delete(
      messages,
    )..where((t) => t.conversationId.equals(conversationId))).go();
  }
}
