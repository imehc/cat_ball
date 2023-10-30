import 'package:openai_api/openai_api.dart';

import '../env/env.dart';

class ChatGPTService {
  final client = OpenaiClient(
    config: OpenaiConfig(
      apiKey: Env.apiKey,
      // 如果有自建OpenAI服务请设置这里，如果你自己的代理服务器不太稳定，这里可以配置为 https://openai.proxy.dev/v1
      baseUrl: Env.baseUrl,
      // 代理服务地址，比如 clashx，你可以使用 http://127.0.0.1:7890
      httpProxy: Env.httpProxy,
    ),
  );

  Future<ChatCompletionResponse> sendChat(String content) async {
    final request = ChatCompletionRequest(
      model: Models.gpt3_5Turbo,
      messages: [ChatMessage(role: ChatMessageRole.user, content: content)],
    );
    return await client.sendChatCompletion(request);
  }

  Future<dynamic> streamChat(
    String content, {
    Function(String text)? onSuccess,
  }) async {
    final request = ChatCompletionRequest(
      model: Models.gpt3_5Turbo,
      stream: true,
      messages: [ChatMessage(role: ChatMessageRole.user, content: content)],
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
}
