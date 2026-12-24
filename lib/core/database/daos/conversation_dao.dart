import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/tables/conversations_table.dart';
import 'package:cat_ball/core/database/tables/messages_table.dart';
import 'package:drift/drift.dart';

part 'conversation_dao.g.dart';

/// 对话会话数据访问对象（DAO）
///
/// 提供会话列表响应式流、置顶/重命名/删除操作，以及结合 SQLite FTS5 与
/// 子串匹配的跨会话标题与消息正文全文检索。
@DriftAccessor(tables: [Conversations, Messages])
class ConversationDao extends DatabaseAccessor<AppDatabase>
    with _$ConversationDaoMixin {
  ConversationDao(super.db);

  /// 实时监听全部会话列表（置顶会话优先，其次按最近更新时间倒序）
  Stream<List<ConversationEntity>> watchAllConversations() {
    return (select(conversations)..orderBy([
          (t) => OrderingTerm.desc(t.isPinned),
          (t) => OrderingTerm.desc(t.updatedAt),
        ]))
        .watch();
  }

  /// 按 ID 实时监听单个会话
  Stream<ConversationEntity?> watchConversationById(String id) {
    return (select(
      conversations,
    )..where((t) => t.id.equals(id))).watchSingleOrNull();
  }

  /// 按 ID 查询单个会话
  Future<ConversationEntity?> getConversationById(String id) {
    return (select(
      conversations,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 新增或更新会话
  Future<void> upsertConversation(ConversationsCompanion entry) {
    return into(conversations).insertOnConflictUpdate(entry);
  }

  /// 更新会话标题并刷新活跃时间
  Future<void> renameConversation(String id, String newTitle) {
    return (update(conversations)..where((t) => t.id.equals(id))).write(
      ConversationsCompanion(
        title: Value(newTitle.trim()),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 切换会话置顶状态
  Future<void> setPinned(String id, {required bool isPinned}) {
    return (update(conversations)..where((t) => t.id.equals(id))).write(
      ConversationsCompanion(isPinned: Value(isPinned)),
    );
  }

  /// 将会话归属到指定工作区（传 `null` 移出工作区）
  Future<void> setFolderName(String id, String? folderName) {
    return (update(conversations)..where((t) => t.id.equals(id))).write(
      ConversationsCompanion(folderName: Value(folderName)),
    );
  }

  /// 清空指向已删除工作区的所有会话分组标记
  Future<void> clearFolderName(String folderName) {
    return (update(conversations)
          ..where((t) => t.folderName.equals(folderName)))
        .write(const ConversationsCompanion(folderName: Value(null)));
  }

  /// 更新会话绑定的模型配置 ID（支持会话中途切换模型）
  Future<void> updateModelConfig(String id, String? modelConfigId) {
    return (update(conversations)..where((t) => t.id.equals(id))).write(
      ConversationsCompanion(
        modelConfigId: Value(modelConfigId),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 刷新会话最后活跃时间（收到新消息时调用）
  Future<void> touchUpdatedAt(String id, [DateTime? at]) {
    return (update(conversations)..where((t) => t.id.equals(id))).write(
      ConversationsCompanion(updatedAt: Value(at ?? DateTime.now())),
    );
  }

  /// 删除会话（通过外键约束自动级联删除关联消息与附件索引，并触发 FTS5 索引清理）
  Future<int> deleteConversation(String id) {
    return (delete(conversations)..where((t) => t.id.equals(id))).go();
  }

  /// 跨会话标题与消息正文的全文检索
  ///
  /// 结合 FTS5 倒排索引（英文/多词极速匹配）与 `LIKE` 子串匹配（兼容 1~2 字中文检索），
  /// 避免在短中文词搜索下漏召回，同时屏蔽用户输入特殊字符引发的 FTS5 语法错误。
  Future<List<ConversationEntity>> searchConversations(String rawQuery) async {
    final keyword = rawQuery.trim();
    if (keyword.isEmpty) {
      return (select(conversations)..orderBy([
            (t) => OrderingTerm.desc(t.isPinned),
            (t) => OrderingTerm.desc(t.updatedAt),
          ]))
          .get();
    }

    final likePattern = '%${_escapeLike(keyword)}%';
    final ftsQuery = _buildSafeFtsQuery(keyword);

    final matchedIds = <String>{};

    // 1. 先查会话标题与消息正文 LIKE（覆盖中文短词与任意子串）
    final likeRows = await customSelect(
      '''
      SELECT DISTINCT c.id
      FROM conversations c
      LEFT JOIN messages m ON m.conversation_id = c.id
      WHERE c.title LIKE ? ESCAPE '\\'
         OR m.plain_text LIKE ? ESCAPE '\\'
      ''',
      variables: [
        Variable.withString(likePattern),
        Variable.withString(likePattern),
      ],
      readsFrom: {conversations, messages},
    ).get();
    for (final row in likeRows) {
      matchedIds.add(row.read<String>('id'));
    }

    // 2. 补充查询 FTS5 虚表（提升英文多词与词缀召回）
    if (ftsQuery.isNotEmpty) {
      try {
        final ftsRows = await customSelect(
          '''
          SELECT DISTINCT conversation_id
          FROM messages_fts
          WHERE messages_fts MATCH ?
          ''',
          variables: [Variable.withString(ftsQuery)],
        ).get();
        for (final row in ftsRows) {
          matchedIds.add(row.read<String>('conversation_id'));
        }
      } catch (_) {
        // FTS 查询异常时静默降级为上面的 LIKE 结果，确保搜索体验不中断
      }
    }

    if (matchedIds.isEmpty) return const [];

    return (select(conversations)
          ..where((t) => t.id.isIn(matchedIds))
          ..orderBy([
            (t) => OrderingTerm.desc(t.isPinned),
            (t) => OrderingTerm.desc(t.updatedAt),
          ]))
        .get();
  }

  /// 转义 LIKE 通配符，防止 `%` / `_` 被当作通配符误匹配
  String _escapeLike(String input) {
    return input
        .replaceAll(r'\', r'\\')
        .replaceAll('%', r'\%')
        .replaceAll('_', r'\_');
  }

  /// 构造安全的 FTS5 查询表达式，将每个分词用双引号包裹并追加前缀通配 `*`
  String _buildSafeFtsQuery(String input) {
    final tokens = input
        .split(RegExp(r'\s+'))
        .map((t) => t.replaceAll('"', '').trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return '';
    return tokens.map((t) => '"$t"*').join(' AND ');
  }
}
