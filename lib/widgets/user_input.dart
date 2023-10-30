import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../injection.dart';
import '../models/message.dart';
import '../states/chat_ui_state.dart';
import '../states/message_state.dart';

class UserInput extends HookConsumerWidget {
  /// 输入框
  const UserInput({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final chatUIState = ref.watch(chatUiProvider);
    final controller = useTextEditingController();

    return TextField(
      controller: controller,
      decoration: InputDecoration(
        enabled: !chatUIState.requestLoading,
        hintText: "Type a message", // 显示在输入框的文字
        suffixIcon: IconButton(
          onPressed: () {
            if (controller.text.isNotEmpty) {
              _sendMessage(ref, controller);
            }
          },
          icon: const Icon(Icons.send),
        ),
      ),
    );
  }
}

void _sendMessage(WidgetRef ref, TextEditingController controller) {
  final content = controller.text;
  final message = Message(
    id: uuid.v4(),
    content: content,
    isUser: true,
    timestamp: DateTime.now(),
  );
  // ref.read(messageProvider.notifier).addMessage(message); // 添加消息
  ref.read(messageProvider.notifier).upsertMessage(message); // 添加消息
  controller.clear();
  _requestChatGPT(ref, content);
}

void _requestChatGPT(WidgetRef ref, String content) async {
  ref.read(chatUiProvider.notifier).setRequestLoading(true);
  try {
    // final res = await chatgpt.sendChat(content);
    // final text = res.choices.first.message?.content ?? "";
    // final message = Message(
    //   id: uuid.v4(),
    //   content: text,
    //   isUser: false,
    //   timestamp: DateTime.now(),
    // );
    // ref.read(messageProvider.notifier).addMessage(message);
    // stream 模式
    final id = uuid.v4();
    await chatgpt.streamChat(content, onSuccess: (text) {
      final message = Message(
        id: id,
        content: text,
        isUser: false,
        timestamp: DateTime.now(),
      );
      ref.read(messageProvider.notifier).upsertMessage(message);
    });
  } catch (err) {
    logger.e("requestChatGPT error: $err");
  } finally {
    ref.read(chatUiProvider.notifier).setRequestLoading(false);
  }
}
