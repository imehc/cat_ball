import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

import '../intl.dart';
import 'chat_model.dart';

class GptModel extends HookWidget {
  final String? active;
  final Function(String model)? onModelChanged;
  const GptModel({super.key, required this.active, this.onModelChanged});

  @override
  Widget build(BuildContext context) {
    final state = useState<String>(ChatModel.kimi1_8);

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(AppIntl.of(context)!.modelSelectTitle),
        active == null
            ? CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                minimumSize: Size.zero,
                onPressed: () {
                  showCupertinoModalPopup<void>(
                    context: context,
                    builder: (BuildContext popupContext) =>
                        CupertinoActionSheet(
                          title: Text(AppIntl.of(context)!.modelSelectTitle),
                          actions: ChatModel.list.map((e) {
                            return CupertinoActionSheetAction(
                              isDefaultAction: e == state.value,
                              onPressed: () {
                                state.value = e;
                                onModelChanged?.call(e);
                                Navigator.of(popupContext).pop();
                              },
                              child: Text(e._label),
                            );
                          }).toList(),
                          cancelButton: CupertinoActionSheetAction(
                            onPressed: () => Navigator.of(popupContext).pop(),
                            child: Text(AppIntl.of(context)!.cancel),
                          ),
                        ),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(state.value._label),
                    const SizedBox(width: 4),
                    const Icon(CupertinoIcons.chevron_down, size: 14),
                  ],
                ),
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
