import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../injection.dart';
import '../intl.dart';
import '../models/message.dart';
import '../models/session.dart';
import '../states/chat_ui_state.dart';
import '../states/message_state.dart';
import '../states/session_state.dart';
import '../theme.dart';
import 'chat_model.dart';

class ChatInput extends HookConsumerWidget {
  const ChatInput({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voiceMode = useState(false);
    final chatUi = ref.watch(chatUiProvider);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          // genmini 不使用语音转文字
          if (ChatModel.gptList.contains(chatUi.model))
            IconButton(
              onPressed: () => voiceMode.value = !voiceMode.value,
              icon: Icon(
                voiceMode.value ? Icons.keyboard : Icons.keyboard_voice,
              ),
            ),
          Expanded(
            child: voiceMode.value ? const AudioInput() : const TextInput(),
          ),
        ],
      ),
    );
  }
}

class AudioInput extends HookConsumerWidget {
  const AudioInput({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recording = useState(false);
    final transcripting = useState(false);
    final uiState = ref.watch(chatUiProvider);

    return transcripting.value || uiState.requestLoading
        ? ElevatedButton(
            onPressed: null,
            child: Text(
              transcripting.value
                  ? AppIntl.of(context)!.transcriptingLabel
                  : AppIntl.of(context)!.loading,
            ),
          )
        : GestureDetector(
            onLongPressStart: (details) {
              recording.value = true;
              recorder.start();
            },
            onLongPressEnd: (details) async {
              recording.value = false;
              final path = await recorder.stop();
              if (path != null) {
                try {
                  transcripting.value = true;
                  final text = await chatService.speechToText(path);
                  transcripting.value = false;
                  if (text.trim().isNotEmpty) {
                    __sendMessage(ref, text);
                  }
                } catch (err) {
                  logger.e("err: $err");
                  transcripting.value = false;
                }
              }
            },
            onLongPressCancel: () {
              recording.value = false;
              recorder.stop();
            },
            child: ElevatedButton(
              onPressed: () {},
              child: Text(
                recording.value
                    ? AppIntl.of(context)!.recording
                    : AppIntl.of(context)!.holdingToSpeakLabel,
              ),
            ),
          );
  }
}

class TextInput extends HookConsumerWidget {
  /// 输入框
  const TextInput({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final uiState = ref.watch(chatUiProvider);

    void handleSendtext() {
      // 这里处理发送事件
      if (controller.text.trim().isNotEmpty) {
        _sendMessage(ref, controller);
      }
    }

    return SizedBox(
      height: 40,
      child: TextField(
        controller: controller,
        decoration: InputDecoration(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
          ),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          hintText: AppIntl.of(context)!.chatInputHint, // 显示在输入框的文字
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide(
              color: isDarkMode(context)
                  ? Theme.of(context).primaryColorDark
                  : Theme.of(context).primaryColor,
            ),
          ),
          suffixIcon: SizedBox(
            width: 40,
            child: uiState.requestLoading
                ? const Center(
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : IconButton(
                    onPressed: handleSendtext,
                    icon: const Icon(Icons.send),
                  ),
          ),
        ),
        onSubmitted: (value) => handleSendtext(),
      ),
    );
  }
}

_sendMessage(WidgetRef ref, TextEditingController controller) async {
  final content = controller.text;
  controller.clear();
  return __sendMessage(ref, content);
}

__sendMessage(WidgetRef ref, String content) async {
  Message message = _createMessage(content);
  final uiState = ref.watch(chatUiProvider);
  var active = ref.watch(activeSessionProvider);

  var sessionId = active?.id ?? 0;
  if (sessionId <= 0) {
    active = Session(title: content, model: uiState.model);
    // final id = await db.sessionDao.upsertSession(active);
    active = await ref
        .read(sessionStateNotifierProvider.notifier)
        .upsertSession(active);
    sessionId = active.id!;
    ref
        .read(sessionStateNotifierProvider.notifier)
        .setActiveSession(active.copyWith(id: sessionId));
  }

  ref.read(messageProvider.notifier).upsertMessage(
        message.copyWith(sessionId: sessionId),
      ); // 添加消息

  _requestChatGPT(ref, sessionId: sessionId);
}

void _requestChatGPT(
  WidgetRef ref, {
  int? sessionId,
}) async {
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
        final message =
            _createMessage(text, id: id, isUser: false, sessionId: sessionId);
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
