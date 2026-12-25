import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:uuid/uuid.dart';

part 'conversation_providers.g.dart';

const _uuid = Uuid();

/// 侧边栏搜索关键词状态
@riverpod
class ConversationSearchQuery extends _$ConversationSearchQuery {
  @override
  String build() => '';

  /// 更新搜索关键词
  void update(String query) => state = query;

  /// 清空搜索关键词
  void clear() => state = '';
}

/// 当前选中的会话 ID 状态（与 `PreferencesStorage` 同步持久化）
@Riverpod(keepAlive: true)
class ActiveConversationId extends _$ActiveConversationId {
  @override
  String? build() {
    return ref.watch(preferencesStorageProvider).activeConversationId;
  }

  /// 切换当前激活会话；传 `null` 表示进入“新建空对话”欢迎态
  Future<void> select(String? conversationId) async {
    state = conversationId;
    await ref
        .read(preferencesStorageProvider)
        .setActiveConversationId(conversationId);
  }
}

/// 响应式会话列表流（支持随搜索词自动在全量监听与 FTS5/LIKE 检索之间切换）
///
/// 使用显式 [StreamProvider] 避免 `riverpod_generator` 与 `drift_dev` 同轮构建时的
/// 生成顺序依赖，保证全新环境单次 `build_runner build` 即可通过。
final conversationListProvider = StreamProvider<List<ConversationEntity>>((
  ref,
) {
  final db = ref.watch(appDatabaseProvider);
  final query = ref.watch(conversationSearchQueryProvider).trim();

  if (query.isEmpty) {
    return db.conversationDao.watchAllConversations();
  }
  // 当存在搜索词时，订阅底层会话流触发自动重查，保证搜索结果实时反映增删改
  return db.conversationDao.watchAllConversations().asyncMap(
    (_) => db.conversationDao.searchConversations(query),
  );
});

/// 当前激活会话实体流
final activeConversationProvider = StreamProvider<ConversationEntity?>((ref) {
  final id = ref.watch(activeConversationIdProvider);
  if (id == null) return Stream.value(null);
  final db = ref.watch(appDatabaseProvider);
  return db.conversationDao.watchConversationById(id);
});

/// 会话管理业务操作控制器（创建、重命名、置顶、删除）
@riverpod
class ConversationActions extends _$ConversationActions {
  @override
  void build() {}

  /// 创建一个新会话并立即设为当前激活会话
  Future<String> createConversation({
    required String title,
    String? modelConfigId,
    String? assistantId,
  }) async {
    final db = ref.read(appDatabaseProvider);
    final id = _uuid.v4();
    final now = DateTime.now();

    await db.conversationDao.upsertConversation(
      ConversationsCompanion.insert(
        id: id,
        title: title,
        modelConfigId: Value(modelConfigId),
        assistantId: Value(assistantId),
        createdAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    await ref.read(activeConversationIdProvider.notifier).select(id);
    return id;
  }

  /// 切换指定会话的置顶状态
  Future<void> togglePin(
    String conversationId, {
    required bool currentlyPinned,
  }) async {
    final db = ref.read(appDatabaseProvider);
    await db.conversationDao.setPinned(
      conversationId,
      isPinned: !currentlyPinned,
    );
  }

  /// 重命名指定会话
  Future<void> rename(String conversationId, String newTitle) async {
    final trimmed = newTitle.trim();
    if (trimmed.isEmpty) return;
    final db = ref.read(appDatabaseProvider);
    await db.conversationDao.renameConversation(conversationId, trimmed);
  }

  /// 将会话移入或移出指定工作区
  Future<void> moveToWorkspace(
    String conversationId,
    String? workspaceId,
  ) async {
    final db = ref.read(appDatabaseProvider);
    await db.conversationDao.setFolderName(conversationId, workspaceId);
  }

  /// 删除指定会话及其关联的本地沙盒附件文件
  Future<void> delete(String conversationId) async {
    final db = ref.read(appDatabaseProvider);
    final attachmentStorage = ref.read(attachmentStorageProvider);

    // 级联删库前先收集关联附件相对路径，删库后同步清理本地沙盒文件
    final attachments = await db.attachmentDao.getAttachmentsByConversation(
      conversationId,
    );
    await db.conversationDao.deleteConversation(conversationId);
    for (final item in attachments) {
      await attachmentStorage.deleteByRelativePath(item.relativePath);
    }

    if (ref.read(activeConversationIdProvider) == conversationId) {
      await ref.read(activeConversationIdProvider.notifier).select(null);
    }
  }
}
