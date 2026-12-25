import 'dart:convert';
import 'dart:io';

import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/core/storage/folder_bookmark_service.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

/// 工作区实体（桌面端支持关联一个或多个本地文件夹，同时支持聚合相关对话与工作区指令）
class ChatWorkspace {
  const ChatWorkspace({
    required this.id,
    required this.name,
    this.directoryPaths = const [],
    this.instructions = '',
    required this.createdAt,
  });

  final String id;
  final String name;

  /// 桌面端关联的本地文件夹绝对路径列表（首项为默认主目录；移动端或纯虚拟工作区为空）
  final List<String> directoryPaths;
  final String instructions;
  final DateTime createdAt;

  /// 兼容旧单目录读取：返回主目录路径（若未关联目录则为 `null`）
  String? get directoryPath =>
      directoryPaths.isEmpty ? null : directoryPaths.first;

  /// 是否已关联至少一个本地文件夹
  bool get hasDirectory => directoryPaths.isNotEmpty;

  /// 已关联文件夹数量
  int get directoryCount => directoryPaths.length;

  /// 主目录的紧凑展示路径（在 macOS/Linux 下将用户主目录折叠为 `~`）
  String? get displayDirectory =>
      directoryPath == null ? null : formatDisplayDirectory(directoryPath!);

  /// 所有关联目录的紧凑展示路径列表
  List<String> get displayDirectories => [
    for (final dir in directoryPaths) formatDisplayDirectory(dir),
  ];

  /// 格式化单个路径用于 UI 紧凑展示（macOS / Linux / Windows 均自动将用户主目录折叠为 `~`）
  static String formatDisplayDirectory(String raw, {String? homeOverride}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    try {
      final rawHome =
          homeOverride ??
          Platform.environment['HOME'] ??
          Platform.environment['USERPROFILE'];
      if (rawHome != null && rawHome.trim().isNotEmpty) {
        final home = rawHome.trim().replaceAll(RegExp(r'[/\\]+$'), '');
        if (home.isNotEmpty) {
          final isWinPath =
              home.contains(r'\') || RegExp(r'^[A-Za-z]:').hasMatch(home);
          final matches = isWinPath
              ? trimmed.toLowerCase().startsWith(home.toLowerCase())
              : trimmed.startsWith(home);
          if (matches &&
              (trimmed.length == home.length ||
                  trimmed[home.length] == '/' ||
                  trimmed[home.length] == r'\')) {
            return '~${trimmed.substring(home.length)}';
          }
        }
      }
    } catch (_) {}
    return trimmed;
  }

  /// 提取路径末级文件夹名（用于芯片和下拉菜单展示）
  static String folderDisplayName(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    final base = p.basename(trimmed);
    return base.isEmpty ? trimmed : base;
  }

  /// 规范化并去重目录路径列表
  static List<String> normalizeDirectories(Iterable<String> rawPaths) {
    final result = <String>[];
    final seen = <String>{};
    for (final raw in rawPaths) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) continue;
      final normalized = p.normalize(trimmed);
      if (seen.add(normalized)) {
        result.add(trimmed);
      }
    }
    return List.unmodifiable(result);
  }

  ChatWorkspace copyWith({
    String? name,
    List<String>? directoryPaths,
    String? directoryPath,
    bool clearDirectoryPath = false,
    String? instructions,
  }) {
    List<String> nextDirs;
    if (clearDirectoryPath) {
      nextDirs = const [];
    } else if (directoryPaths != null) {
      nextDirs = normalizeDirectories(directoryPaths);
    } else if (directoryPath != null) {
      final trimmed = directoryPath.trim();
      nextDirs = trimmed.isEmpty
          ? const []
          : normalizeDirectories([trimmed, ...this.directoryPaths.skip(1)]);
    } else {
      nextDirs = this.directoryPaths;
    }

    return ChatWorkspace(
      id: id,
      name: name ?? this.name,
      directoryPaths: nextDirs,
      instructions: instructions ?? this.instructions,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    if (directoryPaths.isNotEmpty) 'directoryPaths': directoryPaths,
    if (directoryPath != null) 'directoryPath': directoryPath,
    'instructions': instructions,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ChatWorkspace.fromJson(Map<String, dynamic> json) {
    final parsedDirs = <String>[];
    final rawList = json['directoryPaths'];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is String && item.trim().isNotEmpty) {
          parsedDirs.add(item.trim());
        }
      }
    }
    if (parsedDirs.isEmpty) {
      final legacyDir = (json['directoryPath'] as String?)?.trim();
      if (legacyDir != null && legacyDir.isNotEmpty) {
        parsedDirs.add(legacyDir);
      }
    }

    return ChatWorkspace(
      id: json['id'] as String? ?? _uuid.v4(),
      name: json['name'] as String? ?? '',
      directoryPaths: normalizeDirectories(parsedDirs),
      instructions: json['instructions'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

/// 定位指定目录对应的 `.git` 元数据目录（支持普通仓库与 worktree/submodule，兼容 macOS 沙盒逐级容错）
Future<Directory?> _resolveGitDir(String directoryPath) async {
  final canonical = p.canonicalize(directoryPath.trim());
  if (canonical.isEmpty) return null;

  var current = Directory(canonical);
  for (var depth = 0; depth < 8; depth++) {
    try {
      final dotGitPath = p.join(current.path, '.git');
      final dotGitDir = Directory(dotGitPath);
      if (await dotGitDir.exists()) {
        return dotGitDir;
      }
      final dotGitFile = File(dotGitPath);
      if (await dotGitFile.exists()) {
        final pointer = (await dotGitFile.readAsString()).trim();
        const prefix = 'gitdir:';
        if (pointer.startsWith(prefix)) {
          final target = pointer.substring(prefix.length).trim();
          final resolved = p.isAbsolute(target)
              ? target
              : p.normalize(p.join(current.path, target));
          final resolvedDir = Directory(resolved);
          if (await resolvedDir.exists()) return resolvedDir;
        }
      }
    } catch (_) {
      // 沙盒中若无权限访问上级目录，安全终止向上回溯
      if (depth > 0) break;
      return null;
    }

    final parent = current.parent;
    if (parent.path == current.path) break;
    current = parent;
  }
  return null;
}

/// 轻量读取本地目录所在 Git 仓库的当前分支名（直接解析 `.git/HEAD`，无需拉起子进程，兼容沙盒）
Future<String?> readGitBranchForDirectory(String? directoryPath) async {
  final trimmed = directoryPath?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  try {
    final gitDir = await _resolveGitDir(trimmed);
    if (gitDir == null) return null;
    final headFile = File(p.join(gitDir.path, 'HEAD'));
    if (!await headFile.exists()) return null;

    final head = (await headFile.readAsString()).trim();
    const refPrefix = 'ref: refs/heads/';
    if (head.startsWith(refPrefix)) {
      final branch = head.substring(refPrefix.length).trim();
      return branch.isEmpty ? null : branch;
    }
    if (head.length >= 7) {
      return head.substring(0, 7);
    }
  } catch (_) {}
  return null;
}

/// 轻量读取本地 Git 仓库的全部分支名（直接解析 `.git/refs/heads` 与 `.git/packed-refs`，兼容沙盒）
Future<List<String>> readLocalGitBranches(String? directoryPath) async {
  final trimmed = directoryPath?.trim();
  if (trimmed == null || trimmed.isEmpty) return const [];
  try {
    final gitDir = await _resolveGitDir(trimmed);
    if (gitDir == null) return const [];

    final branches = <String>{};
    final headsDir = Directory(p.join(gitDir.path, 'refs', 'heads'));
    if (await headsDir.exists()) {
      await for (final entity in headsDir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is File) {
          final rel = p.relative(entity.path, from: headsDir.path);
          final name = rel.replaceAll(r'\', '/').trim();
          if (name.isNotEmpty) branches.add(name);
        }
      }
    }

    final packedRefs = File(p.join(gitDir.path, 'packed-refs'));
    if (await packedRefs.exists()) {
      final lines = await packedRefs.readAsLines();
      for (final line in lines) {
        final t = line.trim();
        if (t.isEmpty || t.startsWith('#') || t.startsWith('^')) continue;
        final parts = t.split(RegExp(r'\s+'));
        if (parts.length >= 2 && parts[1].startsWith('refs/heads/')) {
          final name = parts[1].substring('refs/heads/'.length).trim();
          if (name.isNotEmpty) branches.add(name);
        }
      }
    }

    final sorted = branches.toList()..sort();
    return sorted;
  } catch (_) {
    return const [];
  }
}

/// 工作区列表状态管理（持久化于 SharedPreferences，关联 `conversations.folderName`）
class WorkspacesNotifier extends Notifier<List<ChatWorkspace>> {
  static const String prefKey = 'gomao_workspaces_v1';

  @override
  List<ChatWorkspace> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(prefKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        final workspaces = decoded
            .whereType<Map<String, dynamic>>()
            .map(ChatWorkspace.fromJson)
            .where((w) => w.name.trim().isNotEmpty)
            .toList();
        final allDirs = [for (final w in workspaces) ...w.directoryPaths];
        if (allDirs.isNotEmpty) {
          Future.microtask(
            () => ref
                .read(folderBookmarkServiceProvider)
                .ensureAccessAll(allDirs),
          );
        }
        return workspaces;
      }
    } catch (_) {}
    return const [];
  }

  /// 创建新工作区并返回实例
  Future<ChatWorkspace> create({
    required String name,
    List<String> directoryPaths = const [],
    String? directoryPath,
    String instructions = '',
  }) async {
    final mergedDirs = ChatWorkspace.normalizeDirectories([
      ...directoryPaths,
      if (directoryPath != null && directoryPath.trim().isNotEmpty)
        directoryPath.trim(),
    ]);
    final ws = ChatWorkspace(
      id: _uuid.v4(),
      name: name.trim(),
      directoryPaths: mergedDirs,
      instructions: instructions.trim(),
      createdAt: DateTime.now(),
    );
    final next = [...state, ws];
    state = next;
    await _persist(next);
    final bookmarks = ref.read(folderBookmarkServiceProvider);
    for (final dir in mergedDirs) {
      await bookmarks.saveBookmarkForPath(dir);
    }
    return ws;
  }

  /// 更新已有工作区名称、绑定文件夹列表或指令
  Future<void> update(ChatWorkspace updated) async {
    final next = [
      for (final item in state)
        if (item.id == updated.id) updated else item,
    ];
    state = next;
    await _persist(next);
    final bookmarks = ref.read(folderBookmarkServiceProvider);
    for (final dir in updated.directoryPaths) {
      await bookmarks.saveBookmarkForPath(dir);
    }
  }

  /// 为指定工作区追加一个关联本地文件夹（自动去重）
  Future<void> addDirectory(String workspaceId, String directoryPath) async {
    final trimmed = directoryPath.trim();
    if (trimmed.isEmpty) return;
    final target = state.where((w) => w.id == workspaceId).firstOrNull;
    if (target == null) return;
    final nextDirs = ChatWorkspace.normalizeDirectories([
      ...target.directoryPaths,
      trimmed,
    ]);
    await update(target.copyWith(directoryPaths: nextDirs));
  }

  /// 从指定工作区移除一个关联本地文件夹
  Future<void> removeDirectory(String workspaceId, String directoryPath) async {
    final target = state.where((w) => w.id == workspaceId).firstOrNull;
    if (target == null) return;
    final normalizedTarget = p.normalize(directoryPath.trim());
    final nextDirs = target.directoryPaths
        .where((d) => p.normalize(d) != normalizedTarget)
        .toList();
    await update(target.copyWith(directoryPaths: nextDirs));
  }

  /// 将指定已关联文件夹设为工作区默认主目录
  Future<void> setPrimaryDirectory(
    String workspaceId,
    String directoryPath,
  ) async {
    final target = state.where((w) => w.id == workspaceId).firstOrNull;
    if (target == null) return;
    final normalizedTarget = p.normalize(directoryPath.trim());
    final matched = target.directoryPaths
        .where((d) => p.normalize(d) == normalizedTarget)
        .firstOrNull;
    if (matched == null) return;
    final rest = target.directoryPaths
        .where((d) => p.normalize(d) != normalizedTarget)
        .toList();
    await update(target.copyWith(directoryPaths: [matched, ...rest]));
  }

  /// 删除工作区（保留其下历史对话，仅清空关联的 `folderName`）
  Future<void> remove(String id) async {
    final next = state.where((w) => w.id != id).toList();
    state = next;
    await _persist(next);
    await ref.read(appDatabaseProvider).conversationDao.clearFolderName(id);
    if (ref.read(activeWorkspaceIdProvider) == id) {
      ref.read(activeWorkspaceIdProvider.notifier).select(null);
    }
  }

  Future<void> _persist(List<ChatWorkspace> items) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(
      prefKey,
      jsonEncode(items.map((w) => w.toJson()).toList()),
    );
  }
}

final workspacesProvider =
    NotifierProvider<WorkspacesNotifier, List<ChatWorkspace>>(
      WorkspacesNotifier.new,
    );

/// 当前选中的工作区 ID（`null` 表示处于全局默认主页，持久化于 SharedPreferences）
class ActiveWorkspaceIdNotifier extends Notifier<String?> {
  static const String _prefKey = 'gomao_active_workspace_id_v1';

  @override
  String? build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final saved = prefs.getString(_prefKey);
    if (saved == null || saved.isEmpty) return null;
    final workspaces = ref.read(workspacesProvider);
    return workspaces.any((w) => w.id == saved) ? saved : null;
  }

  void select(String? workspaceId) {
    state = workspaceId;
    final prefs = ref.read(sharedPreferencesProvider);
    if (workspaceId == null || workspaceId.isEmpty) {
      prefs.remove(_prefKey);
    } else {
      prefs.setString(_prefKey, workspaceId);
    }
  }
}

final activeWorkspaceIdProvider =
    NotifierProvider<ActiveWorkspaceIdNotifier, String?>(
      ActiveWorkspaceIdNotifier.new,
    );
