import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:openai_api/openai_api.dart' show Models;

import '../intl.dart';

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
    final state = useState<String>(Models.gpt3_5Turbo);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(AppIntl.of(context)!.modelSelectTitle),
        active == null
            ? DropdownButton(
                items: [Models.gpt3_5Turbo, Models.gpt4].map((e) {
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
      case Models.gpt3_5Turbo:
        return "GPT-3.5";
      case Models.gpt4:
        return 'GPT-4';
      default:
        return this;
    }
  }
}
