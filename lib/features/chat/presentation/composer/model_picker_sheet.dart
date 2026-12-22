import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../providers/application/provider_service.dart';

/// 弹出自适应模型选择器（桌面端居中浮层卡片，移动端底部半屏弹层）
///
/// 展示全部已启用的服务商及模型，附带能力徽标（思考/视觉/联网），
/// 支持在新建会话前或对话中途随时无缝切换模型。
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
    builder: (dialogCtx) => Center(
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
  );
}

class _ModelPickerBody extends ConsumerWidget {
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
    final tokens = context.tokens;
    final l10n = context.l10n;
    final providers = ref.watch(providerListProvider).value ?? const [];
    final enabledModels = ref.watch(enabledModelsProvider).value ?? const [];
    final providerMap = {for (final p in providers) p.id: p};

    // 按所属服务商分组展示模型，保持服务商原有排序
    final grouped = <String, List<ModelConfigEntity>>{};
    for (final model in enabledModels) {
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
              padding: const EdgeInsets.fromLTRB(16, 14, 10, 10),
              child: Row(
                children: [
                  Text(
                    l10n.selectModel,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const Spacer(),
                  if (onOpenProviderSettings != null)
                    CupertinoButton(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      minimumSize: const Size(30, 30),
                      onPressed: onOpenProviderSettings,
                      child: Icon(
                        CupertinoIcons.settings,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                    ),
                  CupertinoButton(
                    padding: const EdgeInsets.all(4),
                    minimumSize: const Size(30, 30),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Icon(
                      CupertinoIcons.xmark_circle_fill,
                      size: 20,
                      color: tokens.textTertiary,
                    ),
                  ),
                ],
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
                        fontSize: 14,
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
                          vertical: 10,
                        ),
                        onPressed: onOpenProviderSettings,
                        child: Text(
                          l10n.configureProviders,
                          style: TextStyle(
                            color: tokens.onAccent,
                            fontSize: 14,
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
                  padding: const EdgeInsets.all(10),
                  children: [
                    for (final entry in grouped.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                        child: Text(
                          providerMap[entry.key]?.name ?? entry.key,
                          style: TextStyle(
                            color: tokens.textTertiary,
                            fontSize: 12,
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

class _ModelPickerRow extends StatelessWidget {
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
    final tokens = context.tokens;
    final l10n = context.l10n;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? tokens.surfaceSelected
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
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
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
                size: 16,
                color: tokens.accent,
              ),
          ],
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
