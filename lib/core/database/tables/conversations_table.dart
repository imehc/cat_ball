import 'package:drift/drift.dart';

/// 对话会话表（`conversations`）
///
/// 记录每个独立会话的标题、关联模型/助手、置顶状态、分组与会话级覆盖参数。
@DataClassName('ConversationEntity')
class Conversations extends Table {
  /// 会话唯一标识（UUID v4）
  TextColumn get id => text()();

  /// 会话标题
  TextColumn get title => text()();

  /// 当前会话绑定的模型配置 ID（允许会话中途自由切换）
  TextColumn get modelConfigId => text().nullable()();

  /// 关联的助手预设 ID
  TextColumn get assistantId => text().nullable()();

  /// 会话级自定义 System Prompt（非空时覆盖助手默认 System Prompt）
  TextColumn get systemPromptOverride => text().nullable()();

  /// 会话级参数覆盖 JSON（如 `temperature`、`topP`、`maxTokens`、`thinkingEffort`）
  TextColumn get parametersJson => text().withDefault(const Constant('{}'))();

  /// 是否置顶显示在侧边栏顶部
  BoolColumn get isPinned => boolean().withDefault(const Constant(false))();

  /// 可选文件夹/分组名称
  TextColumn get folderName => text().nullable()();

  /// 创建时间
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// 最后活跃时间（用于侧边栏按最近对话倒序排列）
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
