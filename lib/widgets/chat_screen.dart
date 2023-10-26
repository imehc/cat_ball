import 'package:flutter/material.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../models/message.dart';
import '../states/message_state.dart';

class ChatScreen extends HookConsumerWidget {
  ChatScreen({super.key});

  final _textController = TextEditingController();

  void _sendMessage(WidgetRef ref, String content) {
    // 增加WidgetRef
    final message = Message(
      content: content,
      isUser: true,
      timestamp: DateTime.now(),
    );
    ref.read(messageProvider.notifier).addMessage(message);
    _textController.clear();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final messages = ref.watch(messageProvider); // 获取数据

    return Scaffold(
      appBar: AppBar(title: const Text("Chat")),
      body: Padding(
        padding: const EdgeInsets.all(8.0),
        child: Column(
          children: [
            Expanded(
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
      children: [
        CircleAvatar(
          backgroundColor: message.isUser ? Colors.blue : Colors.grey,
          child: Text(message.isUser ? "A" : "GPT"),
        ),
        const SizedBox(width: 8),
        Text(message.content),
      ],
    );
  }
}
