import 'dart:convert';

import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/database_providers.dart';

const _uuid = Uuid();

/// 工作区实体（类似 ChatGPT Projects）
///
/// 将相关对话聚合在同一工作区下，并可配置工作区级默认系统提示词（指令）。
class ChatWorkspace {
  const ChatWorkspace({
    required this.id,
    required this.name,
    this.instructions = '',
    required this.createdAt,
  });

  final String id;
  final String name;
  final String instructions;
  final DateTime createdAt;

  ChatWorkspace copyWith({String? name, String? instructions}) {
    return ChatWorkspace(
      id: id,
      name: name ?? this.name,
      instructions: instructions ?? this.instructions,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'instructions': instructions,
    'createdAt': createdAt.toIso8601String(),
  };

  factory ChatWorkspace.fromJson(Map<String, dynamic> json) {
    return ChatWorkspace(
      id: json['id'] as String? ?? _uuid.v4(),
      name: json['name'] as String? ?? '',
      instructions: json['instructions'] as String? ?? '',
      createdAt:
          DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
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
        return decoded
            .whereType<Map<String, dynamic>>()
            .map(ChatWorkspace.fromJson)
            .where((w) => w.name.trim().isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  /// 创建新工作区并返回实例
  Future<ChatWorkspace> create({
    required String name,
    String instructions = '',
  }) async {
    final ws = ChatWorkspace(
      id: _uuid.v4(),
      name: name.trim(),
      instructions: instructions.trim(),
      createdAt: DateTime.now(),
    );
    final next = [...state, ws];
    state = next;
    await _persist(next);
    return ws;
  }

  /// 更新已有工作区名称或指令
  Future<void> update(ChatWorkspace updated) async {
    final next = [
      for (final item in state)
        if (item.id == updated.id) updated else item,
    ];
    state = next;
    await _persist(next);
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

/// 当前选中的工作区 ID（`null` 表示处于全局默认主页）
class ActiveWorkspaceIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? workspaceId) {
    state = workspaceId;
  }
}

final activeWorkspaceIdProvider =
    NotifierProvider<ActiveWorkspaceIdNotifier, String?>(
      ActiveWorkspaceIdNotifier.new,
    );
