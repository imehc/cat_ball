import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../intl.dart';
import 'chat_model.dart';

class GptModel extends HookWidget {
  final String? active;
  final Function(String model)? onModelChanged;
  const GptModel({
    super.key,
    required this.active,
    this.onModelChanged,
  });

  @override
  Widget build(BuildContext context) {
    final state = useState<String>(ChatModel.gpt3_5Turbo);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(AppIntl.of(context)!.modelSelectTitle),
        active == null
            ? DropdownButton(
                items: ChatModel.list.map((e) {
                  return DropdownMenuItem(
                    value: e,
                    child: Text(e._label),
                  );
                }).toList(),
                value: state.value,
                onChanged: (String? item) {
                  if (item == null) return;
                  state.value = item;
                  onModelChanged?.call(item);
                },
              )
            : Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(active?._label ?? ''),
              ),
      ],
    );
  }
}

/// 模型类型名称显示
extension on String {
  String get _label {
    switch (this) {
      case ChatModel.gpt3_5Turbo:
        return "GPT-3.5";
      case ChatModel.gpt4:
        return 'GPT-4';
      case ChatModel.gemini1_5Flash:
        return 'Gemini-1.5';
      case ChatModel.kimi1_8:
        return 'Kimi-1.8';
      default:
        return this;
    }
  }
}
