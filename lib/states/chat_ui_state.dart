import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../widgets/chat_model.dart';

class ChatUiState {
  final bool requestLoading;
  final String model;
  ChatUiState(
      {this.requestLoading = false, this.model = ChatModel.gpt3_5Turbo});
}

class ChatUiStateProvider extends StateNotifier<ChatUiState> {
  ChatUiStateProvider() : super(ChatUiState());

  void setRequestLoading(bool requestLoading) {
    state = ChatUiState(requestLoading: requestLoading);
  }

  set model(String model) {
    state = ChatUiState(model: model);
  }
}

final chatUiProvider = StateNotifierProvider<ChatUiStateProvider, ChatUiState>(
    (ref) => ChatUiStateProvider());
