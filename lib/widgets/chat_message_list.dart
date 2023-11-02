import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:markdown_widget/markdown_widget.dart';

import '../injection.dart';
import '../markdown/latex.dart';
import '../models/message.dart';
import '../states/message_state.dart';
import 'typing_cursor.dart';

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
        logger.t(
            "jump to bottom......${listController.position.maxScrollExtent}");
      });
    });

    return ListView.separated(
      controller: listController,
      itemBuilder: (context, index) {
        final msg = messages[index];
        return msg.isUser
            ? SendMessageItem(
                message: msg,
                backgroundColor: const Color(0xFF8FE869),
              )
            : ReceivedMessageItem(message: msg);
      },
      separatorBuilder: (context, index) => const Divider(
        height: 16,
        color: Colors.transparent,
      ), // 分割线样式
      itemCount: messages.length,
    );
  }
}

class ReceivedMessageItem extends StatelessWidget {
  final Message message;
  final Color backgroundColor;
  final double radius;
  final bool typing;
  const ReceivedMessageItem({
    super.key,
    required this.message,
    this.backgroundColor = Colors.white,
    this.radius = 8,
    this.typing = false,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        CircleAvatar(
          backgroundColor: Colors.transparent,
          child: Container(
            color: Colors.transparent,
            child: SvgPicture.asset('assets/images/bot.svg'),
          ),
        ),
        const SizedBox(width: 8),
        CustomPaint(
          painter: Triangle(backgroundColor),
        ),
        // 解决的Text过长
        Flexible(
          child: Container(
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(radius),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            margin: const EdgeInsets.only(right: 48),
            child: MessageContent(message: message, typing: typing),
          ),
        ),
      ],
    );
  }
}

class SendMessageItem extends StatelessWidget {
  final Message message;
  final Color backgroundColor;
  final double radius;
  const SendMessageItem({
    super.key,
    required this.message,
    this.backgroundColor = Colors.white,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: Container(
            decoration: BoxDecoration(
              color: backgroundColor,
              borderRadius: BorderRadius.circular(radius),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            margin: const EdgeInsets.only(left: 48),
            child: MessageContent(message: message),
          ),
        ),
        CustomPaint(
          painter: Triangle(backgroundColor),
        ),
        const SizedBox(width: 8),
        const CircleAvatar(
          backgroundColor: Colors.deepPurple,
          child: Text(
            'A',
            style: TextStyle(color: Colors.white),
          ),
        ),
      ],
    );
  }
}

class MessageContent extends StatelessWidget {
  final Message message;
  final bool typing;

  const MessageContent({
    super.key,
    required this.message,
    this.typing = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...MarkdownGenerator(
          generators: [latexGenerator],
          inlineSyntaxList: [LatexSyntax()],
        ).buildWidgets(message.content),
        if (typing) const TypingCursor(),
      ],
    );
  }
}

/// 三角形
class Triangle extends CustomPainter {
  final Color bgColor;
  Triangle(this.bgColor);

  @override
  void paint(Canvas canvas, Size size) {
    var paint = Paint()..color = bgColor;
    var path = Path();
    path.lineTo(0, 0);
    path.lineTo(5, 10);
    path.lineTo(10, 0);
    canvas.translate(-5, 0);
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) {
    return false;
  }
}
