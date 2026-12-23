import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/database/app_database.dart';
import '../../../protocols/llm_protocol.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/desktop_popup_menu.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../application/assistant_service.dart';

/// 助手预设管理视图（嵌入设置中心的「助手预设」分区）
class AssistantsSettingsView extends ConsumerWidget {
  const AssistantsSettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final assistantsAsync = ref.watch(assistantListProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> openEditor({AssistantEntity? existing}) {
      return showCupertinoDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _AssistantEditorDialog(existing: existing),
      );
    }

    return assistantsAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CupertinoActivityIndicator()),
      ),
      error: (err, _) => Text('$err', style: TextStyle(color: tokens.danger)),
      data: (assistants) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.settingsGroupAssistants,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                CupertinoButton(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  minimumSize: const Size(34, 34),
                  onPressed: () => openEditor(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.plus,
                        size: 15,
                        color: tokens.onAccent,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        l10n.addAssistant,
                        style: TextStyle(
                          color: tokens.onAccent,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (assistants.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 28,
                ),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                  border: Border.all(color: tokens.borderSubtle, width: 0.8),
                ),
                child: Column(
                  children: [
                    Icon(
                      CupertinoIcons.sparkles,
                      size: 26,
                      color: tokens.textTertiary,
                    ),
                    const SizedBox(height: 10),
                    Text(
                      l10n.addAssistant,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      l10n.assistantDescHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 12.5,
                      ),
                    ),
                  ],
                ),
              )
            else
              for (final assistant in assistants) ...[
                _AssistantCard(
                  assistant: assistant,
                  onEdit: () => openEditor(existing: assistant),
                  onDelete: () => _confirmDelete(context, ref, assistant),
                ),
                const SizedBox(height: 10),
              ],
          ],
        );
      },
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    AssistantEntity assistant,
  ) {
    final l10n = context.l10n;
    return showCupertinoDialog<void>(
      context: context,
      builder: (dialogCtx) => CupertinoAlertDialog(
        title: Text(l10n.deleteAssistantTitle),
        content: Text(l10n.deleteAssistantMessage),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.of(dialogCtx).pop(),
            child: Text(l10n.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.of(dialogCtx).pop();
              ref.read(assistantServiceProvider).deleteAssistant(assistant.id);
            },
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
  }
}

class _AssistantCard extends StatelessWidget {
  const _AssistantCard({
    required this.assistant,
    required this.onEdit,
    required this.onDelete,
  });

  final AssistantEntity assistant;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                alignment: Alignment.center,
                child: Icon(
                  CupertinoIcons.sparkles,
                  size: 16,
                  color: tokens.accent,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      assistant.name,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (assistant.description.isNotEmpty)
                      Text(
                        assistant.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                  ],
                ),
              ),
              CupertinoButton(
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(30, 30),
                onPressed: onEdit,
                child: Icon(
                  CupertinoIcons.pencil,
                  size: 16,
                  color: tokens.textSecondary,
                ),
              ),
              CupertinoButton(
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(30, 30),
                onPressed: onDelete,
                child: Icon(
                  CupertinoIcons.trash,
                  size: 16,
                  color: tokens.danger,
                ),
              ),
            ],
          ),
          if (assistant.systemPrompt.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              assistant.systemPrompt,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tokens.textTertiary,
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AssistantEditorDialog extends HookConsumerWidget {
  const _AssistantEditorDialog({this.existing});

  final AssistantEntity? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isEditing = existing != null;

    final nameCtrl = useTextEditingController(text: existing?.name ?? '');
    final descCtrl = useTextEditingController(
      text: existing?.description ?? '',
    );
    final promptCtrl = useTextEditingController(
      text: existing?.systemPrompt ?? '',
    );
    final effort = useState(
      ThinkingEffort.fromStorage(existing?.thinkingEffort ?? 'off'),
    );

    Future<void> handleSave() async {
      if (nameCtrl.text.trim().isEmpty) {
        GomaoToast.show(context, l10n.validationRequired, isError: true);
        return;
      }
      await ref
          .read(assistantServiceProvider)
          .saveAssistant(
            id: existing?.id,
            name: nameCtrl.text,
            description: descCtrl.text,
            systemPrompt: promptCtrl.text,
            thinkingEffort: effort.value,
          );
      if (context.mounted) Navigator.of(context).pop();
    }

    return DesktopDialogShell(
      maxWidth: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                  Text(
                    isEditing ? l10n.editAssistant : l10n.addAssistant,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l10n.assistantNameLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 6),
                  CupertinoTextField(
                    controller: nameCtrl,
                    placeholder: l10n.assistantNameHint,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.assistantDescLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 6),
                  CupertinoTextField(
                    controller: descCtrl,
                    placeholder: l10n.assistantDescHint,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    l10n.systemPromptLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 6),
                  CupertinoTextField(
                    controller: promptCtrl,
                    placeholder: l10n.systemPromptHint,
                    minLines: 4,
                    maxLines: 8,
                    padding: const EdgeInsets.all(10),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: CupertinoSlidingSegmentedControl<ThinkingEffort>(
                      groupValue: effort.value,
                      onValueChanged: (v) {
                        if (v != null) effort.value = v;
                      },
                      children: {
                        ThinkingEffort.off: Text(l10n.thinkingEffortOff),
                        ThinkingEffort.low: Text(l10n.thinkingEffortLow),
                        ThinkingEffort.medium: Text(l10n.thinkingEffortMedium),
                        ThinkingEffort.high: Text(l10n.thinkingEffortHigh),
                      },
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      CupertinoButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: Text(l10n.cancel),
                      ),
                      const SizedBox(width: 8),
                      CupertinoButton(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        onPressed: handleSave,
                        child: Text(
                          l10n.save,
                          style: TextStyle(
                            color: tokens.onAccent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
  }
}
