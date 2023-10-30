import 'package:chatgpt/states/chat_ui_state.dart';
import 'package:flutter/material.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../injection.dart';
import '../models/message.dart';
import '../states/message_state.dart';

class ChatScreen extends HookConsumerWidget {
  ChatScreen({super.key});

  final _textController = TextEditingController();

  void _requestChatGPT(WidgetRef ref, String content) async {
    ref.read(chatUiProvider.notifier).setRequestLoading(true);
    try {
      final res = await chatgpt.sendChat(content);
      final text = res.choices.first.message?.content ?? "";
      final message =
          Message(content: text, isUser: false, timestamp: DateTime.now());
      ref.read(messageProvider.notifier).addMessage(message);
    } catch (err) {
      logger.e("requestChatGPT error: $err");
    } finally {
      ref.read(chatUiProvider.notifier).setRequestLoading(false);
    }
  }

  void _sendMessage(WidgetRef ref, String content) {
    // 增加WidgetRef
    final message = Message(
      content: content,
      isUser: true,
      timestamp: DateTime.now(),
    );
    ref.read(messageProvider.notifier).addMessage(message);
    _textController.clear();
    _requestChatGPT(ref, content);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(messageProvider); // 获取数据
    final chatUiState = ref.watch(chatUiProvider);

    return Scaffold(
      appBar: AppBar(title: const Text("Chat")),
      body: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          children: [
            Expanded(
              // 消息聊天列表
              child: ListView.separated(
                itemBuilder: (context, index) =>
                    MessageItem(message: messages[index]),
                separatorBuilder: (context, index) =>
                    const Divider(height: 16), // 分割线样式
                itemCount: messages.length,
              ),
            ),
            TextField(
              controller: _textController,
              decoration: InputDecoration(
                enabled: !chatUiState.requestLoading,
                hintText: "Type a message", // 显示在输入框的文字
                suffixIcon: IconButton(
                  onPressed: () {
                    if (_textController.text.isNotEmpty) {
                      _sendMessage(ref, _textController.text);
                    }
                  },
                  icon: const Icon(Icons.send),
                ),
              ),
            ),
          ],
        ),
      ),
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
            margin: const EdgeInsets.only(top: 12),
            child: Text(message.content),
          ),
        )
      ],
    );
  }
}
