import 'package:cat_ball/app/theme/app_theme.dart';
import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/logging/app_logger.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/providers/application/provider_service.dart';
import 'package:cat_ball/protocols/llm_protocol.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// 服务商与模型管理主视图
class ProvidersSettingsView extends HookConsumerWidget {
  const ProvidersSettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final providersAsync = ref.watch(providerListProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> openCreateProvider() async {
      await showCupertinoDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => const _ProviderEditorDialog(),
      );
    }

    return providersAsync.when(
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CupertinoActivityIndicator()),
      ),
      error: (err, _) => Padding(
        padding: const EdgeInsets.all(16),
        child: Text('$err', style: TextStyle(color: tokens.danger)),
      ),
      data: (providers) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.settingsGroupProviders,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 16.5,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
                CupertinoButton(
                  color: tokens.accent,
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 7,
                  ),
                  minimumSize: const Size(32, 32),
                  onPressed: openCreateProvider,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.plus,
                        size: 14,
                        color: tokens.onAccent,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        l10n.addProvider,
                        style: TextStyle(
                          color: tokens.onAccent,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            if (providers.isEmpty)
              _EmptyProvidersCard(onAddCustom: openCreateProvider)
            else
              for (final provider in providers) ...[
                _ProviderCard(provider: provider),
                const SizedBox(height: 12),
              ],
          ],
        );
      },
    );
  }
}

class _EmptyProvidersCard extends StatelessWidget {
  const _EmptyProvidersCard({required this.onAddCustom});

  final VoidCallback onAddCustom;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.8),
      ),
      child: Column(
        children: [
          Icon(CupertinoIcons.cube_box, size: 28, color: tokens.textTertiary),
          const SizedBox(height: 10),
          Text(
            l10n.noProvidersTitle,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            l10n.noProvidersSubtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: tokens.textSecondary,
              fontSize: 13,
              height: 1.45,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.w400,
            ),
          ),
          const SizedBox(height: 16),
          CupertinoButton.tinted(
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            onPressed: onAddCustom,
            child: Text(
              l10n.addProvider,
              style: const TextStyle(fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单个服务商配置与模型管理卡片
class _ProviderCard extends HookConsumerWidget {
  const _ProviderCard({required this.provider});

  final ProviderEntity provider;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expanded = useState(false);
    final testing = useState(false);
    final syncing = useState(false);
    final lastErrorDetail = useState<String?>(null);
    final searchQuery = useState('');
    final modelsAsync = ref.watch(modelsByProviderProvider(provider.id));
    final service = ref.read(providerServiceProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final protocol = LlmProtocolType.fromStorage(provider.protocolType);
    final models = modelsAsync.value ?? const <ModelConfigEntity>[];

    Future<void> handleTest() async {
      testing.value = true;
      lastErrorDetail.value = null;
      final sw = Stopwatch()..start();
      try {
        final ms = await service.testConnection(provider);
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.connectionSuccess(ms),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } on LlmException catch (e) {
        sw.stop();
        final detail = AppLogger.redact(
          '${e.message} (${sw.elapsedMilliseconds}ms)\n${e.rawDetail ?? ''}',
        ).trim();
        lastErrorDetail.value = detail;
        if (context.mounted) {
          GomaoToast.show(
            context,
            e.message,
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            isError: true,
          );
        }
      } catch (e) {
        sw.stop();
        lastErrorDetail.value = AppLogger.redact(
          '$e (${sw.elapsedMilliseconds}ms)',
        );
        if (context.mounted) {
          GomaoToast.show(context, '$e', isError: true);
        }
      } finally {
        testing.value = false;
      }
    }

    Future<void> handleFetchModels() async {
      syncing.value = true;
      lastErrorDetail.value = null;
      final sw = Stopwatch()..start();
      try {
        final result = await service.syncRemoteModels(provider);
        expanded.value = true;
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.modelsSynced(result.total, result.added),
            icon: CupertinoIcons.arrow_down_circle_fill,
          );
        }
      } on LlmException catch (e) {
        sw.stop();
        final detail = AppLogger.redact(
          '${e.message} (${sw.elapsedMilliseconds}ms)\n${e.rawDetail ?? ''}',
        ).trim();
        lastErrorDetail.value = detail;
        if (context.mounted) {
          GomaoToast.show(
            context,
            e.message,
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            isError: true,
          );
        }
      } catch (e) {
        sw.stop();
        lastErrorDetail.value = AppLogger.redact(
          '$e (${sw.elapsedMilliseconds}ms)',
        );
        if (context.mounted) {
          GomaoToast.show(context, '$e', isError: true);
        }
      } finally {
        syncing.value = false;
      }
    }

    Future<void> handleEdit() async {
      final currentKey = await service.readApiKey(provider);
      if (!context.mounted) return;
      await showCupertinoDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (_) => _ProviderEditorDialog(
          existingProvider: provider,
          existingApiKey: currentKey,
        ),
      );
    }

    Future<void> handleDelete() async {
      final confirmed = await showAdaptiveConfirmDialog(
        context: context,
        title: l10n.deleteProviderTitle,
        message: l10n.deleteProviderMessage,
        confirmLabel: l10n.delete,
        isDestructive: true,
      );
      if (confirmed) {
        await service.deleteProvider(provider);
      }
    }

    final filteredModels = searchQuery.value.trim().isEmpty
        ? models
        : models.where((m) {
            final q = searchQuery.value.trim().toLowerCase();
            return m.modelId.toLowerCase().contains(q) ||
                m.displayName.toLowerCase().contains(q);
          }).toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(
          color: provider.enabled ? tokens.border : tokens.borderSubtle,
          width: 0.9,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            provider.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: provider.enabled
                                  ? tokens.textPrimary
                                  : tokens.textTertiary,
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            protocol.label,
                            style: TextStyle(
                              color: tokens.accent,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      provider.baseUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 12,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CupertinoSwitch(
                value: provider.enabled,
                activeTrackColor: tokens.accent,
                onChanged: (value) =>
                    service.setProviderEnabled(provider, value),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ActionPill(
                icon: CupertinoIcons.bolt,
                label: testing.value
                    ? l10n.testingConnection
                    : l10n.testConnection,
                busy: testing.value,
                onTap: testing.value ? null : handleTest,
              ),
              _ActionPill(
                icon: CupertinoIcons.arrow_down_circle,
                label: syncing.value ? l10n.fetchingModels : l10n.fetchModels,
                busy: syncing.value,
                onTap: syncing.value ? null : handleFetchModels,
              ),
              _ActionPill(
                icon: expanded.value
                    ? CupertinoIcons.chevron_up
                    : CupertinoIcons.chevron_down,
                label: l10n.manageModels(models.length),
                highlighted: expanded.value,
                onTap: () => expanded.value = !expanded.value,
              ),
              _ActionPill(
                icon: CupertinoIcons.pencil,
                label: l10n.edit,
                onTap: handleEdit,
              ),
              _ActionPill(
                icon: CupertinoIcons.trash,
                label: l10n.delete,
                isDestructive: true,
                onTap: handleDelete,
              ),
            ],
          ),
          if (kDebugMode && lastErrorDetail.value != null) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () async {
                await Clipboard.setData(
                  ClipboardData(text: lastErrorDetail.value!),
                );
                if (context.mounted) {
                  GomaoToast.show(
                    context,
                    l10n.copied,
                    icon: CupertinoIcons.checkmark_alt,
                  );
                }
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: tokens.dangerSoft,
                  borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                  border: Border.all(
                    color: tokens.danger.withValues(alpha: 0.35),
                    width: 0.7,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        lastErrorDetail.value!,
                        style: TextStyle(
                          color: tokens.danger,
                          fontSize: 11.5,
                          fontFamily: AppTheme.monoFontFamily,
                          fontFamilyFallback: AppTheme.monoFontFamilyFallback,
                          height: 1.4,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Icon(
                      CupertinoIcons.doc_on_doc,
                      size: 13.5,
                      color: tokens.danger,
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (expanded.value) ...[
            Container(
              height: 0.6,
              margin: const EdgeInsets.symmetric(vertical: 12),
              color: tokens.borderSubtle,
            ),
            if (models.length > 5) ...[
              CupertinoSearchTextField(
                placeholder: l10n.searchModelsHint,
                backgroundColor: tokens.surfaceSecondary,
                style: TextStyle(color: tokens.textPrimary, fontSize: 13),
                placeholderStyle: TextStyle(
                  color: tokens.textTertiary,
                  fontSize: 13,
                ),
                onChanged: (value) => searchQuery.value = value,
              ),
              const SizedBox(height: 10),
            ],
            if (filteredModels.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  l10n.noModelsYet,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 13,
                    decoration: TextDecoration.none,
                    fontWeight: FontWeight.w400,
                  ),
                ),
              )
            else
              for (final model in filteredModels) _ModelConfigRow(model: model),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                minimumSize: const Size(32, 32),
                onPressed: () {
                  showCupertinoDialog<void>(
                    context: context,
                    barrierDismissible: true,
                    builder: (_) => _ModelEditorDialog(providerId: provider.id),
                  );
                },
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.plus_circle,
                      size: 16,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      l10n.addCustomModel,
                      style: TextStyle(
                        color: tokens.accent,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 单个模型配置行
class _ModelConfigRow extends ConsumerWidget {
  const _ModelConfigRow({required this.model});

  final ModelConfigEntity model;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final service = ref.read(providerServiceProvider);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: tokens.surfaceSecondary,
        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
      ),
      child: Row(
        children: [
          DesktopIconButton(
            icon: model.isDefault
                ? CupertinoIcons.star_fill
                : CupertinoIcons.star,
            size: 28,
            iconSize: 15,
            color: model.isDefault ? tokens.warning : tokens.textTertiary,
            onTap: () => service.setDefaultModel(model.id),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  model.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: model.enabled
                        ? tokens.textPrimary
                        : tokens.textTertiary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
                if (model.displayName != model.modelId)
                  Text(
                    model.modelId,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 11.5,
                      decoration: TextDecoration.none,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    if (model.supportsReasoning)
                      _CapabilityTag(label: l10n.capabilityReasoning),
                    if (model.supportsVision)
                      _CapabilityTag(label: l10n.capabilityVision),
                    if (model.supportsTools)
                      _CapabilityTag(label: l10n.capabilityTools),
                    if (model.supportsWebSearch)
                      _CapabilityTag(label: l10n.capabilityWebSearch),
                  ],
                ),
              ],
            ),
          ),
          DesktopIconButton(
            icon: CupertinoIcons.pencil,
            size: 28,
            iconSize: 14.5,
            onTap: () {
              showCupertinoDialog<void>(
                context: context,
                barrierDismissible: true,
                builder: (_) => _ModelEditorDialog(
                  providerId: model.providerId,
                  existing: model,
                ),
              );
            },
          ),
          DesktopIconButton(
            icon: CupertinoIcons.trash,
            size: 28,
            iconSize: 14.5,
            color: tokens.danger,
            hoverColor: tokens.dangerSoft,
            onTap: () => service.deleteModel(model.id),
          ),
          Transform.scale(
            scale: 0.8,
            child: CupertinoSwitch(
              value: model.enabled,
              activeTrackColor: tokens.accent,
              onChanged: (value) => service.setModelEnabled(model, value),
            ),
          ),
        ],
      ),
    );
  }
}

class _CapabilityTag extends StatelessWidget {
  const _CapabilityTag({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: tokens.border, width: 0.6),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: tokens.textSecondary,
          fontSize: 10.5,
          decoration: TextDecoration.none,
          fontWeight: FontWeight.w400,
        ),
      ),
    );
  }
}

class _ActionPill extends StatefulWidget {
  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.highlighted = false,
    this.isDestructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final bool highlighted;
  final bool isDestructive;

  @override
  State<_ActionPill> createState() => _ActionPillState();
}

class _ActionPillState extends State<_ActionPill> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final foreground = widget.isDestructive
        ? tokens.danger
        : widget.highlighted
        ? tokens.accent
        : tokens.textSecondary;
    final bg = widget.isDestructive
        ? tokens.dangerSoft
        : widget.highlighted
        ? tokens.accentSoft
        : _hovered
        ? tokens.surfaceHover
        : tokens.surfaceSecondary;

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.busy)
                const CupertinoActivityIndicator(radius: 6)
              else
                Icon(widget.icon, size: 13.5, color: foreground),
              const SizedBox(width: 5),
              Text(
                widget.label,
                style: TextStyle(
                  color: foreground,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 服务商新增/编辑弹窗（桌面端使用锚点下拉选择协议，移动端使用 ActionSheet）
class _ProviderEditorDialog extends HookConsumerWidget {
  const _ProviderEditorDialog({this.existingProvider, this.existingApiKey});

  final ProviderEntity? existingProvider;
  final String? existingApiKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isEditing = existingProvider != null;
    final tokens = context.tokens;
    final l10n = context.l10n;
    final protocolFieldKey = useMemoized(GlobalKey.new);

    final initialProtocol = existingProvider != null
        ? LlmProtocolType.fromStorage(existingProvider!.protocolType)
        : LlmProtocolType.openaiChat;

    final protocol = useState(initialProtocol);
    final nameController = useTextEditingController(
      text: existingProvider?.name ?? '',
    );
    final baseUrlController = useTextEditingController(
      text: existingProvider?.baseUrl ?? '',
    );
    final apiKeyController = useTextEditingController(
      text: existingApiKey ?? '',
    );
    final headersController = useTextEditingController(
      text: existingProvider == null
          ? ''
          : _formatHeadersLines(
              ProviderService.parseCustomHeaders(
                existingProvider!.customHeadersJson,
              ),
            ),
    );
    final obscureKey = useState(true);
    final saving = useState(false);

    void selectProtocol(LlmProtocolType type) {
      protocol.value = type;
    }

    Future<void> handlePickProtocol() async {
      if (PlatformUtils.isDesktop || !context.isCompactLayout) {
        final picked = await showDesktopPopupMenu<LlmProtocolType>(
          context: context,
          anchorKey: protocolFieldKey,
          maxWidth: 420,
          items: [
            for (final type in LlmProtocolType.values)
              DesktopMenuItem<LlmProtocolType>(
                value: type,
                label: type.label,
                isSelected: type == protocol.value,
              ),
          ],
        );
        if (picked != null) selectProtocol(picked);
        return;
      }

      await showCupertinoModalPopup<void>(
        context: context,
        builder: (sheetCtx) => CupertinoActionSheet(
          title: Text(l10n.protocolTypeLabel),
          actions: [
            for (final type in LlmProtocolType.values)
              CupertinoActionSheetAction(
                isDefaultAction: type == protocol.value,
                onPressed: () {
                  selectProtocol(type);
                  Navigator.of(sheetCtx).pop();
                },
                child: Text(type.label),
              ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text(l10n.cancel),
          ),
        ),
      );
    }

    Future<void> handleSave() async {
      final name = nameController.text.trim();
      final baseUrl = baseUrlController.text.trim();
      if (name.isEmpty || baseUrl.isEmpty) {
        GomaoToast.show(context, l10n.validationRequired, isError: true);
        return;
      }

      saving.value = true;
      try {
        await ref
            .read(providerServiceProvider)
            .saveProvider(
              id: existingProvider?.id,
              name: name,
              protocolType: protocol.value,
              baseUrl: baseUrl,
              apiKey: apiKeyController.text,
              customHeaders: _parseHeadersLines(headersController.text),
              enabled: existingProvider?.enabled ?? true,
            );
        if (context.mounted) {
          Navigator.of(context).pop();
        }
      } finally {
        saving.value = false;
      }
    }

    return DesktopDialogShell(
      maxWidth: 460,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEditing ? l10n.editProvider : l10n.addProvider,
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 16),
            _FormFieldLabel(label: l10n.providerNameLabel),
            CupertinoTextField(
              controller: nameController,
              autofocus: !isEditing,
              placeholder: l10n.providerNameHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            _FormFieldLabel(label: l10n.protocolTypeLabel),
            MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                onTap: handlePickProtocol,
                child: Container(
                  key: protocolFieldKey,
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.surfaceSecondary,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: tokens.border, width: 0.7),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          protocol.value.label,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 14,
                            decoration: TextDecoration.none,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                      Icon(
                        CupertinoIcons.chevron_up_chevron_down,
                        size: 14,
                        color: tokens.textTertiary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _FormFieldLabel(label: l10n.baseUrlLabel),
            CupertinoTextField(
              controller: baseUrlController,
              keyboardType: TextInputType.url,
              clearButtonMode: OverlayVisibilityMode.editing,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            _FormFieldLabel(label: l10n.apiKeyLabel),
            CupertinoTextField(
              controller: apiKeyController,
              obscureText: obscureKey.value,
              placeholder: protocol.value.requiresApiKey
                  ? l10n.apiKeyHint
                  : l10n.apiKeyOptionalHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              suffix: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(28, 28),
                onPressed: () => obscureKey.value = !obscureKey.value,
                child: Icon(
                  obscureKey.value
                      ? CupertinoIcons.eye
                      : CupertinoIcons.eye_slash,
                  size: 16,
                  color: tokens.textTertiary,
                ),
              ),
            ),
            const SizedBox(height: 12),
            _FormFieldLabel(label: l10n.customHeadersLabel),
            CupertinoTextField(
              controller: headersController,
              placeholder: l10n.customHeadersHint,
              minLines: 2,
              maxLines: 4,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CupertinoButton(
                  onPressed: saving.value
                      ? null
                      : () => Navigator.of(context).pop(),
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
                  onPressed: saving.value ? null : handleSave,
                  child: saving.value
                      ? const CupertinoActivityIndicator(radius: 8)
                      : Text(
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

  static String _formatHeadersLines(Map<String, String> headers) {
    return headers.entries.map((e) => '${e.key}: ${e.value}').join('\n');
  }

  static Map<String, String> _parseHeadersLines(String raw) {
    final result = <String, String>{};
    for (final line in raw.split('\n')) {
      final idx = line.indexOf(':');
      if (idx <= 0) continue;
      final key = line.substring(0, idx).trim();
      final value = line.substring(idx + 1).trim();
      if (key.isNotEmpty) {
        result[key] = value;
      }
    }
    return result;
  }
}

/// 单个模型新增/编辑弹窗
class _ModelEditorDialog extends HookConsumerWidget {
  const _ModelEditorDialog({required this.providerId, this.existing});

  final String providerId;
  final ModelConfigEntity? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isEditing = existing != null;

    final modelIdCtrl = useTextEditingController(text: existing?.modelId ?? '');
    final displayCtrl = useTextEditingController(
      text: existing?.displayName ?? '',
    );
    final contextCtrl = useTextEditingController(
      text: '${existing?.contextWindow ?? 128000}',
    );

    final supportsVision = useState(existing?.supportsVision ?? false);
    final supportsReasoning = useState(existing?.supportsReasoning ?? false);
    final supportsTools = useState(existing?.supportsTools ?? true);
    final supportsWebSearch = useState(existing?.supportsWebSearch ?? false);

    Future<void> handleSave() async {
      final modelId = modelIdCtrl.text.trim();
      if (modelId.isEmpty) {
        GomaoToast.show(context, l10n.validationRequired, isError: true);
        return;
      }
      final contextWin = int.tryParse(contextCtrl.text.trim()) ?? 128000;
      await ref
          .read(providerServiceProvider)
          .saveModel(
            id: existing?.id,
            providerId: providerId,
            modelId: modelId,
            displayName: displayCtrl.text.trim(),
            contextWindow: contextWin,
            supportsVision: supportsVision.value,
            supportsReasoning: supportsReasoning.value,
            supportsTools: supportsTools.value,
            supportsWebSearch: supportsWebSearch.value,
            enabled: existing?.enabled ?? true,
            isDefault: existing?.isDefault ?? false,
          );
      if (context.mounted) {
        Navigator.of(context).pop();
      }
    }

    return DesktopDialogShell(
      maxWidth: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEditing ? l10n.editModel : l10n.addCustomModel,
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 14),
            _FormFieldLabel(label: l10n.modelIdLabel),
            CupertinoTextField(
              controller: modelIdCtrl,
              autofocus: !isEditing,
              placeholder: l10n.modelIdHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            _FormFieldLabel(label: l10n.modelDisplayNameLabel),
            CupertinoTextField(
              controller: displayCtrl,
              placeholder: l10n.modelDisplayNameHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            _FormFieldLabel(label: l10n.contextWindowLabel),
            CupertinoTextField(
              controller: contextCtrl,
              keyboardType: TextInputType.number,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _ToggleCapabilityChip(
                  label: l10n.capabilityReasoning,
                  selected: supportsReasoning.value,
                  onTap: () =>
                      supportsReasoning.value = !supportsReasoning.value,
                ),
                _ToggleCapabilityChip(
                  label: l10n.capabilityVision,
                  selected: supportsVision.value,
                  onTap: () => supportsVision.value = !supportsVision.value,
                ),
                _ToggleCapabilityChip(
                  label: l10n.capabilityTools,
                  selected: supportsTools.value,
                  onTap: () => supportsTools.value = !supportsTools.value,
                ),
                _ToggleCapabilityChip(
                  label: l10n.capabilityWebSearch,
                  selected: supportsWebSearch.value,
                  onTap: () =>
                      supportsWebSearch.value = !supportsWebSearch.value,
                ),
              ],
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

class _ToggleCapabilityChip extends StatelessWidget {
  const _ToggleCapabilityChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? tokens.accentSoft : tokens.surfaceSecondary,
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            border: Border.all(
              color: selected ? tokens.accent : tokens.border,
              width: 0.9,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? tokens.accent : tokens.textSecondary,
              fontSize: 13,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

class _FormFieldLabel extends StatelessWidget {
  const _FormFieldLabel({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        label,
        style: TextStyle(
          color: tokens.textSecondary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          decoration: TextDecoration.none,
        ),
      ),
    );
  }
}
