import 'dart:async';

import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/application/conversation_providers.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/model_brand_icon.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// 弹出自适应模型选择器：
/// - 桌面端传入 [anchorKey] 时以多级级联悬浮卡片弹出（一级模型列表 → 悬浮侧边详情/参数卡 → 思考强度 / 上下文窗口子菜单）；
/// - 移动端保持底部半屏弹层体验（内置紧凑思考强度与上下文窗口配置）。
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
      builder: (popupCtx) => _ModelPickerSheetBody(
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

  // 桌面端锚点级联下拉框（参考主流多级悬浮卡片布局）
  if (anchorKey != null) {
    final box = anchorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.attached) {
      final screenSize = MediaQuery.sizeOf(context);
      final anchorRect = box.localToGlobal(Offset.zero) & box.size;
      const menuWidth = 304.0;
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
              .clamp(200.0, 440.0);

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
              child: _CascadingModelPickerOverlay(
                currentModelConfigId: currentModelConfigId,
                currentModelId: currentModelId,
                rootLeft: left,
                rootTop: top,
                rootBottom: bottom,
                rootWidth: menuWidth,
                rootMaxHeight: maxHeight,
                screenSize: screenSize,
                onSelectModel: (model) => Navigator.of(dialogCtx).pop(model),
                onDismiss: () => Navigator.of(dialogCtx).pop(),
                onOpenProviderSettings: onOpenProviderSettings == null
                    ? null
                    : () {
                        Navigator.of(dialogCtx).pop();
                        onOpenProviderSettings();
                      },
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
            constraints: const BoxConstraints(maxWidth: 420, maxHeight: 540),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: _ModelPickerSheetBody(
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

enum _ModelParamSubmenuKind { thinkingEffort, contextWindow }

/// 桌面端三级级联模型选择悬浮层：
/// 1. 主列表：按服务商分组的模型清单；
/// 2. 侧边详情与参数卡：悬浮于模型行一侧，展示模型摘要、思考强度与上下文窗口；
/// 3. 三级选项子菜单：悬浮于思考强度 / 上下文窗口行旁，勾选即生效。
class _CascadingModelPickerOverlay extends ConsumerStatefulWidget {
  const _CascadingModelPickerOverlay({
    required this.currentModelConfigId,
    required this.currentModelId,
    required this.rootLeft,
    required this.rootTop,
    required this.rootBottom,
    required this.rootWidth,
    required this.rootMaxHeight,
    required this.screenSize,
    required this.onSelectModel,
    required this.onDismiss,
    this.onOpenProviderSettings,
  });

  final String? currentModelConfigId;
  final String? currentModelId;
  final double rootLeft;
  final double? rootTop;
  final double? rootBottom;
  final double rootWidth;
  final double rootMaxHeight;
  final Size screenSize;
  final ValueChanged<ModelConfigEntity> onSelectModel;
  final VoidCallback onDismiss;
  final VoidCallback? onOpenProviderSettings;

  @override
  ConsumerState<_CascadingModelPickerOverlay> createState() =>
      _CascadingModelPickerOverlayState();
}

class _CascadingModelPickerOverlayState
    extends ConsumerState<_CascadingModelPickerOverlay> {
  final GlobalKey _rootMenuKey = GlobalKey();
  final GlobalKey _detailCardKey = GlobalKey();

  String _searchQuery = '';
  ModelConfigEntity? _hoveredModel;
  Rect? _hoveredRowRect;
  _ModelParamSubmenuKind? _activeSubmenu;
  Rect? _activeSubmenuRowRect;
  Timer? _hideDetailTimer;
  Timer? _hideSubmenuTimer;

  @override
  void dispose() {
    _hideDetailTimer?.cancel();
    _hideSubmenuTimer?.cancel();
    super.dispose();
  }

  Rect _resolveRect(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  void _cancelAllHideTimers() {
    _hideDetailTimer?.cancel();
    _hideDetailTimer = null;
    _hideSubmenuTimer?.cancel();
    _hideSubmenuTimer = null;
  }

  void _onHoverModelRow(ModelConfigEntity model, Rect rowRect) {
    _cancelAllHideTimers();
    if (_hoveredModel?.id != model.id || _hoveredRowRect != rowRect) {
      setState(() {
        _hoveredModel = model;
        _hoveredRowRect = rowRect;
        if (_hoveredModel?.id != model.id) {
          _activeSubmenu = null;
          _activeSubmenuRowRect = null;
        }
      });
    }
  }

  void _scheduleCloseDetail() {
    _hideDetailTimer?.cancel();
    _hideDetailTimer = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      setState(() {
        _hoveredModel = null;
        _hoveredRowRect = null;
        _activeSubmenu = null;
        _activeSubmenuRowRect = null;
      });
    });
  }

  void _openParamSubmenu(_ModelParamSubmenuKind kind, Rect rowRect) {
    _cancelAllHideTimers();
    setState(() {
      _activeSubmenu = kind;
      _activeSubmenuRowRect = rowRect;
    });
  }

  void _scheduleCloseSubmenu() {
    _hideSubmenuTimer?.cancel();
    _hideSubmenuTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted) return;
      setState(() {
        _activeSubmenu = null;
        _activeSubmenuRowRect = null;
      });
    });
  }

  Future<void> _applyModelAndParams({
    required ModelConfigEntity targetModel,
    required ConversationEntity? activeConversation,
    required ConversationParameters nextParams,
  }) async {
    final ctrl = ref.read(chatControllerProvider.notifier);
    if (widget.currentModelConfigId != targetModel.id) {
      await ctrl.selectModel(targetModel.id);
    }
    await ctrl.updateConversationSettings(
      conversationId: activeConversation?.id,
      parameters: nextParams,
    );
  }

  String _thinkingLabel(BuildContext context, ThinkingEffort effort) {
    final l10n = context.l10n;
    return switch (effort) {
      ThinkingEffort.off => l10n.thinkingEffortOff,
      ThinkingEffort.low => l10n.thinkingEffortLow,
      ThinkingEffort.medium => l10n.thinkingEffortMedium,
      ThinkingEffort.high => l10n.thinkingEffortHigh,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final providers = ref.watch(providerListProvider).value ?? const [];
    final enabledModels = ref.watch(enabledModelsProvider).value ?? const [];
    final activeConversation = ref.watch(activeConversationProvider).value;
    final draft = ref.watch(chatDraftProvider);
    final providerMap = {for (final p in providers) p.id: p};

    final currentParams = activeConversation != null
        ? ConversationParameters.fromJsonString(
            activeConversation.parametersJson,
          )
        : draft.parameters;

    final activeModelId =
        activeConversation?.modelConfigId ??
        draft.modelConfigId ??
        widget.currentModelConfigId;

    final filtered = _searchQuery.trim().isEmpty
        ? enabledModels
        : enabledModels.where((m) {
            final q = _searchQuery.trim().toLowerCase();
            final pName = providerMap[m.providerId]?.name.toLowerCase() ?? '';
            return m.displayName.toLowerCase().contains(q) ||
                m.modelId.toLowerCase().contains(q) ||
                pName.contains(q);
          }).toList();

    final grouped = <String, List<ModelConfigEntity>>{};
    for (final model in filtered) {
      grouped.putIfAbsent(model.providerId, () => []).add(model);
    }

    // 计算二级侧边详情卡位置（默认在主列表左侧展开，左侧空间不足则自动翻至右侧）
    Widget? detailCardPositioned;
    double detailLeft = 0;
    const detailWidth = 268.0;
    if (_hoveredModel != null && _hoveredRowRect != null) {
      final rootRect = _resolveRect(_rootMenuKey);
      final baseLeft = rootRect != Rect.zero ? rootRect.left : widget.rootLeft;
      final baseRight = rootRect != Rect.zero
          ? rootRect.right
          : (widget.rootLeft + widget.rootWidth);

      const gap = 6.0;
      if (baseLeft - detailWidth - gap >= 12.0) {
        detailLeft = baseLeft - detailWidth - gap;
      } else {
        detailLeft = (baseRight + gap).clamp(
          12.0,
          (widget.screenSize.width - detailWidth - 12.0).clamp(
            12.0,
            widget.screenSize.width,
          ),
        );
      }

      const estDetailHeight = 204.0;
      final desiredTop = _hoveredRowRect!.top - 18.0;
      final clampedTop = desiredTop.clamp(
        12.0,
        (widget.screenSize.height - estDetailHeight - 12.0).clamp(
          12.0,
          widget.screenSize.height,
        ),
      );

      final hoveredProvider = providerMap[_hoveredModel!.providerId];
      final effectiveContextLabel = currentParams.contextTokenLimit == null
          ? TextUtils.formatCompactTokens(_hoveredModel!.contextWindow)
          : TextUtils.formatCompactTokens(currentParams.contextTokenLimit!);

      detailCardPositioned = Positioned(
        left: detailLeft,
        top: clampedTop,
        child: MouseRegion(
          onEnter: (_) => _cancelAllHideTimers(),
          onExit: (_) => _scheduleCloseDetail(),
          child: _ModelDetailSideCard(
            key: _detailCardKey,
            width: detailWidth,
            model: _hoveredModel!,
            providerName: hoveredProvider?.name,
            thinkingLabel: _thinkingLabel(
              context,
              currentParams.thinkingEffort,
            ),
            contextLabel: effectiveContextLabel,
            activeSubmenu: _activeSubmenu,
            onHoverParam: _openParamSubmenu,
            onLeaveParam: _scheduleCloseSubmenu,
          ),
        ),
      );
    }

    // 计算三级参数子菜单位置（紧贴二级详情卡右侧弹出，右侧空间不足时自动左翻）
    Widget? submenuPositioned;
    if (_hoveredModel != null &&
        _activeSubmenu != null &&
        _activeSubmenuRowRect != null) {
      const subWidth = 186.0;
      const gap = 6.0;
      final detailRect = _resolveRect(_detailCardKey);
      final cardRight = detailRect != Rect.zero
          ? detailRect.right
          : (detailLeft + detailWidth);
      final cardLeft = detailRect != Rect.zero ? detailRect.left : detailLeft;

      var subLeft = cardRight + gap;
      if (subLeft + subWidth > widget.screenSize.width - 12.0) {
        subLeft = cardLeft - subWidth - gap;
      }
      subLeft = subLeft.clamp(
        12.0,
        (widget.screenSize.width - subWidth - 12.0).clamp(
          12.0,
          widget.screenSize.width,
        ),
      );

      final isThinking =
          _activeSubmenu == _ModelParamSubmenuKind.thinkingEffort;
      final estSubHeight = isThinking ? 194.0 : 254.0;
      final desiredSubTop = _activeSubmenuRowRect!.top - 10.0;
      final clampedSubTop = desiredSubTop.clamp(
        12.0,
        (widget.screenSize.height - estSubHeight - 12.0).clamp(
          12.0,
          widget.screenSize.height,
        ),
      );

      final targetModel = _hoveredModel!;
      final List<({String label, bool selected, VoidCallback onTap})> options =
          isThinking
          ? [
              for (final effort in ThinkingEffort.values)
                (
                  label: _thinkingLabel(context, effort),
                  selected: currentParams.thinkingEffort == effort,
                  onTap: () => _applyModelAndParams(
                    targetModel: targetModel,
                    activeConversation: activeConversation,
                    nextParams: currentParams.copyWith(thinkingEffort: effort),
                  ),
                ),
            ]
          : [
              for (final opt in <int?>[
                null,
                32000,
                64000,
                128000,
                200000,
                1000000,
              ])
                (
                  label: opt == null
                      ? '${l10n.contextWindowAuto} (${TextUtils.formatCompactTokens(targetModel.contextWindow)})'
                      : TextUtils.formatCompactTokens(opt),
                  selected: currentParams.contextTokenLimit == opt,
                  onTap: () => _applyModelAndParams(
                    targetModel: targetModel,
                    activeConversation: activeConversation,
                    nextParams: currentParams.copyWith(
                      contextTokenLimit: opt,
                      clearContextTokenLimit: opt == null,
                    ),
                  ),
                ),
            ];

      submenuPositioned = Positioned(
        left: subLeft,
        top: clampedSubTop,
        child: MouseRegion(
          onEnter: (_) => _cancelAllHideTimers(),
          onExit: (_) => _scheduleCloseSubmenu(),
          child: _ModelParamSubmenuCard(
            width: subWidth,
            title: isThinking
                ? l10n.thinkingEffortLabel
                : l10n.contextWindowSettingLabel,
            options: options,
          ),
        ),
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onDismiss,
            onSecondaryTap: widget.onDismiss,
          ),
        ),
        // 一级：主模型列表卡片
        Positioned(
          left: widget.rootLeft,
          top: widget.rootTop,
          bottom: widget.rootBottom,
          child: MouseRegion(
            onEnter: (_) => _cancelAllHideTimers(),
            onExit: (_) => _scheduleCloseDetail(),
            child: Container(
              key: _rootMenuKey,
              width: widget.rootWidth,
              constraints: BoxConstraints(maxHeight: widget.rootMaxHeight),
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: BorderRadius.circular(AppTokens.radiusMd),
                border: Border.all(color: tokens.border, width: 0.85),
                boxShadow: [
                  BoxShadow(
                    color: CupertinoColors.black.withValues(
                      alpha: context.isDark ? 0.44 : 0.14,
                    ),
                    blurRadius: 22,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (enabledModels.length > 4) ...[
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: CupertinoSearchTextField(
                        autofocus: true,
                        placeholder: l10n.searchModelsHint,
                        backgroundColor: tokens.surfaceSecondary,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 12.5,
                        ),
                        placeholderStyle: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 12.5,
                        ),
                        onChanged: (v) => setState(() => _searchQuery = v),
                      ),
                    ),
                    Container(height: 0.6, color: tokens.borderSubtle),
                  ],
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
                          if (widget.onOpenProviderSettings != null) ...[
                            const SizedBox(height: 12),
                            CupertinoButton(
                              color: tokens.accent,
                              borderRadius: BorderRadius.circular(
                                AppTokens.radiusSm,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              onPressed: widget.onOpenProviderSettings,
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
                        padding: const EdgeInsets.all(5),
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
                                compact: true,
                                selected:
                                    (activeModelId != null &&
                                        model.id == activeModelId) ||
                                    (activeModelId == null &&
                                        widget.currentModelId != null &&
                                        model.modelId == widget.currentModelId),
                                isActiveHover: _hoveredModel?.id == model.id,
                                onHoverRect: (rowRect) =>
                                    _onHoverModelRow(model, rowRect),
                                onTap: () => widget.onSelectModel(model),
                              ),
                          ],
                        ],
                      ),
                    ),
                    if (widget.onOpenProviderSettings != null) ...[
                      Container(height: 0.6, color: tokens.borderSubtle),
                      _DropdownFooterAction(
                        label: l10n.configureProviders,
                        onTap: widget.onOpenProviderSettings!,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
        // 二级：侧边模型详情与参数设置卡片
        ?detailCardPositioned,
        // 三级：思考强度 / 上下文窗口选项子菜单
        ?submenuPositioned,
      ],
    );
  }
}

/// 二级侧边模型详情与参数配置卡（展示模型名称、能力标签、思考强度与上下文窗口入口）
class _ModelDetailSideCard extends StatelessWidget {
  const _ModelDetailSideCard({
    super.key,
    required this.width,
    required this.model,
    this.providerName,
    required this.thinkingLabel,
    required this.contextLabel,
    required this.activeSubmenu,
    required this.onHoverParam,
    required this.onLeaveParam,
  });

  final double width;
  final ModelConfigEntity model;
  final String? providerName;
  final String thinkingLabel;
  final String contextLabel;
  final _ModelParamSubmenuKind? activeSubmenu;
  final void Function(_ModelParamSubmenuKind kind, Rect rowRect) onHoverParam;
  final VoidCallback onLeaveParam;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    final capabilitySummary = <String>[
      l10n.modelSupportsContext(
        TextUtils.formatCompactTokens(model.contextWindow),
      ),
      if (model.supportsReasoning) l10n.modelCapReasoning,
      if (model.supportsVision) l10n.modelCapVision,
      if (model.supportsTools) l10n.modelCapTools,
    ].join(' · ');

    return Container(
      width: width,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.85),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.44 : 0.14,
            ),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 顶部模型信息简介区
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        model.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                    if (providerName != null && providerName!.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6.5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.accentSoft,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusPill,
                          ),
                        ),
                        child: Text(
                          providerName!,
                          style: TextStyle(
                            color: tokens.accent,
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  model.modelId,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 11.5,
                    fontFamily: 'monospace',
                    fontWeight: FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
                if (capabilitySummary.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    capabilitySummary,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12,
                      height: 1.4,
                      fontWeight: FontWeight.w400,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ],
              ],
            ),
          ),

          Container(height: 0.6, color: tokens.borderSubtle),

          // 底部参数配置行：思考强度 > / 上下文窗口 >
          Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _DetailParamRow(
                  label: l10n.thinkingEffortLabel,
                  valueLabel: thinkingLabel,
                  isActive:
                      activeSubmenu == _ModelParamSubmenuKind.thinkingEffort,
                  onHoverRect: (rect) =>
                      onHoverParam(_ModelParamSubmenuKind.thinkingEffort, rect),
                  onExit: onLeaveParam,
                ),
                const SizedBox(height: 2),
                _DetailParamRow(
                  label: l10n.contextWindowSettingLabel,
                  valueLabel: contextLabel,
                  isActive:
                      activeSubmenu == _ModelParamSubmenuKind.contextWindow,
                  onHoverRect: (rect) =>
                      onHoverParam(_ModelParamSubmenuKind.contextWindow, rect),
                  onExit: onLeaveParam,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailParamRow extends StatefulWidget {
  const _DetailParamRow({
    required this.label,
    required this.valueLabel,
    required this.isActive,
    required this.onHoverRect,
    required this.onExit,
  });

  final String label;
  final String valueLabel;
  final bool isActive;
  final ValueChanged<Rect> onHoverRect;
  final VoidCallback onExit;

  @override
  State<_DetailParamRow> createState() => _DetailParamRowState();
}

class _DetailParamRowState extends State<_DetailParamRow> {
  bool _hovered = false;

  Rect _resolveSelfRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final highlighted = _hovered || widget.isActive;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHoverRect(_resolveSelfRect());
      },
      onExit: (_) {
        setState(() => _hovered = false);
        widget.onExit();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onHoverRect(_resolveSelfRect()),
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: highlighted
                ? tokens.accentSoft.withValues(alpha: 0.72)
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Text(
                widget.label,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
              const Spacer(),
              Text(
                widget.valueLabel,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(width: 4),
              Icon(
                CupertinoIcons.chevron_right,
                size: 12,
                color: tokens.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 三级选项子菜单卡片（思考强度 / 上下文窗口选项列表）
class _ModelParamSubmenuCard extends StatelessWidget {
  const _ModelParamSubmenuCard({
    required this.width,
    required this.title,
    required this.options,
  });

  final double width;
  final String title;
  final List<({String label, bool selected, VoidCallback onTap})> options;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;

    return Container(
      width: width,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.85),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.44 : 0.15,
            ),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 4, 9, 6),
            child: Text(
              title,
              style: TextStyle(
                color: tokens.textTertiary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
          ),
          for (final opt in options)
            _SubmenuOptionRow(
              label: opt.label,
              selected: opt.selected,
              onTap: opt.onTap,
            ),
        ],
      ),
    );
  }
}

class _SubmenuOptionRow extends HookWidget {
  const _SubmenuOptionRow({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          height: 34,
          margin: const EdgeInsets.symmetric(vertical: 1),
          padding: const EdgeInsets.symmetric(horizontal: 9),
          decoration: BoxDecoration(
            color: selected
                ? tokens.accentSoft.withValues(alpha: 0.72)
                : hovered.value
                ? tokens.surfaceHover
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(7),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? tokens.accent : tokens.textPrimary,
                    fontSize: 13,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 14,
                  color: tokens.accent,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 移动端底部弹层 / 居中弹窗形态模型选择器（无 hover 环境，保留底部快捷参数配置区）
class _ModelPickerSheetBody extends HookConsumerWidget {
  const _ModelPickerSheetBody({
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
    final activeConversation = ref.watch(activeConversationProvider).value;
    final draft = ref.watch(chatDraftProvider);
    final providerMap = {for (final p in providers) p.id: p};

    final currentParams = activeConversation != null
        ? ConversationParameters.fromJsonString(
            activeConversation.parametersJson,
          )
        : draft.parameters;

    Future<void> updateParams(ConversationParameters next) {
      return ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: activeConversation?.id,
            parameters: next,
          );
    }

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
            ? MediaQuery.sizeOf(context).height * 0.7
            : 520,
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
            blurRadius: 26,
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
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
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
                  padding: const EdgeInsets.all(8),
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
              Container(height: 0.6, color: tokens.borderSubtle),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.thinkingEffortLabel,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoSlidingSegmentedControl<ThinkingEffort>(
                        groupValue: currentParams.thinkingEffort,
                        onValueChanged: (value) {
                          if (value == null) return;
                          updateParams(
                            currentParams.copyWith(thinkingEffort: value),
                          );
                        },
                        children: {
                          ThinkingEffort.off: Text(
                            l10n.thinkingEffortOff,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          ThinkingEffort.low: Text(
                            l10n.thinkingEffortLow,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          ThinkingEffort.medium: Text(
                            l10n.thinkingEffortMedium,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                          ThinkingEffort.high: Text(
                            l10n.thinkingEffortHigh,
                            style: const TextStyle(fontSize: 11.5),
                          ),
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      l10n.contextWindowSettingLabel,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final opt in <int?>[
                          null,
                          32000,
                          64000,
                          128000,
                          200000,
                          1000000,
                        ])
                          GestureDetector(
                            onTap: () => updateParams(
                              currentParams.copyWith(
                                contextTokenLimit: opt,
                                clearContextTokenLimit: opt == null,
                              ),
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 5,
                              ),
                              decoration: BoxDecoration(
                                color: currentParams.contextTokenLimit == opt
                                    ? tokens.accentSoft
                                    : tokens.surfaceSecondary,
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: currentParams.contextTokenLimit == opt
                                      ? tokens.accent
                                      : tokens.borderSubtle,
                                  width: 0.7,
                                ),
                              ),
                              child: Text(
                                opt == null
                                    ? l10n.contextWindowAuto
                                    : TextUtils.formatCompactTokens(opt),
                                style: TextStyle(
                                  color: currentParams.contextTokenLimit == opt
                                      ? tokens.accent
                                      : tokens.textSecondary,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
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

class _ModelPickerRow extends StatefulWidget {
  const _ModelPickerRow({
    required this.model,
    required this.selected,
    required this.onTap,
    this.compact = false,
    this.isActiveHover = false,
    this.onHoverRect,
  });

  final ModelConfigEntity model;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;
  final bool isActiveHover;
  final ValueChanged<Rect>? onHoverRect;

  @override
  State<_ModelPickerRow> createState() => _ModelPickerRowState();
}

class _ModelPickerRowState extends State<_ModelPickerRow> {
  bool _hovered = false;

  Rect _resolveSelfRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return Rect.zero;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final highlighted = _hovered || widget.isActiveHover;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) {
        setState(() => _hovered = true);
        widget.onHoverRect?.call(_resolveSelfRect());
      },
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: 10,
            vertical: widget.compact ? 7 : 9,
          ),
          margin: const EdgeInsets.symmetric(vertical: 1),
          decoration: BoxDecoration(
            color: highlighted
                ? tokens.accentSoft.withValues(alpha: 0.72)
                : widget.selected
                ? tokens.surfaceSelected
                : CupertinoColors.transparent,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            children: [
              ModelBrandIcon(
                modelId: widget.model.modelId,
                size: 15,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.model.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.selected
                            ? tokens.accent
                            : tokens.textPrimary,
                        fontSize: widget.compact ? 13 : 14,
                        fontWeight: widget.selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (!widget.compact &&
                        widget.model.modelId != widget.model.displayName) ...[
                      const SizedBox(height: 1.5),
                      Text(
                        widget.model.modelId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w400,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.compact) ...[
                const SizedBox(width: 6),
                Text(
                  TextUtils.formatCompactTokens(widget.model.contextWindow),
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
              if (widget.selected) ...[
                const SizedBox(width: 6),
                Icon(
                  CupertinoIcons.checkmark_alt,
                  size: 14,
                  color: tokens.accent,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
