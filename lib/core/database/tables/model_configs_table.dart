import 'package:cat_ball/core/database/tables/providers_table.dart';
import 'package:drift/drift.dart';

/// 模型配置表（`model_configs`）
///
/// 每个服务商下可挂载多个模型，记录模型能力标签（视觉、推理、工具、联网）与上下文参数，
/// 供 UI 动态显隐思考开关、附件按钮与联网开关。
@DataClassName('ModelConfigEntity')
class ModelConfigs extends Table {
  /// 模型配置唯一标识（UUID v4）
  TextColumn get id => text()();

  /// 所属服务商 ID（删除服务商时级联删除其下所有模型）
  TextColumn get providerId =>
      text().references(Providers, #id, onDelete: KeyAction.cascade)();

  /// 远端接口实际请求的模型 ID（如 `gpt-5.2`、`claude-sonnet-4-5`、`deepseek-reasoner`）
  TextColumn get modelId => text()();

  /// 界面展示名称
  TextColumn get displayName => text()();

  /// 模型上下文窗口大小（Token 数）
  IntColumn get contextWindow =>
      integer().withDefault(const Constant(128000))();

  /// 单次最大输出 Token 上限（为空时由服务端默认控制）
  IntColumn get maxOutputTokens => integer().nullable()();

  /// 是否支持图片/多模态视觉理解
  BoolColumn get supportsVision =>
      boolean().withDefault(const Constant(false))();

  /// 是否支持深度思考 / 思维链输出
  BoolColumn get supportsReasoning =>
      boolean().withDefault(const Constant(false))();

  /// 是否支持 Function Calling / MCP 工具调用
  BoolColumn get supportsTools =>
      boolean().withDefault(const Constant(false))();

  /// 是否支持协议原生联网搜索（如 Gemini Grounding / OpenAI Web Search）
  BoolColumn get supportsWebSearch =>
      boolean().withDefault(const Constant(false))();

  /// 是否启用该模型（禁用后不在对话模型选择器中展示）
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  /// 是否设为全局默认新建会话模型
  BoolColumn get isDefault => boolean().withDefault(const Constant(false))();

  /// 排序权重
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
