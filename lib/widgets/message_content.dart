import 'package:flutter/material.dart';
import 'package:markdown_widget/markdown_widget.dart';

import '../markdown/latex.dart';
import '../models/message.dart';

class MessageContent extends StatelessWidget {
  const MessageContent({
    super.key,
    required this.message,
  });

  final Message message;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: MarkdownGenerator(
        generators: [latexGenerator],
        inlineSyntaxList: [LatexSyntax()],
      ).buildWidgets(message.content),
    );
  }
}
