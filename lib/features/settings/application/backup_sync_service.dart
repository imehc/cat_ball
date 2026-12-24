import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:drift/drift.dart';
import 'package:file_picker/file_picker.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// WebDAV 跨端同步配置模型（密码单独存于 `SecureKeyStorage`）
class WebDavConfig {
  const WebDavConfig({
    this.url = '',
    this.username = '',
    this.remoteFileName = 'gomao_backup_v2.json',
  });

  final String url;
  final String username;
  final String remoteFileName;

  bool get isConfigured => url.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
    'url': url,
    'username': username,
    'remoteFileName': remoteFileName,
  };

  factory WebDavConfig.fromJson(Map<String, dynamic> json) {
    return WebDavConfig(
      url: json['url'] as String? ?? '',
      username: json['username'] as String? ?? '',
      remoteFileName:
          json['remoteFileName'] as String? ?? 'gomao_backup_v2.json',
    );
  }
}

/// 备份导入结果统计
class BackupImportSummary {
  const BackupImportSummary({
    required this.providers,
    required this.models,
    required this.assistants,
    required this.conversations,
    required this.messages,
  });

  final int providers;
  final int models;
  final int assistants;
  final int conversations;
  final int messages;
}

/// 数据备份导入导出与 WebDAV 跨端同步服务
///
/// 支持将服务商配置（默认脱敏不导出 API Key，用户可显式勾选包含）、模型列表、助手预设、
/// 全部历史会话与 Block 化消息打包为标准化 `schemaVersion: 2` JSON 备份文件，
/// 并支持本地导入恢复或通过 WebDAV（如坚果云、Nextcloud、群晖 NAS）跨端同步。
class BackupSyncService {
  BackupSyncService(this._ref);

  static const int currentBackupSchemaVersion = 2;
  static const String webDavPrefKey = 'gomao_webdav_config';
  static const String webDavPasswordKey = 'gomao_webdav_password';

  final Ref _ref;

  /// 构建完整 JSON 备份快照字符串
  Future<String> buildBackupJson({bool includeApiKeys = false}) async {
    final db = _ref.read(appDatabaseProvider);
    final secureStorage = _ref.read(secureKeyStorageProvider);

    final providers = await db.select(db.providers).get();
    final models = await db.select(db.modelConfigs).get();
    final assistants = await db.select(db.assistants).get();
    final conversations = await db.select(db.conversations).get();
    final messages = await db.select(db.messages).get();

    final providerMaps = <Map<String, dynamic>>[];
    for (final item in providers) {
      String? apiKey;
      if (includeApiKeys &&
          item.apiKeyRef != null &&
          item.apiKeyRef!.isNotEmpty) {
        apiKey = await secureStorage.read(item.apiKeyRef!);
      }
      providerMaps.add({
        'id': item.id,
        'name': item.name,
        'protocolType': item.protocolType,
        'baseUrl': item.baseUrl,
        'customHeadersJson': item.customHeadersJson,
        'enabled': item.enabled,
        'sortOrder': item.sortOrder,
        'createdAt': item.createdAt.toIso8601String(),
        'updatedAt': item.updatedAt.toIso8601String(),
        if (apiKey != null && apiKey.isNotEmpty) 'apiKey': apiKey,
      });
    }

    final workspaces = _ref.read(workspacesProvider);
    final mcpServers = _ref.read(mcpServersProvider);
    final skills = _ref.read(skillsProvider);

    final payload = {
      'app': 'Gomao',
      'schemaVersion': currentBackupSchemaVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'includesApiKeys': includeApiKeys,
      'workspaces': [for (final w in workspaces) w.toJson()],
      'mcpServers': [for (final s in mcpServers) s.toJson()],
      'skills': [for (final s in skills) s.toJson()],
      'providers': providerMaps,
      'models': [
        for (final m in models)
          {
            'id': m.id,
            'providerId': m.providerId,
            'modelId': m.modelId,
            'displayName': m.displayName,
            'contextWindow': m.contextWindow,
            'maxOutputTokens': m.maxOutputTokens,
            'supportsVision': m.supportsVision,
            'supportsReasoning': m.supportsReasoning,
            'supportsTools': m.supportsTools,
            'supportsWebSearch': m.supportsWebSearch,
            'enabled': m.enabled,
            'isDefault': m.isDefault,
            'sortOrder': m.sortOrder,
          },
      ],
      'assistants': [
        for (final a in assistants)
          {
            'id': a.id,
            'name': a.name,
            'description': a.description,
            'icon': a.icon,
            'systemPrompt': a.systemPrompt,
            'defaultModelConfigId': a.defaultModelConfigId,
            'temperature': a.temperature,
            'topP': a.topP,
            'contextMessageLimit': a.contextMessageLimit,
            'thinkingEnabled': a.thinkingEnabled,
            'thinkingEffort': a.thinkingEffort,
            'isBuiltIn': a.isBuiltIn,
            'sortOrder': a.sortOrder,
            'createdAt': a.createdAt.toIso8601String(),
          },
      ],
      'conversations': [
        for (final c in conversations)
          {
            'id': c.id,
            'title': c.title,
            'modelConfigId': c.modelConfigId,
            'assistantId': c.assistantId,
            'systemPromptOverride': c.systemPromptOverride,
            'parametersJson': c.parametersJson,
            'isPinned': c.isPinned,
            'folderName': c.folderName,
            'createdAt': c.createdAt.toIso8601String(),
            'updatedAt': c.updatedAt.toIso8601String(),
          },
      ],
      'messages': [
        for (final msg in messages)
          {
            'id': msg.id,
            'conversationId': msg.conversationId,
            'role': msg.role,
            'blocksJson': msg.blocksJson,
            'plainText': msg.plainText,
            'modelId': msg.modelId,
            'providerId': msg.providerId,
            'promptTokens': msg.promptTokens,
            'completionTokens': msg.completionTokens,
            'thinkingDurationMs': msg.thinkingDurationMs,
            'latencyMs': msg.latencyMs,
            'status': msg.status,
            'createdAt': msg.createdAt.toIso8601String(),
          },
      ],
    };

    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 从 JSON 备份字符串事务性增量合并恢复到数据库
  Future<BackupImportSummary> restoreFromBackupJson(String rawJson) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('备份文件格式无效：根节点必须是 JSON 对象');
    }
    final version = decoded['schemaVersion'] as int?;
    if (version == null || version > currentBackupSchemaVersion) {
      throw FormatException('不支持的备份文件版本：$version');
    }

    final db = _ref.read(appDatabaseProvider);
    final secureStorage = _ref.read(secureKeyStorageProvider);

    final rawProviders = (decoded['providers'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final rawModels = (decoded['models'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final rawAssistants = (decoded['assistants'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final rawConversations =
        (decoded['conversations'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
    final rawMessages = (decoded['messages'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final rawWorkspaces = (decoded['workspaces'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(ChatWorkspace.fromJson)
        .where((w) => w.name.trim().isNotEmpty)
        .toList();

    if (rawWorkspaces.isNotEmpty) {
      final existingWs = _ref.read(workspacesProvider);
      final mergedMap = <String, ChatWorkspace>{
        for (final w in existingWs) w.id: w,
        for (final w in rawWorkspaces) w.id: w,
      };
      await _ref
          .read(sharedPreferencesProvider)
          .setString(
            WorkspacesNotifier.prefKey,
            jsonEncode(mergedMap.values.map((w) => w.toJson()).toList()),
          );
      _ref.invalidate(workspacesProvider);
    }

    final rawMcpServers = (decoded['mcpServers'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(McpServerConfig.fromJson)
        .toList();
    if (rawMcpServers.isNotEmpty) {
      final existingMcp = _ref.read(mcpServersProvider);
      final mergedMcp = <String, McpServerConfig>{
        for (final s in existingMcp) s.id: s,
        for (final s in rawMcpServers) s.id: s,
      };
      await _ref
          .read(sharedPreferencesProvider)
          .setString(
            McpServersNotifier.prefKey,
            jsonEncode(mergedMcp.values.map((s) => s.toJson()).toList()),
          );
      _ref.invalidate(mcpServersProvider);
    }

    final rawSkills = (decoded['skills'] as List<dynamic>? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SkillConfig.fromJson)
        .where((s) => s.name.isNotEmpty)
        .toList();
    if (rawSkills.isNotEmpty) {
      final existingSkills = _ref.read(skillsProvider);
      final mergedSkills = <String, SkillConfig>{
        for (final s in existingSkills) s.id: s,
        for (final s in rawSkills) s.id: s,
      };
      await _ref
          .read(sharedPreferencesProvider)
          .setString(
            SkillsNotifier.prefKey,
            jsonEncode(mergedSkills.values.map((s) => s.toJson()).toList()),
          );
      _ref.invalidate(skillsProvider);
    }

    // 1. 恢复服务商及其可选密钥
    for (final pMap in rawProviders) {
      final id = pMap['id'] as String? ?? '';
      if (id.isEmpty) continue;
      final apiKey = pMap['apiKey'] as String?;
      String? keyRef;
      if (apiKey != null && apiKey.isNotEmpty) {
        keyRef = ProviderService.apiKeyStorageKey(id);
        await secureStorage.write(keyRef, apiKey);
      }
      await db.providerDao.upsertProvider(
        ProvidersCompanion.insert(
          id: id,
          name: pMap['name'] as String? ?? 'Provider',
          protocolType: pMap['protocolType'] as String? ?? 'openai_chat',
          baseUrl: pMap['baseUrl'] as String? ?? '',
          apiKeyRef: Value(keyRef),
          customHeadersJson: Value(
            pMap['customHeadersJson'] as String? ?? '{}',
          ),
          enabled: Value(pMap['enabled'] as bool? ?? true),
          sortOrder: Value(pMap['sortOrder'] as int? ?? 0),
          createdAt: Value(
            DateTime.tryParse(pMap['createdAt'] as String? ?? '') ??
                DateTime.now(),
          ),
          updatedAt: Value(
            DateTime.tryParse(pMap['updatedAt'] as String? ?? '') ??
                DateTime.now(),
          ),
        ),
      );
    }

    // 2. 在单个事务内恢复模型、助手、会话与消息
    await db.transaction(() async {
      for (final m in rawModels) {
        final id = m['id'] as String? ?? '';
        final providerId = m['providerId'] as String? ?? '';
        if (id.isEmpty || providerId.isEmpty) continue;
        await db.providerDao.upsertModel(
          ModelConfigsCompanion.insert(
            id: id,
            providerId: providerId,
            modelId: m['modelId'] as String? ?? '',
            displayName: m['displayName'] as String? ?? '',
            contextWindow: Value(m['contextWindow'] as int? ?? 128000),
            maxOutputTokens: Value(m['maxOutputTokens'] as int?),
            supportsVision: Value(m['supportsVision'] as bool? ?? false),
            supportsReasoning: Value(m['supportsReasoning'] as bool? ?? false),
            supportsTools: Value(m['supportsTools'] as bool? ?? false),
            supportsWebSearch: Value(m['supportsWebSearch'] as bool? ?? false),
            enabled: Value(m['enabled'] as bool? ?? true),
            isDefault: Value(m['isDefault'] as bool? ?? false),
            sortOrder: Value(m['sortOrder'] as int? ?? 0),
          ),
        );
      }

      for (final a in rawAssistants) {
        final id = a['id'] as String? ?? '';
        if (id.isEmpty) continue;
        await db.assistantDao.upsertAssistant(
          AssistantsCompanion.insert(
            id: id,
            name: a['name'] as String? ?? '',
            description: Value(a['description'] as String? ?? ''),
            icon: Value(a['icon'] as String? ?? 'sparkles'),
            systemPrompt: Value(a['systemPrompt'] as String? ?? ''),
            defaultModelConfigId: Value(a['defaultModelConfigId'] as String?),
            temperature: Value((a['temperature'] as num?)?.toDouble()),
            topP: Value((a['topP'] as num?)?.toDouble()),
            contextMessageLimit: Value(a['contextMessageLimit'] as int?),
            thinkingEnabled: Value(a['thinkingEnabled'] as bool? ?? false),
            thinkingEffort: Value(a['thinkingEffort'] as String? ?? 'off'),
            isBuiltIn: Value(a['isBuiltIn'] as bool? ?? false),
            sortOrder: Value(a['sortOrder'] as int? ?? 0),
            createdAt: Value(
              DateTime.tryParse(a['createdAt'] as String? ?? '') ??
                  DateTime.now(),
            ),
          ),
        );
      }

      for (final c in rawConversations) {
        final id = c['id'] as String? ?? '';
        if (id.isEmpty) continue;
        await db.conversationDao.upsertConversation(
          ConversationsCompanion.insert(
            id: id,
            title: c['title'] as String? ?? 'Untitled',
            modelConfigId: Value(c['modelConfigId'] as String?),
            assistantId: Value(c['assistantId'] as String?),
            systemPromptOverride: Value(c['systemPromptOverride'] as String?),
            parametersJson: Value(c['parametersJson'] as String? ?? '{}'),
            isPinned: Value(c['isPinned'] as bool? ?? false),
            folderName: Value(c['folderName'] as String?),
            createdAt: Value(
              DateTime.tryParse(c['createdAt'] as String? ?? '') ??
                  DateTime.now(),
            ),
            updatedAt: Value(
              DateTime.tryParse(c['updatedAt'] as String? ?? '') ??
                  DateTime.now(),
            ),
          ),
        );
      }

      for (final msg in rawMessages) {
        final id = msg['id'] as String? ?? '';
        final convId = msg['conversationId'] as String? ?? '';
        if (id.isEmpty || convId.isEmpty) continue;
        await db
            .into(db.messages)
            .insertOnConflictUpdate(
              MessagesCompanion.insert(
                id: id,
                conversationId: convId,
                role: msg['role'] as String? ?? 'user',
                blocksJson: Value(msg['blocksJson'] as String? ?? '[]'),
                plainText: Value(msg['plainText'] as String? ?? ''),
                modelId: Value(msg['modelId'] as String?),
                providerId: Value(msg['providerId'] as String?),
                promptTokens: Value(msg['promptTokens'] as int?),
                completionTokens: Value(msg['completionTokens'] as int?),
                thinkingDurationMs: Value(msg['thinkingDurationMs'] as int?),
                latencyMs: Value(msg['latencyMs'] as int?),
                status: Value(msg['status'] as String? ?? 'completed'),
                createdAt: Value(
                  DateTime.tryParse(msg['createdAt'] as String? ?? '') ??
                      DateTime.now(),
                ),
              ),
            );
      }
    });

    return BackupImportSummary(
      providers: rawProviders.length,
      models: rawModels.length,
      assistants: rawAssistants.length,
      conversations: rawConversations.length,
      messages: rawMessages.length,
    );
  }

  /// 导出本地 JSON 备份文件（桌面端弹出保存框，移动端系统分享；用户取消/关闭分享面板时返回 `false`）
  Future<bool> exportBackupFile({
    bool includeApiKeys = false,
    Rect? sharePositionOrigin,
  }) async {
    final content = await buildBackupJson(includeApiKeys: includeApiKeys);
    final stamp = DateTime.now().toIso8601String().substring(0, 10);
    final fileName = 'gomao_backup_$stamp.json';

    if (PlatformUtils.isDesktop) {
      final uri = await FilePicker.saveFile(
        fileName: fileName,
        bytes: Uint8List.fromList(utf8.encode(content)),
      );
      return uri != null;
    }

    final dir = await getApplicationDocumentsDirectory();
    final exportFile = File(p.join(dir.path, fileName));
    await exportFile.writeAsString(content);
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile(exportFile.path)],
        text: 'Gomao Backup',
        sharePositionOrigin: sharePositionOrigin,
      ),
    );
    return result.status == ShareResultStatus.success;
  }

  /// 选择本地 JSON 备份文件并恢复
  Future<BackupImportSummary?> importBackupFile() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (picked == null) return null;
    final bytes = await picked.readAsBytes();
    final jsonText = utf8.decode(bytes);
    return restoreFromBackupJson(jsonText);
  }

  // ---- WebDAV 跨端同步 ----

  WebDavConfig loadWebDavConfig() {
    final raw = _ref.read(sharedPreferencesProvider).getString(webDavPrefKey);
    if (raw == null || raw.isEmpty) return const WebDavConfig();
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) return WebDavConfig.fromJson(map);
    } catch (_) {}
    return const WebDavConfig();
  }

  Future<String?> readWebDavPassword() {
    return _ref.read(secureKeyStorageProvider).read(webDavPasswordKey);
  }

  Future<void> saveWebDavConfig(WebDavConfig config, {String? password}) async {
    await _ref
        .read(sharedPreferencesProvider)
        .setString(webDavPrefKey, jsonEncode(config.toJson()));
    if (password != null) {
      await _ref
          .read(secureKeyStorageProvider)
          .write(webDavPasswordKey, password.trim());
    }
  }

  String _buildWebDavFileUrl(WebDavConfig config) {
    final base = config.url.trim().replaceAll(RegExp(r'/+$'), '');
    final file = config.remoteFileName.trim().isEmpty
        ? 'gomao_backup_v2.json'
        : config.remoteFileName.trim();
    return '$base/$file';
  }

  Map<String, String> _buildWebDavHeaders(
    WebDavConfig config,
    String? password,
  ) {
    final headers = <String, String>{};
    if (config.username.trim().isNotEmpty) {
      final token = base64Encode(
        utf8.encode('${config.username.trim()}:${password ?? ''}'),
      );
      headers['Authorization'] = 'Basic $token';
    }
    return headers;
  }

  /// 上传当前备份快照至 WebDAV 服务器
  Future<void> uploadToWebDav({bool includeApiKeys = false}) async {
    final config = loadWebDavConfig();
    if (!config.isConfigured) {
      throw StateError('请先填写 WebDAV 服务器地址');
    }
    final password = await readWebDavPassword();
    final content = await buildBackupJson(includeApiKeys: includeApiKeys);
    final dio = _ref.read(llmDioProvider);

    await dio.put<void>(
      _buildWebDavFileUrl(config),
      data: content,
      options: Options(
        headers: {
          ..._buildWebDavHeaders(config, password),
          'Content-Type': 'application/json; charset=utf-8',
        },
      ),
    );
  }

  /// 从 WebDAV 服务器拉取备份快照并合并恢复
  Future<BackupImportSummary> restoreFromWebDav() async {
    final config = loadWebDavConfig();
    if (!config.isConfigured) {
      throw StateError('请先填写 WebDAV 服务器地址');
    }
    final password = await readWebDavPassword();
    final dio = _ref.read(llmDioProvider);

    final response = await dio.get<String>(
      _buildWebDavFileUrl(config),
      options: Options(
        headers: _buildWebDavHeaders(config, password),
        responseType: ResponseType.plain,
      ),
    );
    final raw = response.data ?? '';
    return restoreFromBackupJson(raw);
  }
}

final backupSyncServiceProvider = Provider<BackupSyncService>(
  (ref) => BackupSyncService(ref),
);
