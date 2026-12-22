import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:flutter_svg/svg.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:markdown_widget/markdown_widget.dart';
import 'package:screenshot/screenshot.dart';
import 'package:flutter/services.dart';

import '../injection.dart';
import '../intl.dart';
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
import 'settings_screen.dart';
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
        if (!listController.hasClients) return;
        listController.jumpTo(listController.position.maxScrollExtent);
        logger.t(
          "jump to bottom......${listController.position.maxScrollExtent}",
        );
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
                backgroundColor: isDarkMode(context)
                    ? CupertinoColors.secondarySystemBackground.resolveFrom(
                        context,
                      )
                    : CupertinoColors.white,
                typing: index == messages.length - 1 && uiState.requestLoading,
              );
      },
      separatorBuilder: (context, index) => const SizedBox(height: 16),
      itemCount: messages.length,
    );
  }
}

class ReceivedMessageItem extends HookConsumerWidget {
  final Message message;
  final Color backgroundColor;
  final double radius;
  final bool typing;
  const ReceivedMessageItem({
    super.key,
    required this.message,
    this.backgroundColor = CupertinoColors.white,
    this.radius = 8,
    this.typing = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.start,
      children: [
        ClipOval(
          child: SizedBox(
            width: 40,
            height: 40,
            child: SvgPicture.asset(Images.openaiChatgptIcon),
          ),
        ),
        const SizedBox(width: 8),
        CustomPaint(painter: Triangle(backgroundColor)),
        // 解决的Text过长
        Flexible(
          child: GestureDetector(
            onLongPress: () {
              _showContextMenu(context, ref);
            },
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
        ),
      ],
    );
  }

  void _showContextMenu(BuildContext context, WidgetRef ref) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (BuildContext popupContext) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(popupContext).pop();
              _copyMessageContent(context, message.content);
            },
            child: Text(AppIntl.of(context)!.copy),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(popupContext).pop(),
          child: Text(AppIntl.of(context)!.cancel),
        ),
      ),
    );
  }

  void _copyMessageContent(BuildContext context, String content) {
    Clipboard.setData(ClipboardData(text: content));
    showToast(AppIntl.of(context)!.copiedToClipboard);
  }
}

class SendMessageItem extends HookConsumerWidget {
  final Message message;
  final Color backgroundColor;
  final double radius;
  const SendMessageItem({
    super.key,
    required this.message,
    this.backgroundColor = CupertinoColors.white,
    this.radius = 8,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final uiState = ref.watch(chatUiProvider);
    final isEditing = uiState.editingMessageId == message.id;
    final editController = useTextEditingController();

    // 当进入编辑模式时，设置编辑框内容
    useEffect(() {
      if (isEditing) {
        editController.text = message.content;
        editController.selection = TextSelection.fromPosition(
          TextPosition(offset: editController.text.length),
        );
      }
      return null;
    }, [isEditing]);

    void handleSave() {
      if (editController.text.trim().isNotEmpty) {
        // 更新消息内容
        ref
            .read(messageProvider.notifier)
            .updateMessage(message.id, editController.text.trim());

        // 删除该消息之后的所有消息
        final messages = ref.read(activeSessionMessagesProvider);
        final currentIndex = messages.indexWhere((msg) => msg.id == message.id);
        if (currentIndex != -1) {
          for (int i = currentIndex + 1; i < messages.length; i++) {
            ref.read(messageProvider.notifier).deleteMessage(messages[i].id);
          }
        }

        // 退出编辑模式
        ref.read(chatUiProvider.notifier).setEditingMessage(null);

        // 重新发送请求
        _requestChatGPT(ref, sessionId: message.sessionId);
      }
    }

    void handleCancel() {
      ref.read(chatUiProvider.notifier).setEditingMessage(null);
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        Flexible(
          child: GestureDetector(
            onLongPress: () {
              _showContextMenu(context, ref);
            },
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
              child: isEditing
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        CupertinoTextField(
                          controller: editController,
                          decoration: null,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          style: const TextStyle(fontSize: 14),
                          maxLines: null,
                          autofocus: true,
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              onPressed: handleCancel,
                              child: Text(
                                AppIntl.of(context)!.cancel,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                            CupertinoButton(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              minimumSize: Size.zero,
                              onPressed: handleSave,
                              child: Text(
                                AppIntl.of(context)!.saveMessage,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ],
                    )
                  : MessageContent(message: message),
            ),
          ),
        ),
        CustomPaint(painter: Triangle(backgroundColor)),
        const SizedBox(width: 8),
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: CupertinoTheme.of(context).primaryColor,
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: const Text(
            'A',
            style: TextStyle(
              color: CupertinoColors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }

  void _showContextMenu(BuildContext context, WidgetRef ref) {
    showCupertinoModalPopup<void>(
      context: context,
      builder: (BuildContext popupContext) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(popupContext).pop();
              ref.read(chatUiProvider.notifier).setEditingMessage(message.id);
            },
            child: Text(AppIntl.of(context)!.editMessage),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.of(popupContext).pop();
              _copyMessageContent(context, message.content);
            },
            child: Text(AppIntl.of(context)!.copy),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(popupContext).pop();
              _showDeleteConfirm(context, ref, message);
            },
            child: Text(AppIntl.of(context)!.delete),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          onPressed: () => Navigator.of(popupContext).pop(),
          child: Text(AppIntl.of(context)!.cancel),
        ),
      ),
    );
  }

  Future<void> _showDeleteConfirm(
    BuildContext context,
    WidgetRef ref,
    Message message,
  ) async {
    if (!context.mounted) return;

    return showCupertinoDialog<void>(
      context: context,
      builder: (dialogContext) {
        return CupertinoAlertDialog(
          title: Text(AppIntl.of(context)!.delete),
          content: Text(AppIntl.of(context)!.deleteConfirm),
          actions: [
            CupertinoDialogAction(
              onPressed: () {
                Navigator.of(dialogContext).pop();
              },
              child: Text(AppIntl.of(context)!.cancel),
            ),
            CupertinoDialogAction(
              isDestructiveAction: true,
              onPressed: () {
                ref.read(messageProvider.notifier).deleteMessage(message.id);
                Navigator.of(dialogContext).pop();
              },
              child: Text(AppIntl.of(context)!.delete),
            ),
          ],
        );
      },
    );
  }

  void _copyMessageContent(BuildContext context, String content) {
    Clipboard.setData(ClipboardData(text: content));
    showToast(AppIntl.of(context)!.copiedToClipboard);
  }
}

class MessageContent extends StatelessWidget {
  final Message message;
  final bool typing;

  const MessageContent({super.key, required this.message, this.typing = false});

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
        ).buildWidgets(message.content, config: config),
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
          ),
        ),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: Size.zero,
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
              child: const Icon(CupertinoIcons.doc_text),
            ),
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              minimumSize: Size.zero,
              onPressed: () async {
                if (active == null) return;
                // 截取全部
                final renderbox =
                    chatListKey.currentContext!.findRenderObject()
                        as RenderBox; // 获取渲染组件宽度
                // listview滚动到底部
                scrollController.animateTo(
                  scrollController.position.maxScrollExtent,
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.linear,
                );
                // 计算 listview 所有的高度
                final height =
                    scrollController.position.maxScrollExtent +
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
              child: const Icon(CupertinoIcons.photo),
            ),
          ],
        ),
      ],
    );
  }
}

void _requestChatGPT(WidgetRef ref, {int? sessionId}) async {
  final uiState = ref.watch(chatUiProvider);
  ref.read(chatUiProvider.notifier).setRequestLoading(true);
  final messages = ref.watch(activeSessionMessagesProvider);
  final activeSession = ref.watch(activeSessionProvider);
  try {
    final id = uuid.v4();
    await chatService.streamChat(
      messages.where((element) => element.isError != true).toList(),
      model: activeSession?.model ?? uiState.model,
      onSuccess: (text) {
        final message = _createMessage(
          text,
          id: id,
          isUser: false,
          sessionId: sessionId,
        );
        ref.read(messageProvider.notifier).upsertMessage(message);
      },
    );
  } catch (err) {
    final message = _createMessage(
      "服务异常",
      id: uuid.v4(),
      isUser: false,
      sessionId: sessionId,
      isError: true,
    );
    ref.read(messageProvider.notifier).upsertMessage(message);
    logger.e("requestChatGPT error: $err");
  } finally {
    ref.read(chatUiProvider.notifier).setRequestLoading(false);
  }
}

Message _createMessage(
  String content, {
  String? id,
  bool isUser = true,
  int? sessionId,
  bool isError = false,
}) {
  final message = Message(
    id: id ?? uuid.v4(),
    content: content,
    isUser: isUser,
    timestamp: DateTime.now(),
    sessionId: sessionId ?? 0,
    isError: isError,
  );
  return message;
}
