import 'package:chatgpt/widgets/chat_message_list.dart';
import 'package:flutter/material.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../models/message.dart';
import 'message_content.dart';
import 'user_input.dart';

class ChatScreen extends HookConsumerWidget {
  const ChatScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: const Text("Chat")),
      body: const Padding(
        padding: EdgeInsets.all(8.0),
        child: Column(
          children: [
            Expanded(
              child: ChatMessageList(),
            ),
            UserInput()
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
            margin: const EdgeInsets.only(right: 48),
            child: MessageContent(message: message),
          ),
        )
      ],
    );
  }
}
