import 'package:chatgpt/models/session.dart';
import 'package:chatgpt/states/session_state.dart';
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

void _sendMessage(WidgetRef ref, TextEditingController controller) async {
  final content = controller.text;
  final message = _createMessage(content);

  var active = ref.watch(activeSessionProvider);
  var sessionId = active?.id ?? 0;
  if (sessionId <= 0) {
    active = Session(title: content);
    active = await ref
        .read(sessionStateNotifierProvider.notifier)
        .upsertSession(active);
    sessionId = active.id!;
    ref
        .read(sessionStateNotifierProvider.notifier)
        .setActiveSession(active.copyWith(id: sessionId));
  }
  ref
      .read(messageProvider.notifier)
      .upsertMessage(message.copyWith(sessionId: sessionId)); // 添加消息
  controller.clear();
  _requestChatGPT(ref, content, sessionId: sessionId);
}

void _requestChatGPT(
  WidgetRef ref,
  String content, {
  int? sessionId,
}) async {
  ref.read(chatUiProvider.notifier).setRequestLoading(true);
  try {
    final id = uuid.v4();
    await chatgpt.streamChat(content, onSuccess: (text) {
      final message =
          _createMessage(text, id: id, isUser: false, sessionId: sessionId);
      ref.read(messageProvider.notifier).upsertMessage(message);
    });
  } catch (err) {
    logger.e("requestChatGPT error: $err");
  } finally {
    ref.read(chatUiProvider.notifier).setRequestLoading(false);
  }
}

Message _createMessage(String content,
    {String? id, bool isUser = true, int? sessionId}) {
  final message = Message(
    id: id ?? uuid.v4(),
    content: content,
    isUser: isUser,
    timestamp: DateTime.now(),
    sessionId: sessionId ?? 0,
  );
  return message;
}
