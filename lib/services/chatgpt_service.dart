import 'package:flutter_tiktoken/flutter_tiktoken.dart';
import 'package:openai_api/openai_api.dart';

import '../env/env.dart';
import '../injection.dart';
import '../models/message.dart';
import '../models/session.dart';

class ChatGPTService {
  final client = OpenaiClient(
    config: OpenaiConfig(
      apiKey: Env.apiKey,
      baseUrl: Env.baseUrl,
      httpProxy: Env.httpProxy,
    ),
  );

  Future<ChatCompletionResponse> sendChat(String content) async {
    final request =
        ChatCompletionRequest(model: Model.gpt3_5Turbo.value, messages: [
      ChatMessage(
        content: content,
        role: ChatMessageRole.user,
      )
    ]);
    return await client.sendChatCompletion(request);
  }

  Future streamChat(
    List<Message> messages, {
    Function(String text)? onSuccess,
    String model = Models.gpt3_5Turbo,
  }) async {
    final request = ChatCompletionRequest(
      model: model,
      stream: true,
      messages: messages.toChatMessages().limitMessages(),
    );
    return await client.sendChatCompletionStream(
      request,
      onSuccess: (p0) {
        final text = p0.choices.first.delta?.content;
        if (text != null) {
          onSuccess?.call(text);
        }
      },
    );
  }

  Future<String> speechToText(String path) async {
    final res =
        await client.createTrascription(TranscriptionRequest(file: path));
    logger.t(res);
    return res.text;
  }
}

final maxTokens = {
  Models.gpt3_5Turbo: 4096,
  Models.gpt4: 8192,
};

extension on List<ChatMessage> {
  List<ChatMessage> limitMessages({String model = Models.gpt3_5Turbo}) {
    assert(maxTokens[model] != null, 'Model not supported');
    var messages = <ChatMessage>[];
    final encoding = encodingForModel(model);
    final maxToken = maxTokens[model]!;
    var count = 0;
    if (isEmpty) return messages;
    for (var i = length - 1; i >= 0; i--) {
      final m = this[i];
      count = count + encoding.encode(m.role.toString() + m.content!).length;
      if (count <= maxToken) {
        messages.insert(0, m);
      }
    }
    return messages;
  }
}

extension on List<Message> {
  List<ChatMessage> toChatMessages() {
    return map(
      (e) => ChatMessage(
        content: e.content,
        role: e.isUser ? ChatMessageRole.user : ChatMessageRole.assistant,
      ),
    ).toList();
  }
}
