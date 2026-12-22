import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../../providers/application/provider_service.dart';

/// 弹出自适应模型选择器（桌面端居中可搜索浮层，移动端底部半屏弹层）
Future<ModelConfigEntity?> showModelPickerSheet({
  required BuildContext context,
  required WidgetRef ref,
  String? currentModelConfigId,
  String? currentModelId,
  VoidCallback? onOpenProviderSettings,
}) async {
  final isCompact = context.isCompactLayout;
  if (isCompact) {
    return showCupertinoModalPopup<ModelConfigEntity>(
      context: context,
      builder: (popupCtx) => _ModelPickerBody(
        currentModelConfigId: currentModelConfigId,
        currentModelId: currentModelId,
        isBottomSheet: true,
        onOpenProviderSettings: () {
          Navigator.of(popupCtx).pop();
          onOpenProviderSettings?.call();
        },
      ),
    );
  }

  return showCupertinoDialog<ModelConfigEntity>(
    context: context,
    barrierDismissible: true,
    builder: (dialogCtx) => CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.of(dialogCtx).pop(),
      },
      child: Focus(
        autofocus: true,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440, maxHeight: 540),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: _ModelPickerBody(
                currentModelConfigId: currentModelConfigId,
                currentModelId: currentModelId,
                isBottomSheet: false,
                onOpenProviderSettings: () {
                  Navigator.of(dialogCtx).pop();
                  onOpenProviderSettings?.call();
                },
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _ModelPickerBody extends HookConsumerWidget {
  const _ModelPickerBody({
    this.currentModelConfigId,
    this.currentModelId,
    required this.isBottomSheet,
    this.onOpenProviderSettings,
  });

  final String? currentModelConfigId;
  final String? currentModelId;
  final bool isBottomSheet;
  final VoidCallback? onOpenProviderSettings;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = useState('');
    final tokens = context.tokens;
    final l10n = context.l10n;
    final providers = ref.watch(providerListProvider).value ?? const [];
    final enabledModels = ref.watch(enabledModelsProvider).value ?? const [];
    final providerMap = {for (final p in providers) p.id: p};

    final filtered = query.value.trim().isEmpty
        ? enabledModels
        : enabledModels.where((m) {
            final q = query.value.trim().toLowerCase();
            final pName = providerMap[m.providerId]?.name.toLowerCase() ?? '';
            return m.displayName.toLowerCase().contains(q) ||
                m.modelId.toLowerCase().contains(q) ||
                pName.contains(q);
          }).toList();

    final grouped = <String, List<ModelConfigEntity>>{};
    for (final model in filtered) {
      grouped.putIfAbsent(model.providerId, () => []).add(model);
    }

    final borderRadius = isBottomSheet
        ? const BorderRadius.vertical(top: Radius.circular(18))
        : BorderRadius.circular(AppTokens.radiusLg);

    return Container(
      constraints: BoxConstraints(
        maxHeight: isBottomSheet
            ? MediaQuery.sizeOf(context).height * 0.65
            : 500,
      ),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: borderRadius,
        border: Border.all(color: tokens.border, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(alpha: 0.2),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
              child: Row(
                children: [
                  Text(
                    l10n.selectModel,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const Spacer(),
                  if (onOpenProviderSettings != null)
                    DesktopIconButton(
                      icon: CupertinoIcons.settings,
                      size: 28,
                      iconSize: 16,
                      onTap: onOpenProviderSettings,
                    ),
                  DesktopIconButton(
                    icon: CupertinoIcons.xmark,
                    size: 28,
                    iconSize: 14.5,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            if (enabledModels.length > 4)
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: CupertinoSearchTextField(
                  autofocus: !isBottomSheet,
                  placeholder: l10n.searchModelsHint,
                  backgroundColor: tokens.surfaceSecondary,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 13),
                  placeholderStyle: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 13,
                  ),
                  onChanged: (v) => query.value = v,
                ),
              ),
            Container(height: 0.6, color: tokens.borderSubtle),
            if (enabledModels.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.noEnabledModelHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 13.5,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    if (onOpenProviderSettings != null) ...[
                      const SizedBox(height: 16),
                      CupertinoButton(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        onPressed: onOpenProviderSettings,
                        child: Text(
                          l10n.configureProviders,
                          style: TextStyle(
                            color: tokens.onAccent,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(8),
                  children: [
                    for (final entry in grouped.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
                        child: Text(
                          providerMap[entry.key]?.name ?? entry.key,
                          style: TextStyle(
                            color: tokens.textTertiary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                      for (final model in entry.value)
                        _ModelPickerRow(
                          model: model,
                          selected:
                              (currentModelConfigId != null &&
                                  model.id == currentModelConfigId) ||
                              (currentModelConfigId == null &&
                                  currentModelId != null &&
                                  model.modelId == currentModelId),
                          onTap: () => Navigator.of(context).pop(model),
                        ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModelPickerRow extends HookWidget {
  const _ModelPickerRow({
    required this.model,
    required this.selected,
    required this.onTap,
  });

  final ModelConfigEntity model;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 1.5),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? tokens.surfaceSelected
                : hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      model.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 13.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 4,
                      children: [
                        if (model.supportsReasoning)
                          _MiniBadge(
                            text: l10n.capabilityReasoning,
                            color: tokens.accent,
                          ),
                        if (model.supportsVision)
                          _MiniBadge(
                            text: l10n.capabilityVision,
                            color: tokens.textSecondary,
                          ),
                        if (model.supportsWebSearch)
                          _MiniBadge(
                            text: l10n.capabilityWebSearch,
                            color: tokens.textSecondary,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (selected)
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 15,
                  color: tokens.accent,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniBadge extends StatelessWidget {
  const _MiniBadge({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 10.5,
          fontWeight: FontWeight.w500,
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
}
