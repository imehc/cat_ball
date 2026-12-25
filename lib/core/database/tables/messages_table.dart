import 'package:cat_ball/core/database/tables/conversations_table.dart';
import 'package:drift/drift.dart';

/// 对话消息表（`messages`）
///
/// 采用 Block 化 JSON（`blocksJson`）存储富内容，并维护冗余纯文本列 `plainText`
/// 供 SQLite FTS5 触发器自动同步全文检索索引。
@DataClassName('MessageEntity')
class Messages extends Table {
  /// 消息唯一标识（UUID v4）
  TextColumn get id => text()();

  /// 所属会话 ID（删除会话时级联删除所有关联消息）
  TextColumn get conversationId =>
      text().references(Conversations, #id, onDelete: KeyAction.cascade)();

  /// 角色：`user` | `assistant` | `system` | `tool`
  TextColumn get role => text()();

  /// 消息内容块列表 JSON（对应 `List<MessageBlock>`）
  TextColumn get blocksJson => text().withDefault(const Constant('[]'))();

  /// 提取出的纯文本内容（专供 FTS5 全文搜索与侧边栏预览）
  TextColumn get plainText => text().withDefault(const Constant(''))();

  /// 生成该消息时使用的模型 ID 快照（即使后续修改会话模型仍保留真实来源）
  TextColumn get modelId => text().nullable()();

  /// 生成该消息时使用的服务商 ID 快照
  TextColumn get providerId => text().nullable()();

  /// 输入 Token 消耗
  IntColumn get promptTokens => integer().nullable()();

  /// 输出 Token 消耗
  IntColumn get completionTokens => integer().nullable()();

  /// 思考过程耗时（毫秒）
  IntColumn get thinkingDurationMs => integer().nullable()();

  /// 整体生成耗时（毫秒）
  IntColumn get latencyMs => integer().nullable()();

  /// 消息状态：`streaming` | `completed` | `cancelled` | `error`
  TextColumn get status => text().withDefault(const Constant('completed'))();

  /// 消息创建时间（同时决定会话内的先后顺序）
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
