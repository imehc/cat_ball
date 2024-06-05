import 'package:openai_api/openai_api.dart';

/// 当前支持的模型类型
class ChatModel {
  static const String gemini1_5Flash = 'gemini-1.5-flash-latest';
  static const String gpt3_5Turbo = Models.gpt3_5Turbo;
  static const String gpt4 = Models.gpt4;

  static List<String> get list => [
        gemini1_5Flash,
        gpt3_5Turbo,
        gpt4,
      ];
  static List<String> get gptList =>
      list.where((item) => item.startsWith("gpt")).toList();
}
