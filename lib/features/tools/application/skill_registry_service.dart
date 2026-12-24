import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/protocols/llm_registry.dart';
import 'package:dio/dio.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

/// skills.sh 搜索结果条目
class RegistrySkillItem {
  const RegistrySkillItem({
    required this.id,
    required this.source,
    required this.skillId,
    required this.name,
    this.installs = 0,
  });

  final String id;

  /// GitHub 仓库路径（如 `flutter/agent-plugins`）
  final String source;

  /// Skill 目录名/标识（如 `flutter-apply-architecture-best-practices`）
  final String skillId;
  final String name;
  final int installs;

  /// skills.sh 网页详情链接
  String get pageUrl => 'https://skills.sh/$source/$skillId';

  factory RegistrySkillItem.fromJson(Map<String, dynamic> json) {
    return RegistrySkillItem(
      id: (json['id'] as String? ?? '').trim(),
      source: (json['source'] as String? ?? '').trim(),
      skillId: (json['skillId'] as String? ?? '').trim(),
      name: (json['name'] as String? ?? json['skillId'] as String? ?? '').trim(),
      installs: (json['installs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// skills.sh 在线搜索安装与本地 ZIP / SKILL.md 打包解析服务
class SkillRegistryService {
  SkillRegistryService({required Dio dio}) : _dio = dio;

  static const String _searchEndpoint = 'https://skills.sh/api/search';

  final Dio _dio;

  /// 调用 `https://skills.sh/api/search` 检索社区 Skills
  Future<List<RegistrySkillItem>> searchSkills(
    String query, {
    int limit = 20,
    CancelToken? cancelToken,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final response = await _dio.get<Map<String, dynamic>>(
      _searchEndpoint,
      queryParameters: {'q': trimmed, 'limit': limit},
      options: Options(headers: const {'Accept': 'application/json'}),
      cancelToken: cancelToken,
    );

    final rawList = response.data?['skills'];
    if (rawList is! List) return const [];

    return rawList
        .whereType<Map<String, dynamic>>()
        .map(RegistrySkillItem.fromJson)
        .where((item) => item.source.isNotEmpty && item.skillId.isNotEmpty)
        .toList();
  }

  /// 从 `skills.sh` 对应的 GitHub 仓库拉取 `SKILL.md` 并解析为 [SkillConfig]
  Future<SkillConfig> fetchSkillFromRegistry(
    RegistrySkillItem item, {
    CancelToken? cancelToken,
  }) async {
    final source = item.source.trim().replaceAll(RegExp(r'^/+|/+$'), '');
    final skillId = item.skillId.trim();
    if (source.isEmpty || skillId.isEmpty) {
      throw ArgumentError('无效的 Skill 来源信息');
    }

    // 按社区仓库常见目录约定依次探测 raw.githubusercontent.com（无 GitHub API 速率限制）
    final candidates = <String>[
      'https://raw.githubusercontent.com/$source/HEAD/skills/$skillId/SKILL.md',
      'https://raw.githubusercontent.com/$source/HEAD/.claude/skills/$skillId/SKILL.md',
      'https://raw.githubusercontent.com/$source/HEAD/.agents/skills/$skillId/SKILL.md',
      'https://raw.githubusercontent.com/$source/HEAD/$skillId/SKILL.md',
      'https://raw.githubusercontent.com/$source/HEAD/SKILL.md',
    ];

    for (final url in candidates) {
      final markdown = await _tryFetchRawText(url, cancelToken: cancelToken);
      if (markdown != null && markdown.trim().isNotEmpty) {
        return SkillConfig.fromSkillMarkdown(
          markdown,
          fallbackName: item.name.isNotEmpty ? item.name : skillId,
        );
      }
    }

    // 兜底：查询仓库树结构定位深层子目录中的 `<skillId>/SKILL.md`
    final treePath = await _findSkillPathInRepoTree(
      source,
      skillId,
      cancelToken: cancelToken,
    );
    if (treePath != null) {
      final rawUrl = 'https://raw.githubusercontent.com/$source/HEAD/$treePath';
      final markdown = await _tryFetchRawText(rawUrl, cancelToken: cancelToken);
      if (markdown != null && markdown.trim().isNotEmpty) {
        return SkillConfig.fromSkillMarkdown(
          markdown,
          fallbackName: item.name.isNotEmpty ? item.name : skillId,
        );
      }
    }

    throw StateError('无法在仓库 $source 中找到 $skillId 的 SKILL.md');
  }

  /// 从 ZIP 压缩包字节流中解包并解析一个或多个 Skill（支持单包与多 Skill 合集 ZIP）
  static List<SkillConfig> parseSkillsFromZip(
    Uint8List zipBytes, {
    String fallbackName = 'imported-skill',
  }) {
    final archive = ZipDecoder().decodeBytes(zipBytes);
    final skillMdFiles = <ArchiveFile>[];
    final otherMdOrJsonFiles = <ArchiveFile>[];

    for (final file in archive.files) {
      if (!file.isFile) continue;
      final normalizedPath = file.name.replaceAll('\\', '/');
      // 过滤 macOS 打包附带的隐藏元信息文件
      if (normalizedPath.startsWith('__MACOSX/') ||
          normalizedPath.contains('/__MACOSX/') ||
          p.posix.basename(normalizedPath).startsWith('._')) {
        continue;
      }

      final baseLower = p.posix.basename(normalizedPath).toLowerCase();
      if (baseLower == 'skill.md') {
        skillMdFiles.add(file);
      } else if (baseLower.endsWith('.md') ||
          baseLower.endsWith('.markdown') ||
          baseLower.endsWith('.json')) {
        otherMdOrJsonFiles.add(file);
      }
    }

    final targets = skillMdFiles.isNotEmpty ? skillMdFiles : otherMdOrJsonFiles;
    if (targets.isEmpty) {
      throw const FormatException('ZIP 压缩包中未找到 SKILL.md 或 Markdown/JSON 技能文件');
    }

    final skills = <SkillConfig>[];
    for (final entry in targets) {
      final contentBytes = entry.content;
      final rawText = utf8.decode(contentBytes, allowMalformed: true).trim();
      if (rawText.isEmpty) continue;

      final normalizedPath = entry.name.replaceAll('\\', '/');
      final baseName = p.posix.basename(normalizedPath);
      final parentDirName = p.posix.basename(p.posix.dirname(normalizedPath));
      final inferredName = (baseName.toLowerCase() == 'skill.md')
          ? (parentDirName.isNotEmpty && parentDirName != '.'
                ? parentDirName
                : fallbackName)
          : p.posix.basenameWithoutExtension(baseName);

      if (baseName.toLowerCase().endsWith('.json')) {
        try {
          final decoded = jsonDecode(rawText);
          if (decoded is Map<String, dynamic>) {
            final parsed = SkillConfig.fromJson(decoded);
            if (parsed.name.isNotEmpty && parsed.instructions.isNotEmpty) {
              skills.add(parsed);
            }
          }
        } catch (_) {
          // 跳过压缩包内无关的 package.json 等非 Skill JSON 文件
        }
      } else {
        skills.add(
          SkillConfig.fromSkillMarkdown(
            rawText,
            fallbackName: inferredName.isEmpty ? fallbackName : inferredName,
          ),
        );
      }
    }

    if (skills.isEmpty) {
      throw const FormatException('ZIP 压缩包中未解析到有效的 Skill 内容');
    }
    return skills;
  }

  Future<String?> _tryFetchRawText(
    String url, {
    CancelToken? cancelToken,
  }) async {
    try {
      final res = await _dio.get<String>(
        url,
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (status) => status != null && status < 500,
        ),
        cancelToken: cancelToken,
      );
      if (res.statusCode == 200) {
        return res.data;
      }
      return null;
    } catch (err) {
      AppLogger.debug('尝试拉取 Skill 失败 ($url): $err');
      return null;
    }
  }

  Future<String?> _findSkillPathInRepoTree(
    String source,
    String skillId, {
    CancelToken? cancelToken,
  }) async {
    try {
      final res = await _dio.get<Map<String, dynamic>>(
        'https://api.github.com/repos/$source/git/trees/HEAD',
        queryParameters: const {'recursive': '1'},
        options: Options(
          headers: const {'Accept': 'application/vnd.github+json'},
        ),
        cancelToken: cancelToken,
      );
      final tree = res.data?['tree'];
      if (tree is! List) return null;

      final targetSuffix = '/$skillId/skill.md';
      final lowerSkillId = skillId.toLowerCase();
      String? fallbackMatch;

      for (final node in tree) {
        if (node is! Map<String, dynamic>) continue;
        final path = node['path'] as String? ?? '';
        final lower = path.toLowerCase();
        if (!lower.endsWith('skill.md')) continue;
        if (lower.endsWith(targetSuffix) ||
            lower == '$lowerSkillId/skill.md') {
          return path;
        }
        fallbackMatch ??= path;
      }
      return fallbackMatch;
    } catch (_) {
      return null;
    }
  }
}

final skillRegistryServiceProvider = Provider<SkillRegistryService>(
  (ref) => SkillRegistryService(dio: ref.watch(llmDioProvider)),
);
