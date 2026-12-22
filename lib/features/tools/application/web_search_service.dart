import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../core/logging/app_logger.dart';
import '../../../protocols/llm_registry.dart';
import '../domain/tool_configs.dart';

/// 单条外置联网检索结果
class WebSearchResult {
  const WebSearchResult({
    required this.title,
    required this.url,
    this.snippet = '',
  });

  final String title;
  final String url;
  final String snippet;
}

/// 通用外置联网搜索服务（支持 Tavily 与自建 SearXNG）
///
/// 当模型本身不支持原生联网搜索，或用户显式配置了外置搜索源时，
/// 在发起大模型推理前先行检索实时网页并将结果拼装为结构化上下文与引用卡片。
class WebSearchService {
  WebSearchService({required Dio dio}) : _dio = dio;

  final Dio _dio;

  /// 执行外置网页搜索并返回结构化结果列表
  Future<List<WebSearchResult>> search({
    required String query,
    required WebSearchConfig config,
    String? apiKey,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    return switch (config.providerType) {
      WebSearchProviderType.nativeOnly => const [],
      WebSearchProviderType.tavily => _searchTavily(
        query: trimmed,
        config: config,
        apiKey: apiKey,
        cancelToken: cancelToken,
      ),
      WebSearchProviderType.searxng => _searchSearxng(
        query: trimmed,
        config: config,
        cancelToken: cancelToken,
      ),
    };
  }

  Future<List<WebSearchResult>> _searchTavily({
    required String query,
    required WebSearchConfig config,
    String? apiKey,
    CancelToken? cancelToken,
  }) async {
    final key = apiKey?.trim() ?? '';
    if (key.isEmpty) {
      throw StateError('请先在设置中配置 Tavily API Key');
    }
    final base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    final url = base.endsWith('/search') ? base : '$base/search';

    final response = await _dio.post<Map<String, dynamic>>(
      url,
      data: {
        'api_key': key,
        'query': query,
        'max_results': config.maxResults,
        'search_depth': 'basic',
      },
      cancelToken: cancelToken,
    );

    final rawList = response.data?['results'];
    if (rawList is! List) return const [];

    return rawList
        .whereType<Map<String, dynamic>>()
        .map(
          (item) => WebSearchResult(
            title: (item['title'] as String? ?? '').trim(),
            url: (item['url'] as String? ?? '').trim(),
            snippet: (item['content'] as String? ?? '').trim(),
          ),
        )
        .where((r) => r.url.isNotEmpty)
        .toList();
  }

  Future<List<WebSearchResult>> _searchSearxng({
    required String query,
    required WebSearchConfig config,
    CancelToken? cancelToken,
  }) async {
    final base = config.baseUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (base.isEmpty) {
      throw StateError('请先在设置中配置 SearXNG 服务地址');
    }
    final url = base.endsWith('/search') ? base : '$base/search';

    final response = await _dio.get<Map<String, dynamic>>(
      url,
      queryParameters: {'q': query, 'format': 'json'},
      cancelToken: cancelToken,
    );

    final rawList = response.data?['results'];
    if (rawList is! List) return const [];

    return rawList
        .whereType<Map<String, dynamic>>()
        .take(config.maxResults)
        .map(
          (item) => WebSearchResult(
            title: (item['title'] as String? ?? '').trim(),
            url: (item['url'] as String? ?? '').trim(),
            snippet: (item['content'] as String? ?? '').trim(),
          ),
        )
        .where((r) => r.url.isNotEmpty)
        .toList();
  }

  /// 将检索结果格式化为注入给大模型的参考上下文块
  static String formatAsPromptContext(List<WebSearchResult> results) {
    if (results.isEmpty) return '';
    final buf = StringBuffer('以下是联网检索到的最新参考资料，请结合这些信息准确回答并在必要时标注来源：\n');
    for (var i = 0; i < results.length; i++) {
      final r = results[i];
      buf.writeln('[${i + 1}] ${r.title} (${r.url})');
      if (r.snippet.isNotEmpty) {
        buf.writeln('摘要：${r.snippet}');
      }
    }
    return buf.toString();
  }

  /// 静默执行联网搜索，失败时记录日志并返回空列表而不阻断正常对话
  Future<List<WebSearchResult>> searchSafely({
    required String query,
    required WebSearchConfig config,
    String? apiKey,
    CancelToken? cancelToken,
  }) async {
    try {
      return await search(
        query: query,
        config: config,
        apiKey: apiKey,
        cancelToken: cancelToken,
      );
    } catch (err, stackTrace) {
      AppLogger.warning('外置联网搜索失败，将直接向模型提问', err, stackTrace);
      return const [];
    }
  }
}

final webSearchServiceProvider = Provider<WebSearchService>(
  (ref) => WebSearchService(dio: ref.watch(llmDioProvider)),
);
