import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 实时监听全部本地持久化的助手预设列表（不再自动预置内置模板，由用户或 AI 自主创建）
final assistantListProvider = StreamProvider<List<AssistantEntity>>((
  ref,
) async* {
  final db = ref.watch(appDatabaseProvider);
  final service = ref.watch(assistantServiceProvider);
  await service.cleanupLegacyBuiltInPresets();
  yield* db.assistantDao.watchAllAssistants();
});

/// 助手预设管理服务（支持手动与 AI 工具增删改查并持久化至本地 SQLite）
class AssistantService {
  AssistantService(this._ref);

  final Ref _ref;
  bool _cleanedUp = false;

  static const String _legacyCleanupKey = 'gomao_cleaned_builtin_assistants_v1';

  /// 一次性清理早期版本自动写入的默认内置助手预设，保留用户或 AI 自建的预设
  Future<void> cleanupLegacyBuiltInPresets() async {
    if (_cleanedUp) return;
    _cleanedUp = true;
    final prefs = _ref.read(sharedPreferencesProvider);
    if (prefs.getBool(_legacyCleanupKey) == true) return;
    final db = _ref.read(appDatabaseProvider);
    final existing = await db.assistantDao.getAllAssistants();
    for (final item in existing) {
      if (item.isBuiltIn || item.id.startsWith('builtin_')) {
        await db.assistantDao.deleteAssistant(item.id);
      }
    }
    await prefs.setBool(_legacyCleanupKey, true);
  }

  /// 获取全部助手预设快照
  Future<List<AssistantEntity>> getAllAssistants() {
    return _ref.read(appDatabaseProvider).assistantDao.getAllAssistants();
  }

  /// 按名称（忽略大小写）查找助手预设
  Future<AssistantEntity?> findByName(String name) async {
    final lower = name.trim().toLowerCase();
    if (lower.isEmpty) return null;
    final all = await getAllAssistants();
    for (final item in all) {
      if (item.name.trim().toLowerCase() == lower) {
        return item;
      }
    }
    return null;
  }

  /// 新增或编辑助手预设（持久化至本地数据库）
  Future<String> saveAssistant({
    String? id,
    required String name,
    required String description,
    required String systemPrompt,
    String icon = 'sparkles',
    double? temperature,
    int? contextMessageLimit,
    ThinkingEffort thinkingEffort = ThinkingEffort.off,
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final targetId = id ?? _uuid.v4();
    await db.assistantDao.upsertAssistant(
      AssistantsCompanion.insert(
        id: targetId,
        name: name.trim(),
        description: Value(description.trim()),
        icon: Value(icon),
        systemPrompt: Value(systemPrompt.trim()),
        temperature: Value(temperature),
        contextMessageLimit: Value(contextMessageLimit),
        thinkingEnabled: Value(thinkingEffort != ThinkingEffort.off),
        thinkingEffort: Value(thinkingEffort.storageValue),
        isBuiltIn: const Value(false),
      ),
    );
    return targetId;
  }

  /// 删除指定助手预设
  Future<void> deleteAssistant(String id) {
    return _ref.read(appDatabaseProvider).assistantDao.deleteAssistant(id);
  }
}

/// 助手预设服务 Provider
final assistantServiceProvider = Provider<AssistantService>(
  (ref) => AssistantService(ref),
);
