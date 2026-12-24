import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/tables/model_configs_table.dart';
import 'package:cat_ball/core/database/tables/providers_table.dart';
import 'package:drift/drift.dart';

part 'provider_dao.g.dart';

/// 服务商与模型配置组合模型，便于 UI 层一次性读取“服务商 + 其下属模型”
class ProviderWithModels {
  const ProviderWithModels({required this.provider, required this.models});

  final ProviderEntity provider;
  final List<ModelConfigEntity> models;
}

/// 服务商与模型配置数据访问对象（DAO）
///
/// 统一封装 `providers` 与 `model_configs` 的响应式监听、增删改查以及默认模型管理。
@DriftAccessor(tables: [Providers, ModelConfigs])
class ProviderDao extends DatabaseAccessor<AppDatabase>
    with _$ProviderDaoMixin {
  ProviderDao(super.db);

  /// 实时监听所有服务商列表（按 `sortOrder` 升序、`createdAt` 升序）
  Stream<List<ProviderEntity>> watchAllProviders() {
    return (select(providers)..orderBy([
          (t) => OrderingTerm.asc(t.sortOrder),
          (t) => OrderingTerm.asc(t.createdAt),
        ]))
        .watch();
  }

  /// 获取所有已启用的服务商
  Future<List<ProviderEntity>> getEnabledProviders() {
    return (select(providers)
          ..where((t) => t.enabled.equals(true))
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .get();
  }

  /// 按 ID 查询单个服务商
  Future<ProviderEntity?> getProviderById(String id) {
    return (select(providers)..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 新增或更新服务商
  Future<void> upsertProvider(ProvidersCompanion entry) {
    return into(providers).insertOnConflictUpdate(entry);
  }

  /// 删除服务商（通过外键约束自动级联删除其下的全部模型配置）
  Future<int> deleteProvider(String id) {
    return (delete(providers)..where((t) => t.id.equals(id))).go();
  }

  /// 实时监听指定服务商下的全部模型配置
  Stream<List<ModelConfigEntity>> watchModelsByProvider(String providerId) {
    return (select(modelConfigs)
          ..where((t) => t.providerId.equals(providerId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.displayName),
          ]))
        .watch();
  }

  /// 实时监听全局所有已启用的模型（仅包含所属服务商也处于启用状态的模型）
  Stream<List<ModelConfigEntity>> watchEnabledModels() {
    final query =
        select(modelConfigs).join([
          innerJoin(providers, providers.id.equalsExp(modelConfigs.providerId)),
        ])..where(
          providers.enabled.equals(true) & modelConfigs.enabled.equals(true),
        );
    query.orderBy([
      OrderingTerm.asc(providers.sortOrder),
      OrderingTerm.asc(modelConfigs.sortOrder),
    ]);
    return query.watch().map(
      (rows) => rows.map((row) => row.readTable(modelConfigs)).toList(),
    );
  }

  /// 按 ID 查询单个模型配置
  Future<ModelConfigEntity?> getModelById(String id) {
    return (select(
      modelConfigs,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
  }

  /// 获取当前全局默认模型；若未显式设置，则返回第一个已启用模型
  Future<ModelConfigEntity?> getDefaultModel() async {
    final explicit =
        await (select(modelConfigs)
              ..where((t) => t.isDefault.equals(true) & t.enabled.equals(true))
              ..limit(1))
            .getSingleOrNull();
    if (explicit != null) return explicit;

    final query =
        select(modelConfigs).join([
            innerJoin(
              providers,
              providers.id.equalsExp(modelConfigs.providerId),
            ),
          ])
          ..where(
            providers.enabled.equals(true) & modelConfigs.enabled.equals(true),
          )
          ..limit(1);
    final row = await query.getSingleOrNull();
    return row?.readTable(modelConfigs);
  }

  /// 新增或更新单个模型配置
  Future<void> upsertModel(ModelConfigsCompanion entry) {
    return into(modelConfigs).insertOnConflictUpdate(entry);
  }

  /// 批量写入模型配置（常用于点击“拉取模型列表”后一次性同步）
  Future<void> upsertModels(List<ModelConfigsCompanion> entries) {
    return batch((b) {
      b.insertAllOnConflictUpdate(modelConfigs, entries);
    });
  }

  /// 将指定模型设为全局默认模型（事务内先清除其他模型的默认标记）
  Future<void> setDefaultModel(String modelConfigId) {
    return transaction(() async {
      await update(
        modelConfigs,
      ).write(const ModelConfigsCompanion(isDefault: Value(false)));
      await (update(modelConfigs)..where((t) => t.id.equals(modelConfigId)))
          .write(const ModelConfigsCompanion(isDefault: Value(true)));
    });
  }

  /// 删除单个模型配置
  Future<int> deleteModel(String id) {
    return (delete(modelConfigs)..where((t) => t.id.equals(id))).go();
  }
}
