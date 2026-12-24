import 'dart:convert';

import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/tools/application/mcp_client.dart';
import 'package:cat_ball/features/tools/application/skill_registry_service.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

const _uuid = Uuid();

enum _ToolsSubTab { mcp, skills }

/// MCP 与 Skills 配置视图
///
/// - **MCP**：支持标准 Claude / ChatGPT `mcpServers` JSON 直接编辑与文件导入，也支持可视化手动增删改及连通测试；
/// - **Skills**：支持手动创建、导入 `SKILL.md` / `.json`，并支持对话中由 AI 自主创建与调用。
class ToolsSettingsView extends HookConsumerWidget {
  const ToolsSettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tab = useState(_ToolsSubTab.mcp);
    final l10n = context.l10n;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: CupertinoSlidingSegmentedControl<_ToolsSubTab>(
            groupValue: tab.value,
            onValueChanged: (v) {
              if (v != null) tab.value = v;
            },
            children: {
              _ToolsSubTab.mcp: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(l10n.mcpServersTitle),
              ),
              _ToolsSubTab.skills: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(l10n.skillsTitle),
              ),
            },
          ),
        ),
        const SizedBox(height: 16),
        if (tab.value == _ToolsSubTab.mcp)
          const _McpManagementSection()
        else
          const _SkillsManagementSection(),
      ],
    );
  }
}

class _McpManagementSection extends ConsumerWidget {
  const _McpManagementSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mcpServers = ref.watch(mcpServersProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> handleImportJsonFile() async {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
      if (picked == null) return;
      try {
        final bytes = await picked.readAsBytes();
        final imported = await ref
            .read(mcpServersProvider.notifier)
            .mergeFromStandardJson(utf8.decode(bytes));
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.mcpJsonApplied(imported.length),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(
            context,
            '${l10n.mcpJsonInvalid}: $err',
            isError: true,
          );
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            CupertinoButton(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: () {
                showCupertinoDialog<void>(
                  context: context,
                  barrierDismissible: true,
                  builder: (_) => const _McpJsonEditorDialog(),
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.chevron_left_slash_chevron_right,
                    size: 13.5,
                    color: tokens.onAccent,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l10n.editMcpJson,
                    style: TextStyle(
                      color: tokens.onAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            CupertinoButton.tinted(
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: handleImportJsonFile,
              child: Text(l10n.importJson, style: const TextStyle(fontSize: 13)),
            ),
            CupertinoButton(
              color: tokens.surfaceSecondary,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: () {
                showCupertinoDialog<void>(
                  context: context,
                  barrierDismissible: true,
                  builder: (_) => const _McpServerEditorDialog(),
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.plus,
                    size: 13.5,
                    color: tokens.textPrimary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    l10n.addMcpServer,
                    style: TextStyle(color: tokens.textPrimary, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (mcpServers.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: tokens.border, width: 0.8),
            ),
            child: Text(
              l10n.mcpEmptyHint,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 13.5,
                height: 1.5,
                decoration: TextDecoration.none,
                fontWeight: FontWeight.w400,
              ),
            ),
          )
        else
          for (final server in mcpServers) ...[
            _McpServerCard(server: server),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

/// 标准 Claude / ChatGPT `mcpServers` JSON 配置编辑器弹窗
class _McpJsonEditorDialog extends HookConsumerWidget {
  const _McpJsonEditorDialog();

  static const String _exampleTemplate = '''{
  "mcpServers": {
    "filesystem": {
      "command": "npx",
      "args": ["-y", "@modelcontextprotocol/server-filesystem", "/path"]
    },
    "remote-mcp": {
      "type": "http",
      "url": "https://mcp.example.com/mcp",
      "headers": {
        "Authorization": "Bearer YOUR_TOKEN"
      }
    }
  }
}''';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(mcpServersProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final initialText = useMemoized(
      () => servers.isEmpty
          ? _exampleTemplate
          : McpJsonCodec.encodeStandardConfig(servers),
    );
    final controller = useTextEditingController(text: initialText);
    final errorText = useState<String?>(null);

    Future<void> handleApply() async {
      try {
        final synced = await ref
            .read(mcpServersProvider.notifier)
            .replaceFromStandardJson(controller.text);
        if (context.mounted) {
          Navigator.of(context).pop();
          GomaoToast.show(
            context,
            l10n.mcpJsonApplied(synced.length),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        errorText.value = '${l10n.mcpJsonInvalid}: $err';
      }
    }

    return DesktopDialogShell(
      maxWidth: 560,
      maxHeight: 580,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.editMcpJson,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      l10n.mcpJsonHint,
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
              DesktopIconButton(
                icon: CupertinoIcons.xmark,
                size: 28,
                iconSize: 14,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Flexible(
            child: CupertinoTextField(
              controller: controller,
              autofocus: true,
              minLines: 12,
              maxLines: 18,
              onChanged: (_) {
                if (errorText.value != null) errorText.value = null;
              },
              padding: const EdgeInsets.all(12),
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 12.5,
                fontFamily: 'monospace',
                height: 1.45,
              ),
            ),
          ),
          if (errorText.value != null) ...[
            const SizedBox(height: 8),
            Text(
              errorText.value!,
              style: TextStyle(
                color: tokens.danger,
                fontSize: 12,
                decoration: TextDecoration.none,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
          const SizedBox(height: 14),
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
                  vertical: 9,
                ),
                onPressed: handleApply,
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
    );
  }
}

class _McpServerCard extends HookConsumerWidget {
  const _McpServerCard({required this.server});

  final McpServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final testing = useState(false);
    final toolsExpanded = useState(false);
    final connectError = useState<String?>(null);
    final discoveredTools = ref.watch(mcpDiscoveredToolsProvider)[server.id];
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> handleTest({bool silentToast = false}) async {
      testing.value = true;
      connectError.value = null;
      try {
        final tools = await ref
            .read(mcpClientServiceProvider)
            .listToolsForServer(server);
        ref
            .read(mcpDiscoveredToolsProvider.notifier)
            .setTools(server.id, tools);
        if (!silentToast && context.mounted) {
          GomaoToast.show(
            context,
            l10n.mcpToolsDiscovered(tools.length),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        connectError.value = '$err';
        if (!silentToast && context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        if (context.mounted) {
          testing.value = false;
        }
      }
    }

    // 已启用且尚未拉取过工具列表的 MCP 服务自动尝试发现工具，方便配置后直接查看有哪些工具
    useEffect(() {
      if (server.enabled && discoveredTools == null) {
        Future.microtask(() => handleTest(silentToast: true));
      }
      return null;
    }, [server.id, server.url, server.command, server.enabled]);

    final endpointDesc = server.transportType == McpTransportType.streamableHttp
        ? server.url
        : '${server.command} ${server.args.join(' ')}'.trim();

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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          server.name,
                          style: TextStyle(
                            color: tokens.textPrimary,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.accentSoft,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            server.transportType.label,
                            style: TextStyle(
                              color: tokens.accent,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              decoration: TextDecoration.none,
                            ),
                          ),
                        ),
                        if (discoveredTools != null) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: tokens.surfaceSecondary,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '${discoveredTools.length} tools',
                              style: TextStyle(
                                color: tokens.success,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                decoration: TextDecoration.none,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      endpointDesc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 12,
                        fontFamily: 'monospace',
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              CupertinoSwitch(
                value: server.enabled,
                activeTrackColor: tokens.accent,
                onChanged: (v) {
                  ref
                      .read(mcpServersProvider.notifier)
                      .toggleEnabled(server.id, v);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                minimumSize: const Size(30, 30),
                color: tokens.surfaceSecondary,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                onPressed: testing.value ? null : () => handleTest(),
                child: testing.value
                    ? const CupertinoActivityIndicator(radius: 6)
                    : Text(
                        l10n.testConnection,
                        style: TextStyle(
                          color: tokens.textPrimary,
                          fontSize: 12.5,
                        ),
                      ),
              ),
              const SizedBox(width: 8),
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                minimumSize: const Size(30, 30),
                color: tokens.surfaceSecondary,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                onPressed: () {
                  showCupertinoDialog<void>(
                    context: context,
                    barrierDismissible: true,
                    builder: (_) => _McpServerEditorDialog(existing: server),
                  );
                },
                child: Text(
                  l10n.edit,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 12.5),
                ),
              ),
              if (discoveredTools != null && discoveredTools.isNotEmpty) ...[
                const SizedBox(width: 8),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: () => toolsExpanded.value = !toolsExpanded.value,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${l10n.capabilityTools} (${discoveredTools.length})',
                            style: TextStyle(
                              color: tokens.accent,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          const SizedBox(width: 3),
                          Icon(
                            toolsExpanded.value
                                ? CupertinoIcons.chevron_up
                                : CupertinoIcons.chevron_down,
                            size: 11.5,
                            color: tokens.accent,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
              const Spacer(),
              DesktopIconButton(
                icon: CupertinoIcons.trash,
                size: 30,
                iconSize: 15,
                color: tokens.danger,
                hoverColor: tokens.dangerSoft,
                onTap: () {
                  ref
                      .read(mcpDiscoveredToolsProvider.notifier)
                      .clear(server.id);
                  ref.read(mcpServersProvider.notifier).remove(server.id);
                },
              ),
            ],
          ),
          if (connectError.value != null) ...[
            const SizedBox(height: 8),
            Text(
              connectError.value!,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: tokens.danger,
                fontSize: 12,
                decoration: TextDecoration.none,
                fontWeight: FontWeight.w400,
              ),
            ),
          ],
          // 默认折叠，点击「工具 (N)」按需展开并在高度受限区域内滚动展示
          if (discoveredTools != null &&
              discoveredTools.isNotEmpty &&
              toolsExpanded.value) ...[
            Container(
              height: 0.6,
              margin: const EdgeInsets.symmetric(vertical: 10),
              color: tokens.borderSubtle,
            ),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final tool in discoveredTools)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: tokens.surfaceSecondary,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusSm,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tool.name,
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                fontFamily: 'monospace',
                                decoration: TextDecoration.none,
                              ),
                            ),
                            if (tool.description.trim().isNotEmpty) ...[
                              const SizedBox(height: 2),
                              Text(
                                tool.description.trim(),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textSecondary,
                                  fontSize: 11.5,
                                  height: 1.35,
                                  decoration: TextDecoration.none,
                                  fontWeight: FontWeight.w400,
                                ),
                              ),
                            ],
                          ],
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

class _McpServerEditorDialog extends HookConsumerWidget {
  const _McpServerEditorDialog({this.existing});

  final McpServerConfig? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final transport = useState(
      existing?.transportType ?? McpTransportType.streamableHttp,
    );
    final nameCtrl = useTextEditingController(text: existing?.name ?? '');
    final urlCtrl = useTextEditingController(text: existing?.url ?? '');
    final cmdCtrl = useTextEditingController(text: existing?.command ?? '');
    final argsCtrl = useTextEditingController(
      text: existing?.args.join(' ') ?? '',
    );
    final kvCtrl = useTextEditingController(
      text: existing == null
          ? ''
          : _formatKeyValues(
              existing!.transportType == McpTransportType.stdio
                  ? existing!.env
                  : existing!.headers,
            ),
    );

    Future<void> handleSave() async {
      if (nameCtrl.text.trim().isEmpty) {
        GomaoToast.show(context, l10n.validationRequired, isError: true);
        return;
      }
      final kvMap = _parseKeyValues(kvCtrl.text);
      final config = McpServerConfig(
        id: existing?.id ?? _uuid.v4(),
        name: nameCtrl.text.trim(),
        transportType: transport.value,
        url: urlCtrl.text.trim(),
        command: cmdCtrl.text.trim(),
        args: argsCtrl.text
            .trim()
            .split(RegExp(r'\s+'))
            .where((s) => s.isNotEmpty)
            .toList(),
        env: transport.value == McpTransportType.stdio ? kvMap : const {},
        headers: transport.value == McpTransportType.streamableHttp
            ? kvMap
            : const {},
        enabled: existing?.enabled ?? true,
      );
      await ref.read(mcpServersProvider.notifier).upsert(config);
      if (context.mounted) Navigator.of(context).pop();
    }

    return DesktopDialogShell(
      maxWidth: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              l10n.addMcpServer,
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 14),
            CupertinoTextField(
              controller: nameCtrl,
              autofocus: existing == null,
              placeholder: l10n.mcpServerNameHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            if (PlatformUtils.isDesktop) ...[
              SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<McpTransportType>(
                  groupValue: transport.value,
                  onValueChanged: (v) {
                    if (v != null) transport.value = v;
                  },
                  children: {
                    for (final t in McpTransportType.values) t: Text(t.label),
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (transport.value == McpTransportType.streamableHttp) ...[
              CupertinoTextField(
                controller: urlCtrl,
                placeholder: 'https://mcp.example.com/mcp',
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: kvCtrl,
                placeholder: 'Headers (optional): Authorization: Bearer ...',
                minLines: 2,
                maxLines: 4,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ] else ...[
              CupertinoTextField(
                controller: cmdCtrl,
                placeholder: 'npx',
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: argsCtrl,
                placeholder: '-y @modelcontextprotocol/server-filesystem /path',
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: kvCtrl,
                placeholder: 'Env (optional): KEY=VALUE',
                minLines: 2,
                maxLines: 4,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
            ],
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

  static String _formatKeyValues(Map<String, String> map) {
    return map.entries.map((e) => '${e.key}: ${e.value}').join('\n');
  }

  static Map<String, String> _parseKeyValues(String raw) {
    final result = <String, String>{};
    for (final line in raw.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final colonIdx = trimmed.indexOf(':');
      final eqIdx = trimmed.indexOf('=');
      final sepIdx = (colonIdx > 0 && (eqIdx == -1 || colonIdx < eqIdx))
          ? colonIdx
          : eqIdx;
      if (sepIdx <= 0) continue;
      final key = trimmed.substring(0, sepIdx).trim();
      final val = trimmed.substring(sepIdx + 1).trim();
      if (key.isNotEmpty) result[key] = val;
    }
    return result;
  }
}

/// Skills 管理板块（支持 skills.sh 搜索一键安装、ZIP / SKILL.md 导入、手动新建与 AI 创建）
class _SkillsManagementSection extends ConsumerWidget {
  const _SkillsManagementSection();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final skills = ref.watch(skillsProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> handleImportSkillFile() async {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['zip', 'md', 'markdown', 'txt', 'json'],
      );
      if (picked == null) return;
      try {
        final bytes = await picked.readAsBytes();
        final lowerName = picked.name.toLowerCase();
        final fallbackName = p.basenameWithoutExtension(picked.name);
        final parsedSkills = <SkillConfig>[];

        if (lowerName.endsWith('.zip')) {
          parsedSkills.addAll(
            SkillRegistryService.parseSkillsFromZip(
              bytes,
              fallbackName: fallbackName.isEmpty
                  ? 'imported-skill'
                  : fallbackName,
            ),
          );
        } else if (lowerName.endsWith('.json')) {
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is! Map<String, dynamic>) {
            throw const FormatException('Invalid Skill JSON');
          }
          parsedSkills.add(SkillConfig.fromJson(decoded));
        } else {
          parsedSkills.add(
            SkillConfig.fromSkillMarkdown(
              utf8.decode(bytes),
              fallbackName: fallbackName.isEmpty
                  ? 'custom-skill'
                  : fallbackName,
            ),
          );
        }

        for (final skill in parsedSkills) {
          await ref.read(skillsProvider.notifier).upsert(skill);
        }
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.skillImported(parsedSkills.length),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            CupertinoButton(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: () {
                showCupertinoDialog<void>(
                  context: context,
                  barrierDismissible: true,
                  builder: (_) => const _SkillsShBrowserDialog(),
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.search, size: 14, color: tokens.onAccent),
                  const SizedBox(width: 5),
                  Text(
                    l10n.searchSkillsSh,
                    style: TextStyle(
                      color: tokens.onAccent,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            CupertinoButton.tinted(
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: handleImportSkillFile,
              child: Text(
                l10n.importSkill,
                style: const TextStyle(fontSize: 13),
              ),
            ),
            CupertinoButton(
              color: tokens.surfaceSecondary,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: () {
                showCupertinoDialog<void>(
                  context: context,
                  barrierDismissible: true,
                  builder: (_) => const _SkillEditorDialog(),
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    CupertinoIcons.plus,
                    size: 13.5,
                    color: tokens.textPrimary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    l10n.addSkill,
                    style: TextStyle(color: tokens.textPrimary, fontSize: 13),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (skills.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusMd),
              border: Border.all(color: tokens.border, width: 0.8),
            ),
            child: Text(
              l10n.skillEmptyHint,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 13.5,
                height: 1.5,
                decoration: TextDecoration.none,
                fontWeight: FontWeight.w400,
              ),
            ),
          )
        else
          for (final skill in skills) ...[
            _SkillCard(skill: skill),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

/// 在线浏览与一键安装 `https://www.skills.sh/` 技能市场弹窗
class _SkillsShBrowserDialog extends HookConsumerWidget {
  const _SkillsShBrowserDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final installedSkills = ref.watch(skillsProvider);
    final installedNames = {
      for (final s in installedSkills) s.name.trim().toLowerCase(),
    };

    final queryCtrl = useTextEditingController();
    final listScrollController = useScrollController();
    final results = useState<List<RegistrySkillItem>>(const []);
    final searching = useState(false);
    final hasSearched = useState(false);
    final errorMsg = useState<String?>(null);
    final installingIds = useState<Set<String>>(const {});

    Future<void> runSearch(String raw) async {
      final q = raw.trim();
      if (q.isEmpty) return;
      searching.value = true;
      errorMsg.value = null;
      hasSearched.value = true;
      try {
        final items = await ref
            .read(skillRegistryServiceProvider)
            .searchSkills(q, limit: 25);
        if (context.mounted) {
          results.value = items;
        }
      } catch (err) {
        if (context.mounted) {
          errorMsg.value = '$err';
        }
      } finally {
        if (context.mounted) {
          searching.value = false;
        }
      }
    }

    Future<void> handleInstall(RegistrySkillItem item) async {
      if (installingIds.value.contains(item.id)) return;
      installingIds.value = {...installingIds.value, item.id};
      try {
        final skill = await ref
            .read(skillRegistryServiceProvider)
            .fetchSkillFromRegistry(item);
        await ref.read(skillsProvider.notifier).upsert(skill);
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.skillImported(1),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        if (context.mounted) {
          installingIds.value = {...installingIds.value}..remove(item.id);
        }
      }
    }

    return DesktopDialogShell(
      maxWidth: 560,
      maxHeight: 580,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Text(
                      l10n.searchSkillsSh,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    const SizedBox(width: 8),
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        onTap: () => launchUrl(
                          Uri.parse('https://www.skills.sh/'),
                          mode: LaunchMode.externalApplication,
                        ),
                        child: Text(
                          'skills.sh ↗',
                          style: TextStyle(
                            color: tokens.accent,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                            decoration: TextDecoration.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              DesktopIconButton(
                icon: CupertinoIcons.xmark,
                size: 28,
                iconSize: 14,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: CupertinoSearchTextField(
                  controller: queryCtrl,
                  autofocus: true,
                  placeholder: l10n.searchSkillsShHint,
                  backgroundColor: tokens.surfaceSecondary,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 13.5),
                  placeholderStyle: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 13.5,
                  ),
                  onSubmitted: runSearch,
                ),
              ),
              const SizedBox(width: 8),
              CupertinoButton(
                color: tokens.accent,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                minimumSize: const Size(34, 34),
                onPressed: searching.value
                    ? null
                    : () => runSearch(queryCtrl.text),
                child: searching.value
                    ? const CupertinoActivityIndicator(radius: 7)
                    : Icon(
                        CupertinoIcons.search,
                        size: 15,
                        color: tokens.onAccent,
                      ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (errorMsg.value != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                errorMsg.value!,
                style: TextStyle(
                  color: tokens.danger,
                  fontSize: 12.5,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          Flexible(
            child: searching.value && results.value.isEmpty
                ? const Padding(
                    padding: EdgeInsets.symmetric(vertical: 40),
                    child: Center(child: CupertinoActivityIndicator()),
                  )
                : results.value.isEmpty
                ? Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        hasSearched.value
                            ? l10n.skillsShNoResults
                            : l10n.searchSkillsShHint,
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 13,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ),
                  )
                : CupertinoScrollbar(
                    controller: listScrollController,
                    child: ListView.separated(
                      controller: listScrollController,
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: results.value.length,
                      separatorBuilder: (_, _) => Container(
                        height: 0.6,
                        color: tokens.borderSubtle,
                      ),
                      itemBuilder: (context, index) {
                        final item = results.value[index];
                        final isInstalling = installingIds.value.contains(
                          item.id,
                        );
                        final isInstalled =
                            installedNames.contains(item.name.toLowerCase()) ||
                            installedNames.contains(item.skillId.toLowerCase());

                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: tokens.textPrimary,
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${item.source} · ${_formatInstalls(item.installs)}',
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
                              DesktopIconButton(
                                icon: CupertinoIcons.arrow_up_right_square,
                                size: 28,
                                iconSize: 14,
                                onTap: () => launchUrl(
                                  Uri.parse(item.pageUrl),
                                  mode: LaunchMode.externalApplication,
                                ),
                              ),
                              const SizedBox(width: 6),
                              CupertinoButton(
                                color: isInstalled
                                    ? tokens.surfaceSecondary
                                    : tokens.accent,
                                borderRadius: BorderRadius.circular(
                                  AppTokens.radiusSm,
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                minimumSize: const Size(30, 30),
                                onPressed: isInstalling
                                    ? null
                                    : () => handleInstall(item),
                                child: isInstalling
                                    ? const CupertinoActivityIndicator(
                                        radius: 6,
                                      )
                                    : Text(
                                        isInstalled
                                            ? l10n.installedSkill
                                            : l10n.installSkill,
                                        style: TextStyle(
                                          color: isInstalled
                                              ? tokens.textSecondary
                                              : tokens.onAccent,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  static String _formatInstalls(int count) {
    if (count >= 1000) {
      return '${(count / 1000).toStringAsFixed(1)}k';
    }
    return '$count';
  }
}

class _SkillCard extends ConsumerWidget {
  const _SkillCard({required this.skill});

  final SkillConfig skill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;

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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      skill.name,
                      style: TextStyle(
                        color: skill.enabled
                            ? tokens.textPrimary
                            : tokens.textTertiary,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                    if (skill.description.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        skill.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: tokens.textSecondary,
                          fontSize: 12.5,
                          height: 1.4,
                          decoration: TextDecoration.none,
                          fontWeight: FontWeight.w400,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              CupertinoSwitch(
                value: skill.enabled,
                activeTrackColor: tokens.accent,
                onChanged: (v) {
                  ref
                      .read(skillsProvider.notifier)
                      .toggleEnabled(skill.id, v);
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                minimumSize: const Size(30, 30),
                color: tokens.surfaceSecondary,
                borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                onPressed: () {
                  showCupertinoDialog<void>(
                    context: context,
                    barrierDismissible: true,
                    builder: (_) => _SkillEditorDialog(existing: skill),
                  );
                },
                child: Text(
                  l10n.edit,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 12.5),
                ),
              ),
              const Spacer(),
              DesktopIconButton(
                icon: CupertinoIcons.trash,
                size: 30,
                iconSize: 15,
                color: tokens.danger,
                hoverColor: tokens.dangerSoft,
                onTap: () => ref.read(skillsProvider.notifier).remove(skill.id),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkillEditorDialog extends HookConsumerWidget {
  const _SkillEditorDialog({this.existing});

  final SkillConfig? existing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final isEditing = existing != null;

    final nameCtrl = useTextEditingController(text: existing?.name ?? '');
    final descCtrl = useTextEditingController(
      text: existing?.description ?? '',
    );
    final instrCtrl = useTextEditingController(
      text: existing?.instructions ?? '',
    );

    Future<void> handleSave() async {
      if (nameCtrl.text.trim().isEmpty || instrCtrl.text.trim().isEmpty) {
        GomaoToast.show(context, l10n.validationRequired, isError: true);
        return;
      }
      await ref
          .read(skillsProvider.notifier)
          .upsert(
            SkillConfig(
              id: existing?.id ?? _uuid.v4(),
              name: nameCtrl.text.trim(),
              description: descCtrl.text.trim().isEmpty
                  ? nameCtrl.text.trim()
                  : descCtrl.text.trim(),
              instructions: instrCtrl.text.trim(),
              enabled: existing?.enabled ?? true,
              updatedAt: DateTime.now(),
            ),
          );
      if (context.mounted) Navigator.of(context).pop();
    }

    return DesktopDialogShell(
      maxWidth: 500,
      maxHeight: 600,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isEditing ? l10n.editSkill : l10n.addSkill,
              style: TextStyle(
                color: tokens.textPrimary,
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              l10n.skillNameLabel,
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
              autofocus: !isEditing,
              placeholder: l10n.skillNameHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.skillDescLabel,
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
              placeholder: l10n.skillDescHint,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
            const SizedBox(height: 12),
            Text(
              l10n.skillInstructionsLabel,
              style: TextStyle(
                color: tokens.textSecondary,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none,
              ),
            ),
            const SizedBox(height: 6),
            CupertinoTextField(
              controller: instrCtrl,
              placeholder: l10n.skillInstructionsHint,
              minLines: 6,
              maxLines: 12,
              padding: const EdgeInsets.all(10),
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
                    vertical: 9,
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
