import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../intl.dart';
import '../models/session.dart';

class GptModel extends HookWidget {
  final Model? active;
  final Function(Model model)? onModelChanged;
  const GptModel({
    super.key,
    required this.active,
    this.onModelChanged,
  });

  @override
  Widget build(BuildContext context) {
    final state = useState<Model>(Model.gpt3_5Turbo);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(AppIntl.of(context)!.modelSelectTitle),
        active == null
            ? DropdownButton(
                items: [Model.gpt3_5Turbo, Model.gpt4].map((e) {
                  return DropdownMenuItem(
                    value: e,
                    child: Text(e.label),
                  );
                }).toList(),
                value: state.value,
                onChanged: (Model? item) {
                  if (item == null) return;
                  state.value = item;
                  onModelChanged?.call(item);
                },
              )
            : Padding(
                padding: const EdgeInsets.all(8.0),
                child: Text(active?.label ?? ''),
              ),
      ],
    );
  }
}

/// 只能在此文件内使用
extension on Model {
  String get label {
    switch (this) {
      case Model.gpt3_5Turbo:
        return 'GPT-3.5';
      case Model.gpt4:
        return 'GPT-4';
      default:
        return value;
    }
  }
}
