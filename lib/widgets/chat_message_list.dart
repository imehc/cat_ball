import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:screenshot/screenshot.dart';

import '../injection.dart';
import '../markdown/latex.dart';
import '../models/message.dart';
import '../resources/resources.dart';
import '../states/chat_ui_state.dart';
import '../states/message_state.dart';
import '../states/session_state.dart';
import '../tool/file.dart';
import '../tool/share.dart';
import '../theme.dart';
import '../utils.dart';
import 'typing_cursor.dart';

class ChatMessageList extends HookConsumerWidget {
  final ScrollController listController;

  /// 消息聊天列表
  const ChatMessageList({super.key, required this.listController});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(activeSessionMessagesProvider);
    final uiState = ref.watch(chatUiProvider);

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
                backgroundColor: isDarkMode(context)
                    ? const Color(0xFF28B561)
                    : const Color(0xFF8FE869),
              )
            : ReceivedMessageItem(
                message: msg,
                backgroundColor:
                    isDarkMode(context) ? Colors.black : Colors.white,
                typing: index == messages.length - 1 && uiState.requestLoading,
              );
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
            child: SvgPicture.asset(Images.openaiChatgptIcon),
            // child: ClipOval(
            //   child: Image.asset('assets/icon/icon.png'),
            // ),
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
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(radius),
                bottomLeft: Radius.circular(radius),
                bottomRight: Radius.circular(radius),
              ),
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
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(radius),
                bottomLeft: Radius.circular(radius),
                bottomRight: Radius.circular(radius),
              ),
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
          child: Text('A'),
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
    final config = isDarkMode(context)
        ? MarkdownConfig.darkConfig
        : MarkdownConfig.defaultConfig;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ...MarkdownGenerator(
          generators: [latexGenerator],
          inlineSyntaxList: [LatexSyntax()],
        ).buildWidgets(
          message.content,
          config: config,
        ),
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

class ChatMessageListWidget extends HookConsumerWidget {
  const ChatMessageListWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final active = ref.watch(activeSessionProvider);
    final scrollController = useScrollController();
    final screenshotController = ScreenshotController();
    final chatListKey = GlobalKey();

    return Column(
      key: chatListKey,
      children: [
        Expanded(
            child: Screenshot(
          controller: screenshotController,
          child: ChatMessageList(listController: scrollController),
        )),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton(
              onPressed: () async {
                if (active == null) return;
                if (isDesktop()) {
                  final path = await saveAs(fileName: "${active.title}.md");
                  if (path == null) return;
                  exportService.exportMarkdown(active, path: path);
                } else {
                  final output = await exportService.exportMarkdown(active);
                  if (output == null) return;
                  shareFiles([output]);
                }
              },
              icon: const Icon(Icons.text_snippet),
            ),
            IconButton(
              onPressed: () async {
                if (active == null) return;
                // 截取当前可视内容
                // final docDir = await getApplicationDocumentsDirectory();
                // screenshotController.captureAndSave(docDir.path);

                // 截取全部
                final renderbox = chatListKey.currentContext!.findRenderObject()
                    as RenderBox; // 获取渲染组件宽度
                // listview滚动到底部
                scrollController.animateTo(
                  scrollController.position.maxScrollExtent,
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.linear,
                );
                // 计算 listview 所有的高度
                final height = scrollController.position.maxScrollExtent +
                    scrollController.position.viewportDimension;

                if (isDesktop()) {
                  final path = await saveAs(fileName: "${active.title}.png");
                  if (path == null) return;
                  if (!context.mounted) return;
                  exportService.exportImage(
                    ref.context,
                    active,
                    targetSize: Size(renderbox.size.width + 32, height + 48),
                    path: path,
                  );
                } else {
                  final output = await exportService.exportImage(
                    ref.context,
                    active,
                    targetSize: Size(renderbox.size.width + 32, height + 48),
                  );
                  if (output == null) return;
                  shareFiles([output]);
                }
              },
              icon: const Icon(Icons.image),
            ),
          ],
        ),
      ],
    );
  }
}
