import 'package:dart_openai/dart_openai.dart';

import 'dart:io';

import 'package:tiktoken/tiktoken.dart';

import '../injection.dart';
import '../models/message.dart';
import '../states/settings_state.dart';
import '../widgets/chat_model.dart';

class ChatService {
  late Settings settings;

  /// 获取配置
  Future<void> loadConfig() async {
    settings = await Settings.load();
    OpenAI.apiKey = settings.apiKey!;
    if (settings.baseUrl?.isNotEmpty ?? false) {
      OpenAI.baseUrl = settings.baseUrl!;
    }
  }

  /// 发送信息
  Future<OpenAIChatCompletionModel> sendChat(String content) async {
    final response = await OpenAI.instance.chat.create(
      model: ChatModel.kimi1_8,
      messages: [
        OpenAIChatCompletionChoiceMessageModel(
          content: [
            OpenAIChatCompletionChoiceMessageContentItemModel.text(content),
          ],
          role: OpenAIChatMessageRole.user,
        ),
      ],
    );
    return response;
  }

  /// 流发送信息
  /// TODO: 支持识别图片
  Future streamChat(
    List<Message> messages, {
    Function(String text)? onSuccess,
    String model = ChatModel.kimi1_8,
  }) async {
    final stream = OpenAI.instance.chat.createStream(
      model: model,
      messages: messages.toChatMessages().limitMessagesWithChatGPT(),
    );

    await for (final chunk in stream) {
      final textList = chunk.choices.first.delta.content;
      if (textList != null && textList.isNotEmpty) {
        String text = "";
        for (final item in textList) {
          final t = item?.text;
          if (t != null && t.isNotEmpty) {
            text = t;
            break;
          }
        }
        if (text.isNotEmpty) {
          onSuccess?.call(text);
        }
      }
    }
  }

  Future<String> speechToText(String path) async {
    final response = await OpenAI.instance.audio.createTranscription(
      file: File(path),
      model: "whisper-1",
    );
    logger.t(response.text);
    return response.text;
  }
}

final maxTokens = {
  ChatModel.gpt3_5Turbo: 4096,
  ChatModel.gpt4: 8192,
  ChatModel.kimi1_8: 8192,
  // ChatModel.gemini1_5Flash: 8192,
};

/// 处理chatgptToken
extension on List<OpenAIChatCompletionChoiceMessageModel> {
  List<OpenAIChatCompletionChoiceMessageModel> limitMessagesWithChatGPT({
    String model = ChatModel.kimi1_8,
  }) {
    assert(maxTokens[model] != null, 'Model not supported');
    var messages = <OpenAIChatCompletionChoiceMessageModel>[];
    final encoding = getEncoding('cl100k_base'); // 使用 cl100k_base 编码
    final maxToken = maxTokens[model]!;
    int count = 0;
    if (isEmpty) return messages;
    for (var i = length - 1; i >= 0; i--) {
      final m = this[i];
      // 只处理文本内容
      final text = m.content?.first.text ?? '';
      final tokens = encoding.encode(m.role.toString() + text);
      count = count + tokens.length;
      if (count <= maxToken) {
        messages.insert(0, m);
      }
    }
    return messages;
  }
}

extension on List<Message> {
  List<OpenAIChatCompletionChoiceMessageModel> toChatMessages() {
    return map(
      (e) => OpenAIChatCompletionChoiceMessageModel(
        content: [
          OpenAIChatCompletionChoiceMessageContentItemModel.text(e.content),
        ],
        role: e.isUser
            ? OpenAIChatMessageRole.user
            : OpenAIChatMessageRole.system,
      ),
    ).toList();
  }
}
