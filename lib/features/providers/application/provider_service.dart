import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/database_providers.dart';
import '../../../protocols/llm_protocol.dart';
import '../../../protocols/llm_registry.dart';
import '../../../protocols/presets/provider_presets.dart';

const _uuid = Uuid();

/// 实时监听全部服务商配置列表
final providerListProvider = StreamProvider<List<ProviderEntity>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.providerDao.watchAllProviders();
});

/// 按服务商 ID 实时监听其下属模型配置列表
final modelsByProviderProvider =
    StreamProvider.family<List<ModelConfigEntity>, String>((ref, providerId) {
      final db = ref.watch(appDatabaseProvider);
      return db.providerDao.watchModelsByProvider(providerId);
    });

/// 实时监听全局全部已启用的模型配置（用于对话顶部模型选择器）
final enabledModelsProvider = StreamProvider<List<ModelConfigEntity>>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return db.providerDao.watchEnabledModels();
});

/// 服务商与模型管理服务
///
/// 统一协调 Drift 数据库、加密密钥存储（`SecureKeyStorage`）与多协议引擎（`LlmProtocolRegistry`），
/// 确保所有涉及 API Key 读写、连通性测试、远端模型同步与级联清理的逻辑全部收敛在业务层。
class ProviderService {
  ProviderService(this._ref);

  final Ref _ref;

  /// 生成服务商在安全存储中的固定键名
  static String apiKeyStorageKey(String providerId) =>
      'gomao_provider_key_$providerId';

  /// 解析服务商自定义 Headers JSON 字符串
  static Map<String, String> parseCustomHeaders(String rawJson) {
    if (rawJson.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map) {
        return {
          for (final entry in decoded.entries)
            if (entry.key.toString().trim().isNotEmpty)
              entry.key.toString().trim(): entry.value.toString(),
        };
      }
    } catch (_) {
      // 容错处理非法 JSON
    }
    return const {};
  }

  /// 读取指定服务商的明文 API Key（仅供编辑表单或构造运行时协议配置使用）
  Future<String?> readApiKey(ProviderEntity provider) async {
    final keyRef = provider.apiKeyRef;
    if (keyRef == null || keyRef.isEmpty) return null;
    return _ref.read(secureKeyStorageProvider).read(keyRef);
  }

  /// 将数据库 [ProviderEntity] 与加密存储中的密钥组装为协议层 [LlmProviderConfig]
  Future<LlmProviderConfig> buildRuntimeConfig(ProviderEntity provider) async {
    final apiKey = await readApiKey(provider);
    return LlmProviderConfig(
      id: provider.id,
      name: provider.name,
      protocolType: LlmProtocolType.fromStorage(provider.protocolType),
      baseUrl: provider.baseUrl,
      apiKey: apiKey,
      customHeaders: parseCustomHeaders(provider.customHeadersJson),
    );
  }

  /// 新增或更新服务商（同时写入加密 API Key；新增自预设时可选自动导入推荐起步模型）
  Future<String> saveProvider({
    String? id,
    required String name,
    required LlmProtocolType protocolType,
    required String baseUrl,
    String? apiKey,
    Map<String, String> customHeaders = const {},
    bool enabled = true,
    ProviderPreset? presetForInitialModels,
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final secureStorage = _ref.read(secureKeyStorageProvider);
    final providerId = id ?? _uuid.v4();
    final keyRef = apiKeyStorageKey(providerId);
    final now = DateTime.now();

    final trimmedKey = apiKey?.trim();
    if (trimmedKey != null && trimmedKey.isNotEmpty) {
      await secureStorage.write(keyRef, trimmedKey);
    } else if (id != null) {
      // 编辑模式下清空 API Key 同步删除旧密钥
      await secureStorage.delete(keyRef);
    }

    await db.providerDao.upsertProvider(
      ProvidersCompanion.insert(
        id: providerId,
        name: name.trim(),
        protocolType: protocolType.storageValue,
        baseUrl: baseUrl.trim(),
        apiKeyRef: Value(
          trimmedKey != null && trimmedKey.isNotEmpty ? keyRef : null,
        ),
        customHeadersJson: Value(jsonEncode(customHeaders)),
        enabled: Value(enabled),
        updatedAt: Value(now),
      ),
    );

    // 仅在新建服务商且选用了含推荐模型的预设时自动写入起步模型
    if (id == null &&
        presetForInitialModels != null &&
        presetForInitialModels.recommendedModels.isNotEmpty) {
      final hasDefault = (await db.providerDao.getDefaultModel()) != null;
      final companions = <ModelConfigsCompanion>[];
      for (
        var i = 0;
        i < presetForInitialModels.recommendedModels.length;
        i++
      ) {
        final m = presetForInitialModels.recommendedModels[i];
        companions.add(
          ModelConfigsCompanion.insert(
            id: _uuid.v4(),
            providerId: providerId,
            modelId: m.modelId,
            displayName: m.displayName,
            contextWindow: Value(m.contextWindow),
            supportsVision: Value(m.supportsVision),
            supportsReasoning: Value(m.supportsReasoning),
            supportsTools: Value(m.supportsTools),
            supportsWebSearch: Value(m.supportsWebSearch),
            isDefault: Value(!hasDefault && i == 0),
            sortOrder: Value(i),
          ),
        );
      }
      await db.providerDao.upsertModels(companions);
    }

    return providerId;
  }

  /// 切换服务商启用/停用状态
  Future<void> setProviderEnabled(ProviderEntity provider, bool enabled) async {
    final db = _ref.read(appDatabaseProvider);
    await db.providerDao.upsertProvider(
      provider
          .toCompanion(true)
          .copyWith(enabled: Value(enabled), updatedAt: Value(DateTime.now())),
    );
  }

  /// 删除服务商（同步删除加密存储中的 API Key，下属模型由数据库外键级联清理）
  Future<void> deleteProvider(ProviderEntity provider) async {
    final db = _ref.read(appDatabaseProvider);
    final secureStorage = _ref.read(secureKeyStorageProvider);
    if (provider.apiKeyRef != null && provider.apiKeyRef!.isNotEmpty) {
      await secureStorage.delete(provider.apiKeyRef!);
    }
    await db.providerDao.deleteProvider(provider.id);
  }

  /// 测试指定服务商连通性（返回耗时毫秒；失败抛出 `LlmException`）
  Future<int> testConnection(ProviderEntity provider) async {
    final config = await buildRuntimeConfig(provider);
    return _ref
        .read(llmProtocolRegistryProvider)
        .testConnection(config: config);
  }

  /// 从远端服务商拉取模型列表并与本地数据库增量合并
  ///
  /// 保留已存在模型的用户自定义开关与能力标签，仅新增尚未入库的远端模型；
  /// 返回本次新发现并写入的模型数量。
  Future<({int total, int added})> syncRemoteModels(
    ProviderEntity provider,
  ) async {
    final db = _ref.read(appDatabaseProvider);
    final config = await buildRuntimeConfig(provider);
    final remoteModels = await _ref
        .read(llmProtocolRegistryProvider)
        .listModels(config: config);

    final existing = await db.providerDao
        .watchModelsByProvider(provider.id)
        .first;
    final existingIds = existing.map((m) => m.modelId).toSet();
    final hasDefault = (await db.providerDao.getDefaultModel()) != null;

    final toInsert = <ModelConfigsCompanion>[];
    var order = existing.length;
    for (final remote in remoteModels) {
      if (existingIds.contains(remote.modelId)) continue;
      final isFirstDefault = !hasDefault && toInsert.isEmpty;
      toInsert.add(
        ModelConfigsCompanion.insert(
          id: _uuid.v4(),
          providerId: provider.id,
          modelId: remote.modelId,
          displayName: remote.displayName,
          contextWindow: Value(remote.contextWindow),
          supportsVision: Value(remote.supportsVision),
          supportsReasoning: Value(remote.supportsReasoning),
          supportsTools: Value(remote.supportsTools),
          supportsWebSearch: Value(remote.supportsWebSearch),
          isDefault: Value(isFirstDefault),
          sortOrder: Value(order++),
        ),
      );
    }

    if (toInsert.isNotEmpty) {
      await db.providerDao.upsertModels(toInsert);
    }
    return (total: remoteModels.length, added: toInsert.length);
  }

  /// 手动新增或编辑单个模型配置
  Future<void> saveModel({
    String? id,
    required String providerId,
    required String modelId,
    required String displayName,
    int contextWindow = 128000,
    int? maxOutputTokens,
    bool supportsVision = false,
    bool supportsReasoning = false,
    bool supportsTools = true,
    bool supportsWebSearch = false,
    bool enabled = true,
    bool isDefault = false,
  }) async {
    final db = _ref.read(appDatabaseProvider);
    final targetId = id ?? _uuid.v4();
    await db.providerDao.upsertModel(
      ModelConfigsCompanion.insert(
        id: targetId,
        providerId: providerId,
        modelId: modelId.trim(),
        displayName: displayName.trim().isEmpty
            ? modelId.trim()
            : displayName.trim(),
        contextWindow: Value(contextWindow),
        maxOutputTokens: Value(maxOutputTokens),
        supportsVision: Value(supportsVision),
        supportsReasoning: Value(supportsReasoning),
        supportsTools: Value(supportsTools),
        supportsWebSearch: Value(supportsWebSearch),
        enabled: Value(enabled),
        isDefault: Value(isDefault),
      ),
    );
    if (isDefault) {
      await db.providerDao.setDefaultModel(targetId);
    }
  }

  /// 切换模型启用状态
  Future<void> setModelEnabled(ModelConfigEntity model, bool enabled) {
    final db = _ref.read(appDatabaseProvider);
    return db.providerDao.upsertModel(
      model.toCompanion(true).copyWith(enabled: Value(enabled)),
    );
  }

  /// 将模型设为全局默认模型
  Future<void> setDefaultModel(String modelConfigId) {
    return _ref
        .read(appDatabaseProvider)
        .providerDao
        .setDefaultModel(modelConfigId);
  }

  /// 删除单个模型配置
  Future<void> deleteModel(String modelConfigId) {
    return _ref
        .read(appDatabaseProvider)
        .providerDao
        .deleteModel(modelConfigId);
  }
}

/// 服务商与模型管理服务 Provider
final providerServiceProvider = Provider<ProviderService>(
  (ref) => ProviderService(ref),
);
