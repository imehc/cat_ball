import 'dart:convert';

import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/settings/application/backup_sync_service.dart';
import 'package:cat_ball/features/tools/application/mcp_client.dart';
import 'package:cat_ball/features/tools/application/web_search_service.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MockToolHttpAdapter implements HttpClientAdapter {
  _MockToolHttpAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => handler(options);
}

void main() {
  group('WebSearchService 联网检索', () {
    test('Tavily 搜索解析与 Prompt 上下文格式化', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockToolHttpAdapter((options) async {
        return ResponseBody.fromString(
          jsonEncode({
            'results': [
              {
                'title': 'Flutter 3.50 Release',
                'url': 'https://flutter.dev/releases',
                'content': 'Flutter 3.50 brings cupertino_ui updates.',
              },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: ['application/json'],
          },
        );
      });

      final service = WebSearchService(dio: dio);
      final results = await service.search(
        query: 'Flutter 3.50',
        config: const WebSearchConfig(
          providerType: WebSearchProviderType.tavily,
          baseUrl: 'https://api.tavily.com',
        ),
        apiKey: 'tvly-test',
      );

      expect(results.length, 1);
      expect(results.first.title, 'Flutter 3.50 Release');
      final formatted = WebSearchService.formatAsPromptContext(results);
      expect(formatted, contains('https://flutter.dev/releases'));
    });
  });

  group('McpClientService HTTP JSON-RPC 2.0', () {
    test('支持 tools/list 发现与 tools/call 执行（含 SSE 包装响应）', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockToolHttpAdapter((options) async {
        final req = options.data as Map<String, dynamic>;
        final method = req['method'] as String;
        if (method == 'tools/list') {
          return ResponseBody.fromString(
            jsonEncode({
              'jsonrpc': '2.0',
              'id': req['id'],
              'result': {
                'tools': [
                  {
                    'name': 'get_weather',
                    'description': '查询指定城市天气',
                    'inputSchema': {
                      'type': 'object',
                      'properties': {
                        'city': {'type': 'string'},
                      },
                    },
                  },
                ],
              },
            }),
            200,
          );
        }
        // 模拟 SSE 包装的 tools/call 返回
        return ResponseBody.fromString(
          'event: message\n'
          'data: ${jsonEncode({
            'jsonrpc': '2.0',
            'id': req['id'],
            'result': {
              'content': [
                {'type': 'text', 'text': '北京 晴 22°C'},
              ],
            },
          })}\n\n',
          200,
        );
      });

      final client = McpClientService(dio: dio);
      const server = McpServerConfig(
        id: 'mcp1',
        name: 'Weather MCP',
        transportType: McpTransportType.streamableHttp,
        url: 'https://mcp.local/rpc',
      );

      final tools = await client.listToolsForServer(server);
      expect(tools.single.name, 'get_weather');

      final res = await client.callTool(
        server: server,
        toolName: 'get_weather',
        arguments: const {'city': 'Beijing'},
      );
      expect(res.isError, isFalse);
      expect(res.content, '北京 晴 22°C');
    });
  });

  group('BackupSyncService 本地备份往返导出与恢复', () {
    test('导出 JSON 备份并在全新空库中完整恢复全部表与可选 API Key', () async {
      driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      // 1. 源数据库写入测试数据
      final sourceDb = AppDatabase.inMemory();
      final sourceSec = InMemorySecureKeyStorage();
      final sourceContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(sourceDb),
          secureKeyStorageProvider.overrideWithValue(sourceSec),
        ],
      );
      addTearDown(() async {
        sourceContainer.dispose();
        await sourceDb.close();
      });

      final ps = sourceContainer.read(providerServiceProvider);
      final pid = await ps.saveProvider(
        name: 'Anthropic',
        protocolType: LlmProtocolType.anthropic,
        baseUrl: 'https://api.anthropic.com',
        apiKey: 'sk-ant-backup-key',
      );
      await ps.saveModel(
        providerId: pid,
        modelId: 'claude-sonnet-5-5',
        displayName: 'Claude Sonnet 5.5',
        supportsReasoning: true,
      );
      await sourceDb.conversationDao.upsertConversation(
        ConversationsCompanion.insert(id: 'conv_1', title: '备份测试会话'),
      );
      await sourceDb.messageDao.upsertMessage(
        MessagesCompanion.insert(
          id: 'msg_1',
          conversationId: 'conv_1',
          role: 'user',
          blocksJson: Value(
            encodeMessageBlocks([const TextBlock(text: '你好戈矛')]),
          ),
          plainText: const Value('你好戈矛'),
        ),
      );

      final backupNoKeys = await sourceContainer
          .read(backupSyncServiceProvider)
          .buildBackupJson(includeApiKeys: false);
      expect(backupNoKeys, isNot(contains('sk-ant-backup-key')));

      final backupWithKeys = await sourceContainer
          .read(backupSyncServiceProvider)
          .buildBackupJson(includeApiKeys: true);
      expect(backupWithKeys, contains('sk-ant-backup-key'));

      // 2. 恢复至全新空库
      final targetDb = AppDatabase.inMemory();
      final targetSec = InMemorySecureKeyStorage();
      final targetContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(targetDb),
          secureKeyStorageProvider.overrideWithValue(targetSec),
        ],
      );
      addTearDown(() async {
        targetContainer.dispose();
        await targetDb.close();
      });

      final summary = await targetContainer
          .read(backupSyncServiceProvider)
          .restoreFromBackupJson(backupWithKeys);

      expect(summary.providers, 1);
      expect(summary.models, 1);
      expect(summary.conversations, 1);
      expect(summary.messages, 1);

      final restoredProvider = await targetDb.providerDao.getProviderById(pid);
      expect(restoredProvider?.name, 'Anthropic');
      expect(
        await targetSec.read(restoredProvider!.apiKeyRef!),
        'sk-ant-backup-key',
      );
      final restoredConv = await targetDb.conversationDao.getConversationById(
        'conv_1',
      );
      expect(restoredConv?.title, '备份测试会话');
    });
  });
}
