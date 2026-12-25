import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// MCP Server 暴露的单个工具元数据
class McpToolInfo {
  const McpToolInfo({
    required this.serverId,
    required this.serverName,
    required this.name,
    required this.description,
    required this.inputSchema,
  });

  final String serverId;
  final String serverName;
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  /// 转换为大模型协议层通用的 [LlmToolDefinition]
  LlmToolDefinition toLlmToolDefinition() {
    return LlmToolDefinition(
      name: name,
      description: description,
      parametersSchema: inputSchema.isEmpty
          ? const {'type': 'object', 'properties': <String, dynamic>{}}
          : inputSchema,
    );
  }
}

/// MCP 工具执行结果
class McpToolExecutionResult {
  const McpToolExecutionResult({required this.content, this.isError = false});

  final String content;
  final bool isError;
}

/// Model Context Protocol（MCP）轻量级跨平台客户端管理器
///
/// 遵循 MCP JSON-RPC 2.0 规范，支持两种传输方式：
/// 1. **Streamable HTTP**（全平台包括 iOS / Android 均可用）：向远端 MCP 端点发送 JSON-RPC 2.0 POST；
/// 2. **本地 Stdio**（桌面端 macOS / Windows / Linux）：拉起子进程通过标准输入/输出交换换行 JSON-RPC。
class McpClientService {
  McpClientService({required Dio dio}) : _dio = dio;

  static const String _protocolVersion = '2024-11-05';

  final Dio _dio;
  int _nextId = 1;

  /// 连接单个 MCP Server 并拉取其提供的全部工具列表（同时兼作连通性测试）
  Future<List<McpToolInfo>> listToolsForServer(
    McpServerConfig server, {
    CancelToken? cancelToken,
  }) async {
    final result = await _rpcCall(
      server: server,
      method: 'tools/list',
      params: const {},
      cancelToken: cancelToken,
    );
    final rawTools = result['tools'];
    if (rawTools is! List) return const [];

    return rawTools
        .whereType<Map<String, dynamic>>()
        .map(
          (item) => McpToolInfo(
            serverId: server.id,
            serverName: server.name,
            name: item['name'] as String? ?? '',
            description: item['description'] as String? ?? '',
            inputSchema:
                (item['inputSchema'] as Map<String, dynamic>?) ?? const {},
          ),
        )
        .where((t) => t.name.isNotEmpty)
        .toList();
  }

  /// 调用指定 MCP Server 上的工具并返回纯文本结果
  Future<McpToolExecutionResult> callTool({
    required McpServerConfig server,
    required String toolName,
    required Map<String, dynamic> arguments,
    CancelToken? cancelToken,
  }) async {
    try {
      final result = await _rpcCall(
        server: server,
        method: 'tools/call',
        params: {'name': toolName, 'arguments': arguments},
        cancelToken: cancelToken,
      );
      final isError = result['isError'] == true;
      final contentList = result['content'];
      final textParts = <String>[];

      if (contentList is List) {
        for (final item in contentList) {
          if (item is Map && item['text'] is String) {
            textParts.add(item['text'] as String);
          } else if (item != null) {
            textParts.add(jsonEncode(item));
          }
        }
      } else if (result.isNotEmpty) {
        textParts.add(jsonEncode(result));
      }

      return McpToolExecutionResult(
        content: textParts.join('\n').trim(),
        isError: isError,
      );
    } catch (err) {
      return McpToolExecutionResult(content: '工具执行失败：$err', isError: true);
    }
  }

  /// 汇总全部已启用 MCP Server 的工具清单（单节点异常时降级跳过，不阻断对话）
  Future<
    ({List<McpToolInfo> tools, Map<String, McpServerConfig> toolServerMap})
  >
  discoverAllTools(
    List<McpServerConfig> servers, {
    CancelToken? cancelToken,
  }) async {
    final allTools = <McpToolInfo>[];
    final map = <String, McpServerConfig>{};

    for (final server in servers) {
      if (!server.enabled) continue;
      if (server.transportType == McpTransportType.stdio &&
          !PlatformUtils.isDesktop) {
        continue;
      }
      try {
        final tools = await listToolsForServer(
          server,
          cancelToken: cancelToken,
        );
        for (final tool in tools) {
          allTools.add(tool);
          map[tool.name] = server;
        }
      } catch (err) {
        AppLogger.warning('加载 MCP Server (${server.name}) 工具失败，已跳过', err);
      }
    }
    return (tools: allTools, toolServerMap: map);
  }

  /// 按传输方式分发 JSON-RPC 2.0 请求
  Future<Map<String, dynamic>> _rpcCall({
    required McpServerConfig server,
    required String method,
    required Map<String, dynamic> params,
    CancelToken? cancelToken,
  }) {
    return switch (server.transportType) {
      McpTransportType.streamableHttp => _httpRpcCall(
        server: server,
        method: method,
        params: params,
        cancelToken: cancelToken,
      ),
      McpTransportType.stdio => _stdioRpcCall(
        server: server,
        method: method,
        params: params,
      ),
    };
  }

  /// Streamable HTTP 传输实现（兼容纯 JSON 响应与 `text/event-stream` 单事件响应）
  Future<Map<String, dynamic>> _httpRpcCall({
    required McpServerConfig server,
    required String method,
    required Map<String, dynamic> params,
    CancelToken? cancelToken,
  }) async {
    final url = server.url.trim();
    if (url.isEmpty) {
      throw StateError('MCP Server 地址不能为空');
    }

    final reqId = _nextId++;
    final payload = {
      'jsonrpc': '2.0',
      'id': reqId,
      'method': method,
      'params': params,
    };

    final response = await _dio.post<dynamic>(
      url,
      data: payload,
      options: Options(
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json, text/event-stream',
          ...server.headers,
        },
        responseType: ResponseType.plain,
      ),
      cancelToken: cancelToken,
    );

    final rawText = (response.data as String? ?? '').trim();
    final jsonMap = _parseRpcResponsePayload(rawText);
    return _unwrapRpcResult(jsonMap);
  }

  /// 桌面端本地 Stdio MCP 传输实现（握手 `initialize` -> 发送目标请求 -> 读取匹配响应后关闭子进程）
  Future<Map<String, dynamic>> _stdioRpcCall({
    required McpServerConfig server,
    required String method,
    required Map<String, dynamic> params,
  }) async {
    if (!PlatformUtils.isDesktop) {
      throw UnsupportedError('Stdio MCP 仅支持桌面端（macOS / Windows / Linux）');
    }
    if (server.command.trim().isEmpty) {
      throw StateError('Stdio MCP 命令不能为空');
    }

    // Windows 下 `npx` / `npm` / `pnpm` 等多为 `.cmd` 批处理脚本，必须开启 runInShell 才能正常拉起
    final useShell = PlatformUtils.isWindows;
    final process = await Process.start(
      server.command.trim(),
      server.args,
      environment: server.env.isEmpty ? null : server.env,
      runInShell: useShell,
    );
    final lineController = StreamController<String>();
    final stdoutSub = process.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(lineController.add, onDone: lineController.close);
    // 消费 stderr 防止子进程输出缓冲满导致死锁挂起
    final stderrSub = process.stderr.listen((_) {});

    try {
      final initId = _nextId++;
      final reqId = _nextId++;

      // 1. 发送 MCP initialize 握手与 initialized 通知
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': initId,
          'method': 'initialize',
          'params': {
            'protocolVersion': _protocolVersion,
            'capabilities': const <String, dynamic>{},
            'clientInfo': const {'name': 'Gomao', 'version': '2.0.0'},
          },
        }),
      );
      process.stdin.writeln(
        jsonEncode({'jsonrpc': '2.0', 'method': 'notifications/initialized'}),
      );
      // 2. 发送实际 RPC 请求
      process.stdin.writeln(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': reqId,
          'method': method,
          'params': params,
        }),
      );
      await process.stdin.flush();

      // 3. 等待匹配 `reqId` 的 JSON-RPC 响应行（最多 20 秒超时）
      final responseMap = await lineController.stream
          .map((line) {
            try {
              final decoded = jsonDecode(line);
              return decoded is Map<String, dynamic> ? decoded : null;
            } catch (_) {
              return null;
            }
          })
          .where((map) => map != null && map['id'] == reqId)
          .cast<Map<String, dynamic>>()
          .first
          .timeout(const Duration(seconds: 20));

      return _unwrapRpcResult(responseMap);
    } finally {
      await stdoutSub.cancel();
      await stderrSub.cancel();
      await lineController.close();
      if (useShell) {
        // Windows 下 runInShell 启动的子进程树需使用 taskkill /T 清理，避免残留 node/python 孤儿进程
        try {
          await Process.run('taskkill', ['/F', '/T', '/PID', '${process.pid}']);
        } catch (_) {
          process.kill();
        }
      } else {
        process.kill();
      }
    }
  }

  /// 解析 HTTP 响应体：兼容直接返回 JSON 或 SSE 包装的 `data: {...}`
  static Map<String, dynamic> _parseRpcResponsePayload(String raw) {
    if (raw.startsWith('{')) {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    }
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.startsWith('data:')) {
        final jsonPart = trimmed.substring(5).trim();
        if (jsonPart.startsWith('{')) {
          final decoded = jsonDecode(jsonPart);
          if (decoded is Map<String, dynamic>) return decoded;
        }
      }
    }
    throw FormatException('无法解析 MCP JSON-RPC 响应：$raw');
  }

  static Map<String, dynamic> _unwrapRpcResult(Map<String, dynamic> rpc) {
    if (rpc['error'] != null) {
      final err = rpc['error'];
      final msg = err is Map
          ? (err['message']?.toString() ?? err.toString())
          : err.toString();
      throw StateError('MCP 错误：$msg');
    }
    final result = rpc['result'];
    if (result is Map<String, dynamic>) return result;
    return const {};
  }
}

final mcpClientServiceProvider = Provider<McpClientService>(
  (ref) => McpClientService(dio: ref.watch(llmDioProvider)),
);

/// 缓存各 MCP Server 最近一次连接发现的工具列表（供设置页卡片直接展示，切换分组不丢失）
class McpDiscoveredToolsNotifier
    extends Notifier<Map<String, List<McpToolInfo>>> {
  @override
  Map<String, List<McpToolInfo>> build() => const {};

  void setTools(String serverId, List<McpToolInfo> tools) {
    state = {...state, serverId: List.unmodifiable(tools)};
  }

  void clear(String serverId) {
    if (!state.containsKey(serverId)) return;
    final next = Map<String, List<McpToolInfo>>.from(state)..remove(serverId);
    state = next;
  }
}

final mcpDiscoveredToolsProvider =
    NotifierProvider<
      McpDiscoveredToolsNotifier,
      Map<String, List<McpToolInfo>>
    >(McpDiscoveredToolsNotifier.new);
