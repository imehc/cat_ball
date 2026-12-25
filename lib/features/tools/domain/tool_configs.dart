import 'dart:convert';

import 'package:cat_ball/core/database/database_providers.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// MCP 传输通道类型
enum McpTransportType {
  /// 远程 Streamable HTTP / JSON-RPC（全平台包括 iOS / Android 均可用）
  streamableHttp('http', 'HTTP'),

  /// 本地 Stdio 进程通信（仅桌面端 macOS / Windows / Linux 可用）
  stdio('stdio', 'Stdio');

  const McpTransportType(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static McpTransportType fromStorage(String value) {
    final lower = value.trim().toLowerCase();
    if (lower == 'stdio') return McpTransportType.stdio;
    return McpTransportType.streamableHttp;
  }
}

/// 单个 MCP Server 配置实体（完全兼容 Claude Desktop / ChatGPT `mcpServers` JSON 结构）
class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    required this.transportType,
    this.url = '',
    this.command = '',
    this.args = const [],
    this.env = const {},
    this.headers = const {},
    this.enabled = true,
  });

  final String id;
  final String name;
  final McpTransportType transportType;

  /// HTTP 传输模式下的服务端点 URL
  final String url;

  /// Stdio 模式下的可执行命令（如 `npx`、`uvx`、`node`）
  final String command;

  /// Stdio 模式下的命令行参数列表
  final List<String> args;

  /// Stdio 模式下的环境变量映射
  final Map<String, String> env;

  /// HTTP 模式下的自定义请求头（如 Authorization）
  final Map<String, String> headers;

  /// 是否启用该 MCP Server
  final bool enabled;

  McpServerConfig copyWith({
    String? name,
    McpTransportType? transportType,
    String? url,
    String? command,
    List<String>? args,
    Map<String, String>? env,
    Map<String, String>? headers,
    bool? enabled,
  }) {
    return McpServerConfig(
      id: id,
      name: name ?? this.name,
      transportType: transportType ?? this.transportType,
      url: url ?? this.url,
      command: command ?? this.command,
      args: args ?? this.args,
      env: env ?? this.env,
      headers: headers ?? this.headers,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'transportType': transportType.storageValue,
    'url': url,
    'command': command,
    'args': args,
    if (env.isNotEmpty) 'env': env,
    if (headers.isNotEmpty) 'headers': headers,
    'enabled': enabled,
  };

  /// 导出为 Claude / ChatGPT 兼容的单个 `mcpServers[name]` 条目
  Map<String, dynamic> toStandardMcpEntry() {
    if (transportType == McpTransportType.stdio) {
      return {
        'command': command,
        if (args.isNotEmpty) 'args': args,
        if (env.isNotEmpty) 'env': env,
        if (!enabled) 'disabled': true,
      };
    }
    return {
      'type': 'http',
      'url': url,
      if (headers.isNotEmpty) 'headers': headers,
      if (!enabled) 'disabled': true,
    };
  }

  factory McpServerConfig.fromJson(Map<String, dynamic> json) {
    return McpServerConfig(
      id: json['id'] as String? ?? _uuid.v4(),
      name: json['name'] as String? ?? 'MCP Server',
      transportType: McpTransportType.fromStorage(
        json['transportType'] as String? ??
            ((json['command'] as String? ?? '').isNotEmpty ? 'stdio' : 'http'),
      ),
      url: json['url'] as String? ?? '',
      command: json['command'] as String? ?? '',
      args: (json['args'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      env: _parseStringMap(json['env']),
      headers: _parseStringMap(json['headers']),
      enabled: json['enabled'] as bool? ?? !(json['disabled'] == true),
    );
  }

  /// 从标准 Claude / ChatGPT `mcpServers` 字典的单个条目还原配置
  factory McpServerConfig.fromStandardMcpEntry(
    String name,
    Map<String, dynamic> entry, {
    String? existingId,
  }) {
    final command = (entry['command'] as String? ?? '').trim();
    final url = (entry['url'] as String? ?? entry['serverUrl'] as String? ?? '')
        .trim();
    final rawType = (entry['type'] as String? ?? entry['transport'] as String?)
        ?.trim()
        .toLowerCase();

    final transport =
        (rawType == 'stdio' || (command.isNotEmpty && url.isEmpty))
        ? McpTransportType.stdio
        : McpTransportType.streamableHttp;

    final disabled = entry['disabled'] == true;
    final enabled = entry['enabled'] is bool
        ? entry['enabled'] as bool
        : !disabled;

    return McpServerConfig(
      id: existingId ?? _uuid.v4(),
      name: name.trim(),
      transportType: transport,
      url: url,
      command: command,
      args: (entry['args'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      env: _parseStringMap(entry['env']),
      headers: _parseStringMap(entry['headers']),
      enabled: enabled,
    );
  }

  static Map<String, String> _parseStringMap(dynamic raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries)
        if (e.key.toString().trim().isNotEmpty)
          e.key.toString().trim(): e.value.toString(),
    };
  }
}

/// 标准 Claude / ChatGPT `mcpServers` JSON 编解码器
class McpJsonCodec {
  McpJsonCodec._();

  /// 将当前配置列表序列化为标准 `{"mcpServers": { ... }}` 格式化 JSON
  static String encodeStandardConfig(List<McpServerConfig> servers) {
    final map = <String, dynamic>{};
    for (final s in servers) {
      final key = s.name.trim().isEmpty ? s.id : s.name.trim();
      map[key] = s.toStandardMcpEntry();
    }
    return const JsonEncoder.withIndent('  ').convert({'mcpServers': map});
  }

  /// 解析标准 `mcpServers` JSON（同时兼容 `mcpServers`、`servers` 或直接以服务名为键的对象）
  static List<McpServerConfig> parseStandardConfig(
    String rawJson, {
    List<McpServerConfig> existing = const [],
  }) {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON 根节点必须是对象');
    }

    final existingByName = {
      for (final s in existing) s.name.trim().toLowerCase(): s.id,
    };

    final dynamic rawServers =
        decoded['mcpServers'] ?? decoded['servers'] ?? decoded;
    if (rawServers is! Map<String, dynamic>) {
      throw const FormatException('未找到有效的 mcpServers 对象');
    }

    final result = <McpServerConfig>[];
    for (final entry in rawServers.entries) {
      final name = entry.key.trim();
      final value = entry.value;
      if (name.isEmpty || value is! Map<String, dynamic>) continue;
      final cmd = (value['command'] as String? ?? '').trim();
      final url =
          (value['url'] as String? ?? value['serverUrl'] as String? ?? '')
              .trim();
      if (cmd.isEmpty && url.isEmpty) continue;
      result.add(
        McpServerConfig.fromStandardMcpEntry(
          name,
          value,
          existingId: existingByName[name.toLowerCase()],
        ),
      );
    }
    return result;
  }
}

/// MCP Server 列表配置管理器
class McpServersNotifier extends Notifier<List<McpServerConfig>> {
  static const String prefKey = 'gomao_mcp_servers';

  @override
  List<McpServerConfig> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(prefKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list
            .whereType<Map<String, dynamic>>()
            .map(McpServerConfig.fromJson)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<void> upsert(McpServerConfig config) async {
    final idx = state.indexWhere(
      (e) =>
          e.id == config.id ||
          e.name.trim().toLowerCase() == config.name.trim().toLowerCase(),
    );
    final next = idx == -1
        ? [...state, config]
        : ([...state]..[idx] = config.copyWith());
    state = next;
    await _persist(next);
  }

  /// 使用标准 `mcpServers` JSON 全量替换同步当前列表
  Future<List<McpServerConfig>> replaceFromStandardJson(String rawJson) async {
    final parsed = McpJsonCodec.parseStandardConfig(rawJson, existing: state);
    state = parsed;
    await _persist(parsed);
    return parsed;
  }

  /// 使用标准 `mcpServers` JSON 增量合并（用于导入 JSON 文件）
  Future<List<McpServerConfig>> mergeFromStandardJson(String rawJson) async {
    final parsed = McpJsonCodec.parseStandardConfig(rawJson, existing: state);
    final merged = List<McpServerConfig>.from(state);
    for (final item in parsed) {
      final idx = merged.indexWhere(
        (e) =>
            e.id == item.id ||
            e.name.trim().toLowerCase() == item.name.trim().toLowerCase(),
      );
      if (idx == -1) {
        merged.add(item);
      } else {
        merged[idx] = item;
      }
    }
    state = merged;
    await _persist(merged);
    return parsed;
  }

  Future<void> remove(String id) async {
    final next = state.where((e) => e.id != id).toList();
    state = next;
    await _persist(next);
  }

  Future<void> toggleEnabled(String id, bool enabled) async {
    final next = [
      for (final item in state)
        if (item.id == id) item.copyWith(enabled: enabled) else item,
    ];
    state = next;
    await _persist(next);
  }

  Future<void> _persist(List<McpServerConfig> items) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(
      prefKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }
}

final mcpServersProvider =
    NotifierProvider<McpServersNotifier, List<McpServerConfig>>(
      McpServersNotifier.new,
    );

/// Agent Skill 实体（兼容 Claude / Anthropic `SKILL.md` Frontmatter 规范）
class SkillConfig {
  const SkillConfig({
    required this.id,
    required this.name,
    required this.description,
    required this.instructions,
    this.enabled = true,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String description;
  final String instructions;
  final bool enabled;
  final DateTime updatedAt;

  SkillConfig copyWith({
    String? name,
    String? description,
    String? instructions,
    bool? enabled,
    DateTime? updatedAt,
  }) {
    return SkillConfig(
      id: id,
      name: name ?? this.name,
      description: description ?? this.description,
      instructions: instructions ?? this.instructions,
      enabled: enabled ?? this.enabled,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'instructions': instructions,
    'enabled': enabled,
    'updatedAt': updatedAt.toIso8601String(),
  };

  /// 导出为标准 `SKILL.md`（YAML frontmatter + Markdown 正文）
  String toSkillMarkdown() {
    final buf = StringBuffer('---\n');
    buf.writeln('name: $name');
    buf.writeln('description: $description');
    buf.writeln('---\n');
    buf.writeln(instructions.trim());
    return buf.toString();
  }

  factory SkillConfig.fromJson(Map<String, dynamic> json) {
    return SkillConfig(
      id: json['id'] as String? ?? _uuid.v4(),
      name: (json['name'] as String? ?? '').trim(),
      description: (json['description'] as String? ?? '').trim(),
      instructions: (json['instructions'] as String? ?? '').trim(),
      enabled: json['enabled'] as bool? ?? true,
      updatedAt:
          DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  /// 解析标准 `SKILL.md`（支持 YAML frontmatter `name` / `description`）
  factory SkillConfig.fromSkillMarkdown(
    String rawMarkdown, {
    String fallbackName = 'custom-skill',
    String? existingId,
  }) {
    final normalized = rawMarkdown.replaceAll('\r\n', '\n').trim();
    var name = fallbackName;
    var description = '';
    var body = normalized;

    final match = RegExp(
      r'^---\n([\s\S]*?)\n---\n?([\s\S]*)$',
    ).firstMatch(normalized);
    if (match != null) {
      final frontmatter = match.group(1) ?? '';
      body = (match.group(2) ?? '').trim();
      for (final line in frontmatter.split('\n')) {
        final idx = line.indexOf(':');
        if (idx <= 0) continue;
        final key = line.substring(0, idx).trim().toLowerCase();
        final value = line
            .substring(idx + 1)
            .trim()
            .replaceAll(RegExp('^["\']|["\']\$'), '');
        if (key == 'name' && value.isNotEmpty) name = value;
        if (key == 'description' && value.isNotEmpty) description = value;
      }
    }

    if (description.isEmpty && body.isNotEmpty) {
      final firstLine = body
          .split('\n')
          .map((l) => l.replaceFirst(RegExp(r'^#+\s*'), '').trim())
          .firstWhere((l) => l.isNotEmpty, orElse: () => '');
      description = firstLine.length > 80
          ? '${firstLine.substring(0, 80)}…'
          : firstLine;
    }

    return SkillConfig(
      id: existingId ?? _uuid.v4(),
      name: name,
      description: description,
      instructions: body,
      enabled: true,
      updatedAt: DateTime.now(),
    );
  }
}

/// Skills 列表配置管理器（支持手动增删改、导入 `SKILL.md` 与 AI 内置工具创建/调用）
class SkillsNotifier extends Notifier<List<SkillConfig>> {
  static const String prefKey = 'gomao_skills_v1';

  @override
  List<SkillConfig> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(prefKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list
            .whereType<Map<String, dynamic>>()
            .map(SkillConfig.fromJson)
            .where((s) => s.name.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  /// 按名称查找已启用的 Skill（忽略大小写）
  SkillConfig? findByName(String name) {
    final target = name.trim().toLowerCase();
    for (final s in state) {
      if (s.name.trim().toLowerCase() == target) return s;
    }
    return null;
  }

  /// 新增或更新 Skill（按 ID 或同名覆盖）
  Future<SkillConfig> upsert(SkillConfig skill) async {
    final idx = state.indexWhere(
      (e) =>
          e.id == skill.id ||
          e.name.trim().toLowerCase() == skill.name.trim().toLowerCase(),
    );
    final saved = idx == -1 ? skill : skill.copyWith(updatedAt: DateTime.now());
    final next = idx == -1
        ? [...state, saved]
        : ([...state]
            ..[idx] = SkillConfig(
              id: state[idx].id,
              name: saved.name,
              description: saved.description,
              instructions: saved.instructions,
              enabled: saved.enabled,
              updatedAt: saved.updatedAt,
            ));
    state = next;
    await _persist(next);
    return idx == -1 ? saved : next[idx];
  }

  Future<void> remove(String id) async {
    final next = state.where((e) => e.id != id).toList();
    state = next;
    await _persist(next);
  }

  Future<void> toggleEnabled(String id, bool enabled) async {
    final next = [
      for (final item in state)
        if (item.id == id)
          item.copyWith(enabled: enabled, updatedAt: DateTime.now())
        else
          item,
    ];
    state = next;
    await _persist(next);
  }

  Future<void> _persist(List<SkillConfig> items) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(
      prefKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }
}

final skillsProvider = NotifierProvider<SkillsNotifier, List<SkillConfig>>(
  SkillsNotifier.new,
);
