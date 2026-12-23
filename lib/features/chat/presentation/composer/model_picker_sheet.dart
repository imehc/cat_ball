import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../../app/theme/app_tokens.dart';
import '../../../../core/database/app_database.dart';
import '../../../../shared/extensions/context_extensions.dart';
import '../../../../shared/widgets/desktop_popup_menu.dart';
import '../../../providers/application/provider_service.dart';

/// 弹出自适应模型选择器：
/// - 桌面端传入 [anchorKey] 时直接以原生风格锚点下拉框弹出（贴合输入区或顶栏按钮，无厚重遮罩）；
/// - 移动端保持底部半屏弹层体验。
Future<ModelConfigEntity?> showModelPickerSheet({
  required BuildContext context,
  required WidgetRef ref,
  String? currentModelConfigId,
  String? currentModelId,
  GlobalKey? anchorKey,
  bool preferAbove = false,
  bool alignRight = false,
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
        isDropdown: false,
        onOpenProviderSettings: () {
          Navigator.of(popupCtx).pop();
          onOpenProviderSettings?.call();
        },
      ),
    );
  }

  // 桌面端锚点下拉框
  if (anchorKey != null) {
    final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.attached) {
      final screenSize = MediaQuery.sizeOf(context);
      final anchorRect = box.localToGlobal(Offset.zero) & box.size;
      const menuWidth = 310.0;
      const gap = 6.0;

      final spaceBelow = screenSize.height - anchorRect.bottom - 16;
      final spaceAbove = anchorRect.top - 16;
      final openAbove = preferAbove
          ? (spaceAbove >= 160 || spaceAbove >= spaceBelow)
          : (spaceBelow < 260 && spaceAbove > spaceBelow);

      var left = alignRight
          ? anchorRect.right - menuWidth
          : anchorRect.left;
      left = left.clamp(
        12.0,
        (screenSize.width - menuWidth - 12.0).clamp(12.0, screenSize.width),
      );

      final double? top = openAbove ? null : anchorRect.bottom + gap;
      final double? bottom = openAbove
          ? screenSize.height - anchorRect.top + gap
          : null;
      final maxHeight =
          (openAbove
                  ? anchorRect.top - gap - 14
                  : screenSize.height - anchorRect.bottom - gap - 14)
              .clamp(180.0, 420.0);

      return showGeneralDialog<ModelConfigEntity>(
        context: context,
        barrierDismissible: true,
        barrierLabel: 'Dismiss model dropdown',
        barrierColor: CupertinoColors.transparent,
        transitionDuration: const Duration(milliseconds: 115),
        pageBuilder: (dialogCtx, _, _) {
          return CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(dialogCtx).pop(),
            },
            child: Focus(
              autofocus: true,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: () => Navigator.of(dialogCtx).pop(),
                      onSecondaryTap: () => Navigator.of(dialogCtx).pop(),
                    ),
                  ),
                  Positioned(
                    left: left,
                    top: top,
                    bottom: bottom,
                    child: SizedBox(
                      width: menuWidth,
                      child: _ModelPickerBody(
                        currentModelConfigId: currentModelConfigId,
                        currentModelId: currentModelId,
                        isBottomSheet: false,
                        isDropdown: true,
                        maxDropdownHeight: maxHeight,
                        onOpenProviderSettings: () {
                          Navigator.of(dialogCtx).pop();
                          onOpenProviderSettings?.call();
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
        transitionBuilder: (_, animation, _, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
              alignment: openAbove
                  ? (alignRight ? Alignment.bottomRight : Alignment.bottomLeft)
                  : (alignRight ? Alignment.topRight : Alignment.topLeft),
              child: child,
            ),
          );
        },
      );
    }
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
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 520),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: _ModelPickerBody(
                currentModelConfigId: currentModelConfigId,
                currentModelId: currentModelId,
                isBottomSheet: false,
                isDropdown: false,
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
    required this.isDropdown,
    this.maxDropdownHeight = 400,
    this.onOpenProviderSettings,
  });

  final String? currentModelConfigId;
  final String? currentModelId;
  final bool isBottomSheet;
  final bool isDropdown;
  final double maxDropdownHeight;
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
        : BorderRadius.circular(
            isDropdown ? AppTokens.radiusMd : AppTokens.radiusLg,
          );

    return Container(
      constraints: BoxConstraints(
        maxHeight: isBottomSheet
            ? MediaQuery.sizeOf(context).height * 0.65
            : isDropdown
            ? maxDropdownHeight
            : 500,
      ),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: borderRadius,
        border: Border.all(color: tokens.border, width: 0.85),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.44 : 0.14,
            ),
            blurRadius: isDropdown ? 22 : 26,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        bottom: isBottomSheet,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isDropdown)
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
                padding: EdgeInsets.fromLTRB(
                  isDropdown ? 8 : 12,
                  isDropdown ? 8 : 0,
                  isDropdown ? 8 : 12,
                  8,
                ),
                child: CupertinoSearchTextField(
                  autofocus: !isBottomSheet,
                  placeholder: l10n.searchModelsHint,
                  backgroundColor: tokens.surfaceSecondary,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 12.5),
                  placeholderStyle: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 12.5,
                  ),
                  onChanged: (v) => query.value = v,
                ),
              ),
            if (!isDropdown || enabledModels.length > 4)
              Container(height: 0.6, color: tokens.borderSubtle),
            if (enabledModels.isEmpty)
              Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.noEnabledModelHint,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 13,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    if (onOpenProviderSettings != null) ...[
                      const SizedBox(height: 14),
                      CupertinoButton(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        onPressed: onOpenProviderSettings,
                        child: Text(
                          l10n.configureProviders,
                          style: TextStyle(
                            color: tokens.onAccent,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              )
            else ...[
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.all(isDropdown ? 5 : 8),
                  children: [
                    for (final entry in grouped.entries) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 3),
                        child: Text(
                          providerMap[entry.key]?.name ?? entry.key,
                          style: TextStyle(
                            color: tokens.textTertiary,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                      for (final model in entry.value)
                        _ModelPickerRow(
                          model: model,
                          compact: isDropdown,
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
              if (isDropdown && onOpenProviderSettings != null) ...[
                Container(height: 0.6, color: tokens.borderSubtle),
                _DropdownFooterAction(
                  label: l10n.configureProviders,
                  onTap: onOpenProviderSettings!,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _DropdownFooterAction extends HookWidget {
  const _DropdownFooterAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    return Padding(
      padding: const EdgeInsets.all(5),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => hovered.value = true,
        onExit: (_) => hovered.value = false,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: hovered.value
                  ? tokens.surfaceHover
                  : CupertinoColors.transparent,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Row(
              children: [
                Icon(
                  CupertinoIcons.settings,
                  size: 13.5,
                  color: tokens.textSecondary,
                ),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),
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
    this.compact = false,
  });

  final ModelConfigEntity model;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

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
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: compact ? 6.5 : 8,
          ),
          decoration: BoxDecoration(
            color: selected
                ? tokens.surfaceSelected
                : hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(7),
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
                        fontSize: compact ? 13 : 13.5,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (model.supportsReasoning ||
                        model.supportsVision ||
                        model.supportsWebSearch) ...[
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
                  ],
                ),
              ),
              if (selected)
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 14.5,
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
          fontSize: 10,
          fontWeight: FontWeight.w500,
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
}
