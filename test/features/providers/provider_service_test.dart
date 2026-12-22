import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:cat_ball/protocols/presets/provider_presets.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

class _FakeOpenAiAdapter extends LlmProtocolAdapter {
  _FakeOpenAiAdapter(this.remoteModels);

  final List<RemoteModelInfo> remoteModels;

  @override
  LlmProtocolType get protocolType => LlmProtocolType.openaiChat;

  @override
  Future<List<RemoteModelInfo>> listModels({
    required LlmProviderConfig config,
    CancelToken? cancelToken,
  }) async {
    return remoteModels;
  }

  @override
  Stream<LlmStreamEvent> streamChat({
    required LlmProviderConfig config,
    required LlmChatRequest request,
    CancelToken? cancelToken,
  }) => const Stream.empty();
}

void main() {
  late AppDatabase db;
  late InMemorySecureKeyStorage secureStorage;
  late ProviderContainer container;

  setUp(() {
    db = AppDatabase.inMemory();
    secureStorage = InMemorySecureKeyStorage();
    final fakeRegistry = LlmProtocolRegistry(
      adapters: {
        LlmProtocolType.openaiChat: _FakeOpenAiAdapter(const [
          RemoteModelInfo(
            modelId: 'deepseek-chat',
            displayName: 'DeepSeek Chat',
            supportsTools: true,
          ),
          RemoteModelInfo(
            modelId: 'deepseek-v3.2',
            displayName: 'DeepSeek V3.2',
            supportsReasoning: true,
            supportsTools: true,
          ),
        ]),
      },
    );
    container = ProviderContainer(
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        secureKeyStorageProvider.overrideWithValue(secureStorage),
        llmProtocolRegistryProvider.overrideWithValue(fakeRegistry),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await db.close();
  });

  test('保存服务商时 API Key 仅入加密存储，支持增量拉取去重与级联删除', () async {
    final service = container.read(providerServiceProvider);
    final deepseekPreset = kProviderPresets.firstWhere(
      (p) => p.id == 'deepseek',
    );

    final providerId = await service.saveProvider(
      name: 'DeepSeek',
      protocolType: LlmProtocolType.openaiChat,
      baseUrl: 'https://api.deepseek.com/v1',
      apiKey: 'sk-secret-key-999',
      presetForInitialModels: deepseekPreset,
    );

    final entity = await db.providerDao.getProviderById(providerId);
    expect(entity, isNotNull);
    // 数据库中只保存引用键，不存明文密钥
    expect(entity!.apiKeyRef, isNot('sk-secret-key-999'));
    expect(await service.readApiKey(entity), 'sk-secret-key-999');

    // 预设已写入 deepseek-chat 与 deepseek-reasoner；同步远端应只新增 deepseek-v3.2
    final syncResult = await service.syncRemoteModels(entity);
    expect(syncResult.total, 2);
    expect(syncResult.added, 1);

    final allModels = await db.providerDao
        .watchModelsByProvider(providerId)
        .first;
    expect(allModels.length, 3);

    // 删除服务商后：API Key 与全部下属模型同步清理
    await service.deleteProvider(entity);
    expect(await secureStorage.read(entity.apiKeyRef!), isNull);
    expect(
      await db.providerDao.watchModelsByProvider(providerId).first,
      isEmpty,
    );
  });
}
