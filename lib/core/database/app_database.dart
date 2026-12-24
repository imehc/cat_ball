import 'package:cat_ball/core/database/daos/assistant_dao.dart';
import 'package:cat_ball/core/database/daos/attachment_dao.dart';
import 'package:cat_ball/core/database/daos/conversation_dao.dart';
import 'package:cat_ball/core/database/daos/message_dao.dart';
import 'package:cat_ball/core/database/daos/provider_dao.dart';
import 'package:cat_ball/core/database/tables/assistants_table.dart';
import 'package:cat_ball/core/database/tables/attachments_table.dart';
import 'package:cat_ball/core/database/tables/conversations_table.dart';
import 'package:cat_ball/core/database/tables/messages_table.dart';
import 'package:cat_ball/core/database/tables/model_configs_table.dart';
import 'package:cat_ball/core/database/tables/providers_table.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'app_database.g.dart';

/// Gomao（戈矛）主数据库定义（`gomao.db`）
///
/// 采用 Drift 管理强类型 SQLite 表结构，包含：
/// - 服务商与模型能力配置（`providers` / `model_configs`）
/// - 助手预设（`assistants`）
/// - 会话、Block 化消息与附件索引（`conversations` / `messages` / `attachments`）
/// - FTS5 全文搜索虚表 `messages_fts` 及自动同步触发器
/// - 严格启用 `PRAGMA foreign_keys = ON`，保障删除服务商/会话/消息时的级联清理
@DriftDatabase(
  tables: [
    Providers,
    ModelConfigs,
    Assistants,
    Conversations,
    Messages,
    Attachments,
  ],
  daos: [ProviderDao, AssistantDao, ConversationDao, MessageDao, AttachmentDao],
)
class AppDatabase extends _$AppDatabase {
  /// 生产环境构造函数，默认使用 `driftDatabase(name: 'gomao')` 打开本地持久化库
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? _openPersistentConnection());

  /// 内存数据库构造函数，专供单元测试与 Widget 测试使用（隔离、极速、无需磁盘清理）
  factory AppDatabase.inMemory() {
    return AppDatabase(NativeDatabase.memory());
  }

  /// 数据库 Schema 版本号
  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (Migrator m) async {
      await m.createAll();
      await _createIndexesAndFts();
    },
    beforeOpen: (OpeningDetails details) async {
      // SQLite 默认关闭外键约束，必须在每次打开连接时显式开启
      await customStatement('PRAGMA foreign_keys = ON;');
    },
  );

  /// 创建高频查询索引以及 FTS5 全文搜索虚表与自动维护触发器
  Future<void> _createIndexesAndFts() async {
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_model_configs_provider
      ON model_configs (provider_id);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_messages_conversation_created
      ON messages (conversation_id, created_at);
    ''');
    await customStatement('''
      CREATE INDEX IF NOT EXISTS idx_attachments_message
      ON attachments (message_id);
    ''');

    // FTS5 虚表：仅对 plain_text 建倒排索引，message_id 与 conversation_id 作为定位字段存储
    await customStatement('''
      CREATE VIRTUAL TABLE IF NOT EXISTS messages_fts USING fts5(
        message_id UNINDEXED,
        conversation_id UNINDEXED,
        plain_text,
        tokenize='unicode61'
      );
    ''');

    // 插入消息时自动同步 FTS5 索引
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS trg_messages_ai
      AFTER INSERT ON messages BEGIN
        INSERT INTO messages_fts (message_id, conversation_id, plain_text)
        VALUES (new.id, new.conversation_id, new.plain_text);
      END;
    ''');

    // 更新消息时先删旧索引再写入新索引
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS trg_messages_au
      AFTER UPDATE OF plain_text ON messages BEGIN
        DELETE FROM messages_fts WHERE message_id = old.id;
        INSERT INTO messages_fts (message_id, conversation_id, plain_text)
        VALUES (new.id, new.conversation_id, new.plain_text);
      END;
    ''');

    // 删除消息（含外键级联删除）时自动移除对应 FTS5 记录
    await customStatement('''
      CREATE TRIGGER IF NOT EXISTS trg_messages_ad
      AFTER DELETE ON messages BEGIN
        DELETE FROM messages_fts WHERE message_id = old.id;
      END;
    ''');
  }

  /// 打开本地持久化 SQLite 连接
  static QueryExecutor _openPersistentConnection() {
    return driftDatabase(name: 'gomao');
  }
}
