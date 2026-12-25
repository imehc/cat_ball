import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/tables/assistants_table.dart';
import 'package:drift/drift.dart';

part 'assistant_dao.g.dart';

/// 助手预设数据访问对象（DAO）
///
/// 负责助手模板的响应式读取与增删改。
@DriftAccessor(tables: [Assistants])
class AssistantDao extends DatabaseAccessor<AppDatabase>
    with _$AssistantDaoMixin {
  AssistantDao(super.db);

  /// 实时监听全部助手预设（按 `sortOrder` 升序、`createdAt` 升序）
  Stream<List<AssistantEntity>> watchAllAssistants() {
    return (select(assistants)..orderBy([
          (t) => OrderingTerm.asc(t.sortOrder),
          (t) => OrderingTerm.asc(t.createdAt),
        ]))
        .watch();
  }

  /// 一次性查询全部助手预设（用于初始化种子检测，避免额外创建流监听）
  Future<List<AssistantEntity>> getAllAssistants() {
    return (select(assistants)..orderBy([
          (t) => OrderingTerm.asc(t.sortOrder),
          (t) => OrderingTerm.asc(t.createdAt),
        ]))
        .get();
  }

  /// 按 ID 查询单个助手
  Future<AssistantEntity?> getAssistantById(String id) {
    return (select(
      assistants,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 新增或更新助手预设
  Future<void> upsertAssistant(AssistantsCompanion entry) {
    return into(assistants).insertOnConflictUpdate(entry);
  }

  /// 删除助手预设
  Future<int> deleteAssistant(String id) {
    return (delete(assistants)..where((t) => t.id.equals(id))).go();
  }
}
