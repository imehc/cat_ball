import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as m;
import 'package:markdown_widget/markdown_widget.dart';

const _latexTag = 'gomao_latex';

/// 将自定义 LaTeX 节点转换为可渲染数学公式组件的生成器
final SpanNodeGeneratorWithTag gomaoLatexGenerator = SpanNodeGeneratorWithTag(
  tag: _latexTag,
  generator: (element, config, visitor) => _GomaoLatexNode(
    attributes: element.attributes,
    rawText: element.textContent,
    config: config,
  ),
);

/// 块级与行内全语法 LaTeX 解析器
///
/// 完整支持主流大模型（GPT / Claude / DeepSeek / Gemini）输出的所有 4 种数学公式写法：
/// 1. 块级 `$$...$$`
/// 2. 块级 `\[...\]`
/// 3. 行内 `\(...\)`
/// 4. 行内 `$...$`（排除普通货币数字如 `$100` 误匹配）
class GomaoLatexSyntax extends m.InlineSyntax {
  GomaoLatexSyntax()
    : super(
        r'(\$\$[\s\S]+?\$\$)'
        r'|(\\\[[\s\S]+?\\\])'
        r'|(\\\([^\n]+?\\\))'
        r'|(\$(?!\s)(?:[^$\n\\]|\\.)+?(?<!\s)\$)',
      );

  @override
  bool onMatch(m.InlineParser parser, Match match) {
    final raw = match.group(0)!;
    String expression = '';
    var isBlock = false;

    if (raw.startsWith(r'$$') && raw.endsWith(r'$$') && raw.length > 4) {
      expression = raw.substring(2, raw.length - 2).trim();
      isBlock = true;
    } else if (raw.startsWith(r'\[') && raw.endsWith(r'\]') && raw.length > 4) {
      expression = raw.substring(2, raw.length - 2).trim();
      isBlock = true;
    } else if (raw.startsWith(r'\(') && raw.endsWith(r'\)') && raw.length > 4) {
      expression = raw.substring(2, raw.length - 2).trim();
      isBlock = false;
    } else if (raw.startsWith(r'$') && raw.endsWith(r'$') && raw.length > 2) {
      expression = raw.substring(1, raw.length - 1).trim();
      isBlock = false;
    }

    if (expression.isEmpty) {
      return false;
    }

    final el = m.Element.text(_latexTag, raw);
    el.attributes['expression'] = expression;
    el.attributes['isBlock'] = '$isBlock';
    parser.addNode(el);
    return true;
  }
}

/// LaTeX 数学公式渲染节点（块级公式自动支持横向滚动，防止移动端窄屏溢出）
class _GomaoLatexNode extends SpanNode {
  _GomaoLatexNode({
    required this.attributes,
    required this.rawText,
    required this.config,
  });

  final Map<String, String> attributes;
  final String rawText;
  final MarkdownConfig config;

  @override
  InlineSpan build() {
    final expression = attributes['expression'] ?? '';
    final isBlock = attributes['isBlock'] == 'true';
    final style = parentStyle ?? config.p.textStyle;

    if (expression.isEmpty) {
      return TextSpan(text: rawText, style: style);
    }

    final mathWidget = Math.tex(
      expression,
      mathStyle: isBlock ? MathStyle.display : MathStyle.text,
      textStyle: style,
      onErrorFallback: (_) =>
          Text(rawText, style: style.copyWith(fontFamily: 'monospace')),
    );

    if (!isBlock) {
      return WidgetSpan(
        alignment: PlaceholderAlignment.middle,
        child: mathWidget,
      );
    }

    return WidgetSpan(
      child: Builder(
        builder: (context) {
          final tokens = AppTokens.of(context);
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: tokens.surfaceSecondary.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Center(child: mathWidget),
            ),
          );
        },
      ),
    );
  }
}
