import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/utils/platform_utils.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../application/mcp_client.dart';
import '../domain/tool_configs.dart';

const _uuid = Uuid();

/// 联网搜索与 MCP 工具生态配置页面（嵌入设置中心「联网与 MCP」分区）
class ToolsSettingsView extends HookConsumerWidget {
  const ToolsSettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final searchConfig = ref.watch(webSearchConfigProvider);
    final mcpServers = ref.watch(mcpServersProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    final baseUrlCtrl = useTextEditingController(text: searchConfig.baseUrl);
    final apiKeyCtrl = useTextEditingController();
    final keyLoaded = useState(false);

    useEffect(() {
      if (!keyLoaded.value) {
        ref.read(webSearchConfigProvider.notifier).readApiKey().then((val) {
          if (val != null && apiKeyCtrl.text.isEmpty) {
            apiKeyCtrl.text = val;
          }
          keyLoaded.value = true;
        });
      }
      return null;
    }, const []);

    Future<void> saveSearchConfig(WebSearchConfig next) async {
      await ref
          .read(webSearchConfigProvider.notifier)
          .save(next, apiKey: apiKeyCtrl.text);
      if (context.mounted) {
        GomaoToast.show(
          context,
          l10n.savedSuccess,
          icon: CupertinoIcons.checkmark_alt,
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 联网搜索配置卡片
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(AppTokens.radiusMd),
            border: Border.all(color: tokens.border, width: 0.8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.webSearchTitle,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.webSearchSubtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: CupertinoSlidingSegmentedControl<WebSearchProviderType>(
                  groupValue: searchConfig.providerType,
                  onValueChanged: (v) {
                    if (v == null) return;
                    final nextUrl = v == WebSearchProviderType.tavily
                        ? 'https://api.tavily.com'
                        : v == WebSearchProviderType.searxng &&
                              baseUrlCtrl.text.contains('tavily')
                        ? 'http://127.0.0.1:8080'
                        : baseUrlCtrl.text;
                    baseUrlCtrl.text = nextUrl;
                    ref
                        .read(webSearchConfigProvider.notifier)
                        .save(
                          searchConfig.copyWith(
                            providerType: v,
                            baseUrl: nextUrl,
                          ),
                        );
                  },
                  children: {
                    for (final type in WebSearchProviderType.values)
                      type: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          type.label,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                  },
                ),
              ),
              if (searchConfig.providerType !=
                  WebSearchProviderType.nativeOnly) ...[
                const SizedBox(height: 12),
                CupertinoTextField(
                  controller: baseUrlCtrl,
                  placeholder:
                      searchConfig.providerType == WebSearchProviderType.tavily
                      ? 'https://api.tavily.com'
                      : 'https://searx.example.com',
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                ),
                if (searchConfig.providerType ==
                    WebSearchProviderType.tavily) ...[
                  const SizedBox(height: 10),
                  CupertinoTextField(
                    controller: apiKeyCtrl,
                    obscureText: true,
                    placeholder: l10n.apiKeyHint,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: CupertinoButton(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 8,
                    ),
                    minimumSize: const Size(34, 34),
                    onPressed: () => saveSearchConfig(
                      searchConfig.copyWith(baseUrl: baseUrlCtrl.text.trim()),
                    ),
                    child: Text(
                      l10n.save,
                      style: TextStyle(
                        color: tokens.onAccent,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),

        // 2. MCP Server 管理区
        Row(
          children: [
            Expanded(
              child: Text(
                l10n.mcpServersTitle,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 16.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            CupertinoButton(
              color: tokens.accent,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              minimumSize: const Size(32, 32),
              onPressed: () {
                showCupertinoDialog<void>(
                  context: context,
                  builder: (_) => const _McpServerEditorDialog(),
                );
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(CupertinoIcons.plus, size: 14, color: tokens.onAccent),
                  const SizedBox(width: 5),
                  Text(
                    l10n.addMcpServer,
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
        const SizedBox(height: 10),
        if (mcpServers.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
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

class _McpServerCard extends HookConsumerWidget {
  const _McpServerCard({required this.server});

  final McpServerConfig server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final testing = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> handleTest() async {
      testing.value = true;
      try {
        final tools = await ref
            .read(mcpClientServiceProvider)
            .listToolsForServer(server);
        if (context.mounted) {
          GomaoToast.show(
            context,
            l10n.mcpToolsDiscovered(tools.length),
            icon: CupertinoIcons.checkmark_circle_fill,
          );
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        testing.value = false;
      }
    }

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
                            ),
                          ),
                        ),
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
                onPressed: testing.value ? null : handleTest,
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
                    builder: (_) => _McpServerEditorDialog(existing: server),
                  );
                },
                child: Text(
                  l10n.edit,
                  style: TextStyle(color: tokens.textPrimary, fontSize: 12.5),
                ),
              ),
              const Spacer(),
              CupertinoButton(
                padding: const EdgeInsets.all(6),
                minimumSize: const Size(30, 30),
                onPressed: () {
                  ref.read(mcpServersProvider.notifier).remove(server.id);
                },
                child: Icon(
                  CupertinoIcons.trash,
                  size: 16,
                  color: tokens.danger,
                ),
              ),
            ],
          ),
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

    Future<void> handleSave() async {
      if (nameCtrl.text.trim().isEmpty) {
        GomaoToast.show(context, l10n.validationRequired, isError: true);
        return;
      }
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
        enabled: existing?.enabled ?? true,
      );
      await ref.read(mcpServersProvider.notifier).upsert(config);
      if (context.mounted) Navigator.of(context).pop();
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: tokens.border, width: 0.9),
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.addMcpServer,
                    style: TextStyle(
                      color: tokens.textPrimary,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 14),
                  CupertinoTextField(
                    controller: nameCtrl,
                    placeholder: l10n.mcpServerNameHint,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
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
                          for (final t in McpTransportType.values)
                            t: Text(t.label),
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (transport.value == McpTransportType.streamableHttp)
                    CupertinoTextField(
                      controller: urlCtrl,
                      placeholder: 'https://mcp.example.com/mcp',
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                    )
                  else ...[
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
                      placeholder:
                          '-y @modelcontextprotocol/server-filesystem /path',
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
          ),
        ),
      ),
    );
  }
}
