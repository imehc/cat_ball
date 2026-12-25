import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/assistants/application/assistant_service.dart';
import 'package:cat_ball/features/tools/application/mcp_client.dart';
import 'package:cat_ball/features/tools/application/skill_registry_service.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:cat_ball/shared/widgets/file_diff_preview.dart';
import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 内置工具执行结果（指示是否变更了 MCP 配置以触发工具清单热刷新；可选提供精简 [llmContent] 避免向模型回传大体积快照）
class BuiltinToolExecutionResult {
  const BuiltinToolExecutionResult({
    required this.content,
    this.llmContent,
    this.isError = false,
    this.mcpConfigChanged = false,
  });

  final String content;
  final String? llmContent;
  final bool isError;
  final bool mcpConfigChanged;
}

/// 内置 Agent 工具调度服务：
/// - MCP 服务的增删改查与连接（支持 AI 自主管理）
/// - Skills 的增删改查、检索与安装（支持 AI 自主管理）
/// - 助手预设的增删改查并持久化到本地数据库（支持 AI 自主管理）
/// - 通用联网搜索与网页正文抓取（不依赖模型商原生搜索字段，所有工具模型开箱可用）
/// - 桌面端工作区本地文件夹读写与检索（严格限制在所选工作区目录内）
class BuiltinAgentToolsService {
  BuiltinAgentToolsService(this._ref);

  final Ref _ref;

  // Skills CRUD
  static const String toolUseSkill = 'use_skill';
  static const String toolCreateSkill = 'create_skill';
  static const String toolDeleteSkill = 'delete_skill';
  static const String toolListSkills = 'list_skills';
  static const String toolSearchSkillsSh = 'search_skills_sh';
  static const String toolInstallSkillSh = 'install_skill_sh';

  // MCP CRUD
  static const String toolAddMcpServer = 'add_mcp_server';
  static const String toolConnectMcpServer = 'connect_mcp_server';
  static const String toolDeleteMcpServer = 'delete_mcp_server';
  static const String toolListMcpServers = 'list_mcp_servers';

  // Assistant Preset CRUD（本地 SQLite 持久化）
  static const String toolListAssistantPresets = 'list_assistant_presets';
  static const String toolSaveAssistantPreset = 'save_assistant_preset';
  static const String toolDeleteAssistantPreset = 'delete_assistant_preset';

  // 联网搜索与网页抓取
  static const String toolWebSearch = 'web_search';
  static const String toolFetchWebpage = 'fetch_webpage';

  // 工作区本地文件工具（仅桌面端绑定文件夹后注入）
  static const String toolWorkspaceListFiles = 'workspace_list_files';
  static const String toolWorkspaceReadFile = 'workspace_read_file';
  static const String toolWorkspaceSearchFiles = 'workspace_search_files';
  static const String toolWorkspaceWriteFile = 'workspace_write_file';

  static const Set<String> readOnlyBuiltinToolNames = {
    toolUseSkill,
    toolListSkills,
    toolListMcpServers,
    toolListAssistantPresets,
    toolWorkspaceListFiles,
    toolWorkspaceReadFile,
    toolWorkspaceSearchFiles,
  };

  static const Set<String> allBuiltinToolNames = {
    toolUseSkill,
    toolCreateSkill,
    toolDeleteSkill,
    toolListSkills,
    toolSearchSkillsSh,
    toolInstallSkillSh,
    toolAddMcpServer,
    toolConnectMcpServer,
    toolDeleteMcpServer,
    toolListMcpServers,
    toolListAssistantPresets,
    toolSaveAssistantPreset,
    toolDeleteAssistantPreset,
    toolWebSearch,
    toolFetchWebpage,
    toolWorkspaceListFiles,
    toolWorkspaceReadFile,
    toolWorkspaceSearchFiles,
    toolWorkspaceWriteFile,
  };

  /// 判断工具名是否属于内置 Agent 工具
  bool isBuiltinTool(String name) => allBuiltinToolNames.contains(name);

  /// 暴露给支持工具调用的大模型的内置工具定义列表
  List<LlmToolDefinition> getToolDefinitions({
    bool enableWebTools = false,
    String? workspaceDirectory,
    List<String> workspaceDirectories = const [],
  }) {
    final effectiveWorkspaceDirs = _mergeWorkspaceRoots(
      workspaceDirectory: workspaceDirectory,
      workspaceDirectories: workspaceDirectories,
    );
    final hasWorkspaceDir =
        PlatformUtils.isDesktop && effectiveWorkspaceDirs.isNotEmpty;

    return [
      // --- Skills ---
      const LlmToolDefinition(
        name: toolUseSkill,
        description:
            'Load and read the full instructions of an installed Skill by name so you can follow its workflow.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Exact name of the skill to load.',
            },
          },
          'required': ['name'],
        },
      ),
      const LlmToolDefinition(
        name: toolCreateSkill,
        description:
            'Create or update a reusable Skill (stored locally in SKILL.md format) for this and future conversations.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description':
                  'Short kebab-case or clear name, e.g. code-review.',
            },
            'description': {
              'type': 'string',
              'description': 'One-line description of when to use this skill.',
            },
            'instructions': {
              'type': 'string',
              'description': 'Full Markdown instructions for the skill.',
            },
            'enabled': {
              'type': 'boolean',
              'description': 'Whether this skill is enabled (default true).',
            },
          },
          'required': ['name', 'description', 'instructions'],
        },
      ),
      const LlmToolDefinition(
        name: toolDeleteSkill,
        description: 'Delete an installed Skill by name.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Name of the skill to delete.',
            },
          },
          'required': ['name'],
        },
      ),
      const LlmToolDefinition(
        name: toolListSkills,
        description:
            'List all installed Skills with their names and descriptions.',
        parametersSchema: {'type': 'object', 'properties': <String, dynamic>{}},
      ),
      const LlmToolDefinition(
        name: toolSearchSkillsSh,
        description:
            'Search community skills on https://www.skills.sh/ by keyword and return matching items with source and skillId.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'query': {
              'type': 'string',
              'description':
                  'Search keyword, e.g. flutter, react, code-review.',
            },
          },
          'required': ['query'],
        },
      ),
      const LlmToolDefinition(
        name: toolInstallSkillSh,
        description:
            'Install a skill from skills.sh by its source repository (e.g. flutter/agent-plugins) and skillId.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'source': {
              'type': 'string',
              'description': 'GitHub owner/repo source from search_skills_sh.',
            },
            'skill_id': {
              'type': 'string',
              'description': 'skillId from search_skills_sh.',
            },
          },
          'required': ['source', 'skill_id'],
        },
      ),

      // --- MCP ---
      const LlmToolDefinition(
        name: toolAddMcpServer,
        description:
            'Create or update an MCP server (HTTP url or desktop stdio command+args, compatible with Claude/ChatGPT mcpServers config) and optionally connect immediately.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Unique name for the MCP server.',
            },
            'url': {
              'type': 'string',
              'description': 'Remote Streamable HTTP MCP endpoint URL.',
            },
            'command': {
              'type': 'string',
              'description':
                  'Desktop local stdio executable command (e.g. npx, uvx).',
            },
            'args': {
              'type': 'array',
              'items': {'type': 'string'},
              'description': 'Command arguments for stdio MCP server.',
            },
            'env': {
              'type': 'object',
              'additionalProperties': {'type': 'string'},
              'description': 'Optional environment variables for stdio server.',
            },
            'headers': {
              'type': 'object',
              'additionalProperties': {'type': 'string'},
              'description': 'Optional HTTP headers (e.g. Authorization).',
            },
            'connect_now': {
              'type': 'boolean',
              'description':
                  'Whether to immediately connect and discover tools (default true).',
            },
          },
          'required': ['name'],
        },
      ),
      const LlmToolDefinition(
        name: toolConnectMcpServer,
        description:
            'Enable and connect to an existing configured MCP server by name, returning its available tools.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Configured MCP server name.',
            },
          },
          'required': ['name'],
        },
      ),
      const LlmToolDefinition(
        name: toolDeleteMcpServer,
        description: 'Delete a configured MCP server by name.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Name of the MCP server to delete.',
            },
          },
          'required': ['name'],
        },
      ),
      const LlmToolDefinition(
        name: toolListMcpServers,
        description:
            'List all configured MCP servers and their enabled status.',
        parametersSchema: {'type': 'object', 'properties': <String, dynamic>{}},
      ),

      // --- Assistant Presets (local SQLite persisted) ---
      const LlmToolDefinition(
        name: toolListAssistantPresets,
        description: 'List all locally persisted assistant presets.',
        parametersSchema: {'type': 'object', 'properties': <String, dynamic>{}},
      ),
      const LlmToolDefinition(
        name: toolSaveAssistantPreset,
        description:
            'Create or update a persistent local assistant preset (saved in local database). Matches existing preset by name to update.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Short preset name, e.g. Code Reviewer.',
            },
            'description': {
              'type': 'string',
              'description':
                  'Brief summary of what this assistant preset does.',
            },
            'system_prompt': {
              'type': 'string',
              'description': 'System prompt instructions for this preset.',
            },
            'temperature': {
              'type': 'number',
              'description': 'Optional sampling temperature (0.0 - 2.0).',
            },
            'thinking_effort': {
              'type': 'string',
              'enum': ['off', 'low', 'medium', 'high'],
              'description': 'Optional default thinking effort.',
            },
          },
          'required': ['name', 'system_prompt'],
        },
      ),
      const LlmToolDefinition(
        name: toolDeleteAssistantPreset,
        description:
            'Delete a locally persisted assistant preset by name or id.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Name or ID of the assistant preset to delete.',
            },
          },
          'required': ['name'],
        },
      ),

      // --- Web Search & Webpage Fetch ---
      if (enableWebTools) ...[
        const LlmToolDefinition(
          name: toolWebSearch,
          description:
              'Search the live internet for up-to-date facts, news, documentation, or answers. Returns titles, URLs, and snippets.',
          parametersSchema: {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'Search query string.',
              },
              'max_results': {
                'type': 'integer',
                'description': 'Maximum results to return (1-10, default 6).',
              },
            },
            'required': ['query'],
          },
        ),
        const LlmToolDefinition(
          name: toolFetchWebpage,
          description:
              'Fetch a web page by HTTP/HTTPS URL and extract its readable plain text content.',
          parametersSchema: {
            'type': 'object',
            'properties': {
              'url': {
                'type': 'string',
                'description': 'Full http:// or https:// URL to fetch.',
              },
            },
            'required': ['url'],
          },
        ),
      ],

      // --- Desktop Workspace Folder Tools ---
      if (hasWorkspaceDir) ...[
        const LlmToolDefinition(
          name: toolWorkspaceListFiles,
          description:
              'List files and subdirectories inside the active local workspace folder(s).',
          parametersSchema: {
            'type': 'object',
            'properties': {
              'relative_path': {
                'type': 'string',
                'description':
                    'Relative subdirectory inside workspace (default "."), or an absolute path within a linked workspace folder.',
              },
              'workspace_root': {
                'type': 'string',
                'description':
                    'Optional linked workspace folder path or folder name when multiple folders are attached.',
              },
              'max_depth': {
                'type': 'integer',
                'description': 'Recursion depth (1-4, default 2).',
              },
            },
          },
        ),
        const LlmToolDefinition(
          name: toolWorkspaceReadFile,
          description:
              'Read a UTF-8 text file inside the active local workspace folder(s) with optional line range.',
          parametersSchema: {
            'type': 'object',
            'properties': {
              'relative_path': {
                'type': 'string',
                'description':
                    'File path relative to workspace root, or an absolute path inside any linked workspace folder.',
              },
              'workspace_root': {
                'type': 'string',
                'description':
                    'Optional linked workspace folder path or folder name when multiple folders are attached.',
              },
              'start_line': {
                'type': 'integer',
                'description': '1-based start line (optional).',
              },
              'max_lines': {
                'type': 'integer',
                'description': 'Max lines to return (default 500, max 1200).',
              },
            },
            'required': ['relative_path'],
          },
        ),
        const LlmToolDefinition(
          name: toolWorkspaceSearchFiles,
          description:
              'Search text across files in the active local workspace folder(s) (case-insensitive substring match).',
          parametersSchema: {
            'type': 'object',
            'properties': {
              'query': {
                'type': 'string',
                'description': 'Text query to search for.',
              },
              'relative_path': {
                'type': 'string',
                'description':
                    'Optional subdirectory relative to workspace root, or an absolute path inside any linked workspace folder.',
              },
              'workspace_root': {
                'type': 'string',
                'description':
                    'Optional linked workspace folder path or folder name when multiple folders are attached.',
              },
            },
            'required': ['query'],
          },
        ),
        const LlmToolDefinition(
          name: toolWorkspaceWriteFile,
          description:
              'Create or overwrite a UTF-8 text file inside the active local workspace folder(s).',
          parametersSchema: {
            'type': 'object',
            'properties': {
              'relative_path': {
                'type': 'string',
                'description':
                    'File path relative to workspace root, or an absolute path inside any linked workspace folder.',
              },
              'workspace_root': {
                'type': 'string',
                'description':
                    'Optional linked workspace folder path or folder name when multiple folders are attached.',
              },
              'content': {
                'type': 'string',
                'description': 'Full text content to write to the file.',
              },
            },
            'required': ['relative_path', 'content'],
          },
        ),
      ],
    ];
  }

  /// 构建渐进式披露的可用 Skills 提示段（仅在存在已启用 Skill 时注入系统提示词）
  static String? buildSkillsPromptSection(List<SkillConfig> skills) {
    final enabled = skills.where((s) => s.enabled).toList();
    if (enabled.isEmpty) return null;
    final buf = StringBuffer(
      'You have access to installed Skills. When a user request matches a skill, call `use_skill` with its name before answering:\n',
    );
    for (final s in enabled) {
      buf.writeln('- ${s.name}: ${s.description}');
    }
    return buf.toString().trim();
  }

  /// 执行单个内置 Agent 工具调用
  Future<BuiltinToolExecutionResult> execute({
    required String toolName,
    required Map<String, dynamic> arguments,
    CancelToken? cancelToken,
    String? workspaceDirectory,
    List<String> workspaceDirectories = const [],
  }) async {
    final workspaceRoots = _mergeWorkspaceRoots(
      workspaceDirectory: workspaceDirectory,
      workspaceDirectories: workspaceDirectories,
    );
    try {
      return switch (toolName) {
        toolUseSkill => _execUseSkill(arguments),
        toolCreateSkill => await _execCreateSkill(arguments),
        toolDeleteSkill => await _execDeleteSkill(arguments),
        toolListSkills => _execListSkills(),
        toolSearchSkillsSh => await _execSearchSkillsSh(arguments, cancelToken),
        toolInstallSkillSh => await _execInstallSkillSh(arguments, cancelToken),
        toolAddMcpServer => await _execAddMcpServer(arguments, cancelToken),
        toolConnectMcpServer => await _execConnectMcpServer(
          arguments,
          cancelToken,
        ),
        toolDeleteMcpServer => await _execDeleteMcpServer(arguments),
        toolListMcpServers => _execListMcpServers(),
        toolListAssistantPresets => await _execListAssistantPresets(),
        toolSaveAssistantPreset => await _execSaveAssistantPreset(arguments),
        toolDeleteAssistantPreset => await _execDeleteAssistantPreset(
          arguments,
        ),
        toolWebSearch => await _execWebSearch(arguments, cancelToken),
        toolFetchWebpage => await _execFetchWebpage(arguments, cancelToken),
        toolWorkspaceListFiles => await _execWorkspaceListFiles(
          arguments,
          workspaceRoots,
        ),
        toolWorkspaceReadFile => await _execWorkspaceReadFile(
          arguments,
          workspaceRoots,
        ),
        toolWorkspaceSearchFiles => await _execWorkspaceSearchFiles(
          arguments,
          workspaceRoots,
        ),
        toolWorkspaceWriteFile => await _execWorkspaceWriteFile(
          arguments,
          workspaceRoots,
        ),
        _ => BuiltinToolExecutionResult(
          content: 'Unknown built-in tool: $toolName',
          isError: true,
        ),
      };
    } catch (err) {
      return BuiltinToolExecutionResult(content: '$err', isError: true);
    }
  }

  // ==================== Skills ====================

  BuiltinToolExecutionResult _execUseSkill(Map<String, dynamic> args) {
    final name = (args['name'] as String? ?? '').trim();
    if (name.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: name',
        isError: true,
      );
    }
    final skill = _ref.read(skillsProvider.notifier).findByName(name);
    if (skill == null) {
      return BuiltinToolExecutionResult(
        content: 'Skill "$name" not found.',
        isError: true,
      );
    }
    if (!skill.enabled) {
      return BuiltinToolExecutionResult(
        content: 'Skill "${skill.name}" is currently disabled.',
        isError: true,
      );
    }
    return BuiltinToolExecutionResult(
      content:
          '# Skill: ${skill.name}\n${skill.description}\n\n${skill.instructions}',
    );
  }

  Future<BuiltinToolExecutionResult> _execCreateSkill(
    Map<String, dynamic> args,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    final description = (args['description'] as String? ?? '').trim();
    final instructions = (args['instructions'] as String? ?? '').trim();
    final enabled = args['enabled'] as bool? ?? true;
    if (name.isEmpty || instructions.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Both "name" and "instructions" are required.',
        isError: true,
      );
    }
    final saved = await _ref
        .read(skillsProvider.notifier)
        .upsert(
          SkillConfig(
            id: _uuid.v4(),
            name: name,
            description: description.isEmpty ? name : description,
            instructions: instructions,
            enabled: enabled,
            updatedAt: DateTime.now(),
          ),
        );
    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'status': 'saved',
        'id': saved.id,
        'name': saved.name,
        'description': saved.description,
        'enabled': saved.enabled,
      }),
    );
  }

  Future<BuiltinToolExecutionResult> _execDeleteSkill(
    Map<String, dynamic> args,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    if (name.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: name',
        isError: true,
      );
    }
    final existing = _ref.read(skillsProvider.notifier).findByName(name);
    if (existing == null) {
      return BuiltinToolExecutionResult(
        content: 'Skill "$name" not found.',
        isError: true,
      );
    }
    await _ref.read(skillsProvider.notifier).remove(existing.id);
    return BuiltinToolExecutionResult(
      content: jsonEncode({'status': 'deleted', 'name': existing.name}),
    );
  }

  BuiltinToolExecutionResult _execListSkills() {
    final skills = _ref.read(skillsProvider);
    return BuiltinToolExecutionResult(
      content: jsonEncode([
        for (final s in skills)
          {'name': s.name, 'description': s.description, 'enabled': s.enabled},
      ]),
    );
  }

  Future<BuiltinToolExecutionResult> _execSearchSkillsSh(
    Map<String, dynamic> args,
    CancelToken? cancelToken,
  ) async {
    final query = (args['query'] as String? ?? '').trim();
    if (query.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: query',
        isError: true,
      );
    }
    final items = await _ref
        .read(skillRegistryServiceProvider)
        .searchSkills(query, limit: 10, cancelToken: cancelToken);
    return BuiltinToolExecutionResult(
      content: jsonEncode([
        for (final item in items)
          {
            'name': item.name,
            'source': item.source,
            'skill_id': item.skillId,
            'installs': item.installs,
            'url': item.pageUrl,
          },
      ]),
    );
  }

  Future<BuiltinToolExecutionResult> _execInstallSkillSh(
    Map<String, dynamic> args,
    CancelToken? cancelToken,
  ) async {
    final source = (args['source'] as String? ?? '').trim();
    final skillId = (args['skill_id'] as String? ?? '').trim();
    if (source.isEmpty || skillId.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Both "source" and "skill_id" are required.',
        isError: true,
      );
    }
    final skill = await _ref
        .read(skillRegistryServiceProvider)
        .fetchSkillFromRegistry(
          RegistrySkillItem(
            id: '$source/$skillId',
            source: source,
            skillId: skillId,
            name: skillId,
          ),
          cancelToken: cancelToken,
        );
    final saved = await _ref.read(skillsProvider.notifier).upsert(skill);
    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'status': 'installed',
        'name': saved.name,
        'description': saved.description,
      }),
    );
  }

  // ==================== MCP ====================

  Future<BuiltinToolExecutionResult> _execAddMcpServer(
    Map<String, dynamic> args,
    CancelToken? cancelToken,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    final url = (args['url'] as String? ?? '').trim();
    final command = (args['command'] as String? ?? '').trim();
    final cmdArgs = (args['args'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .toList();
    final env = _toStringMap(args['env']);
    final headers = _toStringMap(args['headers']);
    final connectNow = args['connect_now'] as bool? ?? true;

    if (name.isEmpty || (url.isEmpty && command.isEmpty)) {
      return const BuiltinToolExecutionResult(
        content: 'Provide "name" and either "url" (HTTP) or "command" (stdio).',
        isError: true,
      );
    }

    final isStdio = command.isNotEmpty && url.isEmpty;
    if (isStdio && !PlatformUtils.isDesktop) {
      return const BuiltinToolExecutionResult(
        content: 'Stdio MCP servers are only supported on desktop platforms.',
        isError: true,
      );
    }

    final existing = _ref
        .read(mcpServersProvider)
        .where((s) => s.name.trim().toLowerCase() == name.toLowerCase())
        .firstOrNull;

    final config = McpServerConfig(
      id: existing?.id ?? _uuid.v4(),
      name: name,
      transportType: isStdio
          ? McpTransportType.stdio
          : McpTransportType.streamableHttp,
      url: url,
      command: command,
      args: cmdArgs,
      env: env,
      headers: headers,
      enabled: true,
    );

    await _ref.read(mcpServersProvider.notifier).upsert(config);

    if (!connectNow) {
      return BuiltinToolExecutionResult(
        content: jsonEncode({'status': 'saved', 'name': config.name}),
        mcpConfigChanged: true,
      );
    }

    try {
      final tools = await _ref
          .read(mcpClientServiceProvider)
          .listToolsForServer(config, cancelToken: cancelToken);
      _ref.read(mcpDiscoveredToolsProvider.notifier).setTools(config.id, tools);
      return BuiltinToolExecutionResult(
        content: jsonEncode({
          'status': 'connected',
          'name': config.name,
          'tools': [
            for (final t in tools)
              {'name': t.name, 'description': t.description},
          ],
        }),
        mcpConfigChanged: true,
      );
    } catch (err) {
      return BuiltinToolExecutionResult(
        content: jsonEncode({
          'status': 'saved_but_connection_failed',
          'name': config.name,
          'error': '$err',
        }),
        isError: true,
        mcpConfigChanged: true,
      );
    }
  }

  Future<BuiltinToolExecutionResult> _execConnectMcpServer(
    Map<String, dynamic> args,
    CancelToken? cancelToken,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    if (name.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: name',
        isError: true,
      );
    }
    final servers = _ref.read(mcpServersProvider);
    final target = servers
        .where((s) => s.name.trim().toLowerCase() == name.toLowerCase())
        .firstOrNull;
    if (target == null) {
      return BuiltinToolExecutionResult(
        content: 'MCP server "$name" not found.',
        isError: true,
      );
    }
    if (!target.enabled) {
      await _ref
          .read(mcpServersProvider.notifier)
          .toggleEnabled(target.id, true);
    }
    final tools = await _ref
        .read(mcpClientServiceProvider)
        .listToolsForServer(target, cancelToken: cancelToken);
    _ref.read(mcpDiscoveredToolsProvider.notifier).setTools(target.id, tools);
    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'status': 'connected',
        'name': target.name,
        'tools': [
          for (final t in tools) {'name': t.name, 'description': t.description},
        ],
      }),
      mcpConfigChanged: true,
    );
  }

  Future<BuiltinToolExecutionResult> _execDeleteMcpServer(
    Map<String, dynamic> args,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    if (name.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: name',
        isError: true,
      );
    }
    final servers = _ref.read(mcpServersProvider);
    final target = servers
        .where((s) => s.name.trim().toLowerCase() == name.toLowerCase())
        .firstOrNull;
    if (target == null) {
      return BuiltinToolExecutionResult(
        content: 'MCP server "$name" not found.',
        isError: true,
      );
    }
    _ref.read(mcpDiscoveredToolsProvider.notifier).clear(target.id);
    await _ref.read(mcpServersProvider.notifier).remove(target.id);
    return BuiltinToolExecutionResult(
      content: jsonEncode({'status': 'deleted', 'name': target.name}),
      mcpConfigChanged: true,
    );
  }

  BuiltinToolExecutionResult _execListMcpServers() {
    final servers = _ref.read(mcpServersProvider);
    return BuiltinToolExecutionResult(
      content: jsonEncode([
        for (final s in servers)
          {
            'name': s.name,
            'type': s.transportType.storageValue,
            'endpoint': s.transportType == McpTransportType.stdio
                ? '${s.command} ${s.args.join(' ')}'.trim()
                : s.url,
            'enabled': s.enabled,
          },
      ]),
    );
  }

  // ==================== Assistant Presets ====================

  Future<BuiltinToolExecutionResult> _execListAssistantPresets() async {
    final assistants = await _ref
        .read(assistantServiceProvider)
        .getAllAssistants();
    return BuiltinToolExecutionResult(
      content: jsonEncode([
        for (final a in assistants)
          {
            'id': a.id,
            'name': a.name,
            'description': a.description,
            'system_prompt': a.systemPrompt,
            'temperature': a.temperature,
            'thinking_effort': a.thinkingEffort,
          },
      ]),
    );
  }

  Future<BuiltinToolExecutionResult> _execSaveAssistantPreset(
    Map<String, dynamic> args,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    final description = (args['description'] as String? ?? '').trim();
    final systemPrompt = (args['system_prompt'] as String? ?? '').trim();
    final rawTemp = args['temperature'];
    final temperature = rawTemp is num
        ? rawTemp.toDouble().clamp(0.0, 2.0)
        : null;
    final effortStr = (args['thinking_effort'] as String? ?? 'off').trim();
    final effort = ThinkingEffort.fromStorage(effortStr);

    if (name.isEmpty || systemPrompt.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Both "name" and "system_prompt" are required.',
        isError: true,
      );
    }

    final service = _ref.read(assistantServiceProvider);
    final existing = await service.findByName(name);
    final savedId = await service.saveAssistant(
      id: existing?.id,
      name: name,
      description: description,
      systemPrompt: systemPrompt,
      temperature: temperature ?? existing?.temperature,
      thinkingEffort: effort,
    );
    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'status': existing != null ? 'updated' : 'created',
        'id': savedId,
        'name': name,
        'description': description,
      }),
    );
  }

  Future<BuiltinToolExecutionResult> _execDeleteAssistantPreset(
    Map<String, dynamic> args,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    if (name.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: name',
        isError: true,
      );
    }
    final service = _ref.read(assistantServiceProvider);
    final all = await service.getAllAssistants();
    final target = all
        .where(
          (a) =>
              a.id == name || a.name.trim().toLowerCase() == name.toLowerCase(),
        )
        .firstOrNull;
    if (target == null) {
      return BuiltinToolExecutionResult(
        content: 'Assistant preset "$name" not found.',
        isError: true,
      );
    }
    await service.deleteAssistant(target.id);
    return BuiltinToolExecutionResult(
      content: jsonEncode({'status': 'deleted', 'name': target.name}),
    );
  }

  // ==================== Built-in Web Search & Fetch ====================

  Future<BuiltinToolExecutionResult> _execWebSearch(
    Map<String, dynamic> args,
    CancelToken? cancelToken,
  ) async {
    final query = (args['query'] as String? ?? '').trim();
    final maxResults = ((args['max_results'] as num?)?.toInt() ?? 6).clamp(
      1,
      10,
    );
    if (query.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: query',
        isError: true,
      );
    }

    final dio = _ref.read(llmDioProvider);
    final results = <Map<String, String>>[];

    // 1. 优先尝试 DuckDuckGo HTML 轻量搜索（免 API Key，跨地区兼容性好）
    try {
      final resp = await dio.get<String>(
        'https://html.duckduckgo.com/html/',
        queryParameters: {'q': query},
        options: Options(
          responseType: ResponseType.plain,
          headers: const {
            'User-Agent':
                'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
          },
          receiveTimeout: const Duration(seconds: 15),
        ),
        cancelToken: cancelToken,
      );
      final html = resp.data ?? '';
      results.addAll(_parseDuckDuckGoHtml(html, maxResults));
    } catch (_) {}

    // 2. 若 DuckDuckGo 不可达或无结果，回退至 Bing 搜索 HTML
    if (results.isEmpty) {
      try {
        final resp = await dio.get<String>(
          'https://www.bing.com/search',
          queryParameters: {'q': query, 'count': maxResults},
          options: Options(
            responseType: ResponseType.plain,
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
              'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
            },
            receiveTimeout: const Duration(seconds: 15),
          ),
          cancelToken: cancelToken,
        );
        final html = resp.data ?? '';
        results.addAll(_parseBingHtml(html, maxResults));
      } catch (err) {
        return BuiltinToolExecutionResult(
          content: 'Web search failed: $err',
          isError: true,
        );
      }
    }

    if (results.isEmpty) {
      return BuiltinToolExecutionResult(
        content: jsonEncode({'query': query, 'results': const []}),
      );
    }

    return BuiltinToolExecutionResult(
      content: jsonEncode({'query': query, 'results': results}),
    );
  }

  Future<BuiltinToolExecutionResult> _execFetchWebpage(
    Map<String, dynamic> args,
    CancelToken? cancelToken,
  ) async {
    final url = (args['url'] as String? ?? '').trim();
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const BuiltinToolExecutionResult(
        content: 'Invalid URL: only http:// and https:// URLs are supported.',
        isError: true,
      );
    }

    final dio = _ref.read(llmDioProvider);
    final resp = await dio.get<String>(
      url,
      options: Options(
        responseType: ResponseType.plain,
        headers: const {
          'User-Agent':
              'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
          'Accept':
              'text/html,application/xhtml+xml,text/plain,application/json',
        },
        receiveTimeout: const Duration(seconds: 18),
      ),
      cancelToken: cancelToken,
    );
    final raw = resp.data ?? '';
    final cleaned = _extractReadableText(raw);
    const maxChars = 12000;
    final truncated = cleaned.length > maxChars
        ? '${cleaned.substring(0, maxChars)}\n...[truncated]'
        : cleaned;
    return BuiltinToolExecutionResult(
      content: jsonEncode({'url': url, 'content': truncated}),
    );
  }

  List<Map<String, String>> _parseDuckDuckGoHtml(String html, int limit) {
    final results = <Map<String, String>>[];
    final blockRe = RegExp(
      r'<a[^>]*class="[^"]*result__a[^"]*"[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    final snippetRe = RegExp(
      r'class="[^"]*result__snippet[^"]*"[^>]*>(.*?)</(?:a|div|span)>',
      caseSensitive: false,
      dotAll: true,
    );
    final matches = blockRe.allMatches(html).toList();
    final snippets = snippetRe
        .allMatches(html)
        .map((m) => _stripHtmlTags(m.group(1) ?? ''))
        .toList();

    for (var i = 0; i < matches.length && results.length < limit; i++) {
      var href = _decodeHtmlEntities(matches[i].group(1) ?? '');
      // 解包 DuckDuckGo 跳转链接中的 uddg 参数
      final parsedHref = Uri.tryParse(href);
      final uddg = parsedHref?.queryParameters['uddg'];
      if (uddg != null && uddg.isNotEmpty) {
        href = uddg;
      }
      final title = _stripHtmlTags(matches[i].group(2) ?? '');
      final snippet = i < snippets.length ? snippets[i] : '';
      if (title.isEmpty || href.isEmpty) continue;
      results.add({'title': title, 'url': href, 'snippet': snippet});
    }
    return results;
  }

  List<Map<String, String>> _parseBingHtml(String html, int limit) {
    final results = <Map<String, String>>[];
    final itemRe = RegExp(
      r'<li[^>]*class="[^"]*b_algo[^"]*"[^>]*>(.*?)</li>',
      caseSensitive: false,
      dotAll: true,
    );
    final linkRe = RegExp(
      r'<h2[^>]*>.*?<a[^>]*href="([^"]+)"[^>]*>(.*?)</a>',
      caseSensitive: false,
      dotAll: true,
    );
    final pRe = RegExp(
      r'<p[^>]*>(.*?)</p>',
      caseSensitive: false,
      dotAll: true,
    );

    for (final m in itemRe.allMatches(html)) {
      if (results.length >= limit) break;
      final block = m.group(1) ?? '';
      final linkMatch = linkRe.firstMatch(block);
      if (linkMatch == null) continue;
      final href = _decodeHtmlEntities(linkMatch.group(1) ?? '');
      final title = _stripHtmlTags(linkMatch.group(2) ?? '');
      final pMatch = pRe.firstMatch(block);
      final snippet = pMatch != null
          ? _stripHtmlTags(pMatch.group(1) ?? '')
          : '';
      if (title.isEmpty || !href.startsWith('http')) continue;
      results.add({'title': title, 'url': href, 'snippet': snippet});
    }
    return results;
  }

  String _extractReadableText(String raw) {
    var text = raw;
    text = text.replaceAll(
      RegExp(r'<script[^>]*>.*?</script>', caseSensitive: false, dotAll: true),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'<style[^>]*>.*?</style>', caseSensitive: false, dotAll: true),
      ' ',
    );
    text = text.replaceAll(
      RegExp(
        r'<noscript[^>]*>.*?</noscript>',
        caseSensitive: false,
        dotAll: true,
      ),
      ' ',
    );
    text = text.replaceAll(
      RegExp(r'</(p|div|li|h[1-6]|br|tr)>', caseSensitive: false),
      '\n',
    );
    return _stripHtmlTags(text)
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  String _stripHtmlTags(String input) {
    final noTags = input.replaceAll(RegExp(r'<[^>]+>'), ' ');
    return _decodeHtmlEntities(noTags).replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _decodeHtmlEntities(String input) {
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&nbsp;', ' ');
  }

  // ==================== Workspace Folder Tools ====================

  static const Set<String> _ignoredDirs = {
    '.git',
    '.dart_tool',
    'node_modules',
    'build',
    '.idea',
    '.vscode',
    'Pods',
    '.gradle',
    'ephemeral',
    'DerivedData',
    '.symlinks',
    'xcuserdata',
    '__pycache__',
    '.venv',
    'target',
  };

  /// 合并并去重单目录/多目录参数为规范化工作区根目录列表
  List<String> _mergeWorkspaceRoots({
    String? workspaceDirectory,
    List<String> workspaceDirectories = const [],
  }) {
    final merged = <String>[];
    final seen = <String>{};
    void addIfValid(String? raw) {
      final trimmed = raw?.trim();
      if (trimmed == null || trimmed.isEmpty) return;
      final canonical = p.canonicalize(trimmed);
      if (seen.add(canonical)) {
        merged.add(canonical);
      }
    }

    for (final dir in workspaceDirectories) {
      addIfValid(dir);
    }
    addIfValid(workspaceDirectory);
    return merged;
  }

  /// 按 `workspace_root` 参数（支持完整路径或末级目录名）在已关联目录列表中定位目标根目录
  String? _selectWorkspaceRoot(
    List<String> canonicalRoots,
    String? requestedRoot,
  ) {
    if (canonicalRoots.isEmpty) return null;
    final req = requestedRoot?.trim();
    if (req == null || req.isEmpty) return canonicalRoots.first;
    final canonicalReq = p.canonicalize(req);
    for (final root in canonicalRoots) {
      if (root == canonicalReq) return root;
    }
    for (final root in canonicalRoots) {
      if (p.basename(root) == req) return root;
    }
    return null;
  }

  /// 校验并将相对/绝对路径解析为已关联工作区目录内的安全绝对路径（严格防止路径穿越）
  ({String targetPath, String matchedRoot})? _resolveSafeWorkspacePath(
    List<String> canonicalRoots,
    String relativePath, {
    String? requestedRoot,
  }) {
    if (!PlatformUtils.isDesktop || canonicalRoots.isEmpty) {
      return null;
    }
    if (p.isAbsolute(relativePath)) {
      final candidate = p.canonicalize(relativePath);
      for (final root in canonicalRoots) {
        if (candidate == root || p.isWithin(root, candidate)) {
          return (targetPath: candidate, matchedRoot: root);
        }
      }
      return null;
    }

    final selectedRoot = _selectWorkspaceRoot(canonicalRoots, requestedRoot);
    if (selectedRoot == null) return null;

    final candidate = p.canonicalize(p.join(selectedRoot, relativePath));
    if (candidate != selectedRoot && !p.isWithin(selectedRoot, candidate)) {
      return null;
    }
    return (targetPath: candidate, matchedRoot: selectedRoot);
  }

  Future<BuiltinToolExecutionResult> _execWorkspaceListFiles(
    Map<String, dynamic> args,
    List<String> workspaceRoots,
  ) async {
    final rel = (args['relative_path'] as String? ?? '.').trim();
    final requestedRoot = (args['workspace_root'] as String?)?.trim();
    final maxDepth = ((args['max_depth'] as num?)?.toInt() ?? 2).clamp(1, 4);

    if (!PlatformUtils.isDesktop || workspaceRoots.isEmpty) {
      return const BuiltinToolExecutionResult(
        content:
            'Workspace directory is unavailable or path escapes workspace root.',
        isError: true,
      );
    }

    // 多目录工作区且未指定特定根目录、路径为 `.` 时，汇总列出所有关联目录的文件树
    if (workspaceRoots.length > 1 &&
        (requestedRoot == null || requestedRoot.isEmpty) &&
        (rel.isEmpty || rel == '.')) {
      const maxEntriesTotal = 240;
      final foldersPayload = <Map<String, dynamic>>[];
      var totalEntries = 0;

      for (final root in workspaceRoots) {
        if (totalEntries >= maxEntriesTotal) break;
        final dir = Directory(root);
        if (!await dir.exists()) continue;
        final entries = <String>[];

        Future<void> walk(Directory current, int depth) async {
          if (depth > maxDepth || totalEntries >= maxEntriesTotal) return;
          final children = await current.list(followLinks: false).toList();
          children.sort((a, b) => a.path.compareTo(b.path));
          for (final entity in children) {
            if (totalEntries >= maxEntriesTotal) break;
            final name = p.basename(entity.path);
            if (entity is Directory && _ignoredDirs.contains(name)) continue;
            final relPath = p
                .relative(entity.path, from: root)
                .replaceAll(r'\', '/');
            if (entity is Directory) {
              entries.add('$relPath/');
              totalEntries++;
              await walk(entity, depth + 1);
            } else {
              entries.add(relPath);
              totalEntries++;
            }
          }
        }

        await walk(dir, 1);
        foldersPayload.add({
          'workspace': root,
          'name': p.basename(root),
          'entries': entries,
        });
      }

      return BuiltinToolExecutionResult(
        content: jsonEncode({
          'workspaces': foldersPayload,
          if (totalEntries >= maxEntriesTotal) 'truncated': true,
        }),
      );
    }

    final resolved = _resolveSafeWorkspacePath(
      workspaceRoots,
      rel.isEmpty ? '.' : rel,
      requestedRoot: requestedRoot,
    );
    if (resolved == null) {
      return const BuiltinToolExecutionResult(
        content:
            'Workspace directory is unavailable or path escapes workspace root.',
        isError: true,
      );
    }

    final dir = Directory(resolved.targetPath);
    if (!await dir.exists()) {
      return BuiltinToolExecutionResult(
        content: 'Directory not found: $rel',
        isError: true,
      );
    }

    final canonicalRoot = resolved.matchedRoot;
    final entries = <String>[];
    const maxEntries = 260;

    // 广度优先（BFS）列举目录，优先呈现根目录全部子文件夹（如 docs/、lib/）与顶层文件，避免被 android/ios 占满配额
    final queue = Queue<({Directory dir, int depth})>()
      ..add((dir: dir, depth: 1));
    while (queue.isNotEmpty && entries.length < maxEntries) {
      final item = queue.removeFirst();
      if (item.depth > maxDepth) continue;
      List<FileSystemEntity> children;
      try {
        children = await item.dir.list(followLinks: false).toList();
      } catch (_) {
        continue;
      }
      children.sort((a, b) => a.path.compareTo(b.path));
      for (final entity in children) {
        if (entries.length >= maxEntries) break;
        final name = p.basename(entity.path);
        if (entity is Directory && _ignoredDirs.contains(name)) continue;
        final relPath = p
            .relative(entity.path, from: canonicalRoot)
            .replaceAll(r'\', '/');
        if (entity is Directory) {
          entries.add('$relPath/');
          if (item.depth < maxDepth) {
            queue.add((dir: entity, depth: item.depth + 1));
          }
        } else {
          entries.add(relPath);
        }
      }
    }

    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'workspace': canonicalRoot,
        'entries': entries,
        if (entries.length >= maxEntries) 'truncated': true,
      }),
    );
  }

  Future<BuiltinToolExecutionResult> _execWorkspaceReadFile(
    Map<String, dynamic> args,
    List<String> workspaceRoots,
  ) async {
    final rel = (args['relative_path'] as String? ?? '').trim();
    final requestedRoot = (args['workspace_root'] as String?)?.trim();
    if (rel.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: relative_path',
        isError: true,
      );
    }
    final resolved = _resolveSafeWorkspacePath(
      workspaceRoots,
      rel,
      requestedRoot: requestedRoot,
    );
    if (resolved == null) {
      return const BuiltinToolExecutionResult(
        content: 'Invalid path or escapes workspace root.',
        isError: true,
      );
    }

    final file = File(resolved.targetPath);
    if (!await file.exists()) {
      return BuiltinToolExecutionResult(
        content: 'File not found: $rel',
        isError: true,
      );
    }
    final stat = await file.stat();
    if (stat.size > 1024 * 1024) {
      return const BuiltinToolExecutionResult(
        content: 'File is larger than 1 MB; please read a smaller file.',
        isError: true,
      );
    }

    final lines = await file.readAsLines();
    final startLine = ((args['start_line'] as num?)?.toInt() ?? 1).clamp(
      1,
      lines.isEmpty ? 1 : lines.length,
    );
    final maxLines = ((args['max_lines'] as num?)?.toInt() ?? 500).clamp(
      1,
      1200,
    );
    final endExclusive = (startLine - 1 + maxLines).clamp(0, lines.length);
    final buf = StringBuffer();
    for (var i = startLine - 1; i < endExclusive; i++) {
      buf.writeln('${i + 1}: ${lines[i]}');
    }
    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'workspace': resolved.matchedRoot,
        'path': rel,
        'total_lines': lines.length,
        'start_line': startLine,
        'end_line': endExclusive,
        'eof': endExclusive >= lines.length,
        'content': buf.toString(),
      }),
    );
  }

  Future<BuiltinToolExecutionResult> _execWorkspaceSearchFiles(
    Map<String, dynamic> args,
    List<String> workspaceRoots,
  ) async {
    final query = (args['query'] as String? ?? '').trim();
    final rel = (args['relative_path'] as String? ?? '.').trim();
    final requestedRoot = (args['workspace_root'] as String?)?.trim();
    if (query.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Missing required parameter: query',
        isError: true,
      );
    }
    if (!PlatformUtils.isDesktop || workspaceRoots.isEmpty) {
      return const BuiltinToolExecutionResult(
        content: 'Workspace directory is unavailable or path escapes root.',
        isError: true,
      );
    }

    final targets = <({String targetPath, String matchedRoot})>[];
    if (workspaceRoots.length > 1 &&
        (requestedRoot == null || requestedRoot.isEmpty) &&
        (rel.isEmpty || rel == '.')) {
      for (final root in workspaceRoots) {
        targets.add((targetPath: root, matchedRoot: root));
      }
    } else {
      final resolved = _resolveSafeWorkspacePath(
        workspaceRoots,
        rel.isEmpty ? '.' : rel,
        requestedRoot: requestedRoot,
      );
      if (resolved == null) {
        return const BuiltinToolExecutionResult(
          content: 'Workspace directory is unavailable or path escapes root.',
          isError: true,
        );
      }
      targets.add(resolved);
    }

    final lowerQuery = query.toLowerCase();
    final hits = <Map<String, dynamic>>[];
    final fileNameHits = <String>[];
    const maxHits = 60;
    var scannedFiles = 0;

    for (final target in targets) {
      final dir = Directory(target.targetPath);
      if (!await dir.exists()) {
        if (targets.length == 1) {
          return BuiltinToolExecutionResult(
            content: 'Directory not found: $rel',
            isError: true,
          );
        }
        continue;
      }

      // 广度优先（BFS）扫描：同时匹配文件名/相对路径与文件内容，避免在深层平台目录里空转
      final queue = Queue<Directory>()..add(dir);
      while (queue.isNotEmpty && hits.length < maxHits && scannedFiles < 800) {
        final current = queue.removeFirst();
        List<FileSystemEntity> children;
        try {
          children = await current.list(followLinks: false).toList();
        } catch (_) {
          continue;
        }
        for (final entity in children) {
          if (hits.length >= maxHits || scannedFiles >= 800) break;
          final name = p.basename(entity.path);
          if (entity is Directory) {
            if (_ignoredDirs.contains(name)) continue;
            queue.add(entity);
          } else if (entity is File) {
            scannedFiles++;
            final relFile = p
                .relative(entity.path, from: target.matchedRoot)
                .replaceAll(r'\', '/');
            if (relFile.toLowerCase().contains(lowerQuery) &&
                fileNameHits.length < 30) {
              fileNameHits.add(
                workspaceRoots.length > 1
                    ? '${p.basename(target.matchedRoot)}/$relFile'
                    : relFile,
              );
            }
            final stat = await entity.stat();
            if (stat.size > 512 * 1024) continue;
            try {
              final lines = await entity.readAsLines();
              for (var i = 0; i < lines.length && hits.length < maxHits; i++) {
                if (lines[i].toLowerCase().contains(lowerQuery)) {
                  hits.add({
                    if (workspaceRoots.length > 1)
                      'workspace': p.basename(target.matchedRoot),
                    'file': relFile,
                    'line': i + 1,
                    'text': lines[i].trim(),
                  });
                }
              }
            } catch (_) {
              // 忽略二进制或非 UTF-8 文件
            }
          }
        }
      }
    }

    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'query': query,
        if (fileNameHits.isNotEmpty) 'matching_files': fileNameHits,
        'matches': hits,
      }),
    );
  }

  Future<BuiltinToolExecutionResult> _execWorkspaceWriteFile(
    Map<String, dynamic> args,
    List<String> workspaceRoots,
  ) async {
    final rel = (args['relative_path'] as String? ?? '').trim();
    final requestedRoot = (args['workspace_root'] as String?)?.trim();
    final content = args['content'] as String?;
    if (rel.isEmpty || content == null) {
      return const BuiltinToolExecutionResult(
        content: 'Both "relative_path" and "content" are required.',
        isError: true,
      );
    }
    final resolved = _resolveSafeWorkspacePath(
      workspaceRoots,
      rel,
      requestedRoot: requestedRoot,
    );
    if (resolved == null) {
      return const BuiltinToolExecutionResult(
        content: 'Invalid path or escapes workspace root.',
        isError: true,
      );
    }

    final file = File(resolved.targetPath);
    final existedBefore = await file.exists();
    var beforeContent = '';
    var snapshotCaptured = false;
    if (existedBefore) {
      try {
        final stat = await file.stat();
        if (stat.size <= 512 * 1024) {
          beforeContent = await file.readAsString();
          snapshotCaptured = true;
        }
      } catch (_) {}
    } else {
      snapshotCaptured = true;
    }

    await file.parent.create(recursive: true);
    await file.writeAsString(content);

    final canEmbedSnapshot =
        snapshotCaptured && utf8.encode(content).length <= 512 * 1024;
    final stats = canEmbedSnapshot
        ? LineDiffEngine.computeStats(beforeContent, content)
        : null;

    final compactPayload = jsonEncode({
      'status': 'written',
      'workspace': resolved.matchedRoot,
      'path': rel,
      'bytes': utf8.encode(content).length,
      if (stats != null) 'added_lines': stats.added,
      if (stats != null) 'removed_lines': stats.removed,
    });

    final uiPayload = canEmbedSnapshot
        ? jsonEncode({
            'status': 'written',
            'workspace': resolved.matchedRoot,
            'path': rel,
            'absolute_path': resolved.targetPath,
            'existed_before': existedBefore,
            'bytes': utf8.encode(content).length,
            'added_lines': stats!.added,
            'removed_lines': stats.removed,
            'before_content': beforeContent,
            'after_content': content,
          })
        : compactPayload;

    return BuiltinToolExecutionResult(
      content: uiPayload,
      llmContent: compactPayload,
    );
  }

  Map<String, String> _toStringMap(dynamic raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.key.toString().trim().isNotEmpty)
          e.key.toString().trim(): e.value.toString(),
    };
  }
}

final builtinAgentToolsServiceProvider = Provider<BuiltinAgentToolsService>(
  (ref) => BuiltinAgentToolsService(ref),
);
