import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:markdown_widget/markdown_widget.dart';

import '../markdown/latex.dart';
import '../models/message.dart';
import '../states/message_state.dart';

class ChatMessageList extends HookConsumerWidget {
  /// 消息聊天列表
  const ChatMessageList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(activeSessionMessagesProvider);
    final listController = useScrollController();

    ref.listen(activeSessionMessagesProvider, (previous, next) {
      Future.delayed(const Duration(milliseconds: 50), () {
        listController.jumpTo(listController.position.maxScrollExtent);
      });
    });

    return ListView.separated(
      controller: listController,
      itemBuilder: (context, index) => MessageItem(message: messages[index]),
      separatorBuilder: (context, index) => const Divider(height: 16), // 分割线样式
      itemCount: messages.length,
    );
  }
}

class MessageItem extends StatelessWidget {
  final Message message;
  const MessageItem({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        CircleAvatar(
          backgroundColor: message.isUser ? Colors.blue : Colors.grey,
          child: Text(message.isUser ? "A" : "GPT"),
        ),
        const SizedBox(width: 8),
        // 解决的Text过长
        Flexible(
          child: Container(
            margin: const EdgeInsets.only(right: 48),
            child: MessageContent(message: message),
          ),
        )
      ],
    );
  }
}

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
