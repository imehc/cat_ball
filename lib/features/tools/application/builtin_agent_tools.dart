import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/platform_utils.dart';
import '../../../protocols/llm_protocol.dart';
import '../domain/tool_configs.dart';
import 'mcp_client.dart';
import 'skill_registry_service.dart';

const _uuid = Uuid();

/// 内置工具执行结果（指示是否变更了 MCP 配置以触发工具清单热刷新）
class BuiltinToolExecutionResult {
  const BuiltinToolExecutionResult({
    required this.content,
    this.isError = false,
    this.mcpConfigChanged = false,
  });

  final String content;
  final bool isError;
  final bool mcpConfigChanged;
}

/// 内置 Agent 工具调度服务：赋予 AI 自主创建/连接 MCP 以及创建/调用 Skills 的能力
class BuiltinAgentToolsService {
  BuiltinAgentToolsService(this._ref);

  final Ref _ref;

  static const String toolUseSkill = 'use_skill';
  static const String toolCreateSkill = 'create_skill';
  static const String toolListSkills = 'list_skills';
  static const String toolSearchSkillsSh = 'search_skills_sh';
  static const String toolInstallSkillSh = 'install_skill_sh';
  static const String toolAddMcpServer = 'add_mcp_server';
  static const String toolConnectMcpServer = 'connect_mcp_server';
  static const String toolListMcpServers = 'list_mcp_servers';

  static const Set<String> allBuiltinToolNames = {
    toolUseSkill,
    toolCreateSkill,
    toolListSkills,
    toolSearchSkillsSh,
    toolInstallSkillSh,
    toolAddMcpServer,
    toolConnectMcpServer,
    toolListMcpServers,
  };

  /// 判断工具名是否属于内置 Agent 工具
  bool isBuiltinTool(String name) => allBuiltinToolNames.contains(name);

  /// 暴露给支持工具调用的大模型的内置工具定义列表
  List<LlmToolDefinition> getToolDefinitions() {
    return const [
      LlmToolDefinition(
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
      LlmToolDefinition(
        name: toolCreateSkill,
        description:
            'Create or update a reusable Skill (stored in SKILL.md format) that can be invoked in this and future conversations.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'name': {
              'type': 'string',
              'description': 'Short kebab-case or clear name, e.g. code-review.',
            },
            'description': {
              'type': 'string',
              'description': 'One-line description of when to use this skill.',
            },
            'instructions': {
              'type': 'string',
              'description': 'Full Markdown instructions for the skill.',
            },
          },
          'required': ['name', 'description', 'instructions'],
        },
      ),
      LlmToolDefinition(
        name: toolListSkills,
        description: 'List all installed Skills with their names and descriptions.',
        parametersSchema: {
          'type': 'object',
          'properties': <String, dynamic>{},
        },
      ),
      LlmToolDefinition(
        name: toolSearchSkillsSh,
        description:
            'Search community skills on https://www.skills.sh/ by keyword and return matching items with source and skillId.',
        parametersSchema: {
          'type': 'object',
          'properties': {
            'query': {
              'type': 'string',
              'description': 'Search keyword, e.g. flutter, react, code-review.',
            },
          },
          'required': ['query'],
        },
      ),
      LlmToolDefinition(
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
      LlmToolDefinition(
        name: toolAddMcpServer,
        description:
            'Add or update an MCP server (HTTP url or desktop stdio command+args, compatible with Claude/ChatGPT mcpServers config) and optionally connect immediately.',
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
              'description': 'Desktop local stdio executable command (e.g. npx, uvx).',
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
              'description': 'Whether to immediately connect and discover tools (default true).',
            },
          },
          'required': ['name'],
        },
      ),
      LlmToolDefinition(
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
      LlmToolDefinition(
        name: toolListMcpServers,
        description: 'List all configured MCP servers and their enabled status.',
        parametersSchema: {
          'type': 'object',
          'properties': <String, dynamic>{},
        },
      ),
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
  }) async {
    try {
      return switch (toolName) {
        toolUseSkill => _execUseSkill(arguments),
        toolCreateSkill => await _execCreateSkill(arguments),
        toolListSkills => _execListSkills(),
        toolSearchSkillsSh => await _execSearchSkillsSh(arguments, cancelToken),
        toolInstallSkillSh =>
          await _execInstallSkillSh(arguments, cancelToken),
        toolAddMcpServer => await _execAddMcpServer(arguments, cancelToken),
        toolConnectMcpServer =>
          await _execConnectMcpServer(arguments, cancelToken),
        toolListMcpServers => _execListMcpServers(),
        _ => BuiltinToolExecutionResult(
          content: 'Unknown built-in tool: $toolName',
          isError: true,
        ),
      };
    } catch (err) {
      return BuiltinToolExecutionResult(content: '$err', isError: true);
    }
  }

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
      content: '# Skill: ${skill.name}\n${skill.description}\n\n${skill.instructions}',
    );
  }

  Future<BuiltinToolExecutionResult> _execCreateSkill(
    Map<String, dynamic> args,
  ) async {
    final name = (args['name'] as String? ?? '').trim();
    final description = (args['description'] as String? ?? '').trim();
    final instructions = (args['instructions'] as String? ?? '').trim();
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
            enabled: true,
            updatedAt: DateTime.now(),
          ),
        );
    return BuiltinToolExecutionResult(
      content: jsonEncode({
        'status': 'saved',
        'id': saved.id,
        'name': saved.name,
        'description': saved.description,
      }),
    );
  }

  BuiltinToolExecutionResult _execListSkills() {
    final skills = _ref.read(skillsProvider);
    return BuiltinToolExecutionResult(
      content: jsonEncode([
        for (final s in skills)
          {
            'name': s.name,
            'description': s.description,
            'enabled': s.enabled,
          },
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
            for (final t in tools) {'name': t.name, 'description': t.description},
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
