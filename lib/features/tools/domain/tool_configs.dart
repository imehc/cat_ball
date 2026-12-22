import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_providers.dart';

const _uuid = Uuid();

/// 联网搜索后端类型
enum WebSearchProviderType {
  /// 仅使用模型协议自带的原生联网搜索（Gemini Grounding / OpenAI Web Search / Anthropic Web Search）
  nativeOnly('native', '模型原生联网'),

  /// Tavily AI Search API（通用外置搜索，兼容任意模型）
  tavily('tavily', 'Tavily Search'),

  /// 自建 SearXNG 开源元搜索引擎
  searxng('searxng', 'SearXNG (自建)');

  const WebSearchProviderType(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static WebSearchProviderType fromStorage(String value) {
    return WebSearchProviderType.values.firstWhere(
      (e) => e.storageValue == value,
      orElse: () => WebSearchProviderType.nativeOnly,
    );
  }
}

/// 联网搜索配置模型（API Key 单独存放于 `SecureKeyStorage`）
class WebSearchConfig {
  const WebSearchConfig({
    this.providerType = WebSearchProviderType.nativeOnly,
    this.baseUrl = 'https://api.tavily.com',
    this.maxResults = 5,
  });

  final WebSearchProviderType providerType;
  final String baseUrl;
  final int maxResults;

  WebSearchConfig copyWith({
    WebSearchProviderType? providerType,
    String? baseUrl,
    int? maxResults,
  }) {
    return WebSearchConfig(
      providerType: providerType ?? this.providerType,
      baseUrl: baseUrl ?? this.baseUrl,
      maxResults: maxResults ?? this.maxResults,
    );
  }

  Map<String, dynamic> toJson() => {
    'providerType': providerType.storageValue,
    'baseUrl': baseUrl,
    'maxResults': maxResults,
  };

  factory WebSearchConfig.fromJson(Map<String, dynamic> json) {
    return WebSearchConfig(
      providerType: WebSearchProviderType.fromStorage(
        json['providerType'] as String? ?? 'native',
      ),
      baseUrl: json['baseUrl'] as String? ?? 'https://api.tavily.com',
      maxResults: (json['maxResults'] as int? ?? 5).clamp(1, 10),
    );
  }
}

/// MCP 传输通道类型
enum McpTransportType {
  /// 远程 Streamable HTTP / JSON-RPC（全平台包括 iOS / Android 均可用）
  streamableHttp('http', 'HTTP (远程)'),

  /// 本地 Stdio 进程通信（仅桌面端 macOS / Windows / Linux 可用）
  stdio('stdio', 'Stdio (桌面本地)');

  const McpTransportType(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static McpTransportType fromStorage(String value) {
    return McpTransportType.values.firstWhere(
      (e) => e.storageValue == value,
      orElse: () => McpTransportType.streamableHttp,
    );
  }
}

/// 单个 MCP Server 配置实体
class McpServerConfig {
  const McpServerConfig({
    required this.id,
    required this.name,
    required this.transportType,
    this.url = '',
    this.command = '',
    this.args = const [],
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

  /// 是否启用该 MCP Server
  final bool enabled;

  McpServerConfig copyWith({
    String? name,
    McpTransportType? transportType,
    String? url,
    String? command,
    List<String>? args,
    bool? enabled,
  }) {
    return McpServerConfig(
      id: id,
      name: name ?? this.name,
      transportType: transportType ?? this.transportType,
      url: url ?? this.url,
      command: command ?? this.command,
      args: args ?? this.args,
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
    'enabled': enabled,
  };

  factory McpServerConfig.fromJson(Map<String, dynamic> json) {
    return McpServerConfig(
      id: json['id'] as String? ?? _uuid.v4(),
      name: json['name'] as String? ?? 'MCP Server',
      transportType: McpTransportType.fromStorage(
        json['transportType'] as String? ?? 'http',
      ),
      url: json['url'] as String? ?? '',
      command: json['command'] as String? ?? '',
      args: (json['args'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList(),
      enabled: json['enabled'] as bool? ?? true,
    );
  }
}

/// 联网搜索配置状态管理器（持久化于 SharedPreferences + SecureKeyStorage）
class WebSearchConfigNotifier extends Notifier<WebSearchConfig> {
  static const String _prefKey = 'gomao_web_search_config';
  static const String apiKeyStorageKey = 'gomao_web_search_api_key';

  @override
  WebSearchConfig build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_prefKey);
    if (raw == null || raw.isEmpty) return const WebSearchConfig();
    try {
      final map = jsonDecode(raw);
      if (map is Map<String, dynamic>) {
        return WebSearchConfig.fromJson(map);
      }
    } catch (_) {}
    return const WebSearchConfig();
  }

  Future<void> save(WebSearchConfig config, {String? apiKey}) async {
    state = config;
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_prefKey, jsonEncode(config.toJson()));
    if (apiKey != null) {
      await ref
          .read(secureKeyStorageProvider)
          .write(apiKeyStorageKey, apiKey.trim());
    }
  }

  Future<String?> readApiKey() {
    return ref.read(secureKeyStorageProvider).read(apiKeyStorageKey);
  }
}

final webSearchConfigProvider =
    NotifierProvider<WebSearchConfigNotifier, WebSearchConfig>(
      WebSearchConfigNotifier.new,
    );

/// MCP Server 列表配置管理器
class McpServersNotifier extends Notifier<List<McpServerConfig>> {
  static const String _prefKey = 'gomao_mcp_servers';

  @override
  List<McpServerConfig> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(_prefKey);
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
    final idx = state.indexWhere((e) => e.id == config.id);
    final next = idx == -1 ? [...state, config] : ([...state]..[idx] = config);
    state = next;
    await _persist(next);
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
      _prefKey,
      jsonEncode(items.map((e) => e.toJson()).toList()),
    );
  }
}

final mcpServersProvider =
    NotifierProvider<McpServersNotifier, List<McpServerConfig>>(
      McpServersNotifier.new,
    );
