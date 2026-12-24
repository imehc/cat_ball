import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/tables/attachments_table.dart';
import 'package:cat_ball/core/database/tables/messages_table.dart';
import 'package:drift/drift.dart';

part 'attachment_dao.g.dart';

/// 附件元数据访问对象（DAO）
///
/// 维护消息与沙盒本地附件文件的索引映射，配合 `AttachmentStorage` 完成孤儿文件清理。
@DriftAccessor(tables: [Attachments, Messages])
class AttachmentDao extends DatabaseAccessor<AppDatabase>
    with _$AttachmentDaoMixin {
  AttachmentDao(super.db);

  /// 查询指定消息关联的全部附件
  Future<List<AttachmentEntity>> getAttachmentsByMessage(String messageId) {
    return (select(attachments)
          ..where((t) => t.messageId.equals(messageId))
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .get();
  }

  /// 查询指定会话下所有消息关联的附件（用于删除会话前收集待清理文件路径）
  Future<List<AttachmentEntity>> getAttachmentsByConversation(
    String conversationId,
  ) async {
    final query = select(attachments).join([
      innerJoin(messages, messages.id.equalsExp(attachments.messageId)),
    ])..where(messages.conversationId.equals(conversationId));
    final rows = await query.get();
    return rows.map((row) => row.readTable(attachments)).toList();
  }

  /// 新增或更新附件记录
  Future<void> upsertAttachment(AttachmentsCompanion entry) {
    return into(attachments).insertOnConflictUpdate(entry);
  }

  /// 批量写入附件记录
  Future<void> upsertAttachments(List<AttachmentsCompanion> entries) {
    return batch((b) {
      b.insertAllOnConflictUpdate(attachments, entries);
    });
  }

  /// 删除单条附件记录
  Future<int> deleteAttachment(String id) {
    return (delete(attachments)..where((t) => t.id.equals(id))).go();
  }

  /// 获取数据库中全部仍在被引用的附件相对路径集合（供 `AttachmentStorage.cleanOrphans` 使用）
  Future<Set<String>> getAllReferencedRelativePaths() async {
    final query = selectOnly(attachments)
      ..addColumns([attachments.relativePath]);
    final rows = await query.get();
    return rows
        .map((row) => row.read(attachments.relativePath))
        .whereType<String>()
        .toSet();
  }
}
