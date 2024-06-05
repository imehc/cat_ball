import 'package:openai_api/openai_api.dart';

/// 当前支持的模型类型
class ChatModel {
  static const String gemini1_5Flash = 'gemini-1.5-flash';
  static const String kimi1_8 = 'moonshot-v1-8k';
  static const String gpt3_5Turbo = Models.gpt3_5Turbo;
  static const String gpt4 = Models.gpt4;

  static List<String> get list => [
        gpt3_5Turbo,
        gpt4,
        kimi1_8,
        // TODO: 由于Gemini需要单独适配，暂不支持
        // https://ai.google.dev/gemini-api/docs/get-started/tutorial?lang=dart&hl=zh-cn#streaming
        // gemini1_5Flash,
      ];
  static List<String> get gptList =>
      list.where((item) => item.startsWith("gpt")).toList();
}
