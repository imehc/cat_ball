import 'package:cat_ball/core/database/app_database.dart';

/// 会话分支树持久化状态（存储于 `conversations.parametersJson['branch']`）
///
/// 通过极简的 `parentOf`（消息 ID -> 父消息 ID）与 `selectedChild`（父节点键 -> 当前选中的子分支消息 ID）
/// 实现完整的对话分支树，无需破坏现有 SQLite 表结构，天然兼容历史线性会话与备份同步。
class ConversationBranchState {
  const ConversationBranchState({
    this.parentOf = const {},
    this.selectedChild = const {},
  });

  /// 根节点在 `selectedChild` 中的固定键名
  static const String rootParentKey = '__root__';

  /// 消息 ID -> 父消息 ID（`null` 表示顶层根消息）
  final Map<String, String?> parentOf;

  /// 父节点键（`rootParentKey` 或父消息 ID）-> 当前激活的子消息 ID
  final Map<String, String> selectedChild;

  bool get isEmpty => parentOf.isEmpty && selectedChild.isEmpty;

  ConversationBranchState copyWith({
    Map<String, String?>? parentOf,
    Map<String, String>? selectedChild,
  }) {
    return ConversationBranchState(
      parentOf: parentOf ?? this.parentOf,
      selectedChild: selectedChild ?? this.selectedChild,
    );
  }

  /// 将现有消息列表的隐式线性父子关系固化到 `parentOf` 中（用于首次产生分支前）
  ConversationBranchState materializeLinearParents(
    List<MessageEntity> allMessages,
  ) {
    final existingIds = {for (final m in allMessages) m.id};
    final nextParentOf = <String, String?>{};
    for (var i = 0; i < allMessages.length; i++) {
      final msg = allMessages[i];
      if (parentOf.containsKey(msg.id)) {
        final p = parentOf[msg.id];
        nextParentOf[msg.id] = (p != null && existingIds.contains(p))
            ? p
            : null;
      } else {
        nextParentOf[msg.id] = i == 0 ? null : allMessages[i - 1].id;
      }
    }
    return copyWith(parentOf: nextParentOf);
  }

  /// 挂载一条新消息到指定父节点并自动切换为当前激活分支
  ConversationBranchState attachMessage({
    required String messageId,
    required String? parentId,
  }) {
    final key = parentId ?? rootParentKey;
    return ConversationBranchState(
      parentOf: {...parentOf, messageId: parentId},
      selectedChild: {...selectedChild, key: messageId},
    );
  }

  /// 在指定分叉点切换到目标兄弟分支
  ConversationBranchState selectBranch({
    required String parentKey,
    required String targetMessageId,
  }) {
    return copyWith(
      selectedChild: {...selectedChild, parentKey: targetMessageId},
    );
  }

  /// 删除消息后修复树中悬空引用（将被删节点的子消息挂回其原父节点）
  ConversationBranchState removeMessage(String messageId) {
    final removedParent = parentOf[messageId];
    final nextParentOf = <String, String?>{};
    for (final entry in parentOf.entries) {
      if (entry.key == messageId) continue;
      nextParentOf[entry.key] = entry.value == messageId
          ? removedParent
          : entry.value;
    }
    final nextSelected = <String, String>{};
    for (final entry in selectedChild.entries) {
      if (entry.key == messageId || entry.value == messageId) continue;
      nextSelected[entry.key] = entry.value;
    }
    return ConversationBranchState(
      parentOf: nextParentOf,
      selectedChild: nextSelected,
    );
  }

  Map<String, dynamic> toJson() => {
    if (parentOf.isNotEmpty) 'parentOf': parentOf,
    if (selectedChild.isNotEmpty) 'selectedChild': selectedChild,
  };

  factory ConversationBranchState.fromJson(dynamic raw) {
    if (raw is! Map<String, dynamic>) return const ConversationBranchState();
    final rawParentOf = raw['parentOf'];
    final rawSelected = raw['selectedChild'];
    return ConversationBranchState(
      parentOf: rawParentOf is Map
          ? {
              for (final e in rawParentOf.entries)
                e.key.toString(): e.value?.toString(),
            }
          : const {},
      selectedChild: rawSelected is Map
          ? {
              for (final e in rawSelected.entries)
                if (e.value != null) e.key.toString(): e.value.toString(),
            }
          : const {},
    );
  }
}

/// 当前激活分支路径上的单个消息节点（附带同级兄弟分支信息用于渲染 `< 2 / 2 >`）
class BranchMessageNode {
  const BranchMessageNode({
    required this.message,
    required this.parentKey,
    required this.siblingIndex,
    required this.siblings,
  });

  final MessageEntity message;

  /// 父节点键（根节点为 `ConversationBranchState.rootParentKey`）
  final String parentKey;

  /// 当前消息在同级兄弟中的 0-based 索引
  final int siblingIndex;

  /// 同级全部兄弟消息列表（按时间升序）
  final List<MessageEntity> siblings;

  int get siblingCount => siblings.length;
  bool get hasBranches => siblings.length > 1;
  bool get canGoPrevious => siblingIndex > 0;
  bool get canGoNext => siblingIndex < siblings.length - 1;

  String? get previousSiblingId =>
      canGoPrevious ? siblings[siblingIndex - 1].id : null;
  String? get nextSiblingId => canGoNext ? siblings[siblingIndex + 1].id : null;
}

/// 会话分支树解析工具
class ConversationBranchTree {
  ConversationBranchTree._();

  /// 计算指定消息在树中的父节点 ID（兼容无分支记录的历史线性消息）
  static String? resolveParentId({
    required List<MessageEntity> allMessages,
    required ConversationBranchState branchState,
    required String messageId,
  }) {
    final existingIds = {for (final m in allMessages) m.id};
    if (branchState.parentOf.containsKey(messageId)) {
      final p = branchState.parentOf[messageId];
      return (p != null && existingIds.contains(p)) ? p : null;
    }
    final idx = allMessages.indexWhere((m) => m.id == messageId);
    if (idx <= 0) return null;
    return allMessages[idx - 1].id;
  }

  /// 解析当前选中的主干路径（支持流式重新生成时临时截断到目标父节点）
  static List<BranchMessageNode> resolveActivePath({
    required List<MessageEntity> allMessages,
    required ConversationBranchState branchState,
    String? stopAfterMessageId,
  }) {
    if (allMessages.isEmpty) return const [];

    final existingIds = {for (final m in allMessages) m.id};
    final childrenByParent = <String, List<MessageEntity>>{};

    for (var i = 0; i < allMessages.length; i++) {
      final msg = allMessages[i];
      String? parentId;
      if (branchState.parentOf.containsKey(msg.id)) {
        final rawParent = branchState.parentOf[msg.id];
        parentId = (rawParent != null && existingIds.contains(rawParent))
            ? rawParent
            : null;
      } else {
        parentId = i == 0 ? null : allMessages[i - 1].id;
      }
      final key = parentId ?? ConversationBranchState.rootParentKey;
      childrenByParent.putIfAbsent(key, () => []).add(msg);
    }

    final result = <BranchMessageNode>[];
    final visited = <String>{};
    var currentParentKey = ConversationBranchState.rootParentKey;

    while (true) {
      final siblings = childrenByParent[currentParentKey];
      if (siblings == null || siblings.isEmpty) break;

      final preferredId = branchState.selectedChild[currentParentKey];
      var chosenIndex = preferredId == null
          ? siblings.length - 1
          : siblings.indexWhere((m) => m.id == preferredId);
      if (chosenIndex == -1) chosenIndex = siblings.length - 1;

      final chosen = siblings[chosenIndex];
      if (!visited.add(chosen.id)) break; // 防止异常环路

      result.add(
        BranchMessageNode(
          message: chosen,
          parentKey: currentParentKey,
          siblingIndex: chosenIndex,
          siblings: List.unmodifiable(siblings),
        ),
      );

      if (stopAfterMessageId != null && chosen.id == stopAfterMessageId) {
        break;
      }
      currentParentKey = chosen.id;
    }

    return result;
  }

  /// 获取到达指定 [targetMessageId] 的完整祖先链（含目标节点本身，用于精准组装推理上下文）
  static List<MessageEntity> resolvePathToMessage({
    required List<MessageEntity> allMessages,
    required ConversationBranchState branchState,
    required String targetMessageId,
  }) {
    if (allMessages.isEmpty) return const [];
    final byId = {for (final m in allMessages) m.id: m};
    if (!byId.containsKey(targetMessageId)) return const [];

    final chain = <MessageEntity>[];
    final visited = <String>{};
    String? cursor = targetMessageId;

    while (cursor != null && visited.add(cursor)) {
      final msg = byId[cursor];
      if (msg == null) break;
      chain.add(msg);
      cursor = resolveParentId(
        allMessages: allMessages,
        branchState: branchState,
        messageId: cursor,
      );
    }
    return chain.reversed.toList();
  }
}
