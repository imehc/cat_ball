import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:path/path.dart' as p;

/// 单行文件变更类型
enum DiffLineKind { context, added, removed }

/// 行内变更区段（用于对成对修改的 `-` / `+` 行做字符级高亮，直观标出究竟改了哪几个字）
class DiffInlineSegment {
  const DiffInlineSegment({required this.text, required this.emphasized});

  final String text;
  final bool emphasized;
}

/// 单行 Diff 数据模型（携带旧行号、新行号、文本内容与可选行内变更区段）
class DiffLine {
  const DiffLine({
    required this.kind,
    required this.text,
    this.oldLineNumber,
    this.newLineNumber,
    this.inlineSegments = const [],
  });

  final DiffLineKind kind;
  final String text;
  final int? oldLineNumber;
  final int? newLineNumber;

  /// 成对修改行（removed ↔ added）的精确行内差异片段；为空时表示整行按常规展示
  final List<DiffInlineSegment> inlineSegments;

  DiffLine copyWith({List<DiffInlineSegment>? inlineSegments}) {
    return DiffLine(
      kind: kind,
      text: text,
      oldLineNumber: oldLineNumber,
      newLineNumber: newLineNumber,
      inlineSegments: inlineSegments ?? this.inlineSegments,
    );
  }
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
        addedLines: stats.added,
        removedLines: stats.removed,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 工业级行级 Unified Diff 引擎（Patience 唯一行锚点递归 + 线性空间 Myers 精确差分 + 3 行上下文 Hunk 折叠 + 词元级内联高亮）
///
/// 相比传统 O(M×N) 矩阵 LCS：
/// - 空间复杂度仅 O(M + N)，数千行大文件改动也能毫秒级精确对齐，绝不会退化为“旧文件全删 + 新文件全增”；
/// - 优先以文件内唯一出现的公共行（如章节标题、函数签名）为锚点对齐，避免空行或括号错位匹配，产出与 `git diff` / Claude Code 一致的清晰 Hunks。
class LineDiffEngine {
  LineDiffEngine._();

  /// 算法修订版本号（用于在热重载或升级算法后自动失效页面内缓存的旧 Diff 结果）
  static const int algorithmVersion = 3;

  static List<String> _splitLines(String text) {
    if (text.isEmpty) return const [];
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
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

    final allDiffLines = <DiffLine>[];
    _diffRange(
      oldLines,
      0,
      oldLines.length,
      newLines,
      0,
      newLines.length,
      allDiffLines,
    );
    _normalizeChangeRuns(allDiffLines);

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

    // 将相邻变更合并为带前后 contextLines 行上下文的 Hunks
    final hunks = <DiffHunk>[];
    var rangeStart = math.max(0, changedIndices.first - contextLines);
    var rangeEnd = math.min(
      allDiffLines.length - 1,
      changedIndices.first + contextLines,
    );

    void flushHunk(int start, int end) {
      final slice = _annotateInlineDiffs(allDiffLines.sublist(start, end + 1));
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

  /// 对区间 `a[aStart..aEnd)` 与 `b[bStart..bEnd)` 执行 Patience 锚点切分 + 线性空间 Myers 差分
  static void _diffRange(
    List<String> a,
    int aStart,
    int aEnd,
    List<String> b,
    int bStart,
    int bEnd,
    List<DiffLine> out,
  ) {
    // 1. 裁剪首部公共前缀
    while (aStart < aEnd && bStart < bEnd && a[aStart] == b[bStart]) {
      out.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: a[aStart],
          oldLineNumber: aStart + 1,
          newLineNumber: bStart + 1,
        ),
      );
      aStart++;
      bStart++;
    }

    // 2. 裁剪尾部公共后缀
    var suffixCount = 0;
    while (aStart < aEnd && bStart < bEnd && a[aEnd - 1] == b[bEnd - 1]) {
      aEnd--;
      bEnd--;
      suffixCount++;
    }

    // 3. 边界情况：一侧已清空
    if (aStart == aEnd) {
      for (var j = bStart; j < bEnd; j++) {
        out.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: b[j],
            newLineNumber: j + 1,
          ),
        );
      }
    } else if (bStart == bEnd) {
      for (var i = aStart; i < aEnd; i++) {
        out.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: a[i],
            oldLineNumber: i + 1,
          ),
        );
      }
    } else {
      // 4. Patience 唯一公共行锚点（O((N+M) + U log U)）
      final anchors = _findPatienceAnchors(a, aStart, aEnd, b, bStart, bEnd);
      if (anchors.isNotEmpty) {
        var curA = aStart;
        var curB = bStart;
        for (final anchor in anchors) {
          _diffRange(a, curA, anchor.aIdx, b, curB, anchor.bIdx, out);
          out.add(
            DiffLine(
              kind: DiffLineKind.context,
              text: a[anchor.aIdx],
              oldLineNumber: anchor.aIdx + 1,
              newLineNumber: anchor.bIdx + 1,
            ),
          );
          curA = anchor.aIdx + 1;
          curB = anchor.bIdx + 1;
        }
        _diffRange(a, curA, aEnd, b, curB, bEnd, out);
      } else {
        // 5. 无唯一公共行时，执行线性空间 Myers 精确最短编辑脚本（O((N+M)*D) 时间、O(N+M) 空间）
        _myersDiffRange(a, aStart, aEnd, b, bStart, bEnd, out);
      }
    }

    // 6. 回填尾部公共后缀
    for (var i = 0; i < suffixCount; i++) {
      out.add(
        DiffLine(
          kind: DiffLineKind.context,
          text: a[aEnd + i],
          oldLineNumber: aEnd + i + 1,
          newLineNumber: bEnd + i + 1,
        ),
      );
    }
  }

  /// 找出两边区间内各自仅出现一次的公共行，并按 `bIdx` 求最长递增子序列（LIS）作为稳定锚点
  static List<({int aIdx, int bIdx})> _findPatienceAnchors(
    List<String> a,
    int aStart,
    int aEnd,
    List<String> b,
    int bStart,
    int bEnd,
  ) {
    final aUnique = <String, int>{};
    for (var i = aStart; i < aEnd; i++) {
      final line = a[i];
      aUnique[line] = aUnique.containsKey(line) ? -1 : i;
    }

    final bUnique = <String, int>{};
    for (var j = bStart; j < bEnd; j++) {
      final line = b[j];
      if ((aUnique[line] ?? -1) < 0) continue;
      bUnique[line] = bUnique.containsKey(line) ? -1 : j;
    }

    final candidates = <({int aIdx, int bIdx})>[];
    for (var i = aStart; i < aEnd; i++) {
      final line = a[i];
      if (aUnique[line] != i) continue;
      final bIdx = bUnique[line];
      if (bIdx != null && bIdx >= 0) {
        candidates.add((aIdx: i, bIdx: bIdx));
      }
    }
    if (candidates.isEmpty) return const [];

    // Patience Sorting 求 LIS（O(U log U)）
    final tails = <int>[];
    final prev = List<int>.filled(candidates.length, -1);
    for (var i = 0; i < candidates.length; i++) {
      final targetB = candidates[i].bIdx;
      var lo = 0;
      var hi = tails.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (candidates[tails[mid]].bIdx < targetB) {
          lo = mid + 1;
        } else {
          hi = mid;
        }
      }
      if (lo > 0) prev[i] = tails[lo - 1];
      if (lo == tails.length) {
        tails.add(i);
      } else {
        tails[lo] = i;
      }
    }

    final anchors = <({int aIdx, int bIdx})>[];
    var cur = tails.last;
    while (cur != -1) {
      anchors.add(candidates[cur]);
      cur = prev[cur];
    }
    return anchors.reversed.toList();
  }

  /// 线性空间 Myers 分治差分（Myers 1986 Section 4b）
  static void _myersDiffRange(
    List<String> a,
    int aStart,
    int aEnd,
    List<String> b,
    int bStart,
    int bEnd,
    List<DiffLine> out,
  ) {
    final n = aEnd - aStart;
    final m = bEnd - bStart;
    final delta = n - m;
    final maxD = (n + m + 1) ~/ 2;
    const maxSearchDepth = 5000;
    final limitD = math.min(maxD, maxSearchDepth);

    final offset = limitD + 1;
    final vecLen = 2 * limitD + 3;
    final vf = Int32List(vecLen)..fillRange(0, vecLen, -1);
    final vb = Int32List(vecLen)..fillRange(0, vecLen, -1);
    vf[offset] = 0;
    vb[offset] = 0;

    for (var d = 1; d <= limitD; d++) {
      // 正向扩展 d 步
      for (var k = -d; k <= d; k += 2) {
        final prevDown = k != d ? vf[offset + k + 1] : -1;
        final prevRight = k != -d ? vf[offset + k - 1] : -1;
        final canDown = prevDown >= 0 && (prevDown - k) <= m;
        final canRight = prevRight >= 0 && (prevRight + 1) <= n;
        if (!canDown && !canRight) {
          vf[offset + k] = -1;
          continue;
        }
        final moveRight = canRight && canDown
            ? (prevRight + 1) >= prevDown
            : canRight;
        final int px;
        final int py;
        final int x0;
        final int y0;
        if (moveRight) {
          px = prevRight;
          py = px - (k - 1);
          x0 = px + 1;
          y0 = py;
        } else {
          px = prevDown;
          py = px - (k + 1);
          x0 = px;
          y0 = py + 1;
        }
        var x = x0;
        var y = y0;
        while (x < n && y < m && a[aStart + x] == b[bStart + y]) {
          x++;
          y++;
        }
        vf[offset + k] = x;

        if (delta.isOdd) {
          final c = delta - k;
          if (c >= -(d - 1) &&
              c <= (d - 1) &&
              vb[offset + c] >= 0 &&
              x + vb[offset + c] >= n) {
            // 命中正向中间蛇形路径：(px,py) -> (x0,y0) [单步编辑] -> (x,y) [公共对角线]
            _diffRange(a, aStart, aStart + px, b, bStart, bStart + py, out);
            if (x0 > px) {
              out.add(
                DiffLine(
                  kind: DiffLineKind.removed,
                  text: a[aStart + px],
                  oldLineNumber: aStart + px + 1,
                ),
              );
            } else {
              out.add(
                DiffLine(
                  kind: DiffLineKind.added,
                  text: b[bStart + py],
                  newLineNumber: bStart + py + 1,
                ),
              );
            }
            for (var s = 0; s < x - x0; s++) {
              out.add(
                DiffLine(
                  kind: DiffLineKind.context,
                  text: a[aStart + x0 + s],
                  oldLineNumber: aStart + x0 + s + 1,
                  newLineNumber: bStart + y0 + s + 1,
                ),
              );
            }
            _diffRange(a, aStart + x, aEnd, b, bStart + y, bEnd, out);
            return;
          }
        }
      }

      // 反向扩展 d 步
      for (var c = -d; c <= d; c += 2) {
        final prevDown = c != d ? vb[offset + c + 1] : -1;
        final prevRight = c != -d ? vb[offset + c - 1] : -1;
        final canDown = prevDown >= 0 && (prevDown - c) <= m;
        final canRight = prevRight >= 0 && (prevRight + 1) <= n;
        if (!canDown && !canRight) {
          vb[offset + c] = -1;
          continue;
        }
        final moveDown = canDown && canRight
            ? prevDown >= (prevRight + 1)
            : canDown;
        final int pu;
        final int pv;
        final int u0;
        final int v0;
        if (moveDown) {
          pu = prevDown;
          pv = pu - (c + 1);
          u0 = pu;
          v0 = pv + 1;
        } else {
          pu = prevRight;
          pv = pu - (c - 1);
          u0 = pu + 1;
          v0 = pv;
        }
        var u = u0;
        var v = v0;
        while (u < n && v < m && a[aEnd - 1 - u] == b[bEnd - 1 - v]) {
          u++;
          v++;
        }
        vb[offset + c] = u;

        if (delta.isEven) {
          final k = delta - c;
          if (k >= -d &&
              k <= d &&
              vf[offset + k] >= 0 &&
              vf[offset + k] + u >= n) {
            // 命中反向中间蛇形路径，转换回正向坐标：
            // (xStart,yStart) -> (xMid,yMid) [公共对角线] -> (xEnd,yEnd) [单步编辑]
            final xStart = n - u;
            final yStart = m - v;
            final xMid = n - u0;
            final yMid = m - v0;
            final xEnd = n - pu;
            final yEnd = m - pv;
            _diffRange(
              a,
              aStart,
              aStart + xStart,
              b,
              bStart,
              bStart + yStart,
              out,
            );
            for (var s = 0; s < xMid - xStart; s++) {
              out.add(
                DiffLine(
                  kind: DiffLineKind.context,
                  text: a[aStart + xStart + s],
                  oldLineNumber: aStart + xStart + s + 1,
                  newLineNumber: bStart + yStart + s + 1,
                ),
              );
            }
            if (xEnd > xMid) {
              out.add(
                DiffLine(
                  kind: DiffLineKind.removed,
                  text: a[aStart + xMid],
                  oldLineNumber: aStart + xMid + 1,
                ),
              );
            } else {
              out.add(
                DiffLine(
                  kind: DiffLineKind.added,
                  text: b[bStart + yMid],
                  newLineNumber: bStart + yMid + 1,
                ),
              );
            }
            _diffRange(a, aStart + xEnd, aEnd, b, bStart + yEnd, bEnd, out);
            return;
          }
        }
      }
    }

    // 极端超大完全重写（> 10000 行且无任何唯一公共行）兜底
    for (var i = aStart; i < aEnd; i++) {
      out.add(
        DiffLine(
          kind: DiffLineKind.removed,
          text: a[i],
          oldLineNumber: i + 1,
        ),
      );
    }
    for (var j = bStart; j < bEnd; j++) {
      out.add(
        DiffLine(
          kind: DiffLineKind.added,
          text: b[j],
          newLineNumber: j + 1,
        ),
      );
    }
  }

  /// 规范化每个连续非上下文变更块：始终保持「删除行 `-` 在前、新增行 `+` 在后」，
  /// 符合 `git diff` / GitHub / Claude Code 习惯，并确保行内词元对比准确触发。
  static void _normalizeChangeRuns(List<DiffLine> lines) {
    var i = 0;
    while (i < lines.length) {
      if (lines[i].kind == DiffLineKind.context) {
        i++;
        continue;
      }
      final start = i;
      final removed = <DiffLine>[];
      final added = <DiffLine>[];
      while (i < lines.length && lines[i].kind != DiffLineKind.context) {
        if (lines[i].kind == DiffLineKind.removed) {
          removed.add(lines[i]);
        } else {
          added.add(lines[i]);
        }
        i++;
      }
      var writeIdx = start;
      for (final r in removed) {
        lines[writeIdx++] = r;
      }
      for (final a in added) {
        lines[writeIdx++] = a;
      }
    }
  }

  /// 为相邻成对的「删除块 + 新增块」计算行内精确变更高亮（使用单调最优相似度配对，避免不相关行乱配高亮）
  static List<DiffLine> _annotateInlineDiffs(List<DiffLine> lines) {
    final result = List<DiffLine>.from(lines);
    var idx = 0;
    while (idx < result.length) {
      if (result[idx].kind != DiffLineKind.removed) {
        idx++;
        continue;
      }
      final remStart = idx;
      while (idx < result.length && result[idx].kind == DiffLineKind.removed) {
        idx++;
      }
      final addStart = idx;
      while (idx < result.length && result[idx].kind == DiffLineKind.added) {
        idx++;
      }
      final remCount = addStart - remStart;
      final addCount = idx - addStart;
      if (remCount == 0 || addCount == 0) continue;

      if (remCount == 1 && addCount == 1) {
        final pair = computeInlinePair(
          result[remStart].text,
          result[addStart].text,
        );
        if (pair != null) {
          result[remStart] = result[remStart].copyWith(
            inlineSegments: pair.removed,
          );
          result[addStart] = result[addStart].copyWith(
            inlineSegments: pair.added,
          );
        }
        continue;
      }

      // 对中小规模替换块做单调相似度 DP 匹配，仅配对真正相似的改写行
      if (remCount <= 24 && addCount <= 24) {
        final pairs = List.generate(
          remCount,
          (_) =>
              List<
                ({
                  List<DiffInlineSegment> removed,
                  List<DiffInlineSegment> added,
                  double score,
                })?
              >.filled(addCount, null),
        );
        for (var i = 0; i < remCount; i++) {
          for (var j = 0; j < addCount; j++) {
            final res = _computeInlinePairWithScore(
              result[remStart + i].text,
              result[addStart + j].text,
            );
            if (res != null && res.score >= 0.40) {
              pairs[i][j] = res;
            }
          }
        }
        final dp = List.generate(
          remCount + 1,
          (_) => List<double>.filled(addCount + 1, 0),
        );
        for (var i = remCount - 1; i >= 0; i--) {
          for (var j = addCount - 1; j >= 0; j--) {
            var best = math.max(dp[i + 1][j], dp[i][j + 1]);
            final p = pairs[i][j];
            if (p != null) {
              final cand = p.score + dp[i + 1][j + 1];
              if (cand > best) best = cand;
            }
            dp[i][j] = best;
          }
        }
        var i = 0;
        var j = 0;
        while (i < remCount && j < addCount) {
          final p = pairs[i][j];
          if (p != null &&
              (dp[i][j] - (p.score + dp[i + 1][j + 1])).abs() < 1e-6) {
            result[remStart + i] = result[remStart + i].copyWith(
              inlineSegments: p.removed,
            );
            result[addStart + j] = result[addStart + j].copyWith(
              inlineSegments: p.added,
            );
            i++;
            j++;
          } else if (dp[i + 1][j] >= dp[i][j + 1]) {
            i++;
          } else {
            j++;
          }
        }
      }
    }
    return result;
  }

  /// 基于前后公共前后缀与词元级 LCS 计算两行之间的精确内联差异片段
  static ({List<DiffInlineSegment> removed, List<DiffInlineSegment> added})?
  computeInlinePair(String oldText, String newText) {
    final res = _computeInlinePairWithScore(oldText, newText);
    if (res == null) return null;
    return (removed: res.removed, added: res.added);
  }

  static ({
    List<DiffInlineSegment> removed,
    List<DiffInlineSegment> added,
    double score,
  })?
  _computeInlinePairWithScore(String oldText, String newText) {
    if (oldText.isEmpty || newText.isEmpty || oldText == newText) return null;
    final oldTokens = _tokenizeInline(oldText);
    final newTokens = _tokenizeInline(newText);

    var prefix = 0;
    final minLen = math.min(oldTokens.length, newTokens.length);
    while (prefix < minLen && oldTokens[prefix] == newTokens[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < (minLen - prefix) &&
        oldTokens[oldTokens.length - 1 - suffix] ==
            newTokens[newTokens.length - 1 - suffix]) {
      suffix++;
    }

    final oldMid = oldTokens.sublist(prefix, oldTokens.length - suffix);
    final newMid = newTokens.sublist(prefix, newTokens.length - suffix);

    final remSegs = <DiffInlineSegment>[];
    final addSegs = <DiffInlineSegment>[];
    void push(List<DiffInlineSegment> list, String text, bool emphasized) {
      if (text.isEmpty) return;
      if (list.isNotEmpty && list.last.emphasized == emphasized) {
        list[list.length - 1] = DiffInlineSegment(
          text: list.last.text + text,
          emphasized: emphasized,
        );
      } else {
        list.add(DiffInlineSegment(text: text, emphasized: emphasized));
      }
    }

    if (prefix > 0) {
      final p = oldTokens.sublist(0, prefix).join();
      push(remSegs, p, false);
      push(addSegs, p, false);
    }

    var commonChars = prefix > 0
        ? oldTokens.sublist(0, prefix).fold<int>(0, (s, t) => s + t.length)
        : 0;

    if (oldMid.length * newMid.length <= 4000) {
      final m = oldMid.length;
      final n = newMid.length;
      final dp = List.generate(m + 1, (_) => List<int>.filled(n + 1, 0));
      for (var i = m - 1; i >= 0; i--) {
        for (var j = n - 1; j >= 0; j--) {
          if (oldMid[i] == newMid[j]) {
            dp[i][j] = dp[i + 1][j + 1] + 1;
          } else {
            dp[i][j] = math.max(dp[i + 1][j], dp[i][j + 1]);
          }
        }
      }
      var i = 0;
      var j = 0;
      while (i < m && j < n) {
        if (oldMid[i] == newMid[j]) {
          push(remSegs, oldMid[i], false);
          push(addSegs, newMid[j], false);
          commonChars += oldMid[i].length;
          i++;
          j++;
        } else if (dp[i + 1][j] >= dp[i][j + 1]) {
          push(remSegs, oldMid[i], true);
          i++;
        } else {
          push(addSegs, newMid[j], true);
          j++;
        }
      }
      while (i < m) {
        push(remSegs, oldMid[i], true);
        i++;
      }
      while (j < n) {
        push(addSegs, newMid[j], true);
        j++;
      }
    } else {
      push(remSegs, oldMid.join(), true);
      push(addSegs, newMid.join(), true);
    }

    if (suffix > 0) {
      final s = oldTokens.sublist(oldTokens.length - suffix).join();
      push(remSegs, s, false);
      push(addSegs, s, false);
      commonChars += s.length;
    }

    // 仅当两行有足够高的有效重合度时才启用内联局部高亮，避免不相关行因偶合词语产生零碎红绿块
    final maxChars = math.max(oldText.trim().length, newText.trim().length);
    final leadingIndent = math.min(
      oldText.length - oldText.trimLeft().length,
      newText.length - newText.trimLeft().length,
    );
    final meaningfulCommon = math.max(0, commonChars - leadingIndent);
    if (maxChars == 0 || meaningfulCommon < 3) return null;
    final score = meaningfulCommon / maxChars;
    if (score < 0.35) return null;
    return (removed: remSegs, added: addSegs, score: score);
  }

  static final RegExp _inlineTokenRe = RegExp(
    r'[A-Za-z_][A-Za-z0-9_]*|\d+|\s+|[^\sA-Za-z0-9_]',
  );

  /// 从标准 Unified Diff 文本（如 Markdown ` ```diff ` 代码块）解析出可渲染的 [FileDiffData]
  static FileDiffData? parseUnifiedDiffText(String rawDiff) {
    final lines = rawDiff.replaceAll('\r\n', '\n').split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }
    if (lines.isEmpty) return null;

    final hunkHeaderRe = RegExp(
      r'^@@\s*-(\d+)(?:,(\d+))?\s+\+(\d+)(?:,(\d+))?\s*@@',
    );
    final hunks = <DiffHunk>[];
    var currentLines = <DiffLine>[];
    var oldNo = 1;
    var newNo = 1;
    var curOldStart = 1;
    var curNewStart = 1;
    var addedCount = 0;
    var removedCount = 0;

    void flushCurrentHunk() {
      if (currentLines.isEmpty) return;
      final annotated = _annotateInlineDiffs(currentLines);
      var oldCount = 0;
      var newCount = 0;
      for (final l in annotated) {
        if (l.oldLineNumber != null) oldCount++;
        if (l.newLineNumber != null) newCount++;
      }
      hunks.add(
        DiffHunk(
          oldStart: curOldStart,
          oldCount: oldCount,
          newStart: curNewStart,
          newCount: newCount,
          lines: annotated,
        ),
      );
      currentLines = <DiffLine>[];
    }

    for (final raw in lines) {
      if (raw.startsWith('diff --git ') ||
          raw.startsWith('index ') ||
          raw.startsWith('--- ') ||
          raw.startsWith('+++ ') ||
          raw == r'\ No newline at end of file') {
        continue;
      }
      final hunkMatch = hunkHeaderRe.firstMatch(raw);
      if (hunkMatch != null) {
        flushCurrentHunk();
        curOldStart = int.tryParse(hunkMatch.group(1) ?? '1') ?? 1;
        curNewStart = int.tryParse(hunkMatch.group(3) ?? '1') ?? 1;
        oldNo = curOldStart;
        newNo = curNewStart;
        continue;
      }
      if (raw.startsWith('+')) {
        addedCount++;
        currentLines.add(
          DiffLine(
            kind: DiffLineKind.added,
            text: raw.substring(1),
            newLineNumber: newNo++,
          ),
        );
      } else if (raw.startsWith('-')) {
        removedCount++;
        currentLines.add(
          DiffLine(
            kind: DiffLineKind.removed,
            text: raw.substring(1),
            oldLineNumber: oldNo++,
          ),
        );
      } else {
        final content = raw.startsWith(' ') ? raw.substring(1) : raw;
        currentLines.add(
          DiffLine(
            kind: DiffLineKind.context,
            text: content,
            oldLineNumber: oldNo++,
            newLineNumber: newNo++,
          ),
        );
      }
    }
    flushCurrentHunk();
    if (hunks.isEmpty) return null;
    return FileDiffData(
      addedCount: addedCount,
      removedCount: removedCount,
      hunks: hunks,
    );
  }

  static List<String> _tokenizeInline(String text) {
    return [for (final m in _inlineTokenRe.allMatches(text)) m.group(0)!];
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

/// 通用的 Claude Code / IDE 风格 Diff 视图（供文件变更卡片与 Markdown ` ```diff ` 代码块共用）
///
/// 视觉特征：
/// - 统一深色/浅色代码底板、通栏红删绿增行高亮；
/// - 成对修改行自动做词元级深红/深绿背景强调，一眼看出具体修改了哪段；
/// - 紧凑单行号栏 + 彩色 `-`/`+` 标识 + 关键字/数字/字符串/类型语法高亮。
class UnifiedDiffCodeView extends StatelessWidget {
  const UnifiedDiffCodeView({
    super.key,
    required this.diffData,
    this.filePath = '',
    this.maxHeight,
    this.forceSyntaxHighlight = false,
  });

  final FileDiffData diffData;
  final String filePath;
  final double? maxHeight;
  final bool forceSyntaxHighlight;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final codeSurfaceBg = isDark
        ? const Color(0xFF14161A)
        : const Color(0xFFFAFAFB);
    final hunkHeaderBg = isDark
        ? const Color(0xFF1C2027)
        : const Color(0xFFF1F4F8);

    final addBg = isDark ? const Color(0xFF0F2D19) : const Color(0xFFE6F7EC);
    final addInlineBg = isDark
        ? const Color(0xFF1F6A34)
        : const Color(0xFFA7F3C0);
    final addGutterFg = isDark
        ? const Color(0xFF4ADE80)
        : const Color(0xFF15803D);

    final delBg = isDark ? const Color(0xFF331418) : const Color(0xFFFCE8E8);
    final delInlineBg = isDark
        ? const Color(0xFF7F1D24)
        : const Color(0xFFFCA5A5);
    final delGutterFg = isDark
        ? const Color(0xFFF87171)
        : const Color(0xFFDC2626);

    final contextGutterFg = isDark
        ? const Color(0xFF6B7280)
        : const Color(0xFF94A3B8);

    var maxLineNumber = 1;
    for (final hunk in diffData.hunks) {
      for (final line in hunk.lines) {
        final o = line.oldLineNumber ?? 0;
        final n = line.newLineNumber ?? 0;
        if (o > maxLineNumber) maxLineNumber = o;
        if (n > maxLineNumber) maxLineNumber = n;
      }
    }
    final lineNoDigits = maxLineNumber.toString().length.clamp(2, 6);
    final lineNoWidth = (lineNoDigits * 7.2 + 8.0).clamp(24.0, 56.0);
    final isCodeFile =
        forceSyntaxHighlight || FileDiffPreviewCard.isCodeLikeFile(filePath);

    Widget body = LayoutBuilder(
      builder: (context, constraints) {
        final content = SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: constraints.maxWidth),
            child: IntrinsicWidth(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var h = 0; h < diffData.hunks.length; h++) ...[
                    if (diffData.hunks.length > 1 || h > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        color: hunkHeaderBg,
                        child: Text(
                          diffData.hunks[h].header,
                          style: TextStyle(
                            color: contextGutterFg,
                            fontSize: 11,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                    for (final line in diffData.hunks[h].lines)
                      FileDiffPreviewCard.buildDiffLineRow(
                        line: line,
                        isDark: isDark,
                        isCodeFile: isCodeFile,
                        lineNoWidth: lineNoWidth,
                        addBg: addBg,
                        addInlineBg: addInlineBg,
                        addGutterFg: addGutterFg,
                        delBg: delBg,
                        delInlineBg: delInlineBg,
                        delGutterFg: delGutterFg,
                        contextGutterFg: contextGutterFg,
                      ),
                  ],
                ],
              ),
            ),
          ),
        );

        if (maxHeight == null) return content;
        return SingleChildScrollView(child: content);
      },
    );

    if (maxHeight != null) {
      body = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight!),
        child: body,
      );
    }

    return Container(color: codeSurfaceBg, child: body);
  }
}

/// 主流 Unified Diff 文件变更预览卡片（支持红删绿增行高亮、行内词元对比、语法着色、单行号栏与一键回退/重新应用）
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
    final l10n = context.l10n;
    final isDark = context.isDark;
    final isReverted = useState(false);
    final isApplyingRevert = useState(false);

    final diffData = useMemoized(
      () => LineDiffEngine.compute(beforeContent, afterContent),
      [beforeContent, afterContent, LineDiffEngine.algorithmVersion],
    );

    final addBadgeBg = isDark
        ? const Color(0xFF16A34A).withValues(alpha: 0.22)
        : const Color(0xFFDCFCE7);
    final addBadgeFg = isDark
        ? const Color(0xFF86EFAC)
        : const Color(0xFF166534);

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
              l10n.diffRevertedToast(filePath),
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
              l10n.diffReappliedToast(filePath),
              icon: CupertinoIcons.checkmark_alt,
            );
          }
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.diffFileOpFailed('$err'),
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
                      color: addBadgeBg,
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      l10n.diffNewBadge,
                      style: TextStyle(
                        color: addBadgeFg,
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
                                  ? l10n.diffReapply
                                  : l10n.diffRevert,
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

          // Unified Diff 主体区（通栏红/绿行底 + 词元级内联高亮 + 语法着色 + 单行号栏）
          if (!diffData.hasChanges)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Text(
                l10n.diffNoChanges,
                style: TextStyle(color: tokens.textTertiary, fontSize: 12),
              ),
            )
          else
            UnifiedDiffCodeView(
              diffData: diffData,
              filePath: filePath,
              maxHeight: maxHeight,
            ),
        ],
      ),
    );
  }

  static Widget buildDiffLineRow({
    required DiffLine line,
    required bool isDark,
    required bool isCodeFile,
    required double lineNoWidth,
    required Color addBg,
    required Color addInlineBg,
    required Color addGutterFg,
    required Color delBg,
    required Color delInlineBg,
    required Color delGutterFg,
    required Color contextGutterFg,
  }) {
    final Color rowBg;
    final Color? inlineHighlightBg;
    final Color gutterFg;
    final String marker;

    switch (line.kind) {
      case DiffLineKind.added:
        rowBg = addBg;
        inlineHighlightBg = addInlineBg;
        gutterFg = addGutterFg;
        marker = '+';
      case DiffLineKind.removed:
        rowBg = delBg;
        inlineHighlightBg = delInlineBg;
        gutterFg = delGutterFg;
        marker = '-';
      case DiffLineKind.context:
        rowBg = CupertinoColors.transparent;
        inlineHighlightBg = null;
        gutterFg = contextGutterFg;
        marker = ' ';
    }

    final baseStyle = TextStyle(
      color: isDark ? const Color(0xFFE5E7EB) : const Color(0xFF1F2937),
      fontSize: 12,
      fontFamily: AppTheme.monoFontFamily,
      fontFamilyFallback: AppTheme.monoFontFamilyFallback,
      height: 1.48,
    );

    final codeSpans = _buildHighlightedLineSpans(
      line: line,
      baseStyle: baseStyle,
      isDark: isDark,
      isCodeFile: isCodeFile,
      inlineHighlightBg: inlineHighlightBg,
    );

    final oldNoStr = line.oldLineNumber?.toString() ?? '';
    final newNoStr = line.newLineNumber?.toString() ?? '';
    final lineNoStyle = TextStyle(
      color: gutterFg,
      fontSize: 11,
      fontFamily: AppTheme.monoFontFamily,
      fontFamilyFallback: AppTheme.monoFontFamilyFallback,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Container(
      color: rowBg,
      padding: const EdgeInsets.symmetric(vertical: 0.5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 紧凑双行号列（左：旧文件行号，右：新文件行号），两列各自严格递增，杜绝行号倒退混淆
          SizedBox(
            width: lineNoWidth,
            child: Padding(
              padding: const EdgeInsets.only(right: 4, top: 1.5),
              child: Text(
                oldNoStr,
                textAlign: TextAlign.right,
                style: lineNoStyle,
              ),
            ),
          ),
          SizedBox(
            width: lineNoWidth,
            child: Padding(
              padding: const EdgeInsets.only(right: 6, top: 1.5),
              child: Text(
                newNoStr,
                textAlign: TextAlign.right,
                style: lineNoStyle,
              ),
            ),
          ),
          SizedBox(
            width: 16,
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(
                marker,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: gutterFg,
                  fontSize: 12,
                  fontFamily: 'monospace',
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          Padding(
            padding: const EdgeInsets.only(right: 16, top: 0.5, bottom: 0.5),
            child: Text.rich(TextSpan(style: baseStyle, children: codeSpans)),
          ),
        ],
      ),
    );
  }

  static bool isCodeLikeFile(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return const {
      '.dart',
      '.ts',
      '.tsx',
      '.js',
      '.jsx',
      '.mjs',
      '.cjs',
      '.py',
      '.go',
      '.rs',
      '.java',
      '.kt',
      '.swift',
      '.c',
      '.h',
      '.cpp',
      '.hpp',
      '.cs',
      '.rb',
      '.php',
      '.sh',
      '.zsh',
      '.bash',
      '.yaml',
      '.yml',
      '.json',
      '.toml',
      '.sql',
      '.css',
      '.scss',
      '.html',
      '.xml',
    }.contains(ext);
  }

  static final RegExp _syntaxTokenRe = RegExp(
    r'''//.*$|#.*$|'(?:\\.|[^'\\])*'|"(?:\\.|[^"\\])*"|\b(?:if|else|for|while|do|switch|case|default|break|continue|return|try|catch|finally|throw|rethrow|class|enum|mixin|extension|typedef|import|export|part|as|show|hide|in|is|new|const|final|var|void|late|required|static|async|await|yield|sync|true|false|null|this|super|function|let|from|def|pass|elif|with|lambda|struct|impl|pub|fn|match|mut|type|interface|package|func|defer|go)\b|\b\d+(?:\.\d+)?\b|\b[A-Z][A-Za-z0-9_]*\b''',
  );

  static List<InlineSpan> _buildHighlightedLineSpans({
    required DiffLine line,
    required TextStyle baseStyle,
    required bool isDark,
    required bool isCodeFile,
    required Color? inlineHighlightBg,
  }) {
    if (line.text.isEmpty) {
      return const [TextSpan(text: ' ')];
    }

    final segments = line.inlineSegments.isNotEmpty
        ? line.inlineSegments
        : [DiffInlineSegment(text: line.text, emphasized: false)];

    final keywordColor = isDark
        ? const Color(0xFFFF79C6)
        : const Color(0xFFBE185D);
    final numberColor = isDark
        ? const Color(0xFFBD93F9)
        : const Color(0xFF6D28D9);
    final stringColor = isDark
        ? const Color(0xFFF1FA8C)
        : const Color(0xFFB45309);
    final typeColor = isDark
        ? const Color(0xFF8BE9FD)
        : const Color(0xFF0369A1);
    final commentColor = isDark
        ? const Color(0xFF6B7280)
        : const Color(0xFF64748B);

    final spans = <InlineSpan>[];
    for (final seg in segments) {
      final segBg = seg.emphasized ? inlineHighlightBg : null;
      final segStyle = baseStyle.copyWith(backgroundColor: segBg);
      if (!isCodeFile) {
        spans.add(TextSpan(text: seg.text, style: segStyle));
        continue;
      }

      var cursor = 0;
      for (final match in _syntaxTokenRe.allMatches(seg.text)) {
        if (match.start > cursor) {
          spans.add(
            TextSpan(
              text: seg.text.substring(cursor, match.start),
              style: segStyle,
            ),
          );
        }
        final token = match.group(0)!;
        final Color tokenColor;
        if (token.startsWith('//') || token.startsWith('#')) {
          tokenColor = commentColor;
        } else if (token.startsWith("'") || token.startsWith('"')) {
          tokenColor = stringColor;
        } else if (RegExp(r'^\d').hasMatch(token)) {
          tokenColor = numberColor;
        } else if (RegExp(r'^[A-Z]').hasMatch(token)) {
          tokenColor = typeColor;
        } else {
          tokenColor = keywordColor;
        }
        spans.add(
          TextSpan(
            text: token,
            style: segStyle.copyWith(color: tokenColor),
          ),
        );
        cursor = match.end;
      }
      if (cursor < seg.text.length) {
        spans.add(TextSpan(text: seg.text.substring(cursor), style: segStyle));
      }
    }
    return spans;
  }
}
