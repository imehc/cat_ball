import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/storage/attachment_storage.dart';
import 'package:cat_ball/core/storage/secure_storage.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/settings/application/backup_sync_service.dart';
import 'package:cat_ball/features/settings/application/cache_service.dart';
import 'package:cat_ball/features/tools/application/builtin_agent_tools.dart';
import 'package:cat_ball/features/tools/application/mcp_client.dart';
import 'package:cat_ball/features/tools/application/skill_registry_service.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/shared/widgets/file_diff_preview.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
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
  group('McpJsonCodec 标准 Claude/ChatGPT JSON 编解码', () {
    test('完整解析并回写 stdio(args/env) 与 http(headers) mcpServers JSON', () {
      const sampleJson = '''{
        "mcpServers": {
          "filesystem": {
            "command": "npx",
            "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"],
            "env": {"NODE_ENV": "production"}
          },
          "remote-docs": {
            "url": "https://mcp.example.com/mcp",
            "headers": {"Authorization": "Bearer secret"}
          }
        }
      }''';

      final parsed = McpJsonCodec.parseStandardConfig(sampleJson);
      expect(parsed.length, 2);

      final fs = parsed.firstWhere((e) => e.name == 'filesystem');
      expect(fs.transportType, McpTransportType.stdio);
      expect(fs.command, 'npx');
      expect(fs.args, [
        '-y',
        '@modelcontextprotocol/server-filesystem',
        '/tmp',
      ]);
      expect(fs.env['NODE_ENV'], 'production');

      final remote = parsed.firstWhere((e) => e.name == 'remote-docs');
      expect(remote.transportType, McpTransportType.streamableHttp);
      expect(remote.url, 'https://mcp.example.com/mcp');
      expect(remote.headers['Authorization'], 'Bearer secret');

      final encoded = McpJsonCodec.encodeStandardConfig(parsed);
      final reparsed = McpJsonCodec.parseStandardConfig(encoded);
      expect(reparsed.length, 2);
      expect(
        reparsed
            .firstWhere((e) => e.name == 'remote-docs')
            .headers['Authorization'],
        'Bearer secret',
      );
    });
  });

  group('SkillRegistryService skills.sh 搜索、拉取与 ZIP 解析', () {
    test('搜索 skills.sh 并从 GitHub raw 拉取 SKILL.md', () async {
      final dio = Dio();
      dio.httpClientAdapter = _MockToolHttpAdapter((options) async {
        if (options.uri.host == 'skills.sh') {
          return ResponseBody.fromString(
            jsonEncode({
              'skills': [
                {
                  'id': 'flutter/agent-plugins/flutter-layout',
                  'source': 'flutter/agent-plugins',
                  'skillId': 'flutter-layout',
                  'name': 'flutter-layout',
                  'installs': 12345,
                },
              ],
            }),
            200,
            headers: {
              Headers.contentTypeHeader: ['application/json'],
            },
          );
        }
        return ResponseBody.fromString(
          '---\n'
          'name: flutter-layout\n'
          'description: Build clean responsive Flutter layouts.\n'
          '---\n\n'
          '# Steps\nUse LayoutBuilder.',
          200,
          headers: {
            Headers.contentTypeHeader: ['text/plain'],
          },
        );
      });

      final registry = SkillRegistryService(dio: dio);
      final items = await registry.searchSkills('flutter');
      expect(items.length, 1);
      expect(items.first.source, 'flutter/agent-plugins');

      final skill = await registry.fetchSkillFromRegistry(items.first);
      expect(skill.name, 'flutter-layout');
      expect(skill.description, 'Build clean responsive Flutter layouts.');
      expect(skill.instructions, contains('Use LayoutBuilder.'));
    });

    test('从 ZIP 压缩包解析多个 SKILL.md 并过滤 __MACOSX 隐藏文件', () {
      final archive = Archive();
      final skill1Bytes = utf8.encode(
        '---\nname: code-review\ndescription: Review diffs.\n---\nCheck edge cases.',
      );
      final macosxNoise = utf8.encode('noise');
      archive.addFile(
        ArchiveFile('code-review/SKILL.md', skill1Bytes.length, skill1Bytes),
      );
      archive.addFile(
        ArchiveFile(
          '__MACOSX/code-review/._SKILL.md',
          macosxNoise.length,
          macosxNoise,
        ),
      );

      final zipBytes = Uint8List.fromList(ZipEncoder().encode(archive));
      final parsed = SkillRegistryService.parseSkillsFromZip(zipBytes);
      expect(parsed.length, 1);
      expect(parsed.first.name, 'code-review');
      expect(parsed.first.description, 'Review diffs.');
      expect(parsed.first.instructions, 'Check edge cases.');
    });
  });

  group('BuiltinAgentToolsService AI 自主创建/使用 Skill 与连接 MCP', () {
    test('支持 create_skill -> use_skill 与 add_mcp_server 工具执行', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );
      addTearDown(container.dispose);

      final tools = container.read(builtinAgentToolsServiceProvider);
      final createRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolCreateSkill,
        arguments: {
          'name': 'sql-audit',
          'description': 'Audit SQL queries for safety',
          'instructions': 'Always check parameterized queries.',
        },
      );
      expect(createRes.isError, isFalse);

      final useRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolUseSkill,
        arguments: {'name': 'sql-audit'},
      );
      expect(useRes.isError, isFalse);
      expect(useRes.content, contains('Always check parameterized queries.'));

      final addMcpRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolAddMcpServer,
        arguments: {
          'name': 'docs-mcp',
          'url': 'https://mcp.example.com/mcp',
          'connect_now': false,
        },
      );
      expect(addMcpRes.isError, isFalse);
      expect(addMcpRes.mcpConfigChanged, isTrue);
      expect(container.read(mcpServersProvider).single.name, 'docs-mcp');

      final delMcpRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolDeleteMcpServer,
        arguments: {'name': 'docs-mcp'},
      );
      expect(delMcpRes.isError, isFalse);
      expect(container.read(mcpServersProvider), isEmpty);

      final delSkillRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolDeleteSkill,
        arguments: {'name': 'sql-audit'},
      );
      expect(delSkillRes.isError, isFalse);
      expect(container.read(skillsProvider), isEmpty);
    });

    test('AI 可对助手预设进行增删改查并持久化到本地数据库，同时支持工作区目录读写与越界拦截', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase.inMemory();
      final wsDir = await Directory.systemTemp.createTemp('catball_ws_');
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
        if (await wsDir.exists()) await wsDir.delete(recursive: true);
      });

      final tools = container.read(builtinAgentToolsServiceProvider);

      // 1. AI 创建、更新、查询、删除本地助手预设
      final createPreset = await tools.execute(
        toolName: BuiltinAgentToolsService.toolSaveAssistantPreset,
        arguments: {
          'name': 'Rust 顾问',
          'description': '系统编程与内存安全',
          'system_prompt': 'You are a Rust expert.',
          'temperature': 0.3,
        },
      );
      expect(createPreset.isError, isFalse);
      expect(createPreset.content, contains('"created"'));

      final updatePreset = await tools.execute(
        toolName: BuiltinAgentToolsService.toolSaveAssistantPreset,
        arguments: {
          'name': 'Rust 顾问',
          'description': '升级版',
          'system_prompt': 'You are a senior Rust architect.',
        },
      );
      expect(updatePreset.isError, isFalse);
      expect(updatePreset.content, contains('"updated"'));

      final listPresets = await tools.execute(
        toolName: BuiltinAgentToolsService.toolListAssistantPresets,
        arguments: const {},
      );
      expect(listPresets.content, contains('senior Rust architect'));

      final delPreset = await tools.execute(
        toolName: BuiltinAgentToolsService.toolDeleteAssistantPreset,
        arguments: {'name': 'Rust 顾问'},
      );
      expect(delPreset.isError, isFalse);
      expect(await db.assistantDao.getAllAssistants(), isEmpty);

      // 2. 工作区本地文件夹写入、读取、搜索与路径穿越防御
      final writeRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceWriteFile,
        arguments: {
          'relative_path': 'notes/plan.md',
          'content': 'line1\nhello gomao workspace\n',
        },
        workspaceDirectory: wsDir.path,
      );
      expect(writeRes.isError, isFalse);

      final readRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceReadFile,
        arguments: {'relative_path': 'notes/plan.md'},
        workspaceDirectory: wsDir.path,
      );
      expect(readRes.isError, isFalse);
      expect(readRes.content, contains('hello gomao workspace'));

      final searchRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceSearchFiles,
        arguments: {'query': 'gomao'},
        workspaceDirectory: wsDir.path,
      );
      expect(searchRes.isError, isFalse);
      expect(searchRes.content, contains('notes/plan.md'));

      // 越界访问应被拒绝
      final escapeRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceReadFile,
        arguments: {'relative_path': '../../etc/passwd'},
        workspaceDirectory: wsDir.path,
      );
      expect(escapeRes.isError, isTrue);

      // 3. 多文件夹工作区支持（多目录列举、指定 workspace_root 读写、跨目录搜索与越界防护）
      final wsDir2 = await Directory.systemTemp.createTemp('catball_ws2_');
      addTearDown(() async {
        if (await wsDir2.exists()) await wsDir2.delete(recursive: true);
      });
      final writeSecondRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceWriteFile,
        arguments: {
          'workspace_root': wsDir2.path,
          'relative_path': 'docs/readme.txt',
          'content': 'multi-folder gomao token\n',
        },
        workspaceDirectories: [wsDir.path, wsDir2.path],
      );
      expect(writeSecondRes.isError, isFalse);

      final listAllRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceListFiles,
        arguments: const {},
        workspaceDirectories: [wsDir.path, wsDir2.path],
      );
      expect(listAllRes.isError, isFalse);
      expect(listAllRes.content, contains('notes/plan.md'));
      expect(listAllRes.content, contains('docs/readme.txt'));

      final searchAllRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceSearchFiles,
        arguments: {'query': 'gomao'},
        workspaceDirectories: [wsDir.path, wsDir2.path],
      );
      expect(searchAllRes.isError, isFalse);
      expect(searchAllRes.content, contains('notes/plan.md'));
      expect(searchAllRes.content, contains('docs/readme.txt'));

      // ChatWorkspace 多目录序列化与旧版单目录平滑迁移
      final legacyWs = ChatWorkspace.fromJson({
        'id': 'ws-legacy',
        'name': '自定义分组',
        'directoryPath': wsDir.path,
        'createdAt': DateTime(2026, 1, 1).toIso8601String(),
      });
      expect(legacyWs.directoryPaths, [wsDir.path]);
      final multiWs = legacyWs.copyWith(
        directoryPaths: [wsDir.path, wsDir2.path, wsDir.path],
      );
      expect(multiWs.directoryPaths.length, 2);
      final restored = ChatWorkspace.fromJson(multiWs.toJson());
      expect(restored.directoryPaths, [wsDir.path, wsDir2.path]);

      // ToolResultBlock 执行耗时序列化往返
      const tr = ToolResultBlock(
        callId: 'c1',
        toolName: 'workspace_read_file',
        content: 'ok',
        durationMs: 342,
      );
      final decodedTr = MessageBlock.fromJson(tr.toJson()) as ToolResultBlock;
      expect(decodedTr.durationMs, 342);
      expect(decodedTr, tr);

      // 4. 覆盖写入文件时捕获修改前快照（供 Diff 预览与一键回退），并保持给模型的 llmContent 精简
      final overwriteRes = await tools.execute(
        toolName: BuiltinAgentToolsService.toolWorkspaceWriteFile,
        arguments: {
          'relative_path': 'notes/plan.md',
          'content': 'line1\nhello updated workspace\nextra line\n',
        },
        workspaceDirectory: wsDir.path,
      );
      expect(overwriteRes.isError, isFalse);
      final snap = WorkspaceFileChangeSnapshot.tryParse(overwriteRes.content);
      expect(snap, isNotNull);
      expect(snap!.existedBefore, isTrue);
      expect(snap.beforeContent, contains('hello gomao workspace'));
      expect(snap.afterContent, contains('hello updated workspace'));
      expect(snap.addedLines, 2);
      expect(snap.removedLines, 1);
      expect(overwriteRes.llmContent, isNotNull);
      expect(overwriteRes.llmContent, isNot(contains('before_content')));

      // Token 紧凑格式化（k / m）
      expect(TextUtils.formatCompactTokens(850), '850');
      expect(TextUtils.formatCompactTokens(1250), '1.3k');
      expect(TextUtils.formatCompactTokens(128000), '128k');
      expect(TextUtils.formatCompactTokens(1500000), '1.5m');
    });
  });

  group('CacheService 本地缓存统计与安全清理', () {
    test('准确统计数据库、附件/孤儿文件与临时缓存，清理时保留有效附件', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = AppDatabase.inMemory();

      final docDir = await Directory.systemTemp.createTemp('catball_doc_');
      final tempDir = await Directory.systemTemp.createTemp('catball_tmp_');
      addTearDown(() async {
        await db.close();
        if (await docDir.exists()) await docDir.delete(recursive: true);
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      });

      final storage = AttachmentStorage(
        rootDirectoryProvider: () async => docDir,
      );
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
          attachmentStorageProvider.overrideWithValue(storage),
        ],
      );
      addTearDown(container.dispose);

      // 准备一个被引用的附件与一个孤儿附件
      await db.conversationDao.upsertConversation(
        ConversationsCompanion.insert(id: 'c1', title: '缓存测试'),
      );
      await db.messageDao.upsertMessage(
        MessagesCompanion.insert(id: 'm1', conversationId: 'c1', role: 'user'),
      );
      final keptRel = await storage.saveBytes(
        bytes: Uint8List.fromList(List.filled(200, 1)),
        originalFileName: 'kept.png',
      );
      await db.attachmentDao.upsertAttachment(
        AttachmentsCompanion.insert(
          id: 'a1',
          messageId: 'm1',
          fileName: 'kept.png',
          mimeType: 'image/png',
          sizeBytes: 200,
          relativePath: keptRel,
        ),
      );
      final orphanRel = await storage.saveBytes(
        bytes: Uint8List.fromList(List.filled(300, 2)),
        originalFileName: 'orphan.png',
      );

      // 准备临时更新缓存文件
      final updDir = Directory(p.join(tempDir.path, 'gomao_updates'));
      await updDir.create(recursive: true);
      await File(
        p.join(updDir.path, 'app.dmg'),
      ).writeAsBytes(Uint8List.fromList(List.filled(500, 3)));

      final cacheService = CacheService(
        container.read(_dummyRefProvider),
        documentsDirProvider: () async => docDir,
        tempDirProvider: () async => tempDir,
      );

      final before = await cacheService.inspect();
      expect(before.attachmentsFileCount, 2);
      expect(before.orphanAttachmentsCount, 1);
      expect(before.orphanAttachmentsBytes, 300);
      expect(before.tempCacheBytes, 500);
      expect(before.clearableBytes, 800);

      final freed = await cacheService.clearCache();
      expect(freed, 800);

      final after = await cacheService.inspect();
      expect(after.attachmentsFileCount, 1);
      expect(after.orphanAttachmentsCount, 0);
      expect(after.tempCacheBytes, 0);
      expect(await (await storage.resolveFile(keptRel)).exists(), isTrue);
      expect(await (await storage.resolveFile(orphanRel)).exists(), isFalse);
    });
  });

  group('McpClientService HTTP JSON-RPC 2.0', () {
    test('支持 tools/list 发现与 tools/call 执行（含 SSE 包装响应与自定义 Headers）', () async {
      RequestOptions? captured;
      final dio = Dio();
      dio.httpClientAdapter = _MockToolHttpAdapter((options) async {
        captured = options;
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
        headers: {'X-API-Key': 'secret-123'},
      );

      final tools = await client.listToolsForServer(server);
      expect(tools.single.name, 'get_weather');
      expect(captured?.headers['X-API-Key'], 'secret-123');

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
          blocksJson: Value(encodeMessageBlocks([const TextBlock(text: '你好')])),
          plainText: const Value('你好'),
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

final _dummyRefProvider = Provider<Ref>((ref) => ref);
