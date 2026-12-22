import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../injection.dart';
import '../intl.dart';
import '../models/message.dart';
import '../models/session.dart';
import '../states/chat_ui_state.dart';
import '../states/message_state.dart';
import '../states/session_state.dart';

class ChatInput extends HookConsumerWidget {
  const ChatInput({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final voiceMode = useState(false);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            minimumSize: Size.zero,
            onPressed: () => voiceMode.value = !voiceMode.value,
            child: Icon(
              voiceMode.value ? CupertinoIcons.keyboard : CupertinoIcons.mic,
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
        ? CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(vertical: 10),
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
            child: CupertinoButton.filled(
              padding: const EdgeInsets.symmetric(vertical: 10),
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
      child: CupertinoTextField(
        controller: controller,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        placeholder: AppIntl.of(context)!.chatInputHint,
        decoration: BoxDecoration(
          color: CupertinoColors.tertiarySystemBackground.resolveFrom(context),
          border: Border.all(
            color: CupertinoColors.separator.resolveFrom(context),
          ),
          borderRadius: BorderRadius.circular(20),
        ),
        suffix: Padding(
          padding: const EdgeInsets.only(right: 6),
          child: uiState.requestLoading
              ? const Padding(
                  padding: EdgeInsets.all(6),
                  child: CupertinoActivityIndicator(radius: 10),
                )
              : CupertinoButton(
                  padding: EdgeInsets.zero,
                  minimumSize: Size.zero,
                  onPressed: handleSendtext,
                  child: const Icon(
                    CupertinoIcons.arrow_up_circle_fill,
                    size: 28,
                  ),
                ),
        ),
        onSubmitted: (value) => handleSendtext(),
      ),
    );
  }
}

Future<void> _sendMessage(
  WidgetRef ref,
  TextEditingController controller,
) async {
  final content = controller.text;
  controller.clear();
  return __sendMessage(ref, content);
}

Future<void> __sendMessage(WidgetRef ref, String content) async {
  Message message = _createMessage(content);
  final uiState = ref.watch(chatUiProvider);
  var active = ref.watch(activeSessionProvider);

  var sessionId = active?.id ?? 0;
  if (sessionId <= 0) {
    active = Session(title: content, model: uiState.model);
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

  _requestChatGPT(ref, sessionId: sessionId);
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
