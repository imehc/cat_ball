import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../../app/theme/app_tokens.dart';
import '../extensions/context_extensions.dart';
import 'gomao_toast.dart';

/// 单行文件变更类型
enum DiffLineKind { context, added, removed }

/// 单行 Diff 数据模型（携带旧行号、新行号与文本内容）
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldLineNumber,
    this.newLineNumber,
  });

  final DiffLineKind kind;
  final String text;
  final int? oldLineNumber;
  final int? newLineNumber;
}

/// 单个折叠上下文区块（类似 GitHub / Cursor 的 `@@ -oldStart,oldCount +newStart,newCount @@`）
class DiffHunk {
  const DiffHunk({
    required this.oldStart,
    required this.oldCount,
    required this.newStart,
    required this.newCount,
    required this.lines,
  });

  final int oldStart;
  final int oldCount;
  final int newStart;
  final int newCount;
  final List<DiffLine> lines;

  String get header => '@@ -$oldStart,$oldCount +$newStart,$newCount @@';
}

/// 完整文件变更统计与 Hunks 数据
class FileDiffData {
  const FileDiffData({
    required this.addedCount,
    required this.removedCount,
    required this.hunks,
  });

  final int addedCount;
  final int removedCount;
  final List<DiffHunk> hunks;

  bool get hasChanges => addedCount > 0 || removedCount > 0;
}

/// 从 `workspace_write_file` 工具结果 JSON 中解析出的文件快照（用于预览 Diff 与一键回退/重新应用）
class WorkspaceFileChangeSnapshot {
  const WorkspaceFileChangeSnapshot({
    required this.displayPath,
    required this.absolutePath,
    required this.existedBefore,
    required this.beforeContent,
    required this.afterContent,
    required this.addedLines,
    required this.removedLines,
  });

  final String displayPath;
  final String absolutePath;
  final bool existedBefore;
  final String beforeContent;
  final String afterContent;
  final int addedLines;
  final int removedLines;

  /// 尝试从 `ToolResultBlock.content` JSON 中解析快照
  static WorkspaceFileChangeSnapshot? tryParse(String rawContent) {
    final trimmed = rawContent.trim();
    if (!trimmed.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map<String, dynamic>) return null;
      if (decoded['status'] != 'written') return null;
      if (!decoded.containsKey('before_content') ||
          !decoded.containsKey('after_content')) {
        return null;
      }
      final before = decoded['before_content'] as String? ?? '';
      final after = decoded['after_content'] as String? ?? '';
      final path = decoded['path'] as String? ?? '';
      final absPath = decoded['absolute_path'] as String? ?? '';
      final existedBefore = decoded['existed_before'] as bool? ?? true;
      final stats = LineDiffEngine.computeStats(before, after);
      return WorkspaceFileChangeSnapshot(
        displayPath: path,
        absolutePath: absPath,
        existedBefore: existedBefore,
        beforeContent: before,
        afterContent: after,
        addedLines: (decoded['added_lines'] as num?)?.toInt() ?? stats.added,
        removedLines:
            (decoded['removed_lines'] as num?)?.toInt() ?? stats.removed,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 轻量级行级 Unified Diff 计算引擎（支持前后公共行裁剪、LCS 精确比对与 3 行上下文区块折叠）
class LineDiffEngine {
  LineDiffEngine._();

  static List<String> _splitLines(String text) {
    if (text.isEmpty) return const [];
    final normalized = text.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    return lines;
  }

  /// 快速统计新增与删除行数
  static ({int added, int removed}) computeStats(String before, String after) {
    final diff = compute(before, after, contextLines: 0);
    return (added: diff.addedCount, removed: diff.removedCount);
  }

  /// 计算完整 Unified Diff Hunks
  static FileDiffData compute(
    String before,
    String after, {
    int contextLines = 3,
  }) {
    final oldLines = _splitLines(before);
    final newLines = _splitLines(after);

    if (oldLines.isEmpty && newLines.isEmpty) {
      return const FileDiffData(addedCount: 0, removedCount: 0, hunks: []);
    }

    // 1. 裁剪首尾完全相同的行，极大缩小 DP 规模
    var prefix = 0;
    final minLen = math.min(oldLines.length, newLines.length);
    while (prefix < minLen && oldLines[prefix] == newLines[prefix]) {
      prefix++;
    }

    var suffix = 0;
    while (suffix < (minLen - prefix) &&
        oldLines[oldLines.length - 1 - suffix] ==
            newLines[newLines.length - 1 - suffix]) {
      suffix++;
    }

    final oldMid = oldLines.sublist(prefix, oldLines.length - suffix);
    final newMid = newLines.sublist(prefix, newLines.length - suffix);

    final allDiffLines = <DiffLine>[];
    for (var i = 0; i < prefix; i++) {
      allDiffLines.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: oldLines[i],
          oldLineNumber: i + 1,
          newLineNumber: i + 1,
        ),
      );
    }

    // 2. 对中间变更区执行 LCS 行级比对（超大变更区安全降级为整块替换以保证毫秒级响应）
    if (oldMid.length * newMid.length <= 250000) {
      allDiffLines.addAll(_diffMidLcs(oldMid, newMid, prefix, prefix));
    } else {
      for (var i = 0; i < oldMid.length; i++) {
        allDiffLines.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: oldMid[i],
            oldLineNumber: prefix + i + 1,
          ),
        );
      }
      for (var j = 0; j < newMid.length; j++) {
        allDiffLines.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: newMid[j],
            newLineNumber: prefix + j + 1,
          ),
        );
      }
    }

    for (var i = 0; i < suffix; i++) {
      final oldIdx = oldLines.length - suffix + i;
      final newIdx = newLines.length - suffix + i;
      allDiffLines.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: oldLines[oldIdx],
          oldLineNumber: oldIdx + 1,
          newLineNumber: newIdx + 1,
        ),
      );
    }

    var addedCount = 0;
    var removedCount = 0;
    final changedIndices = <int>[];
    for (var i = 0; i < allDiffLines.length; i++) {
      final k = allDiffLines[i].kind;
      if (k == DiffLineKind.added) {
        addedCount++;
        changedIndices.add(i);
      } else if (k == DiffLineKind.removed) {
        removedCount++;
        changedIndices.add(i);
      }
    }

    if (changedIndices.isEmpty) {
      return const FileDiffData(addedCount: 0, removedCount: 0, hunks: []);
    }

    // 3. 将相邻变更合并为带前后 contextLines 行上下文的 Hunks
    final hunks = <DiffHunk>[];
    var rangeStart = math.max(0, changedIndices.first - contextLines);
    var rangeEnd = math.min(
      allDiffLines.length - 1,
      changedIndices.first + contextLines,
    );

    void flushHunk(int start, int end) {
      final slice = allDiffLines.sublist(start, end + 1);
      var oldStart = 0;
      var newStart = 0;
      var oldCount = 0;
      var newCount = 0;
      for (final line in slice) {
        if (line.oldLineNumber != null) {
          if (oldStart == 0) oldStart = line.oldLineNumber!;
          oldCount++;
        }
        if (line.newLineNumber != null) {
          if (newStart == 0) newStart = line.newLineNumber!;
          newCount++;
        }
      }
      hunks.add(
        DiffHunk(
          oldStart: oldStart,
          oldCount: oldCount,
          newStart: newStart,
          newCount: newCount,
          lines: slice,
        ),
      );
    }

    for (var idx = 1; idx < changedIndices.length; idx++) {
      final c = changedIndices[idx];
      final nextStart = math.max(0, c - contextLines);
      final nextEnd = math.min(allDiffLines.length - 1, c + contextLines);
      if (nextStart <= rangeEnd + 1) {
        rangeEnd = math.max(rangeEnd, nextEnd);
      } else {
        flushHunk(rangeStart, rangeEnd);
        rangeStart = nextStart;
        rangeEnd = nextEnd;
      }
    }
    flushHunk(rangeStart, rangeEnd);

    return FileDiffData(
      addedCount: addedCount,
      removedCount: removedCount,
      hunks: hunks,
    );
  }

  static List<DiffLine> _diffMidLcs(
    List<String> a,
    List<String> b,
    int oldOffset,
    int newOffset,
  ) {
    final m = a.length;
    final n = b.length;
    final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));

    for (var i = m - 1; i >= 0; i--) {
      for (var j = n - 1; j >= 0; j--) {
        if (a[i] == b[j]) {
          dp[i][j] = dp[i + 1][j + 1] + 1;
        } else {
          dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1]);
        }
      }
    }

    final out = <DiffLine>[];
    var i = 0;
    var j = 0;
    while (i < m && j < n) {
      if (a[i] == b[j]) {
        out.add(
          DiffLine(
            kind: DiffLineKind.context,
            text: a[i],
            oldLineNumber: oldOffset + i + 1,
            newLineNumber: newOffset + j + 1,
          ),
        );
        i++;
        j++;
      } else if (dp[i + 1][j] >= dp[i][j + 1]) {
        out.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: a[i],
            oldLineNumber: oldOffset + i + 1,
          ),
        );
        i++;
      } else {
        out.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: b[j],
            newLineNumber: newOffset + j + 1,
          ),
        );
        j++;
      }
    }
    while (i < m) {
      out.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: a[i],
          oldLineNumber: oldOffset + i + 1,
        ),
      );
      i++;
    }
    while (j < n) {
      out.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: b[j],
          newLineNumber: newOffset + j + 1,
        ),
      );
      j++;
    }
    return out;
  }
}

/// 紧凑的 `+N -M` 文件改动统计徽标（GitHub / Cursor 风格）
class DiffStatsBadge extends StatelessWidget {
  const DiffStatsBadge({
    super.key,
    required this.added,
    required this.removed,
  });

  final int added;
  final int removed;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final addColor = isDark ? const Color(0xFF4ADE80) : const Color(0xFF15803D);
    final delColor = isDark ? const Color(0xFFF87171) : const Color(0xFFDC2626);

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (added > 0)
          Text(
            '+$added',
            style: TextStyle(
              color: addColor,
              fontSize: 11.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        if (added > 0 && removed > 0) const SizedBox(width: 4),
        if (removed > 0)
          Text(
            '-$removed',
            style: TextStyle(
              color: delColor,
              fontSize: 11.5,
              fontFamily: 'monospace',
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
      ],
    );
  }
}

/// 主流 Unified Diff 文件变更预览卡片（支持红删绿增行高亮、双行号栏、上下文 Hunk 折叠与一键回退/重新应用）
class FileDiffPreviewCard extends HookWidget {
  const FileDiffPreviewCard({
    super.key,
    required this.filePath,
    required this.beforeContent,
    required this.afterContent,
    this.absolutePath,
    this.existedBefore = true,
    this.allowRevert = false,
    this.maxHeight = 280,
  });

  final String filePath;
  final String beforeContent;
  final String afterContent;
  final String? absolutePath;
  final bool existedBefore;
  final bool allowRevert;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final isDark = context.isDark;
    final isZh = Localizations.localeOf(context).languageCode.startsWith('zh');
    final isReverted = useState(false);
    final isApplyingRevert = useState(false);

    final diffData = useMemoized(
      () => LineDiffEngine.compute(beforeContent, afterContent),
      [beforeContent, afterContent],
    );

    final addBg = isDark
        ? const Color(0xFF16A34A).withValues(alpha: 0.18)
        : const Color(0xFFDCFCE7);
    final addGutterBg = isDark
        ? const Color(0xFF16A34A).withValues(alpha: 0.28)
        : const Color(0xFFBBF7D0);
    final addFg = isDark ? const Color(0xFF86EFAC) : const Color(0xFF166534);

    final delBg = isDark
        ? const Color(0xFFDC2626).withValues(alpha: 0.18)
        : const Color(0xFFFEE2E2);
    final delGutterBg = isDark
        ? const Color(0xFFDC2626).withValues(alpha: 0.28)
        : const Color(0xFFFECACA);
    final delFg = isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B);

    Future<void> handleToggleRevert() async {
      final targetAbs = absolutePath?.trim();
      if (targetAbs == null || targetAbs.isEmpty || isApplyingRevert.value) {
        return;
      }
      isApplyingRevert.value = true;
      try {
        final file = File(targetAbs);
        if (!isReverted.value) {
          // 回退到写入前的快照状态（若为新建文件则删除该文件）
          if (existedBefore) {
            await file.parent.create(recursive: true);
            await file.writeAsString(beforeContent);
          } else if (await file.exists()) {
            await file.delete();
          }
          isReverted.value = true;
          if (context.mounted) {
            GomaoToast.show(
              context,
              isZh ? '已回退更改：$filePath' : 'Reverted: $filePath',
              icon: CupertinoIcons.arrow_uturn_left,
            );
          }
        } else {
          // 重新应用本次 AI 改动
          await file.parent.create(recursive: true);
          await file.writeAsString(afterContent);
          isReverted.value = false;
          if (context.mounted) {
            GomaoToast.show(
              context,
              isZh ? '已重新应用更改：$filePath' : 'Re-applied: $filePath',
              icon: CupertinoIcons.checkmark_alt,
            );
          }
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(
            context,
            '${isZh ? '文件操作失败' : 'File operation failed'}: $err',
            isError: true,
          );
        }
      } finally {
        isApplyingRevert.value = false;
      }
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
        border: Border.all(color: tokens.borderSubtle, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶栏：文件名、新建/修改标签、+N -M 统计与一键回退/重新应用按钮
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6.5),
            decoration: BoxDecoration(
              color: tokens.surfaceSecondary.withValues(alpha: 0.7),
              border: Border(
                bottom: BorderSide(color: tokens.borderSubtle, width: 0.6),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  existedBefore
                      ? CupertinoIcons.doc_text
                      : CupertinoIcons.doc_append,
                  size: 13.5,
                  color: tokens.accent,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    filePath,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 12,
                      fontFamily: 'monospace',
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!existedBefore) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1.5,
                    ),
                    decoration: BoxDecoration(
                      color: addBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      isZh ? '新建' : 'NEW',
                      style: TextStyle(
                        color: addFg,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                ],
                DiffStatsBadge(
                  added: diffData.addedCount,
                  removed: diffData.removedCount,
                ),
                if (allowRevert &&
                    absolutePath != null &&
                    absolutePath!.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: handleToggleRevert,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7.5,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: isReverted.value
                              ? tokens.accentSoft
                              : tokens.surface,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: isReverted.value
                                ? tokens.accent.withValues(alpha: 0.35)
                                : tokens.borderSubtle,
                            width: 0.7,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              isReverted.value
                                  ? CupertinoIcons.arrow_uturn_right
                                  : CupertinoIcons.arrow_uturn_left,
                              size: 11,
                              color: isReverted.value
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              isReverted.value
                                  ? (isZh ? '重新应用' : 'Re-apply')
                                  : (isZh ? '回退更改' : 'Revert'),
                              style: TextStyle(
                                color: isReverted.value
                                    ? tokens.accent
                                    : tokens.textSecondary,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),

          // Unified Diff 主体区
          if (!diffData.hasChanges)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(
                isZh ? '文件内容无实质变化' : 'No content changes',
                style: TextStyle(color: tokens.textTertiary, fontSize: 12),
              ),
            )
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: IntrinsicWidth(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var h = 0; h < diffData.hunks.length; h++) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 3,
                            ),
                            color: tokens.surfaceSecondary.withValues(
                              alpha: 0.55,
                            ),
                            child: Text(
                              diffData.hunks[h].header,
                              style: TextStyle(
                                color: tokens.textTertiary,
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          for (final line in diffData.hunks[h].lines)
                            _buildDiffLineRow(
                              line: line,
                              tokens: tokens,
                              addBg: addBg,
                              addGutterBg: addGutterBg,
                              addFg: addFg,
                              delBg: delBg,
                              delGutterBg: delGutterBg,
                              delFg: delFg,
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildDiffLineRow({
    required DiffLine line,
    required AppTokens tokens,
    required Color addBg,
    required Color addGutterBg,
    required Color addFg,
    required Color delBg,
    required Color delGutterBg,
    required Color delFg,
  }) {
    final Color rowBg;
    final Color gutterBg;
    final Color textColor;
    final String marker;

    switch (line.kind) {
      case DiffLineKind.added:
        rowBg = addBg;
        gutterBg = addGutterBg;
        textColor = addFg;
        marker = '+';
      case DiffLineKind.removed:
        rowBg = delBg;
        gutterBg = delGutterBg;
        textColor = delFg;
        marker = '-';
      case DiffLineKind.context:
        rowBg = CupertinoColors.transparent;
        gutterBg = CupertinoColors.transparent;
        textColor = tokens.textSecondary;
        marker = ' ';
    }

    final oldNo = line.oldLineNumber?.toString() ?? '';
    final newNo = line.newLineNumber?.toString() ?? '';

    return Container(
      color: rowBg,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 68,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
            color: gutterBg,
            child: Row(
              children: [
                SizedBox(
                  width: 26,
                  child: Text(
                    oldNo,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                SizedBox(
                  width: 26,
                  child: Text(
                    newNo,
                    textAlign: TextAlign.right,
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 10.5,
                      fontFamily: 'monospace',
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 6, right: 4, top: 1.5),
            child: Text(
              marker,
              style: TextStyle(
                color: textColor,
                fontSize: 11.5,
                fontFamily: 'monospace',
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14, top: 1.5, bottom: 1.5),
            child: Text(
              line.text.isEmpty ? ' ' : line.text,
              style: TextStyle(
                color: textColor,
                fontSize: 11.5,
                fontFamily: 'monospace',
                height: 1.38,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
