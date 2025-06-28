import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../widgets/chat_model.dart';

class ChatUiState {
  final bool requestLoading;
  final String model;
  final String? editingMessageId; // 正在编辑的消息ID
  ChatUiState({
    this.requestLoading = false, 
    this.model = ChatModel.gpt3_5Turbo,
    this.editingMessageId,
  });
}

class ChatUiStateProvider extends StateNotifier<ChatUiState> {
  ChatUiStateProvider() : super(ChatUiState());

  void setRequestLoading(bool requestLoading) {
    state = ChatUiState(
      requestLoading: requestLoading,
      model: state.model,
      editingMessageId: state.editingMessageId,
    );
  }

  set model(String model) {
    state = ChatUiState(
      requestLoading: state.requestLoading,
      model: model,
      editingMessageId: state.editingMessageId,
    );
  }

  /// 设置编辑模式
  void setEditingMessage(String? messageId) {
    state = ChatUiState(
      requestLoading: state.requestLoading,
      model: state.model,
      editingMessageId: messageId,
    );
  }
}

final chatUiProvider = StateNotifierProvider<ChatUiStateProvider, ChatUiState>(
    (ref) => ChatUiStateProvider());
