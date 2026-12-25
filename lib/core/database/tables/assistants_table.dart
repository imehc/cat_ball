import 'package:drift/drift.dart';

/// 助手预设表（`assistants`）
///
/// 用于管理可复用的角色模板（System Prompt + 默认采样参数 + 思考强度），
/// 用户新建对话时可快速套用不同助手（如代码评审、翻译润色、通用助理）。
@DataClassName('AssistantEntity')
class Assistants extends Table {
  /// 助手唯一标识（UUID v4）
  TextColumn get id => text()();

  /// 助手名称
  TextColumn get name => text()();

  /// 简短介绍
  TextColumn get description => text().withDefault(const Constant(''))();

  /// 图标标识（Emoji 或 Cupertino 图标名）
  TextColumn get icon => text().withDefault(const Constant('sparkles'))();

  /// 系统提示词（System Prompt）
  TextColumn get systemPrompt => text().withDefault(const Constant(''))();

  /// 可选绑定的默认模型配置 ID（软关联，删除模型不强制级联删助手）
  TextColumn get defaultModelConfigId => text().nullable()();

  /// 采样温度（0.0 ~ 2.0，为空表示遵循模型默认值）
  RealColumn get temperature => real().nullable()();

  /// Top-P 核采样参数
  RealColumn get topP => real().nullable()();

  /// 携带历史上下文的最大轮数（为空表示不按轮数硬截断）
  IntColumn get contextMessageLimit => integer().nullable()();

  /// 是否默认开启思考模式
  BoolColumn get thinkingEnabled =>
      boolean().withDefault(const Constant(false))();

  /// 默认推理强度：`off` | `low` | `medium` | `high`
  TextColumn get thinkingEffort =>
      text().withDefault(const Constant('medium'))();

  /// 是否为内置助手
  BoolColumn get isBuiltIn => boolean().withDefault(const Constant(false))();

  /// 排序权重
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// 创建时间
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
