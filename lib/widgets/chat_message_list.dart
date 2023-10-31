import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../states/message_state.dart';
import 'chat_screen.dart';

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
