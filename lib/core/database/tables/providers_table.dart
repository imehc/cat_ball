import 'package:drift/drift.dart';

/// 模型服务商配置表（`providers`）
///
/// 存储用户配置的各类大模型接入端点（OpenAI / Anthropic / Gemini / DeepSeek / Ollama 等）。
/// 注意：API Key 明文不落库，表中仅保存指向 `SecureKeyStorage` 的引用键 `apiKeyRef`。
@DataClassName('ProviderEntity')
class Providers extends Table {
  /// 服务商唯一标识（UUID v4）
  TextColumn get id => text()();

  /// 服务商显示名称（如 `OpenAI`、`DeepSeek`、`本地 Ollama`）
  TextColumn get name => text()();

  /// 协议类型标识：`openai_chat` | `openai_responses` | `anthropic` | `gemini` | `ollama`
  TextColumn get protocolType => text()();

  /// API 基础地址（如 `https://api.openai.com/v1`）
  TextColumn get baseUrl => text()();

  /// 关联 `SecureKeyStorage` 中的凭据键名（本地 Ollama 等免密钥场景可为空）
  TextColumn get apiKeyRef => text().nullable()();

  /// 自定义 HTTP 请求头（JSON 对象字符串，如 `{"X-Title": "Gomao"}`）
  TextColumn get customHeadersJson =>
      text().withDefault(const Constant('{}'))();

  /// 是否启用该服务商
  BoolColumn get enabled => boolean().withDefault(const Constant(true))();

  /// 列表排序权重（越小越靠前）
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// 创建时间
  DateTimeColumn get createdAt => dateTime().withDefault(currentDateAndTime)();

  /// 最后更新时间
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();

  @override
  Set<Column<Object>> get primaryKey => {id};
}
