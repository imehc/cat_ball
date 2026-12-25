import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/database/database_providers.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/domain/message_block.dart';
import 'package:cat_ball/features/chat/presentation/markdown/gomao_markdown.dart';
import 'package:cat_ball/features/chat/presentation/messages/message_list_view.dart';
import 'package:cat_ball/features/chat/presentation/messages/thinking_card.dart';
import 'package:cat_ball/features/chat/presentation/preview/artifact_preview_panel.dart';
import 'package:cat_ball/l10n/app_localizations.dart';
import 'package:cat_ball/shared/widgets/file_diff_preview.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Widget wrapWidget(Widget child) {
    return AppTokensScope(
      tokens: AppTokens.light,
      child: CupertinoApp(
        theme: AppTheme.light(),
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: CupertinoPageScaffold(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );
  }

  testWidgets('ThinkingCard 思考中默认展开，点击标题可手动折叠与展开', (tester) async {
    await tester.pumpWidget(
      wrapWidget(
        const ThinkingCard(
          thinkingText: '第一步：推导边界条件',
          isThinkingActive: false,
          autoCollapse: true,
          durationMs: 2400,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('2.4s'), findsOneWidget);

    // 点击卡片头展开思维链内容
    await tester.tap(find.textContaining('2.4s'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第一步：推导边界条件'), findsOneWidget);
  });

  testWidgets('GomaoMarkdownBody 完整渲染 4 种 LaTeX 公式语法及代码块语言栏与复制按钮', (
    tester,
  ) async {
    const sample = r'''
行内公式 $a + b$ 与 \(c + d\)。

块级公式：
$$x^2 + y^2 = z^2$$

\[E = mc^2\]

```dart
void main() => print('Gomao');
```
''';

    await tester.pumpWidget(wrapWidget(const GomaoMarkdownBody(data: sample)));
    await tester.pumpAndSettle();

    // 4 种 LaTeX 语法均成功渲染为 Math 组件
    expect(find.byType(Math), findsNWidgets(4));
    // 代码块头部展示语言标识与复制按钮
    expect(find.text('dart'), findsOneWidget);
    expect(find.text('复制'), findsOneWidget);
  });

  testWidgets('MessageListView 流式输出期间用户轻微向上滚动即解除锁底，不会被新内容拽回底部', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final db = AppDatabase.inMemory();
    addTearDown(db.close);

    final longLines = List.generate(
      40,
      (i) => '第 ${i + 1} 行历史内容，用于撑满可视高度',
    ).join('\n\n');
    final initialStream = StreamingMessageState(
      conversationId: 'conv-scroll',
      messageId: 'm-stream',
      modelId: 'deepseek-flash',
      providerId: 'p1',
      startedAt: DateTime(2026, 12, 23),
      contentText: longLines,
      orderedBlocks: [TextBlock(text: longLines)],
    );

    Widget buildView(StreamingMessageState streaming) {
      return ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          appDatabaseProvider.overrideWithValue(db),
        ],
        child: AppTokensScope(
          tokens: AppTokens.light,
          child: CupertinoApp(
            theme: AppTheme.light(),
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CupertinoPageScaffold(
              child: SizedBox(
                width: 800,
                height: 500,
                child: MessageListView(
                  conversationId: 'conv-scroll',
                  messages: const [],
                  streamingMessage: streaming,
                ),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildView(initialStream));
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();

    final scrollView = tester.widget<SingleChildScrollView>(
      find.byType(SingleChildScrollView),
    );
    final controller = scrollView.controller!;
    expect(controller.position.maxScrollExtent, greaterThan(200));

    // 先贴底，模拟正在底部观看流式输出
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    final bottomBeforeScroll = controller.offset;

    // 模拟桌面端触控板/滚轮仅向上轻滚 40px（以前 <= 96px 会被 nearBottom 强行吸回底部）
    final center = tester.getCenter(find.byType(MessageListView));
    tester.binding.handlePointerEvent(
      PointerScrollEvent(position: center, scrollDelta: const Offset(0, -40)),
    );
    await tester.pump();
    final offsetAfterUserScrollUp = controller.offset;
    expect(offsetAfterUserScrollUp, lessThan(bottomBeforeScroll));

    // 模拟流式继续追加大段新内容，视图应停留在用户阅读位置，不得再被拽回底部
    final grownText =
        '$longLines\n\n${List.generate(15, (i) => '新增流式段落 $i').join('\n\n')}';
    await tester.pumpWidget(
      buildView(
        initialStream.copyWith(
          contentText: grownText,
          orderedBlocks: [TextBlock(text: grownText)],
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();

    expect(controller.offset, closeTo(offsetAfterUserScrollUp, 2.0));
    expect(
      controller.offset,
      lessThan(controller.position.maxScrollExtent - 100),
    );

    // 点击悬浮“回到底部”按钮：滚回底部后，若后续继续有新流式输出，应恢复自动持续跟随到底部
    final backToBottomBtn = find.text('回到底部');
    expect(backToBottomBtn, findsOneWidget);
    await tester.tap(backToBottomBtn);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(
      controller.offset,
      closeTo(controller.position.maxScrollExtent, 2.0),
    );

    final moreText =
        '$grownText\n\n${List.generate(12, (i) => '点击回到底部后的最新流式输出 $i').join('\n\n')}';
    await tester.pumpWidget(
      buildView(
        initialStream.copyWith(
          contentText: moreText,
          orderedBlocks: [TextBlock(text: moreText)],
        ),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }
    await tester.pump();
    expect(
      controller.offset,
      closeTo(controller.position.maxScrollExtent, 2.0),
    );
  });

  testWidgets(
    'LineDiffEngine 与 FileDiffPreviewCard 支持行内词元高亮与 Markdown diff 块渲染',
    (tester) async {
      // 1. 验证行内词元对比精准标出 notification.metrics. 的删除片段
      final diff = LineDiffEngine.compute(
        'if (grew &&\n    notification.metrics.pixels < maxExtent - 0.5) {\n  scroll();\n}',
        'if (grew &&\n    pixels < maxExtent - 0.5) {\n  scroll();\n}',
      );
      final removedLine = diff.hunks.single.lines.firstWhere(
        (l) => l.kind == DiffLineKind.removed,
      );
      final addedLine = diff.hunks.single.lines.firstWhere(
        (l) => l.kind == DiffLineKind.added,
      );
      expect(removedLine.inlineSegments, isNotEmpty);
      expect(
        removedLine.inlineSegments
            .where((s) => s.emphasized)
            .map((s) => s.text)
            .join(),
        contains('notification.metrics.'),
      );
      expect(addedLine.inlineSegments, isNotEmpty);

      // 2. 验证 Markdown ```diff 代码块自动升级为 UnifiedDiffCodeView + 统计徽标
      const mdDiff = '''
```diff
@@ -454,3 +454,4 @@
 if (grew &&
-    notification.metrics.pixels < maxExtent - 0.5) {
+    pixels < maxExtent - 0.5) {
+  final shouldShow = true;
```
''';
      await tester.pumpWidget(
        wrapWidget(const GomaoMarkdownBody(data: mdDiff)),
      );
      await tester.pumpAndSettle();

      expect(find.byType(UnifiedDiffCodeView), findsOneWidget);
      expect(find.text('+2'), findsOneWidget);
      expect(find.text('-1'), findsOneWidget);
    },
  );

  test('LineDiffEngine Patience+Myers 大文件与重复行精确差分（不退化为旧全删+新全增）', () {
    // 1. 600 行大文档（600*602 = 361,200 > 旧版 250,000 阈值），仅修改第 8 行与第 590 行并插入 2 行
    final oldDocLines = List.generate(600, (i) => '## Section ${i + 1} 内容说明');
    final newDocLines = List<String>.from(oldDocLines);
    newDocLines[7] = '## Section 8 更新后的边界说明';
    newDocLines.insertAll(300, ['> 新增补充段落 A', '> 新增补充段落 B']);
    newDocLines[591] = '## Section 590 调整后的结尾';

    final bigDiff = LineDiffEngine.compute(
      oldDocLines.join('\n'),
      newDocLines.join('\n'),
    );
    expect(bigDiff.hunks.length, 3);
    expect(bigDiff.addedCount, 4);
    expect(bigDiff.removedCount, 2);
    expect(bigDiff.hunks[0].oldStart, 5);
    expect(bigDiff.hunks[2].oldStart, greaterThan(580));

    // 2. 无唯一公共行的 600 行重复行文件（强走线性空间 Myers 奇数/偶数 delta 两条路径）
    final repeatedOld = List.generate(600, (i) => 'repeat_${i % 5}');
    final repeatedNewOdd = List<String>.from(repeatedOld)
      ..[12] = 'edited_a'
      ..insert(420, 'inserted_b');
    final myersOdd = LineDiffEngine.compute(
      repeatedOld.join('\n'),
      repeatedNewOdd.join('\n'),
      contextLines: 1000,
    );
    expect(myersOdd.addedCount, 2);
    expect(myersOdd.removedCount, 1);
    final reconOldOdd = myersOdd.hunks.single.lines
        .where((l) => l.kind != DiffLineKind.added)
        .map((l) => l.text)
        .toList();
    final reconNewOdd = myersOdd.hunks.single.lines
        .where((l) => l.kind != DiffLineKind.removed)
        .map((l) => l.text)
        .toList();
    expect(reconOldOdd, repeatedOld);
    expect(reconNewOdd, repeatedNewOdd);

    final repeatedNewEven = List<String>.from(repeatedOld)
      ..[20] = 'edited_even_1'
      ..[450] = 'edited_even_2';
    final myersEven = LineDiffEngine.compute(
      repeatedOld.join('\n'),
      repeatedNewEven.join('\n'),
      contextLines: 1000,
    );
    expect(myersEven.addedCount, 2);
    expect(myersEven.removedCount, 2);
    final reconOldEven = myersEven.hunks.single.lines
        .where((l) => l.kind != DiffLineKind.added)
        .map((l) => l.text)
        .toList();
    final reconNewEven = myersEven.hunks.single.lines
        .where((l) => l.kind != DiffLineKind.removed)
        .map((l) => l.text)
        .toList();
    expect(reconOldEven, repeatedOld);
    expect(reconNewEven, repeatedNewEven);

    // 3. 当新增行多于删除行且前文存在行号偏移时：始终保持 `-` 在 `+` 前，且旧/新行号各自严格递增
    final shiftedOld = [
      for (var i = 1; i <= 31; i++) 'line $i',
      '- 已有 Skills 注册、安装、启用和会话选择能力。',
      '- 已有 MCP Server 配置、连接、工具发现和会话启停能力。',
      '- 已有工具调用、工具结果、错误块和权限模式的数据结构。',
      '- 已有本地数据库、备份恢复、缓存清理和 GitHub Releases 更新检查。',
      'tail line',
    ];
    final shiftedNew = [
      'header 1',
      'header 2',
      'header 3',
      'header 4',
      for (var i = 1; i <= 31; i++) 'line $i',
      '- 已有 Skills 注册、安装、启用和会话选择能力（会话级字段）。',
      '- 已有 MCP Server 配置、连接和工具发现；当前只有全局开关。',
      '- 已有工具调用、工具结果、错误块数据结构；权限模式三态。',
      '- 已有上下文压缩能力。',
      '- 已有本地数据库、备份恢复、缓存清理、GitHub Releases 更新检查。',
      'tail line',
    ];
    final shiftedDiff = LineDiffEngine.compute(
      shiftedOld.join('\n'),
      shiftedNew.join('\n'),
    );
    expect(shiftedDiff.hunks.length, 2);
    final editHunk = shiftedDiff.hunks.last;
    final kinds = editHunk.lines
        .where((l) => l.kind != DiffLineKind.context)
        .map((l) => l.kind)
        .toList();
    expect(kinds, [
      DiffLineKind.removed,
      DiffLineKind.removed,
      DiffLineKind.removed,
      DiffLineKind.removed,
      DiffLineKind.added,
      DiffLineKind.added,
      DiffLineKind.added,
      DiffLineKind.added,
      DiffLineKind.added,
    ]);
    // 旧行号与新行号各自严格递增
    final oldNos = editHunk.lines
        .map((l) => l.oldLineNumber)
        .whereType<int>()
        .toList();
    final newNos = editHunk.lines
        .map((l) => l.newLineNumber)
        .whereType<int>()
        .toList();
    for (var i = 1; i < oldNos.length; i++) {
      expect(oldNos[i], greaterThan(oldNos[i - 1]));
    }
    for (var i = 1; i < newNos.length; i++) {
      expect(newNos[i], greaterThan(newNos[i - 1]));
    }
    // 4 条改写行均命中行内词元高亮，中间纯新增的第 4 条 `+` 行保持整行无零碎高亮
    final addedInHunk = editHunk.lines
        .where((l) => l.kind == DiffLineKind.added)
        .toList();
    expect(addedInHunk[0].inlineSegments, isNotEmpty);
    expect(addedInHunk[3].inlineSegments, isEmpty);
    expect(addedInHunk[4].inlineSegments, isNotEmpty);
  });

  testWidgets('ArtifactPreviewPayload 识别 HTML/Mermaid/SVG，Markdown 代码块展示预览入口', (
    tester,
  ) async {
    final htmlPayload = ArtifactPreviewPayload.tryFromCodeBlock(
      '<!DOCTYPE html><html><head><title>粒子动画</title></head><body><canvas></canvas></body></html>',
      'html',
    );
    expect(htmlPayload, isNotNull);
    expect(htmlPayload!.kind, ArtifactPreviewKind.html);
    expect(htmlPayload.title, '粒子动画');
    expect(
      buildPreviewHtmlDocument(htmlPayload, isDark: true),
      contains('<canvas></canvas>'),
    );

    final mermaidPayload = ArtifactPreviewPayload.tryFromCodeBlock(
      'flowchart TD\n  A[Start] --> B[End]',
      'mermaid',
    );
    expect(mermaidPayload, isNotNull);
    expect(mermaidPayload!.kind, ArtifactPreviewKind.mermaid);
    expect(mermaidPayload.title, 'Flowchart');
    expect(
      buildPreviewHtmlDocument(mermaidPayload, isDark: true),
      contains('mermaid.min.js'),
    );

    final svgPayload = ArtifactPreviewPayload.tryFromCodeBlock(
      '<svg viewBox="0 0 100 100"><title>Logo</title><circle cx="50" cy="50" r="40"/></svg>',
      'svg',
    );
    expect(svgPayload, isNotNull);
    expect(svgPayload!.kind, ArtifactPreviewKind.svg);
    expect(svgPayload.title, 'Logo');

    // 普通代码语言不应显示预览按钮
    expect(
      ArtifactPreviewPayload.tryFromCodeBlock('void main() {}', 'dart'),
      isNull,
    );

    // 验证 Markdown 内渲染 HTML 与 Mermaid 代码块时均出现「预览」按钮，且 Base64 内联图片可正常渲染
    const tinyPngB64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';
    const md =
        '''
![像素点](data:image/png;base64,$tinyPngB64)

```html
<div style="color:red">Hello</div>
```

```mermaid
sequenceDiagram
  Alice->>Bob: Hi
```
''';
    await tester.pumpWidget(
      ProviderScope(child: wrapWidget(const GomaoMarkdownBody(data: md))),
    );
    await tester.pumpAndSettle();

    expect(find.text('预览'), findsNWidgets(2));
    expect(find.byType(Image), findsOneWidget);
  });
}
