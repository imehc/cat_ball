import 'package:flutter/material.dart';

import 'package:chatgpt/models/message.dart';

final List<Message> messages = [
  Message(content: "Hello", isUser: true, timestamp: DateTime.now()),
  Message(content: "How are you?", isUser: false, timestamp: DateTime.now()),
  Message(
      content: "Fine,Thank you. And you?",
      isUser: true,
      timestamp: DateTime.now()),
  Message(content: "I am fine.", isUser: false, timestamp: DateTime.now()),
];

class ChatScreen extends StatelessWidget {
  ChatScreen({super.key});

  final _textController = TextEditingController();

  void _sendMessage(String content) {
    final message = Message(
      content: content,
      isUser: true,
      timestamp: DateTime.now(),
    );
    messages.add(message);
    _textController.clear();
  }

  @override
  Widget build(BuildContext context) {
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
                      _sendMessage(_textController.text);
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
