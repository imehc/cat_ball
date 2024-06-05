import 'package:google_generative_ai/google_generative_ai.dart';
import 'package:flutter_tiktoken/flutter_tiktoken.dart';
import 'package:openai_api/openai_api.dart' hide Content;

import '../injection.dart';
import '../models/message.dart';
import '../states/settings_state.dart';
import '../widgets/chat_model.dart';

class ChatService {
  final chatgptClient = OpenaiClient(
    config: OpenaiConfig(
      apiKey: '',
    ),
  );

  late Settings settings;

  /// 获取配置
  loadConfig() async {
    settings = await Settings.load();
    chatgptClient.updateConfig(chatgptClient.config.copyWith(
      apiKey: settings.apiKey,
      // 镜像站 https://openai.mignsin.workers.dev
      baseUrl: settings.baseUrl,
      // http://127.0.0.1:7890
      httpProxy: settings.httpProxy,
    ));
  }

  /// 发送信息
  Future<ChatCompletionResponse> sendChat(String content) async {
    final request = ChatCompletionRequest(
      model: Models.gpt3_5Turbo,
      messages: [
        ChatMessage(
          content: content,
          role: ChatMessageRole.user,
        ),
      ],
    );
    return await chatgptClient.sendChatCompletion(request);
  }

  /// 流发送信息
  /// TODO: 支持识别图片
  Future streamChat(
    List<Message> messages, {
    Function(String text)? onSuccess,
    String model = Models.gpt3_5Turbo,
  }) async {
    logger.e(
      "key: ${settings.apiKey}, model: $model",
    );
    switch (model) {
      case ChatModel.gemini1_5Flash:
        {
          if (settings.apiKey == null) {
            logger.e('There should be a Gemini Api key');
            throw Exception('There should be a Gemini Api key');
          }
          final geminiClient =
              GenerativeModel(model: model, apiKey: settings.apiKey!);

          /// 获取最后一条信息，因为只有发送才会触发，所以必定是用户
          final lastItem = messages.last;
          messages.removeLast();
          final contents = messages
              .map(
                (item) => item.isUser
                    ? Content.text(item.content)
                    : Content.model(
                        [
                          TextPart(item.content),
                        ],
                      ),
              )
              .toList();
          final content = Content.text(lastItem.content);
          final chat = geminiClient.startChat(history: contents);
          final response = chat.sendMessageStream(content);
          await for (final chunk in response) {
            logger.w(chunk.text);
          }
          // TODO: 处理返回后数据
          break;
        }
      default:
        {
          final request = ChatCompletionRequest(
            model: model,
            stream: true,
            messages: messages.toChatMessages().limitMessagesWithChatGPT(),
          );
          return await chatgptClient.sendChatCompletionStream(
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
  }

  Future<String> speechToText(String path) async {
    final res = await chatgptClient
        .createTranscription(TranscriptionRequest(file: path));
    logger.t(res);
    return res.text;
  }
}

final maxTokens = {
  ChatModel.gpt3_5Turbo: 4096,
  ChatModel.gpt4: 8192,
  ChatModel.gemini1_5Flash: 8192,
};

/// 处理chatgptToken
extension on List<ChatMessage> {
  List<ChatMessage> limitMessagesWithChatGPT(
      {String model = Models.gpt3_5Turbo}) {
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

extension on OpenaiConfig {
  OpenaiConfig copyWith({
    String? apiKey,
    String? baseUrl,
    String? httpProxy,
  }) {
    return OpenaiConfig(
      apiKey: apiKey ?? this.apiKey,
      baseUrl: baseUrl ?? this.baseUrl,
      httpProxy: httpProxy ?? this.httpProxy,
    );
  }
}
