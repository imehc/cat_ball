import 'package:cupertino_ui/cupertino_ui.dart';

import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../states/chat_ui_state.dart';
import '../states/session_state.dart';
import 'chat_gpt_model.dart';
import 'chat_message_list.dart';
import 'chat_input.dart';

class ChatScreen extends HookConsumerWidget {
  const ChatScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeSession = ref.watch(activeSessionProvider);

    return Container(
      padding: const EdgeInsets.all(8.0),
      child: Column(
        children: [
          GptModel(
            active: activeSession?.model,
            onModelChanged: (model) {
              ref.read(chatUiProvider.notifier).model = model;
            },
          ),
          const Expanded(child: ChatMessageListWidget()),
          Container(
            height: 0.5,
            margin: const EdgeInsets.symmetric(vertical: 8),
            color: CupertinoColors.separator.resolveFrom(context),
          ),
          const ChatInput(),
        ],
      ),
    );
  }
}
