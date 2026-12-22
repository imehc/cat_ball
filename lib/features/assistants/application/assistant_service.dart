import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../protocols/llm_protocol.dart';

const _uuid = Uuid();

/// 实时监听全部助手预设列表（首次为空时自动初始化 4 个内置高质量助手）
final assistantListProvider = StreamProvider<List<AssistantEntity>>((
  ref,
) async* {
  final db = ref.watch(appDatabaseProvider);
  final service = ref.watch(assistantServiceProvider);
  await service.ensureBuiltInPresets();
  yield* db.assistantDao.watchAllAssistants();
});

/// 助手预设管理服务
class AssistantService {
  AssistantService(this._ref);

  final Ref _ref;
  bool _seeded = false;

  /// 首次启动时向空 `assistants` 表写入内置常用助手模板
  Future<void> ensureBuiltInPresets() async {
    if (_seeded) return;
    _seeded = true;
    final db = _ref.read(appDatabaseProvider);
    final existing = await db.assistantDao.getAllAssistants();
    if (existing.isNotEmpty) return;

    final builtIns = <AssistantsCompanion>[
      AssistantsCompanion.insert(
        id: 'builtin_general',
        name: '通用全能助理',
        description: const Value('清晰、准确、结构化的日常问答与信息整理助手'),
        icon: const Value('sparkles'),
        systemPrompt: const Value(
          '你是戈矛（Gomao）智能助手。请用清晰、直接、结构化的方式回答问题，必要时使用 Markdown 列表或表格，不确定时坦诚说明。',
        ),
        thinkingEnabled: const Value(false),
        thinkingEffort: const Value('off'),
        isBuiltIn: const Value(true),
        sortOrder: const Value(0),
      ),
      AssistantsCompanion.insert(
        id: 'builtin_engineer',
        name: '软件架构与编码专家',
        description: const Value('聚焦代码质量、系统设计、排错定位与性能优化'),
        icon: const Value('chevron_left_slash_chevron_right'),
        systemPrompt: const Value(
          '你是一位资深软件架构师与全栈工程师。回答应直击根因，给出可落地的代码示例、边界条件与复杂度/可维护性权衡，避免空泛套话。',
        ),
        temperature: const Value(0.2),
        thinkingEnabled: const Value(true),
        thinkingEffort: const Value('medium'),
        isBuiltIn: const Value(true),
        sortOrder: const Value(1),
      ),
      AssistantsCompanion.insert(
        id: 'builtin_translator',
        name: '中英精翻与润色',
        description: const Value('信达雅技术文档与商务文本互译、语法润色'),
        icon: const Value('globe'),
        systemPrompt: const Value(
          '你是专业的中英双语翻译与文字编辑。用户输入中文则译为地道自然的英文，输入英文则译为流畅准确的中文；保留专有名词与代码格式，无需多余寒暄。',
        ),
        temperature: const Value(0.3),
        isBuiltIn: const Value(true),
        sortOrder: const Value(2),
      ),
      AssistantsCompanion.insert(
        id: 'builtin_writer',
        name: '写作与逻辑顾问',
        description: const Value('提炼结构、打磨观点、生成大纲与纪要'),
        icon: const Value('doc_text'),
        systemPrompt: const Value(
          '你是资深编辑与内容策略顾问。帮助用户梳理逻辑脉络、优化表达节奏、消除冗余表述，使文章观点鲜明且易于阅读。',
        ),
        temperature: const Value(0.7),
        isBuiltIn: const Value(true),
        sortOrder: const Value(3),
      ),
    ];

    for (final item in builtIns) {
      await db.assistantDao.upsertAssistant(item);
    }
  }

  /// 新增或编辑助手预设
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
