import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/database/app_database.dart';
import 'package:cat_ball/core/network/llm_exception.dart';
import 'package:cat_ball/core/storage/folder_bookmark_service.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/features/attachments/application/attachment_picker_service.dart';
import 'package:cat_ball/features/attachments/presentation/attachment_widgets.dart';
import 'package:cat_ball/features/chat/application/chat_controller.dart';
import 'package:cat_ball/features/chat/application/voice_and_export_service.dart';
import 'package:cat_ball/features/chat/domain/conversation_branch.dart';
import 'package:cat_ball/features/chat/domain/conversation_parameters.dart';
import 'package:cat_ball/features/chat/domain/workspace.dart';
import 'package:cat_ball/features/chat/presentation/composer/conversation_settings_dialog.dart';
import 'package:cat_ball/features/chat/presentation/sidebar/conversation_sidebar.dart';
import 'package:cat_ball/features/settings/domain/app_settings.dart';
import 'package:cat_ball/features/tools/domain/tool_configs.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/file_diff_preview.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cat_ball/shared/widgets/model_brand_icon.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:path/path.dart' as p;

/// 现代多行复合对话输入面板
///
/// - **内联工具权限审批条**：桌面端直接在输入框上方展示 `拒绝 / 本会话始终允许 / 允许`；
/// - **同行技能/模式标签**：选择技能或响应模式后直接与文本输入保持同行，不强行换行；
/// - **底部操作栏**：左侧 `+` 多级级联菜单（附件 / 工作模式 / 技能 / MCP 开关）、
///   规范贴边的权限模式下拉、纯图标 MCP 连接器与联网按钮；
///   右侧上下文与用量圆环、桌面端锚点模型下拉框、语音、纯图标停止按钮与随时可连发的发送按钮。
class ChatComposer extends HookConsumerWidget {
  const ChatComposer({
    super.key,
    required this.activeConversation,
    required this.activeModel,
    required this.isStreaming,
    this.activeWorkspace,
    this.enableFileDrop = true,
    this.onPickModel,
    this.onSelectWorkspace,
    this.onOpenProviderSettings,
    this.onOpenMcpSettings,
    this.autofocus = false,
  });

  final ConversationEntity? activeConversation;
  final ModelConfigEntity? activeModel;
  final bool isStreaming;
  final ChatWorkspace? activeWorkspace;
  final bool enableFileDrop;
  final void Function(GlobalKey? anchorKey)? onPickModel;
  final ValueChanged<String>? onSelectWorkspace;
  final VoidCallback? onOpenProviderSettings;
  final VoidCallback? onOpenMcpSettings;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = useTextEditingController();
    final focusNode = useFocusNode();
    final plusButtonKey = useMemoized(GlobalKey.new);
    final folderButtonKey = useMemoized(GlobalKey.new);
    final gitBranchButtonKey = useMemoized(GlobalKey.new);
    final permButtonKey = useMemoized(GlobalKey.new);
    final mcpButtonKey = useMemoized(GlobalKey.new);
    final contextRingKey = useMemoized(GlobalKey.new);
    final modelButtonKey = useMemoized(GlobalKey.new);

    final hasText = useState(false);
    final isRecording = useState(false);
    final isTranscribing = useState(false);
    final isDraggingOverComposer = useState(false);
    final isPlusMenuOpen = useState(false);
    final gitBranch = useState<String?>(null);

    // `/` 技能与指令、`@` 文件上下文快捷浮层状态（单实例 OverlayEntry + ValueNotifier，保证滚动与搜索状态零重置）
    final composerLayerLink = useMemoized(LayerLink.new);
    final activeTrigger = useState<_ComposerTriggerMatch?>(null);
    final dismissedTriggerSpan = useRef<String?>(null);
    final quickSelectedIndex = useState(0);
    final keyboardNavTick = useState(0);
    final workspaceFiles = useState<List<_WorkspaceFileEntry>>(const []);
    final indexedWorkspaceKey = useRef<String?>(null);
    final browseDir = useState<String?>(null);
    final browseDirEntries = useState<List<_WorkspaceFileEntry>>(const []);
    final browseAccessDenied = useState(false);
    final folderRefreshNonce = useState(0);
    final panelSearchQuery = useState('');
    final quickOverlayEntry = useRef<OverlayEntry?>(null);
    final overlayViewState = useMemoized(
      () => ValueNotifier<_QuickOverlayViewState?>(null),
    );
    useEffect(() => overlayViewState.dispose, [overlayViewState]);

    final settings = ref.watch(appSettingsProvider);
    final draft = ref.watch(chatDraftProvider);
    final pendingAttachments = ref.watch(pendingAttachmentsProvider);
    final mcpServers = ref.watch(mcpServersProvider);
    final allSkills = ref.watch(skillsProvider);
    final allWorkspaces = ref.watch(workspacesProvider);
    final tokens = context.tokens;
    final l10n = context.l10n;

    final primaryDir = activeWorkspace?.directoryPath;

    // 异步读取主目录所在 Git 分支名（先恢复 macOS 沙盒书签再直接读 .git/HEAD；授权刷新后自动重载）
    useEffect(() {
      if (!PlatformUtils.isDesktop ||
          primaryDir == null ||
          primaryDir.isEmpty) {
        gitBranch.value = null;
        return null;
      }
      var cancelled = false;
      Future<void>(() async {
        await ref.read(folderBookmarkServiceProvider).ensureAccess(primaryDir);
        final branch = await readGitBranchForDirectory(primaryDir);
        if (!cancelled) {
          gitBranch.value = branch;
        }
      });
      return () {
        cancelled = true;
      };
    }, [primaryDir, folderRefreshNonce.value]);

    final convId = activeConversation?.id;
    final pendingApproval = convId == null
        ? null
        : ref.watch(pendingToolApprovalProvider)[convId];
    final queuedMessages = convId == null
        ? const <QueuedUserMessage>[]
        : (ref.watch(queuedMessagesProvider)[convId] ??
              const <QueuedUserMessage>[]);
    final messages = convId == null
        ? const <MessageEntity>[]
        : (ref.watch(conversationMessagesProvider(convId)).value ??
              const <MessageEntity>[]);

    // 告知控制器当前前端已挂载内联审批卡片（统一通过 microtask 延迟状态变更，避免在 build/dispose 期触发 Riverpod 警告）
    useEffect(() {
      final notifier = ref.read(inlineApprovalUiAttachedProvider.notifier);
      Future.microtask(notifier.attach);
      return () {
        Future.microtask(notifier.detach);
      };
    }, const []);

    // 计算 `@` 上下文可直接浏览的本地文件夹列表：优先当前工作区目录，全局态自动兜底展示所有工作区已关联目录
    final effectiveContextDirs = useMemoized(() {
      final wsDirs = activeWorkspace?.directoryPaths ?? const <String>[];
      if (wsDirs.isNotEmpty) {
        return wsDirs.map(p.canonicalize).toList();
      }
      final fallback = ChatWorkspace.normalizeDirectories([
        for (final ws in allWorkspaces) ...ws.directoryPaths,
      ]);
      return fallback.map(p.canonicalize).toList();
    }, [activeWorkspace?.directoryPaths.join('\n'), allWorkspaces]);

    final workspaceDirsKey = effectiveContextDirs.join('\n');
    final effectiveBrowseDir =
        browseDir.value ??
        (effectiveContextDirs.length == 1 ? effectiveContextDirs.first : null);

    // 预热 BFS 全工作区文件与文件夹索引（无需等到输入 `@` 才开始扫描，输入 `@` 瞬间秒出结果）
    useEffect(() {
      if (workspaceDirsKey != indexedWorkspaceKey.value) {
        indexedWorkspaceKey.value = null;
        workspaceFiles.value = const [];
        browseDir.value = null;
        browseDirEntries.value = const [];
        browseAccessDenied.value = false;
      }
      if (!PlatformUtils.isDesktop || workspaceDirsKey.isEmpty) {
        return null;
      }
      var cancelled = false;
      final dirs = List<String>.from(effectiveContextDirs);
      Future<void>(() async {
        await ref.read(folderBookmarkServiceProvider).ensureAccessAll(dirs);
        final entries = await _indexWorkspaceFiles(dirs);
        if (!cancelled) {
          indexedWorkspaceKey.value = workspaceDirsKey;
          workspaceFiles.value = entries;
        }
      });
      return () {
        cancelled = true;
      };
    }, [workspaceDirsKey, folderRefreshNonce.value]);

    // 关闭 `@` 面板时重置临时钻取路径与搜索词
    useEffect(() {
      if (activeTrigger.value?.kind != _ComposerTriggerKind.at) {
        browseDir.value = null;
        panelSearchQuery.value = '';
      }
      return null;
    }, [activeTrigger.value?.kind]);

    // 预热并实时列出当前浏览文件夹的直接子项（支持任意深度钻取，并明确识别 macOS 沙盒权限受限状态）
    useEffect(() {
      final dir = effectiveBrowseDir;
      if (!PlatformUtils.isDesktop || dir == null || dir.isEmpty) {
        browseDirEntries.value = const [];
        browseAccessDenied.value = false;
        return null;
      }
      var cancelled = false;
      final wsRoots = List<String>.from(effectiveContextDirs);
      Future<void>(() async {
        await ref.read(folderBookmarkServiceProvider).ensureAccess(dir);
        final res = await _listDirectChildren(dir, wsRoots);
        if (!cancelled) {
          browseDirEntries.value = res.entries;
          browseAccessDenied.value = res.accessDenied;
        }
      });
      return () {
        cancelled = true;
      };
    }, [effectiveBrowseDir, workspaceDirsKey, folderRefreshNonce.value]);

    useEffect(() {
      void listener() {
        final next = controller.text.trim().isNotEmpty;
        if (hasText.value != next) hasText.value = next;

        final detected = _detectComposerTrigger(
          controller.text,
          controller.selection,
        );
        if (detected == null) {
          dismissedTriggerSpan.value = null;
          if (activeTrigger.value != null) {
            activeTrigger.value = null;
            quickSelectedIndex.value = 0;
          }
          return;
        }
        final spanKey =
            '${detected.kind.name}:${detected.start}:${detected.query}';
        if (dismissedTriggerSpan.value == spanKey) {
          if (activeTrigger.value != null) activeTrigger.value = null;
          return;
        }
        if (activeTrigger.value != detected) {
          activeTrigger.value = detected;
          quickSelectedIndex.value = 0;
        }
      }

      controller.addListener(listener);
      return () => controller.removeListener(listener);
    }, [controller]);

    final currentParams = activeConversation != null
        ? ConversationParameters.fromJsonString(
            activeConversation!.parametersJson,
          )
        : draft.parameters;

    final selectedSkills = [
      for (final s in allSkills)
        if (s.enabled && currentParams.activeSkillIds.contains(s.id)) s,
    ];

    final effectiveContextLimit = currentParams.effectiveContextLimit(
      activeModel?.contextWindow,
    );
    final usedContextTokens = estimateConversationContextTokens(
      allMessages: messages,
      parameters: currentParams,
      systemPrompt:
          activeConversation?.systemPromptOverride ??
          draft.systemPromptOverride,
    );
    final contextRatio = effectiveContextLimit > 0
        ? (usedContextTokens / effectiveContextLimit).clamp(0.0, 1.0)
        : 0.0;

    final canSend =
        hasText.value ||
        pendingAttachments.isNotEmpty ||
        selectedSkills.isNotEmpty;

    final lastActiveMessage = useMemoized(() {
      if (convId == null || messages.isEmpty) return null;
      final path = ConversationBranchTree.resolveActivePath(
        allMessages: messages,
        branchState: currentParams.branchState,
      );
      return path.isEmpty ? null : path.last.message;
    }, [convId, messages, currentParams.branchState]);

    // 末尾 AI 回复被手动停止或中途断流出错且当前输入框为空时，展示 ChatGPT 风格「继续」按钮
    final canContinue =
        !isStreaming &&
        !canSend &&
        convId != null &&
        lastActiveMessage != null &&
        lastActiveMessage.role == 'assistant' &&
        (lastActiveMessage.status == 'cancelled' ||
            lastActiveMessage.status == 'error');

    Future<void> handleContinue() async {
      if (convId == null) return;
      try {
        await ref
            .read(chatControllerProvider.notifier)
            .continueLastAssistantMessage(convId);
      } on LlmException catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, err.message, isError: true);
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      }
    }

    Future<void> saveParams(ConversationParameters next) {
      return ref
          .read(chatControllerProvider.notifier)
          .updateConversationSettings(
            conversationId: activeConversation?.id,
            parameters: next,
          );
    }

    void applyPickResult(PickAttachmentsResult result) {
      if (result.attachments.isNotEmpty) {
        ref
            .read(pendingAttachmentsProvider.notifier)
            .addAll(result.attachments);
      }
      if (result.skippedTooLarge > 0 && context.mounted) {
        GomaoToast.show(context, l10n.attachmentTooLarge, isError: true);
      }
    }

    Future<void> handleSmartPaste() async {
      final picker = ref.read(attachmentPickerServiceProvider);
      final imageRes = await picker.readClipboardImages();
      if (imageRes.attachments.isNotEmpty || imageRes.skippedTooLarge > 0) {
        applyPickResult(imageRes);
        return;
      }
      final clipText = await Clipboard.getData(Clipboard.kTextPlain);
      final pasted = clipText?.text;
      if (pasted == null || pasted.isEmpty) return;

      final value = controller.value;
      final selection = value.selection;
      if (!selection.isValid) {
        final nextText = '${value.text}$pasted';
        controller.value = TextEditingValue(
          text: nextText,
          selection: TextSelection.collapsed(offset: nextText.length),
        );
        return;
      }
      final start = selection.start.clamp(0, value.text.length);
      final end = selection.end.clamp(0, value.text.length);
      final nextText = value.text.replaceRange(start, end, pasted);
      controller.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: start + pasted.length),
      );
    }

    Future<void> handlePickFilesDirect() async {
      final picker = ref.read(attachmentPickerServiceProvider);
      if (PlatformUtils.isDesktop) {
        applyPickResult(await picker.pickFiles());
        return;
      }
      await showCupertinoModalPopup<void>(
        context: context,
        builder: (sheetCtx) => CupertinoActionSheet(
          title: Text(l10n.attachFile),
          actions: [
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                applyPickResult(await picker.pickImagesFromGallery());
              },
              child: Text(l10n.pickImageGallery),
            ),
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                applyPickResult(await picker.takePhoto());
              },
              child: Text(l10n.takePhoto),
            ),
            CupertinoActionSheetAction(
              onPressed: () async {
                Navigator.of(sheetCtx).pop();
                applyPickResult(await picker.pickFiles());
              },
              child: Text(l10n.chooseFiles),
            ),
          ],
          cancelButton: CupertinoActionSheetAction(
            onPressed: () => Navigator.of(sheetCtx).pop(),
            child: Text(l10n.cancel),
          ),
        ),
      );
    }

    Future<void> handleToggleMcpServer(String id) async {
      final target = mcpServers.where((s) => s.id == id).firstOrNull;
      if (target != null) {
        await ref
            .read(mcpServersProvider.notifier)
            .toggleEnabled(target.id, !target.enabled);
      }
    }

    Future<void> handleOpenMcpMenu() async {
      if (!PlatformUtils.isDesktop && context.isCompactLayout) {
        FocusManager.instance.primaryFocus?.unfocus();
        await showCupertinoModalPopup<void>(
          context: context,
          barrierDismissible: true,
          builder: (_) =>
              _MobileMcpBottomSheet(onToggle: handleToggleMcpServer),
        );
        return;
      }
      final picked = await showDesktopPopupMenu<String>(
        context: context,
        anchorKey: mcpButtonKey,
        preferAbove: true,
        minWidth: 214,
        items: [
          if (mcpServers.isEmpty)
            DesktopMenuItem<String>(label: l10n.noMcpServers, enabled: false)
          else
            for (final s in mcpServers)
              DesktopMenuItem<String>(
                value: 'mcp_toggle:${s.id}',
                label: s.name,
                iconWidget: McpConnectorIcon(
                  size: 14,
                  color: s.enabled ? tokens.accent : tokens.textSecondary,
                ),
                isSelected: s.enabled,
              ),
        ],
      );
      if (picked == null) return;
      if (picked.startsWith('mcp_toggle:')) {
        await handleToggleMcpServer(picked.substring(11));
      }
    }

    /// 左侧 `+` 多级级联下拉菜单（桌面端多级悬浮菜单；移动端弹出原生贴底工具面板：相册/拍照/文件 + 工作模式 + 技能 + 权限模式）
    Future<void> handleOpenPlusMenu() async {
      if (!PlatformUtils.isDesktop && context.isCompactLayout) {
        FocusManager.instance.primaryFocus?.unfocus();
        final picker = ref.read(attachmentPickerServiceProvider);
        final enabledSkills = allSkills.where((s) => s.enabled).toList();
        await showCupertinoModalPopup<void>(
          context: context,
          barrierDismissible: true,
          builder: (sheetCtx) => _MobileComposerToolsSheet(
            responseMode: currentParams.responseMode,
            permissionMode: currentParams.permissionMode,
            enabledSkills: enabledSkills,
            activeSkillIds: currentParams.activeSkillIds,
            onPickGallery: () async {
              Navigator.of(sheetCtx).pop();
              applyPickResult(await picker.pickImagesFromGallery());
            },
            onTakePhoto: () async {
              Navigator.of(sheetCtx).pop();
              applyPickResult(await picker.takePhoto());
            },
            onPickFiles: () async {
              Navigator.of(sheetCtx).pop();
              applyPickResult(await picker.pickFiles());
            },
            onSelectResponseMode: (mode) {
              saveParams(currentParams.copyWith(responseMode: mode));
              Navigator.of(sheetCtx).pop();
            },
            onToggleSkill: (skillId) {
              final next = List<String>.from(currentParams.activeSkillIds);
              if (next.contains(skillId)) {
                next.remove(skillId);
              } else {
                next.add(skillId);
              }
              saveParams(currentParams.copyWith(activeSkillIds: next));
              Navigator.of(sheetCtx).pop();
            },
            onSelectPermissionMode: (mode) {
              saveParams(currentParams.copyWith(permissionMode: mode));
              Navigator.of(sheetCtx).pop();
            },
            onManageSkills: onOpenMcpSettings == null
                ? null
                : () {
                    Navigator.of(sheetCtx).pop();
                    onOpenMcpSettings?.call();
                  },
          ),
        );
        return;
      }
      final enabledSkills = allSkills.where((s) => s.enabled).toList();
      final modeChildren = <DesktopMenuItem<String>>[
        DesktopMenuItem<String>(
          value: 'mode:normal',
          label: l10n.modeNormalTitle,
          subtitle: l10n.modeNormalDesc,
          icon: CupertinoIcons.chat_bubble_2,
          isSelected: currentParams.responseMode == ChatResponseMode.normal,
        ),
        DesktopMenuItem<String>(
          value: 'mode:answerOnly',
          label: l10n.modeAnswerOnlyTitle,
          subtitle: l10n.modeAnswerOnlyDesc,
          icon: CupertinoIcons.bolt,
          isSelected: currentParams.responseMode == ChatResponseMode.answerOnly,
        ),
        DesktopMenuItem<String>(
          value: 'mode:plan',
          label: l10n.modePlanTitle,
          subtitle: l10n.modePlanDesc,
          icon: CupertinoIcons.list_bullet_below_rectangle,
          isSelected: currentParams.responseMode == ChatResponseMode.plan,
        ),
      ];

      final skillChildren = <DesktopMenuItem<String>>[
        if (enabledSkills.isEmpty)
          DesktopMenuItem<String>(label: l10n.noEnabledSkills, enabled: false)
        else
          for (final s in enabledSkills)
            DesktopMenuItem<String>(
              value: 'skill:${s.id}',
              label: s.name,
              icon: CupertinoIcons.sparkles,
              isSelected: currentParams.activeSkillIds.contains(s.id),
            ),
        if (onOpenMcpSettings != null)
          DesktopMenuItem<String>(
            value: 'manage_skills',
            label: l10n.manageSkills,
            icon: CupertinoIcons.settings,
            dividerBefore: true,
          ),
      ];

      final mcpChildren = <DesktopMenuItem<String>>[
        if (mcpServers.isEmpty)
          DesktopMenuItem<String>(label: l10n.noMcpServers, enabled: false)
        else
          for (final s in mcpServers)
            DesktopMenuItem<String>(
              value: 'mcp_toggle:${s.id}',
              label: s.name,
              iconWidget: McpConnectorIcon(
                size: 14,
                color: s.enabled ? tokens.accent : tokens.textSecondary,
              ),
              isSelected: s.enabled,
            ),
      ];

      isPlusMenuOpen.value = true;
      String? picked;
      try {
        picked = await showDesktopPopupMenu<String>(
          context: context,
          anchorKey: plusButtonKey,
          preferAbove: true,
          minWidth: 196,
          items: [
            DesktopMenuItem<String>(
              value: 'files',
              label: l10n.attachFile,
              icon: CupertinoIcons.paperclip,
            ),
            DesktopMenuItem<String>(
              label: l10n.modeMenuLabel,
              icon: CupertinoIcons.compass,
              dividerBefore: true,
              children: modeChildren,
            ),
            DesktopMenuItem<String>(
              label: l10n.skillsMenuLabel,
              icon: CupertinoIcons.sparkles,
              children: skillChildren,
            ),
            DesktopMenuItem<String>(
              label: l10n.connectorsMenuLabel,
              iconWidget: McpConnectorIcon(
                size: 14.5,
                color: tokens.textPrimary,
              ),
              children: mcpChildren,
            ),
          ],
        );
      } finally {
        if (context.mounted) isPlusMenuOpen.value = false;
      }
      if (!context.mounted || picked == null) return;
      if (picked == 'files') {
        await handlePickFilesDirect();
      } else if (picked == 'mode:normal') {
        await saveParams(
          currentParams.copyWith(responseMode: ChatResponseMode.normal),
        );
        focusNode.requestFocus();
      } else if (picked == 'mode:answerOnly') {
        await saveParams(
          currentParams.copyWith(responseMode: ChatResponseMode.answerOnly),
        );
        focusNode.requestFocus();
      } else if (picked == 'mode:plan') {
        await saveParams(
          currentParams.copyWith(responseMode: ChatResponseMode.plan),
        );
        focusNode.requestFocus();
      } else if (picked.startsWith('skill:')) {
        final id = picked.substring(6);
        final nextIds = List<String>.from(currentParams.activeSkillIds);
        if (nextIds.contains(id)) {
          nextIds.remove(id);
        } else {
          nextIds.add(id);
        }
        await saveParams(currentParams.copyWith(activeSkillIds: nextIds));
        focusNode.requestFocus();
      } else if (picked.startsWith('mcp_toggle:')) {
        await handleToggleMcpServer(picked.substring(11));
      } else if (picked == 'manage_skills') {
        onOpenMcpSettings?.call();
      }
    }

    /// 底部栏文件夹 / 工作区下拉菜单（工作区内支持关联和管理多个本地文件夹，全局态支持快捷切换或新建工作区）
    Future<void> handleOpenFolderMenu() async {
      final ws = activeWorkspace;
      if (ws != null) {
        final dirs = ws.directoryPaths;
        final items = <DesktopMenuItem<String>>[
          for (var i = 0; i < dirs.length; i++)
            DesktopMenuItem<String>(
              label: ChatWorkspace.folderDisplayName(dirs[i]),
              subtitle: ChatWorkspace.formatDisplayDirectory(dirs[i]),
              icon: CupertinoIcons.folder_fill,
              isSelected: i == 0,
              children: [
                if (i > 0)
                  DesktopMenuItem<String>(
                    value: 'primary:$i',
                    label: l10n.setPrimaryFolder,
                    icon: CupertinoIcons.star,
                  ),
                DesktopMenuItem<String>(
                  value: 'reveal:$i',
                  label: l10n.revealInFileManager,
                  icon: CupertinoIcons.folder_open,
                ),
                DesktopMenuItem<String>(
                  value: 'remove:$i',
                  label: l10n.clearFolder,
                  icon: CupertinoIcons.trash,
                  isDestructive: true,
                  dividerBefore: true,
                ),
              ],
            ),
          DesktopMenuItem<String>(
            value: 'add_folder',
            label: l10n.addFolder,
            icon: CupertinoIcons.folder_badge_plus,
            dividerBefore: dirs.isNotEmpty,
          ),
          DesktopMenuItem<String>(
            value: 'edit_workspace',
            label: l10n.editWorkspace,
            icon: CupertinoIcons.pencil,
          ),
        ];

        final picked = await showDesktopPopupMenu<String>(
          context: context,
          anchorKey: folderButtonKey,
          preferAbove: true,
          minWidth: 260,
          maxWidth: 320,
          items: items,
        );
        if (!context.mounted || picked == null) return;
        if (picked == 'add_folder') {
          final pickedUri = await FilePicker.pickDirectory(
            dialogTitle: l10n.workspaceFolderLabel,
            initialDirectory: dirs.isNotEmpty ? dirs.last : null,
          );
          if (pickedUri == null) return;
          final path = pickedUri.scheme == 'file'
              ? pickedUri.toFilePath()
              : pickedUri.path;
          if (path.trim().isNotEmpty) {
            await ref
                .read(workspacesProvider.notifier)
                .addDirectory(ws.id, path.trim());
          }
        } else if (picked == 'edit_workspace') {
          await showWorkspaceEditorDialog(
            context: context,
            ref: ref,
            existing: ws,
          );
        } else if (picked.startsWith('primary:')) {
          final idx = int.tryParse(picked.substring(8));
          if (idx != null && idx >= 0 && idx < dirs.length) {
            await ref
                .read(workspacesProvider.notifier)
                .setPrimaryDirectory(ws.id, dirs[idx]);
          }
        } else if (picked.startsWith('reveal:')) {
          final idx = int.tryParse(picked.substring(7));
          if (idx != null && idx >= 0 && idx < dirs.length) {
            await revealFolderInFileManager(dirs[idx]);
          }
        } else if (picked.startsWith('remove:')) {
          final idx = int.tryParse(picked.substring(7));
          if (idx != null && idx >= 0 && idx < dirs.length) {
            await ref
                .read(workspacesProvider.notifier)
                .removeDirectory(ws.id, dirs[idx]);
          }
        }
        return;
      }

      // 全局未选中工作区时：列出已有工作区快捷进入，或直接新建工作区
      final items = <DesktopMenuItem<String>>[
        for (final item in allWorkspaces)
          DesktopMenuItem<String>(
            value: 'select:${item.id}',
            label: item.name,
            subtitle: item.hasDirectory
                ? item.displayDirectories.join(' · ')
                : null,
            icon: item.hasDirectory
                ? CupertinoIcons.folder_fill
                : CupertinoIcons.folder,
          ),
        DesktopMenuItem<String>(
          value: 'new_workspace',
          label: l10n.newWorkspace,
          icon: CupertinoIcons.folder_badge_plus,
          dividerBefore: allWorkspaces.isNotEmpty,
        ),
      ];

      final picked = await showDesktopPopupMenu<String>(
        context: context,
        anchorKey: folderButtonKey,
        preferAbove: true,
        minWidth: 230,
        maxWidth: 300,
        items: items,
      );
      if (!context.mounted || picked == null) return;
      if (picked == 'new_workspace') {
        final created = await showWorkspaceEditorDialog(
          context: context,
          ref: ref,
        );
        if (created != null) {
          onSelectWorkspace?.call(created.id);
        }
      } else if (picked.startsWith('select:')) {
        onSelectWorkspace?.call(picked.substring(7));
      }
    }

    /// 规范贴边的权限模式下拉菜单（与按钮紧贴 6px，风格与其他下拉菜单完全一致）
    Future<void> handleOpenPermissionPopover() async {
      final warningColor = context.isDark
          ? const Color(0xFFF59E0B)
          : const Color(0xFF9A3412);
      final picked = await showDesktopPopupMenu<AgentPermissionMode>(
        context: context,
        anchorKey: permButtonKey,
        preferAbove: true,
        minWidth: 296,
        maxWidth: 320,
        items: [
          DesktopMenuItem<AgentPermissionMode>(
            value: AgentPermissionMode.askApproval,
            label: l10n.permissionAskTitle,
            subtitle: l10n.permissionAskSubtitle,
            icon: CupertinoIcons.checkmark_shield,
            isSelected:
                currentParams.permissionMode == AgentPermissionMode.askApproval,
          ),
          DesktopMenuItem<AgentPermissionMode>(
            value: AgentPermissionMode.autoSafe,
            label: l10n.permissionSmartTitle,
            subtitle: l10n.permissionSmartSubtitle,
            icon: CupertinoIcons.wand_stars,
            isSelected:
                currentParams.permissionMode == AgentPermissionMode.autoSafe,
          ),
          DesktopMenuItem<AgentPermissionMode>(
            value: AgentPermissionMode.fullAccess,
            label: l10n.permissionFullTitle,
            subtitle: l10n.permissionFullSubtitle,
            icon: CupertinoIcons.exclamationmark_shield,
            color: warningColor,
            isSelected:
                currentParams.permissionMode == AgentPermissionMode.fullAccess,
          ),
        ],
      );
      if (picked != null) {
        await saveParams(currentParams.copyWith(permissionMode: picked));
      }
    }

    Future<void> handleVoiceToggle() async {
      if (isTranscribing.value) return;
      final voice = ref.read(voiceTranscriptionServiceProvider);

      if (!isRecording.value) {
        try {
          final started = await voice.startRecording();
          if (started) {
            isRecording.value = true;
          }
        } on LlmException catch (err) {
          if (context.mounted) {
            GomaoToast.show(context, err.message, isError: true);
          }
        } catch (err) {
          if (context.mounted) {
            GomaoToast.show(context, '$err', isError: true);
          }
        }
        return;
      }

      isRecording.value = false;
      final audioPath = await voice.stopRecording();
      if (audioPath == null) return;

      isTranscribing.value = true;
      try {
        final text = await voice.transcribeFile(audioPath);
        if (text.isNotEmpty) {
          final prefix = controller.text.isEmpty ? '' : '${controller.text} ';
          controller.text = '$prefix$text';
          controller.selection = TextSelection.collapsed(
            offset: controller.text.length,
          );
        }
      } on LlmException catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, err.message, isError: true);
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        isTranscribing.value = false;
      }
    }

    Future<void> handleSend({bool interrupt = false}) async {
      final text = controller.text.trim();
      final skillIds = selectedSkills.map((s) => s.id).toList();
      if (text.isEmpty && pendingAttachments.isEmpty && skillIds.isEmpty) {
        return;
      }
      final attachments = ref
          .read(pendingAttachmentsProvider.notifier)
          .takeAll();
      controller.clear();
      // 发送后立即清空输入框中已选技能标签（本轮技能已绑定到该条消息，不会残留污染后续消息）
      if (currentParams.activeSkillIds.isNotEmpty) {
        await saveParams(currentParams.copyWith(activeSkillIds: const []));
      }
      try {
        await ref
            .read(chatControllerProvider.notifier)
            .sendMessage(
              text: text,
              attachments: attachments,
              skillIds: skillIds,
              interrupt: interrupt,
            );
      } on LlmException catch (err) {
        if (controller.text.isEmpty && text.isNotEmpty) {
          controller.text = text;
        }
        if (attachments.isNotEmpty) {
          ref.read(pendingAttachmentsProvider.notifier).addAll(attachments);
        }
        if (skillIds.isNotEmpty) {
          await saveParams(currentParams.copyWith(activeSkillIds: skillIds));
        }
        if (context.mounted) {
          GomaoToast.show(
            context,
            err.message,
            icon: CupertinoIcons.exclamationmark_triangle_fill,
            isError: true,
          );
          if (err.kind == LlmErrorKind.unsupported) {
            onOpenProviderSettings?.call();
          }
        }
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      }
    }

    void handleStop() {
      final id = activeConversation?.id;
      if (id != null) {
        ref.read(chatControllerProvider.notifier).stopGeneration(id);
      }
    }

    Future<void> handleToggleWebSearch() async {
      await saveParams(
        currentParams.copyWith(enableWebSearch: !currentParams.enableWebSearch),
      );
    }

    final trigger = activeTrigger.value;
    final canonicalWorkspaceRoots = effectiveContextDirs;

    // 计算当前 `@` 面板的面包屑路径与返回上级目标
    String? currentBrowseLabel;
    bool canNavigateUp = false;
    String? parentBrowseDir;
    if (trigger?.kind == _ComposerTriggerKind.at &&
        effectiveBrowseDir != null) {
      final cur = effectiveBrowseDir;
      String? matchedRoot;
      for (final root in canonicalWorkspaceRoots) {
        if (cur == root || p.isWithin(root, cur)) {
          matchedRoot = root;
          break;
        }
      }
      if (matchedRoot != null) {
        final rootName = ChatWorkspace.folderDisplayName(matchedRoot);
        if (cur == matchedRoot) {
          currentBrowseLabel = rootName;
          if (canonicalWorkspaceRoots.length > 1) {
            canNavigateUp = true;
            parentBrowseDir = null;
          }
        } else {
          final rel = p.relative(cur, from: matchedRoot);
          currentBrowseLabel = '$rootName/$rel';
          canNavigateUp = true;
          parentBrowseDir = p.dirname(cur);
        }
      }
    }

    // 构造当前 `/`（技能/模式）或 `@`（支持文件夹钻取 + 全工作区实时搜索）快捷候选列表
    final quickCommandItems = <_QuickCommandItem>[];
    final effectiveAtQuery = panelSearchQuery.value.trim().isNotEmpty
        ? panelSearchQuery.value.trim().toLowerCase()
        : (trigger?.query ?? '').trim().toLowerCase();

    if (trigger != null) {
      final q = trigger.query.toLowerCase();
      if (trigger.kind == _ComposerTriggerKind.slash) {
        final enabledSkills = allSkills.where((s) => s.enabled).toList();
        for (final s in enabledSkills) {
          if (q.isEmpty ||
              s.name.toLowerCase().contains(q) ||
              s.description.toLowerCase().contains(q)) {
            quickCommandItems.add(
              _QuickCommandItem(
                id: 'skill:${s.id}',
                title: '/${s.name}',
                subtitle: s.description.trim().isNotEmpty
                    ? s.description.trim()
                    : null,
                icon: CupertinoIcons.sparkles,
                isSelected: currentParams.activeSkillIds.contains(s.id),
              ),
            );
          }
        }
        final modes = [
          (
            id: 'mode:plan',
            cmd: 'plan',
            title: '/plan · ${l10n.modePlanTitle}',
            desc: l10n.modePlanDesc,
            icon: CupertinoIcons.list_bullet_below_rectangle,
            selected: currentParams.responseMode == ChatResponseMode.plan,
          ),
          (
            id: 'mode:answerOnly',
            cmd: 'answer',
            title: '/answer · ${l10n.modeAnswerOnlyTitle}',
            desc: l10n.modeAnswerOnlyDesc,
            icon: CupertinoIcons.bolt,
            selected: currentParams.responseMode == ChatResponseMode.answerOnly,
          ),
          (
            id: 'mode:normal',
            cmd: 'normal',
            title: '/normal · ${l10n.modeNormalTitle}',
            desc: l10n.modeNormalDesc,
            icon: CupertinoIcons.chat_bubble_2,
            selected: currentParams.responseMode == ChatResponseMode.normal,
          ),
        ];
        var addedModeDivider = false;
        for (final m in modes) {
          if (q.isEmpty ||
              m.cmd.contains(q) ||
              m.title.toLowerCase().contains(q)) {
            quickCommandItems.add(
              _QuickCommandItem(
                id: m.id,
                title: m.title,
                subtitle: m.desc,
                icon: m.icon,
                isSelected: m.selected,
                dividerBefore:
                    !addedModeDivider && quickCommandItems.isNotEmpty,
              ),
            );
            addedModeDivider = true;
          }
        }
      } else {
        // `@` 上下文选择：
        // - 无搜索词：按文件夹层级浏览（多文件夹工作区先列根目录，单文件夹/已进入目录列当前目录的文件夹与文件，点击文件夹进入下级）
        // - 有搜索词：全工作区实时搜索匹配的文件与文件夹（优先当前浏览目录下的命中）
        final showWorkspacePrefix = canonicalWorkspaceRoots.length > 1;
        if (effectiveAtQuery.isEmpty) {
          if (effectiveBrowseDir == null &&
              canonicalWorkspaceRoots.length > 1) {
            for (final root in canonicalWorkspaceRoots) {
              quickCommandItems.add(
                _QuickCommandItem(
                  id: 'dir:$root',
                  title: ChatWorkspace.folderDisplayName(root),
                  subtitle: ChatWorkspace.formatDisplayDirectory(root),
                  icon: CupertinoIcons.folder_fill,
                  isFolder: true,
                ),
              );
            }
          } else if (browseAccessDenied.value && effectiveBrowseDir != null) {
            quickCommandItems.add(
              _QuickCommandItem(
                id: 'reauth_dir:$effectiveBrowseDir',
                title: l10n.quickReauthFolderTitle(
                  ChatWorkspace.folderDisplayName(effectiveBrowseDir),
                ),
                subtitle: l10n.quickReauthFolderSubtitle,
                icon: CupertinoIcons.lock_shield,
              ),
            );
          } else if (canonicalWorkspaceRoots.isEmpty &&
              PlatformUtils.isDesktop) {
            quickCommandItems.add(
              _QuickCommandItem(
                id: 'link_workspace_folder',
                title: l10n.quickLinkFolderTitle,
                subtitle: l10n.quickLinkFolderSubtitle,
                icon: CupertinoIcons.folder_badge_plus,
              ),
            );
          } else {
            for (final entry in browseDirEntries.value) {
              quickCommandItems.add(
                _QuickCommandItem(
                  id: entry.isDirectory
                      ? 'dir:${entry.absolutePath}'
                      : 'file:${entry.absolutePath}',
                  title: entry.fileName,
                  subtitle: entry.isDirectory ? l10n.quickOpenFolderHint : null,
                  icon: entry.isDirectory
                      ? CupertinoIcons.folder_fill
                      : _iconForFileExtension(entry.fileName),
                  isFolder: entry.isDirectory,
                ),
              );
            }
          }
        } else {
          // 合并当前目录实时列表与 BFS 全局索引，确保任意深度的文件/文件夹均可被搜索命中
          final dedupMap = <String, _WorkspaceFileEntry>{};
          for (final e in browseDirEntries.value) {
            dedupMap[e.absolutePath] = e;
          }
          for (final e in workspaceFiles.value) {
            dedupMap.putIfAbsent(e.absolutePath, () => e);
          }

          final curDir = effectiveBrowseDir;
          final inCurFolderPrefix = <_WorkspaceFileEntry>[];
          final prefixHits = <_WorkspaceFileEntry>[];
          final nameHits = <_WorkspaceFileEntry>[];
          final pathHits = <_WorkspaceFileEntry>[];

          for (final entry in dedupMap.values) {
            final lowerName = entry.fileName.toLowerCase();
            final lowerRel = entry.relativePath.toLowerCase();
            final inCurrent =
                curDir != null && p.isWithin(curDir, entry.absolutePath);
            if (lowerName.startsWith(effectiveAtQuery)) {
              if (inCurrent) {
                inCurFolderPrefix.add(entry);
              } else {
                prefixHits.add(entry);
              }
            } else if (lowerName.contains(effectiveAtQuery)) {
              nameHits.add(entry);
            } else if (lowerRel.contains(effectiveAtQuery)) {
              pathHits.add(entry);
            }
          }

          final matched = <_WorkspaceFileEntry>[
            ...inCurFolderPrefix,
            ...prefixHits,
            ...nameHits,
            ...pathHits,
          ];

          for (final entry in matched.take(60)) {
            final subtitle = showWorkspacePrefix
                ? '${entry.workspaceLabel}/${entry.relativePath}'
                : entry.relativePath;
            quickCommandItems.add(
              _QuickCommandItem(
                id: entry.isDirectory
                    ? 'dir:${entry.absolutePath}'
                    : 'file:${entry.absolutePath}',
                title: entry.fileName,
                subtitle: subtitle,
                icon: entry.isDirectory
                    ? CupertinoIcons.folder_fill
                    : _iconForFileExtension(entry.fileName),
                isFolder: entry.isDirectory,
              ),
            );
          }
        }

        if (canonicalWorkspaceRoots.isEmpty || effectiveAtQuery.isNotEmpty) {
          quickCommandItems.add(
            _QuickCommandItem(
              id: 'pick_local_file',
              title: l10n.quickPickExternalFileTitle,
              subtitle: l10n.quickPickExternalFileSubtitle,
              icon: CupertinoIcons.paperclip,
              dividerBefore: quickCommandItems.isNotEmpty,
            ),
          );
        }
      }
    }

    final clampedQuickIdx = quickCommandItems.isEmpty
        ? 0
        : quickSelectedIndex.value.clamp(0, quickCommandItems.length - 1);

    void removeTriggerToken(_ComposerTriggerMatch match) {
      final text = controller.text;
      final start = match.start.clamp(0, text.length);
      final end = match.end.clamp(start, text.length);
      final nextText = text.replaceRange(start, end, '');
      controller.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: start),
      );
      activeTrigger.value = null;
      quickSelectedIndex.value = 0;
      panelSearchQuery.value = '';
    }

    void handleNavigateUp() {
      if (!canNavigateUp) return;
      browseDir.value = parentBrowseDir;
      quickSelectedIndex.value = 0;
    }

    Future<void> applyQuickCommandItem(_QuickCommandItem item) async {
      // 重新授权 macOS 沙盒目录或直接关联工作区目录（完成后留在 `@` 面板中立即展示目录文件）
      if (item.id.startsWith('reauth_dir:')) {
        final targetDir = item.id.substring(11);
        final pickedUri = await FilePicker.pickDirectory(
          dialogTitle: l10n.workspaceFolderLabel,
          initialDirectory: targetDir,
        );
        if (pickedUri != null) {
          final path = pickedUri.scheme == 'file'
              ? pickedUri.toFilePath()
              : pickedUri.path;
          if (path.trim().isNotEmpty) {
            await ref
                .read(folderBookmarkServiceProvider)
                .saveBookmarkForPath(path.trim());
            browseDir.value = p.canonicalize(path.trim());
            folderRefreshNonce.value++;
          }
        }
        return;
      }
      if (item.id == 'link_workspace_folder') {
        final ws = activeWorkspace;
        if (ws != null) {
          final pickedUri = await FilePicker.pickDirectory(
            dialogTitle: l10n.workspaceFolderLabel,
          );
          if (pickedUri != null) {
            final path = pickedUri.scheme == 'file'
                ? pickedUri.toFilePath()
                : pickedUri.path;
            if (path.trim().isNotEmpty) {
              await ref
                  .read(workspacesProvider.notifier)
                  .addDirectory(ws.id, path.trim());
              browseDir.value = p.canonicalize(path.trim());
              folderRefreshNonce.value++;
            }
          }
        } else {
          final created = await showWorkspaceEditorDialog(
            context: context,
            ref: ref,
          );
          if (created != null) {
            onSelectWorkspace?.call(created.id);
          }
        }
        return;
      }

      // 点击文件夹时直接进入该文件夹继续浏览，不关闭浮层、不清除 `@`
      if (item.id.startsWith('dir:')) {
        final targetDir = item.id.substring(4);
        browseDir.value = p.canonicalize(targetDir);
        panelSearchQuery.value = '';
        quickSelectedIndex.value = 0;
        // 若输入框中已有 `@query` 搜索片段，保留 `@` 便于继续浏览或输入新筛选词
        final curMatch = activeTrigger.value;
        if (curMatch != null &&
            curMatch.kind == _ComposerTriggerKind.at &&
            curMatch.query.isNotEmpty) {
          final text = controller.text;
          final start = curMatch.start.clamp(0, text.length);
          final end = curMatch.end.clamp(start, text.length);
          final nextText = text.replaceRange(start, end, '@');
          controller.value = TextEditingValue(
            text: nextText,
            selection: TextSelection.collapsed(offset: start + 1),
          );
        }
        return;
      }

      final currentMatch = activeTrigger.value;
      if (currentMatch != null) {
        removeTriggerToken(currentMatch);
      }
      if (item.id.startsWith('skill:')) {
        final id = item.id.substring(6);
        final nextIds = List<String>.from(currentParams.activeSkillIds);
        if (nextIds.contains(id)) {
          nextIds.remove(id);
        } else {
          nextIds.add(id);
        }
        await saveParams(currentParams.copyWith(activeSkillIds: nextIds));
      } else if (item.id == 'mode:plan') {
        await saveParams(
          currentParams.copyWith(responseMode: ChatResponseMode.plan),
        );
      } else if (item.id == 'mode:answerOnly') {
        await saveParams(
          currentParams.copyWith(responseMode: ChatResponseMode.answerOnly),
        );
      } else if (item.id == 'mode:normal') {
        await saveParams(
          currentParams.copyWith(responseMode: ChatResponseMode.normal),
        );
      } else if (item.id == 'pick_local_file') {
        await handlePickFilesDirect();
      } else if (item.id.startsWith('file:')) {
        final filePath = item.id.substring(5);
        final result = await ref
            .read(attachmentPickerServiceProvider)
            .processLocalFilePath(filePath);
        applyPickResult(result);
      }
      focusNode.requestFocus();
    }

    // 构造持久 Overlay 的最新视图快照，并在帧后安全写入 ValueNotifier（避免 build 期内触发 Overlay markNeedsBuild，且彻底保持滚动位置与搜索焦点）
    final nextOverlayState = trigger == null
        ? null
        : _QuickOverlayViewState(
            kind: trigger.kind,
            headerTitle: trigger.kind == _ComposerTriggerKind.slash
                ? l10n.quickSkillsHeader
                : l10n.quickContextHeader,
            emptyHint: trigger.kind == _ComposerTriggerKind.slash
                ? l10n.quickSkillsEmpty
                : l10n.quickFilesEmpty,
            items: quickCommandItems,
            selectedIndex: clampedQuickIdx,
            keyboardNavTick: keyboardNavTick.value,
            showSearchBar:
                trigger.kind == _ComposerTriggerKind.at &&
                canonicalWorkspaceRoots.isNotEmpty,
            searchQuery: panelSearchQuery.value,
            browseLabel: currentBrowseLabel,
            canNavigateUp: canNavigateUp,
            onNavigateUp: handleNavigateUp,
            onSearchChanged: (value) {
              panelSearchQuery.value = value;
              quickSelectedIndex.value = 0;
            },
            onHoverIndex: (idx) {
              if (quickSelectedIndex.value != idx) {
                quickSelectedIndex.value = idx;
              }
            },
            onSelect: applyQuickCommandItem,
            onDismiss: () {
              dismissedTriggerSpan.value =
                  '${trigger.kind.name}:${trigger.start}:${trigger.query}';
              activeTrigger.value = null;
              panelSearchQuery.value = '';
              focusNode.requestFocus();
            },
          );

    useEffect(() {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted) return;
        overlayViewState.value = nextOverlayState;
      });
      return null;
    });

    // 仅在浮层“打开 / 关闭”切换时插拔唯一 OverlayEntry，期间所有列表与滚动更新零重建
    final isOverlayActive = trigger != null;
    useEffect(() {
      if (!isOverlayActive) {
        quickOverlayEntry.value?.remove();
        quickOverlayEntry.value = null;
        return null;
      }
      if (quickOverlayEntry.value != null) return null;

      final overlay = Overlay.maybeOf(context);
      if (overlay == null) return null;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!context.mounted ||
            activeTrigger.value == null ||
            quickOverlayEntry.value != null) {
          return;
        }
        overlayViewState.value = nextOverlayState;
        final entry = OverlayEntry(
          builder: (_) => ValueListenableBuilder<_QuickOverlayViewState?>(
            valueListenable: overlayViewState,
            builder: (_, viewState, _) {
              if (viewState == null) return const SizedBox.shrink();
              return Positioned.fill(
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: GestureDetector(
                        behavior: HitTestBehavior.translucent,
                        onTap: viewState.onDismiss,
                      ),
                    ),
                    CompositedTransformFollower(
                      link: composerLayerLink,
                      showWhenUnlinked: false,
                      targetAnchor: Alignment.topLeft,
                      followerAnchor: Alignment.bottomLeft,
                      offset: const Offset(0, -6),
                      child: _QuickCommandOverlaySurface(viewState: viewState),
                    ),
                  ],
                ),
              );
            },
          ),
        );
        quickOverlayEntry.value = entry;
        overlay.insert(entry);
      });

      return null;
    }, [isOverlayActive]);

    // 组件卸载时彻底移除快捷悬浮层
    useEffect(() {
      return () {
        quickOverlayEntry.value?.remove();
        quickOverlayEntry.value = null;
      };
    }, const []);

    KeyEventResult handleKeyEvent(FocusNode node, KeyEvent event) {
      if (!PlatformUtils.isDesktop) return KeyEventResult.ignored;
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      // 保护 Windows / Linux 中文输入法（IME）候选组合态：组合选词期间不拦截回车、方向键、Tab 或 Esc，避免误发半截拼音
      final composing = controller.value.composing;
      if (composing.isValid && !composing.isCollapsed) {
        return KeyEventResult.ignored;
      }

      // `/` 或 `@` 快捷面板展开时，优先响应上下键、Enter/Tab 确认与 Esc 关闭
      if (activeTrigger.value != null) {
        if (event.logicalKey == LogicalKeyboardKey.escape) {
          final t = activeTrigger.value!;
          dismissedTriggerSpan.value = '${t.kind.name}:${t.start}:${t.query}';
          activeTrigger.value = null;
          panelSearchQuery.value = '';
          return KeyEventResult.handled;
        }
        if (quickCommandItems.isNotEmpty) {
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            quickSelectedIndex.value =
                (clampedQuickIdx + 1) % quickCommandItems.length;
            keyboardNavTick.value++;
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            quickSelectedIndex.value =
                (clampedQuickIdx - 1 + quickCommandItems.length) %
                quickCommandItems.length;
            keyboardNavTick.value++;
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.enter ||
                  event.logicalKey == LogicalKeyboardKey.numpadEnter ||
                  event.logicalKey == LogicalKeyboardKey.tab)) {
            applyQuickCommandItem(quickCommandItems[clampedQuickIdx]);
            return KeyEventResult.handled;
          }
        }
      }

      if (event is! KeyDownEvent) return KeyEventResult.ignored;

      // 输入为空时按 Backspace 快捷移除最后一个同行上下文附件、技能标签或重置响应模式
      if (event.logicalKey == LogicalKeyboardKey.backspace &&
          controller.text.isEmpty) {
        if (pendingAttachments.isNotEmpty) {
          ref
              .read(pendingAttachmentsProvider.notifier)
              .removeById(pendingAttachments.last.id);
          return KeyEventResult.handled;
        }
        if (selectedSkills.isNotEmpty) {
          final nextIds = List<String>.from(currentParams.activeSkillIds)
            ..remove(selectedSkills.last.id);
          saveParams(currentParams.copyWith(activeSkillIds: nextIds));
          return KeyEventResult.handled;
        }
        if (currentParams.responseMode != ChatResponseMode.normal) {
          saveParams(
            currentParams.copyWith(responseMode: ChatResponseMode.normal),
          );
          return KeyEventResult.handled;
        }
      }

      final hardware = HardwareKeyboard.instance;
      final hasPrimaryMod = PlatformUtils.isApple
          ? hardware.isMetaPressed
          : hardware.isControlPressed;

      // 主输入区快捷键粘贴（Cmd/Ctrl+V）：优先识别剪贴板图片/图片文件并添加为附件，否则按原生方式粘贴文本
      if (hasPrimaryMod && event.logicalKey == LogicalKeyboardKey.keyV) {
        handleSmartPaste();
        return KeyEventResult.handled;
      }

      final isEnter =
          event.logicalKey == LogicalKeyboardKey.enter ||
          event.logicalKey == LogicalKeyboardKey.numpadEnter;
      if (!isEnter) return KeyEventResult.ignored;

      final hasShift = hardware.isShiftPressed;

      // 生成中按 Cmd/Ctrl + Shift + Enter 直接插队发送（中止当前回答并立即发送）
      if (isStreaming && hasPrimaryMod && hasShift && !hardware.isAltPressed) {
        handleSend(interrupt: true);
        return KeyEventResult.handled;
      }

      if (settings.sendWithEnter) {
        if (!hasShift && !hardware.isAltPressed) {
          handleSend();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      } else {
        if (hasPrimaryMod) {
          handleSend();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
    }

    // 将按键拦截直接挂在主输入框的 focusNode 上，优先于 macOS IME/EditableText 的默认换行行为
    focusNode.onKeyEvent = handleKeyEvent;

    final showWebSearchToggle =
        activeModel != null &&
        (activeModel!.supportsTools || activeModel!.supportsWebSearch) &&
        currentParams.responseMode != ChatResponseMode.answerOnly;
    final enabledMcps = mcpServers.where((s) => s.enabled).toList();

    final planColor = context.isDark
        ? const Color(0xFFA78BFA)
        : const Color(0xFF7C3AED);
    final answerOnlyColor = context.isDark
        ? const Color(0xFF60A5FA)
        : const Color(0xFF2563EB);
    final warningColor = context.isDark
        ? const Color(0xFFF59E0B)
        : const Color(0xFF9A3412);

    final modeBorderColor = isDraggingOverComposer.value
        ? tokens.accent
        : switch (currentParams.responseMode) {
            ChatResponseMode.plan => planColor.withValues(alpha: 0.65),
            ChatResponseMode.answerOnly => answerOnlyColor.withValues(
              alpha: 0.65,
            ),
            ChatResponseMode.normal => tokens.border,
          };

    final permissionChipLabel = switch (currentParams.permissionMode) {
      AgentPermissionMode.askApproval => l10n.permissionDefaultChip,
      AgentPermissionMode.autoSafe => l10n.permissionSmartTitle,
      AgentPermissionMode.fullAccess => l10n.permissionFullTitle,
    };

    final isCompact = context.isCompactLayout;
    final isMobileCompact = !PlatformUtils.isDesktop && isCompact;

    final inlineChips = <Widget>[
      if (currentParams.responseMode == ChatResponseMode.answerOnly)
        _ActiveStateChip(
          icon: CupertinoIcons.bolt_fill,
          label: l10n.modeAnswerOnlyTitle,
          color: answerOnlyColor,
          onRemove: () => saveParams(
            currentParams.copyWith(responseMode: ChatResponseMode.normal),
          ),
        ),
      if (currentParams.responseMode == ChatResponseMode.plan)
        _ActiveStateChip(
          icon: CupertinoIcons.list_bullet_below_rectangle,
          label: l10n.modePlanTitle,
          color: planColor,
          onRemove: () => saveParams(
            currentParams.copyWith(responseMode: ChatResponseMode.normal),
          ),
        ),
      for (final skill in selectedSkills)
        _ActiveStateChip(
          icon: CupertinoIcons.sparkles,
          label: '/${skill.name}',
          color: tokens.accent,
          onRemove: () {
            final next = currentParams.activeSkillIds
                .where((id) => id != skill.id)
                .toList();
            saveParams(currentParams.copyWith(activeSkillIds: next));
          },
        ),
      if (!isMobileCompact)
        for (final att in pendingAttachments)
          DraftAttachmentPill(
            key: ValueKey('inline_att_${att.id}'),
            attachment: att,
            onRemove: () {
              ref.read(pendingAttachmentsProvider.notifier).removeById(att.id);
            },
          ),
    ];

    final folderChipLabel = activeWorkspace != null
        ? (activeWorkspace!.directoryPaths.isEmpty
              ? l10n.linkFolder
              : activeWorkspace!.directoryPaths.length == 1
              ? ChatWorkspace.folderDisplayName(
                  activeWorkspace!.directoryPaths.first,
                )
              : '${ChatWorkspace.folderDisplayName(activeWorkspace!.directoryPaths.first)} +${activeWorkspace!.directoryPaths.length - 1}')
        : l10n.workspacesTitle;

    final folderChipTooltip = activeWorkspace != null
        ? (activeWorkspace!.hasDirectory
              ? activeWorkspace!.displayDirectories.join('\n')
              : l10n.workspaceFolderHint)
        : l10n.workspacesTitle;

    final placeChipsAboveInput = isCompact
        ? inlineChips.isNotEmpty
        : inlineChips.length > 2;
    final primaryBtnSize = isMobileCompact ? 34.0 : 30.0;
    final sendBtnSize = isMobileCompact ? 34.0 : 32.0;

    final composerInnerCard = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      padding: EdgeInsets.fromLTRB(
        isMobileCompact ? 10 : 12,
        10,
        isMobileCompact ? 8 : 10,
        8,
      ),
      decoration: BoxDecoration(
        color: isDraggingOverComposer.value
            ? Color.alphaBlend(tokens.accentSoft, tokens.surface)
            : tokens.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: modeBorderColor,
          width:
              isDraggingOverComposer.value ||
                  currentParams.responseMode != ChatResponseMode.normal
              ? 1.4
              : 0.85,
        ),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.2 : 0.04,
            ),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Stack(
        children: [
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 移动端专属：横向可滚动缩略图/文档卡片条（点击大图可多图翻页、缩放、下拉关闭与移除）
              if (isMobileCompact && pendingAttachments.isNotEmpty) ...[
                MobileDraftAttachmentStrip(
                  attachments: pendingAttachments,
                  onRemove: (id) {
                    ref
                        .read(pendingAttachmentsProvider.notifier)
                        .removeById(id);
                  },
                ),
                const SizedBox(height: 6),
              ],
              // 文本输入区（桌面端 <= 2 个标签保持与输入光标同行；移动端只要有模式/技能标签就独立置于上方保证输入区满宽）
              if (placeChipsAboveInput) ...[
                Wrap(spacing: 6, runSpacing: 6, children: inlineChips),
                const SizedBox(height: 6),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (!placeChipsAboveInput && inlineChips.isNotEmpty) ...[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < inlineChips.length; i++) ...[
                          if (i > 0) const SizedBox(width: 5),
                          inlineChips[i],
                        ],
                      ],
                    ),
                    const SizedBox(width: 6),
                  ],
                  Expanded(
                    child: CupertinoTextField(
                      controller: controller,
                      focusNode: focusNode,
                      autofocus: autofocus,
                      placeholder: isTranscribing.value
                          ? l10n.voiceTranscribing
                          : isRecording.value
                          ? l10n.voiceRecording
                          : PlatformUtils.isMobile
                          ? l10n.inputPlaceholderMobile
                          : l10n.inputPlaceholder,
                      minLines: 1,
                      maxLines: isMobileCompact ? 5 : 6,
                      textInputAction: TextInputAction.newline,
                      decoration: null,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 2,
                        vertical: 4,
                      ),
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 15,
                        height: 1.45,
                      ),
                      placeholderStyle: TextStyle(
                        color: tokens.textTertiary,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),

              // 卡片内操作栏：左 `+` 多级菜单 / 纯图标 MCP / 纯图标联网；右 上下文圆环 / 模型下拉 / 语音 / 停止 / 发送
              Row(
                children: [
                  DesktopIconButton(
                    key: plusButtonKey,
                    icon: isPlusMenuOpen.value
                        ? CupertinoIcons.xmark
                        : CupertinoIcons.plus,
                    size: primaryBtnSize,
                    iconSize: isMobileCompact ? 18 : 16.5,
                    semanticLabel:
                        '${l10n.attachFile} / ${l10n.modeMenuLabel} / ${l10n.skillsMenuLabel}',
                    onTap: handleOpenPlusMenu,
                  ),

                  // MCP 连接器按钮（无“管理”入口；若存在已启用 MCP，展示数量角标并在提示中注明启用数量）
                  if (mcpServers.isNotEmpty) ...[
                    const SizedBox(width: 2),
                    _IconToggleButton(
                      key: mcpButtonKey,
                      active: enabledMcps.isNotEmpty,
                      badgeCount: enabledMcps.isNotEmpty
                          ? enabledMcps.length
                          : null,
                      tooltip: enabledMcps.isNotEmpty
                          ? '${l10n.mcpEnabledCountTooltip(enabledMcps.length)}：${enabledMcps.map((s) => s.name).join('、')}'
                          : l10n.connectorsMenuLabel,
                      onTap: handleOpenMcpMenu,
                      iconBuilder: (color) =>
                          McpConnectorIcon(size: 15.5, color: color),
                    ),
                  ],

                  // 联网纯图标开关
                  if (showWebSearchToggle) ...[
                    const SizedBox(width: 2),
                    _IconToggleButton(
                      active: currentParams.enableWebSearch,
                      tooltip: l10n.webSearchToggleLabel,
                      onTap: handleToggleWebSearch,
                      iconBuilder: (color) =>
                          Icon(CupertinoIcons.globe, size: 15.5, color: color),
                    ),
                  ],

                  const Spacer(),

                  // 上下文与用量环形指示器（点击在锚点上方弹出「上下文与用量」）
                  DesktopTooltip(
                    message:
                        '${l10n.sessionSettingsTitle} · ${formatCompactTokens(usedContextTokens)} / ${formatCompactTokens(effectiveContextLimit)} (${(contextRatio * 100).round()}%)',
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        key: contextRingKey,
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          showConversationSettingsDialog(
                            context: context,
                            conversation: activeConversation,
                            activeModel: activeModel,
                            anchorKey: contextRingKey,
                            preferAbove: true,
                            alignRight: true,
                          );
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: _ContextUsageRing(
                            ratio: contextRatio,
                            trackColor: tokens.border,
                            progressColor: contextRatio >= 0.85
                                ? tokens.danger
                                : contextRatio >= 0.65
                                ? tokens.warning
                                : tokens.accent,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // 右侧模型选择下拉按钮（紧凑屏使用 Flexible 防 360px 窄屏溢出；桌面宽屏保持 168px 固定上限）
                  if (onPickModel != null) ...[
                    const SizedBox(width: 2),
                    if (isCompact)
                      Flexible(
                        child: _CompactDropdownButton(
                          key: modelButtonKey,
                          icon: CupertinoIcons.sparkles,
                          iconWidget: activeModel != null
                              ? ModelBrandIcon(
                                  modelId: activeModel!.modelId,
                                  size: 14,
                                )
                              : null,
                          label:
                              activeModel?.displayName ?? l10n.noModelSelected,
                          maxWidth: 120,
                          tooltip: l10n.selectModel,
                          onTap: () => onPickModel!(modelButtonKey),
                        ),
                      )
                    else
                      _CompactDropdownButton(
                        key: modelButtonKey,
                        icon: CupertinoIcons.sparkles,
                        iconWidget: activeModel != null
                            ? ModelBrandIcon(
                                modelId: activeModel!.modelId,
                                size: 14,
                              )
                            : null,
                        label: activeModel?.displayName ?? l10n.noModelSelected,
                        maxWidth: 168,
                        tooltip: l10n.selectModel,
                        onTap: () => onPickModel!(modelButtonKey),
                      ),
                  ],

                  const SizedBox(width: 2),
                  if (isTranscribing.value)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: CupertinoActivityIndicator(radius: 7),
                    )
                  else if (isRecording.value)
                    _VoiceListeningButton(
                      tooltip: l10n.voiceRecording,
                      onTap: handleVoiceToggle,
                    )
                  else
                    DesktopIconButton(
                      icon: CupertinoIcons.mic,
                      size: primaryBtnSize,
                      iconSize: isMobileCompact ? 17.5 : 16.5,
                      semanticLabel: l10n.voiceRecordStart,
                      onTap: handleVoiceToggle,
                    ),
                  const SizedBox(width: 4),

                  // 生成中且输入为空 -> 停止；末尾回复未完成且输入为空 -> 继续（ChatGPT 风格）；其余 -> 发送
                  if (isStreaming && !canSend)
                    DesktopTooltip(
                      message: l10n.stopGenerating,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(7),
                          minimumSize: Size(sendBtnSize, sendBtnSize),
                          color: tokens.danger,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusPill,
                          ),
                          onPressed: handleStop,
                          child: const Icon(
                            CupertinoIcons.stop_fill,
                            size: 13,
                            color: CupertinoColors.white,
                          ),
                        ),
                      ),
                    )
                  else if (canContinue)
                    DesktopTooltip(
                      message: l10n.continueGeneratingTooltip,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.click,
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(7),
                          minimumSize: Size(sendBtnSize, sendBtnSize),
                          color: tokens.accent,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusPill,
                          ),
                          onPressed: handleContinue,
                          child: Icon(
                            CupertinoIcons.play_fill,
                            size: 13.5,
                            color: tokens.onAccent,
                          ),
                        ),
                      ),
                    )
                  else
                    DesktopTooltip(
                      message: l10n.sendMessageLabel,
                      child: MouseRegion(
                        cursor: canSend
                            ? SystemMouseCursors.click
                            : SystemMouseCursors.basic,
                        child: CupertinoButton(
                          padding: const EdgeInsets.all(7),
                          minimumSize: Size(sendBtnSize, sendBtnSize),
                          color: canSend
                              ? tokens.accent
                              : tokens.surfaceSecondary,
                          borderRadius: BorderRadius.circular(
                            AppTokens.radiusPill,
                          ),
                          onPressed: canSend ? handleSend : null,
                          child: Icon(
                            CupertinoIcons.arrow_up,
                            size: 15.5,
                            color: canSend
                                ? tokens.onAccent
                                : tokens.textTertiary,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),

          // 仅覆盖输入卡片内部的轻量文件拖拽反馈
          if (isDraggingOverComposer.value)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: tokens.surface.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        CupertinoIcons.cloud_upload,
                        size: 20,
                        color: tokens.accent,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        l10n.dropFilesHint,
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    // 贴合输入卡片底部的状态托盘：桌面端展示关联文件夹 / Git 分支 / 权限模式；移动端权限模式已收纳进 `+` 底部面板，保持输入卡片轻盈紧凑
    final Widget composerCard = isMobileCompact
        ? composerInnerCard
        : Container(
            decoration: BoxDecoration(
              color: tokens.surfaceSecondary.withValues(
                alpha: context.isDark ? 0.72 : 0.85,
              ),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: tokens.borderSubtle, width: 0.8),
              boxShadow: [
                BoxShadow(
                  color: CupertinoColors.black.withValues(
                    alpha: context.isDark ? 0.24 : 0.05,
                  ),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                composerInnerCard,
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 5),
                  child: Row(
                    children: [
                      if (PlatformUtils.isDesktop) ...[
                        _CompactDropdownButton(
                          key: folderButtonKey,
                          icon: (activeWorkspace?.hasDirectory ?? false)
                              ? CupertinoIcons.folder_fill
                              : CupertinoIcons.folder,
                          label: folderChipLabel,
                          tintColor: (activeWorkspace?.hasDirectory ?? false)
                              ? tokens.accent
                              : null,
                          maxWidth: 190,
                          tooltip: folderChipTooltip,
                          onTap: handleOpenFolderMenu,
                        ),
                        if (gitBranch.value != null &&
                            gitBranch.value!.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          _CompactDropdownButton(
                            key: gitBranchButtonKey,
                            icon: CupertinoIcons.arrow_branch,
                            label: gitBranch.value!,
                            maxWidth: 168,
                            tooltip:
                                '${l10n.gitBranchesLabel}: ${gitBranch.value!}',
                            onTap: () async {
                              final dir = primaryDir;
                              if (dir == null || dir.isEmpty) return;
                              final branches = await readLocalGitBranches(dir);
                              final currentBranch = gitBranch.value;
                              final displayBranches = branches.isNotEmpty
                                  ? branches
                                  : [?currentBranch];
                              if (!context.mounted) return;
                              final picked = await showDesktopPopupMenu<String>(
                                context: context,
                                anchorKey: gitBranchButtonKey,
                                preferAbove: true,
                                minWidth: 210,
                                maxWidth: 300,
                                items: [
                                  for (final b in displayBranches)
                                    DesktopMenuItem<String>(
                                      value: 'copy:$b',
                                      label: b,
                                      icon: CupertinoIcons.arrow_branch,
                                      isSelected: b == currentBranch,
                                    ),
                                  DesktopMenuItem<String>(
                                    value: 'refresh',
                                    label: l10n.refresh,
                                    icon: CupertinoIcons.refresh,
                                    dividerBefore: displayBranches.isNotEmpty,
                                  ),
                                ],
                              );
                              if (!context.mounted || picked == null) return;
                              if (picked == 'refresh') {
                                folderRefreshNonce.value++;
                              } else if (picked.startsWith('copy:')) {
                                final b = picked.substring(5);
                                await Clipboard.setData(ClipboardData(text: b));
                                if (context.mounted) {
                                  GomaoToast.show(
                                    context,
                                    l10n.gitBranchCopied(b),
                                    icon: CupertinoIcons.checkmark_alt,
                                  );
                                }
                              }
                            },
                          ),
                        ],
                        const SizedBox(width: 4),
                      ],
                      _CompactDropdownButton(
                        key: permButtonKey,
                        icon: switch (currentParams.permissionMode) {
                          AgentPermissionMode.askApproval =>
                            CupertinoIcons.checkmark_shield,
                          AgentPermissionMode.autoSafe =>
                            CupertinoIcons.wand_stars,
                          AgentPermissionMode.fullAccess =>
                            CupertinoIcons.exclamationmark_shield,
                        },
                        label: permissionChipLabel,
                        tintColor: switch (currentParams.permissionMode) {
                          AgentPermissionMode.askApproval => null,
                          AgentPermissionMode.autoSafe => tokens.accent,
                          AgentPermissionMode.fullAccess => warningColor,
                        },
                        tooltip: l10n.permissionModeLabel,
                        onTap: handleOpenPermissionPopover,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );

    final composerColumn = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (pendingApproval != null) ...[
          _InlineToolApprovalBar(
            request: pendingApproval,
            workspaceDirectories: effectiveContextDirs,
            onDecision: (decision) {
              ref
                  .read(pendingToolApprovalProvider.notifier)
                  .resolve(pendingApproval.conversationId, decision);
            },
          ),
          const SizedBox(height: 8),
        ],
        if (queuedMessages.isNotEmpty && convId != null) ...[
          _QueuedMessagesBar(
            items: queuedMessages,
            onInterruptSend: (item) {
              ref
                  .read(chatControllerProvider.notifier)
                  .sendQueuedMessageNow(convId, item.id);
            },
            onEditRecall: (item) {
              final removed = ref
                  .read(queuedMessagesProvider.notifier)
                  .remove(convId, item.id);
              if (removed == null) return;
              if (removed.text.isNotEmpty) {
                final next = controller.text.trim().isEmpty
                    ? removed.text
                    : '${controller.text}\n${removed.text}';
                controller.text = next;
                controller.selection = TextSelection.collapsed(
                  offset: controller.text.length,
                );
              }
              if (removed.attachments.isNotEmpty) {
                ref
                    .read(pendingAttachmentsProvider.notifier)
                    .addAll(removed.attachments);
              }
              if (removed.skillIds.isNotEmpty) {
                final merged = {
                  ...currentParams.activeSkillIds,
                  ...removed.skillIds,
                }.toList();
                saveParams(currentParams.copyWith(activeSkillIds: merged));
              }
              focusNode.requestFocus();
            },
            onRemove: (item) {
              ref.read(queuedMessagesProvider.notifier).remove(convId, item.id);
            },
          ),
          const SizedBox(height: 8),
        ],
        CompositedTransformTarget(link: composerLayerLink, child: composerCard),
      ],
    );

    if (!PlatformUtils.isDesktop) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: composerColumn,
      );
    }

    final routeIsCurrent = ModalRoute.of(context)?.isCurrent ?? true;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: DropTarget(
        enable: enableFileDrop && routeIsCurrent,
        onDragEntered: (_) => isDraggingOverComposer.value = true,
        onDragUpdated: (_) {
          if (!isDraggingOverComposer.value) {
            isDraggingOverComposer.value = true;
          }
        },
        onDragExited: (_) => isDraggingOverComposer.value = false,
        onDragDone: (details) async {
          isDraggingOverComposer.value = false;
          if (details.files.isEmpty) return;
          final result = await ref
              .read(attachmentPickerServiceProvider)
              .processDroppedItems(details.files);
          if (result.attachments.isNotEmpty) {
            ref
                .read(pendingAttachmentsProvider.notifier)
                .addAll(result.attachments);
          }
          if (result.skippedTooLarge > 0 && context.mounted) {
            GomaoToast.show(context, l10n.attachmentTooLarge, isError: true);
          } else if (result.failedCount > 0 &&
              result.attachments.isEmpty &&
              context.mounted) {
            GomaoToast.show(context, l10n.dropFilesFailed, isError: true);
          }
        },
        child: composerColumn,
      ),
    );
  }
}

/// ChatGPT 桌面端风格内联工具权限审批条（紧贴输入框上方展示，写文件操作自动展示 Unified Diff 变更预览）
class _InlineToolApprovalBar extends HookWidget {
  const _InlineToolApprovalBar({
    required this.request,
    required this.workspaceDirectories,
    required this.onDecision,
  });

  final PendingToolApproval request;
  final List<String> workspaceDirectories;
  final ValueChanged<ToolApprovalDecision> onDecision;

  @override
  Widget build(BuildContext context) {
    final expanded = useState(false);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final hasArgs =
        request.argumentsJson.trim().isNotEmpty &&
        request.argumentsJson.trim() != '{}';

    // 若为写入工作区文件，审批前即加载当前磁盘旧内容，展示直观的红删绿增 Diff 预览
    final writePreviewFuture = useMemoized(() async {
      if (request.toolName != 'workspace_write_file' ||
          !PlatformUtils.isDesktop) {
        return null;
      }
      try {
        final decoded = jsonDecode(request.argumentsJson);
        if (decoded is! Map<String, dynamic>) return null;
        final rel = (decoded['relative_path'] as String? ?? '').trim();
        final newContent = decoded['content'] as String?;
        final reqRoot = (decoded['workspace_root'] as String?)?.trim();
        if (rel.isEmpty || newContent == null) return null;

        String? targetPath;
        if (p.isAbsolute(rel)) {
          final cand = p.canonicalize(rel);
          for (final root in workspaceDirectories) {
            final cr = p.canonicalize(root);
            if (cand == cr || p.isWithin(cr, cand)) {
              targetPath = cand;
              break;
            }
          }
        } else if (workspaceDirectories.isNotEmpty) {
          var selectedRoot = p.canonicalize(workspaceDirectories.first);
          if (reqRoot != null && reqRoot.isNotEmpty) {
            for (final root in workspaceDirectories) {
              final cr = p.canonicalize(root);
              if (cr == p.canonicalize(reqRoot) || p.basename(cr) == reqRoot) {
                selectedRoot = cr;
                break;
              }
            }
          }
          final cand = p.canonicalize(p.join(selectedRoot, rel));
          if (cand == selectedRoot || p.isWithin(selectedRoot, cand)) {
            targetPath = cand;
          }
        }
        if (targetPath == null) return null;
        final file = File(targetPath);
        final existed = await file.exists();
        final oldContent = existed ? await file.readAsString() : '';
        return (
          path: rel,
          before: oldContent,
          after: newContent,
          existed: existed,
        );
      } catch (_) {
        return null;
      }
    }, [request.id, request.argumentsJson, workspaceDirectories.join('\n')]);

    final writePreview = useFuture(writePreviewFuture).data;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: tokens.accent.withValues(alpha: 0.45),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.25 : 0.06,
            ),
            blurRadius: 14,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                CupertinoIcons.checkmark_shield_fill,
                size: 16,
                color: tokens.accent,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l10n.toolApprovalTitle,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tokens.surfaceSecondary,
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        request.toolName,
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 11.5,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (hasArgs && writePreview == null)
                DesktopIconButton(
                  icon: expanded.value
                      ? CupertinoIcons.chevron_up
                      : CupertinoIcons.chevron_down,
                  size: 24,
                  iconSize: 12,
                  onTap: () => expanded.value = !expanded.value,
                ),
            ],
          ),
          if (writePreview != null) ...[
            const SizedBox(height: 8),
            FileDiffPreviewCard(
              filePath: writePreview.path,
              beforeContent: writePreview.before,
              afterContent: writePreview.after,
              existedBefore: writePreview.existed,
              allowRevert: false,
              maxHeight: 200,
            ),
          ] else if (hasArgs) ...[
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: tokens.surfaceSecondary,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                request.argumentsJson,
                maxLines: expanded.value ? 8 : 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 11.5,
                  fontFamily: 'monospace',
                  height: 1.35,
                ),
              ),
            ),
          ],
          const SizedBox(height: 9),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              _ApprovalActionButton(
                label: l10n.toolApprovalDeny,
                onTap: () => onDecision(ToolApprovalDecision.deny),
              ),
              const SizedBox(width: 6),
              _ApprovalActionButton(
                label: l10n.toolApprovalAllowSession,
                isSecondaryAccent: true,
                onTap: () => onDecision(ToolApprovalDecision.allowSession),
              ),
              const SizedBox(width: 6),
              _ApprovalActionButton(
                label: l10n.toolApprovalAllow,
                isPrimary: true,
                onTap: () => onDecision(ToolApprovalDecision.allowOnce),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ApprovalActionButton extends HookWidget {
  const _ApprovalActionButton({
    required this.label,
    required this.onTap,
    this.isPrimary = false,
    this.isSecondaryAccent = false,
  });

  final String label;
  final VoidCallback onTap;
  final bool isPrimary;
  final bool isSecondaryAccent;

  @override
  Widget build(BuildContext context) {
    final hovered = useState(false);
    final tokens = context.tokens;

    final bg = isPrimary
        ? tokens.accent
        : isSecondaryAccent
        ? (hovered.value ? tokens.accentSoft : tokens.surfaceSecondary)
        : (hovered.value ? tokens.surfaceHover : tokens.surfaceSecondary);
    final fg = isPrimary
        ? tokens.onAccent
        : isSecondaryAccent
        ? tokens.accent
        : tokens.textSecondary;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => hovered.value = true,
      onExit: (_) => hovered.value = false,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5.5),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            border: isPrimary
                ? null
                : Border.all(
                    color: isSecondaryAccent
                        ? tokens.accent.withValues(alpha: 0.35)
                        : tokens.borderSubtle,
                    width: 0.7,
                  ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}

/// 生成中排队等待发送的消息队列条（支持查看队列、一键「立即插队」、撤回编辑与取消）
class _QueuedMessagesBar extends StatelessWidget {
  const _QueuedMessagesBar({
    required this.items,
    required this.onInterruptSend,
    required this.onEditRecall,
    required this.onRemove,
  });

  final List<QueuedUserMessage> items;
  final ValueChanged<QueuedUserMessage> onInterruptSend;
  final ValueChanged<QueuedUserMessage> onEditRecall;
  final ValueChanged<QueuedUserMessage> onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(11, 8, 9, 8),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: tokens.accent.withValues(alpha: 0.32),
          width: 0.9,
        ),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.22 : 0.05,
            ),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(CupertinoIcons.clock, size: 13, color: tokens.accent),
              const SizedBox(width: 6),
              Text(
                l10n.queuedMessagesHeader(items.length),
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (var i = 0; i < items.length; i++) ...[
            if (i > 0)
              Container(
                height: 0.5,
                margin: const EdgeInsets.symmetric(vertical: 5),
                color: tokens.borderSubtle,
              ),
            _QueuedMessageRow(
              item: items[i],
              onInterruptSend: () => onInterruptSend(items[i]),
              onEditRecall: () => onEditRecall(items[i]),
              onRemove: () => onRemove(items[i]),
            ),
          ],
        ],
      ),
    );
  }
}

class _QueuedMessageRow extends HookWidget {
  const _QueuedMessageRow({
    required this.item,
    required this.onInterruptSend,
    required this.onEditRecall,
    required this.onRemove,
  });

  final QueuedUserMessage item;
  final VoidCallback onInterruptSend;
  final VoidCallback onEditRecall;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final preview = item.text.isNotEmpty
        ? item.text.replaceAll('\n', ' ')
        : item.attachments.isNotEmpty
        ? item.attachments.map((a) => a.fileName).join(', ')
        : l10n.queuedSkillPreview(item.skillIds.length);

    return Row(
      children: [
        if (item.attachments.isNotEmpty) ...[
          Icon(
            CupertinoIcons.paperclip,
            size: 12.5,
            color: tokens.textTertiary,
          ),
          const SizedBox(width: 4),
        ],
        Expanded(
          child: Text(
            preview,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: tokens.textPrimary,
              fontSize: 12.5,
              fontWeight: FontWeight.w400,
            ),
          ),
        ),
        const SizedBox(width: 8),
        DesktopTooltip(
          message: l10n.queuedInterruptTooltip,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onInterruptSend,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 3.5,
                ),
                decoration: BoxDecoration(
                  color: tokens.accentSoft,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      CupertinoIcons.bolt_fill,
                      size: 11,
                      color: tokens.accent,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      l10n.queuedInterruptAction,
                      style: TextStyle(
                        color: tokens.accent,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 4),
        DesktopIconButton(
          icon: CupertinoIcons.pencil,
          size: 24,
          iconSize: 12.5,
          semanticLabel: l10n.queuedEditRecall,
          onTap: onEditRecall,
        ),
        DesktopIconButton(
          icon: CupertinoIcons.xmark,
          size: 24,
          iconSize: 12,
          semanticLabel: l10n.queuedRemove,
          onTap: onRemove,
        ),
      ],
    );
  }
}

/// 图标状态切换按钮（用于 MCP 连接器与联网按钮；支持显示启用数量）
class _IconToggleButton extends StatefulWidget {
  const _IconToggleButton({
    super.key,
    required this.active,
    required this.onTap,
    required this.iconBuilder,
    this.badgeCount,
    this.tooltip,
  });

  final bool active;
  final VoidCallback onTap;
  final Widget Function(Color color) iconBuilder;
  final int? badgeCount;
  final String? tooltip;

  @override
  State<_IconToggleButton> createState() => _IconToggleButtonState();
}

class _IconToggleButtonState extends State<_IconToggleButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fg = widget.active ? tokens.accent : tokens.textSecondary;
    final bg = widget.active
        ? tokens.accentSoft
        : _hovered
        ? tokens.surfaceHover
        : CupertinoColors.transparent;
    final hasBadge = widget.badgeCount != null && widget.badgeCount! > 0;

    return DesktopTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            constraints: const BoxConstraints(minWidth: 30),
            height: 30,
            padding: EdgeInsets.symmetric(horizontal: hasBadge ? 7 : 0),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: hasBadge
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      widget.iconBuilder(fg),
                      const SizedBox(width: 4),
                      Text(
                        '${widget.badgeCount}',
                        style: TextStyle(
                          color: fg,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  )
                : Center(child: widget.iconBuilder(fg)),
          ),
        ),
      ),
    );
  }
}

/// 输入框内联状态芯片（响应模式 / 已选技能，与输入框保持同行）
class _ActiveStateChip extends StatelessWidget {
  const _ActiveStateChip({
    required this.icon,
    required this.label,
    required this.color,
    required this.onRemove,
  });

  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 3, 5.5, 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTokens.radiusPill),
        border: Border.all(color: color.withValues(alpha: 0.32), width: 0.7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11.5, color: color),
          const SizedBox(width: 3.5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
          const SizedBox(width: 3.5),
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: onRemove,
              child: Icon(
                CupertinoIcons.xmark,
                size: 10.5,
                color: color.withValues(alpha: 0.85),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 上下文用量圆环指示器
class _ContextUsageRing extends StatelessWidget {
  const _ContextUsageRing({
    required this.ratio,
    required this.trackColor,
    required this.progressColor,
  });

  final double ratio;
  final Color trackColor;
  final Color progressColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 16,
      height: 16,
      child: CustomPaint(
        painter: _RingPainter(
          ratio: ratio,
          trackColor: trackColor,
          progressColor: progressColor,
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  const _RingPainter({
    required this.ratio,
    required this.trackColor,
    required this.progressColor,
  });

  final double ratio;
  final Color trackColor;
  final Color progressColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide - 2.4) / 2;
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawCircle(center, radius, trackPaint);

    if (ratio > 0.005) {
      final arcPaint = Paint()
        ..color = progressColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round;
      final sweep = 2 * math.pi * ratio.clamp(0.03, 1.0);
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2,
        sweep,
        false,
        arcPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _RingPainter old) =>
      old.ratio != ratio ||
      old.trackColor != trackColor ||
      old.progressColor != progressColor;
}

class _CompactDropdownButton extends StatefulWidget {
  const _CompactDropdownButton({
    super.key,
    required this.icon,
    this.iconWidget,
    required this.label,
    required this.onTap,
    this.tintColor,
    this.maxWidth = 140,
    this.tooltip,
  });

  final IconData icon;
  final Widget? iconWidget;
  final String label;
  final VoidCallback onTap;
  final Color? tintColor;
  final double maxWidth;
  final String? tooltip;

  @override
  State<_CompactDropdownButton> createState() => _CompactDropdownButtonState();
}

class _CompactDropdownButtonState extends State<_CompactDropdownButton> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final fg = widget.tintColor ?? tokens.textSecondary;

    return DesktopTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            height: 30,
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            padding: const EdgeInsets.symmetric(horizontal: 7.5),
            decoration: BoxDecoration(
              color: _hovered
                  ? tokens.surfaceHover
                  : CupertinoColors.transparent,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                widget.iconWidget ?? Icon(widget.icon, size: 13.5, color: fg),
                const SizedBox(width: 4.5),
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: widget.tintColor ?? tokens.textPrimary,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 3),
                Icon(
                  CupertinoIcons.chevron_down,
                  size: 10.5,
                  color: tokens.textTertiary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 主题色动态声波聆听按钮（录音时展示平滑跳动的三段音频波形动画，点击结束聆听）
class _VoiceListeningButton extends StatefulWidget {
  const _VoiceListeningButton({required this.onTap, this.tooltip});

  final VoidCallback onTap;
  final String? tooltip;

  @override
  State<_VoiceListeningButton> createState() => _VoiceListeningButtonState();
}

class _VoiceListeningButtonState extends State<_VoiceListeningButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _anim;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return DesktopTooltip(
      message: widget.tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: tokens.accentSoft,
              borderRadius: BorderRadius.circular(AppTokens.radiusSm),
              border: Border.all(
                color: tokens.accent.withValues(alpha: 0.35),
                width: 0.8,
              ),
            ),
            alignment: Alignment.center,
            child: AnimatedBuilder(
              animation: _anim,
              builder: (_, _) {
                final t = _anim.value * 2 * math.pi;
                double barHeight(double phase) {
                  final wave = (math.sin(t + phase) + 1) / 2;
                  return 4.5 + wave * 9.5;
                }

                return Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    _waveBar(barHeight(0.0), tokens.accent),
                    const SizedBox(width: 2.2),
                    _waveBar(barHeight(1.7), tokens.accent),
                    const SizedBox(width: 2.2),
                    _waveBar(barHeight(3.4), tokens.accent),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _waveBar(double height, Color color) {
    return Container(
      width: 2.4,
      height: height,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

enum _ComposerTriggerKind { slash, at }

class _ComposerTriggerMatch {
  const _ComposerTriggerMatch({
    required this.kind,
    required this.start,
    required this.end,
    required this.query,
  });

  final _ComposerTriggerKind kind;
  final int start;
  final int end;
  final String query;

  @override
  bool operator ==(Object other) =>
      other is _ComposerTriggerMatch &&
      other.kind == kind &&
      other.start == start &&
      other.end == end &&
      other.query == query;

  @override
  int get hashCode => Object.hash(kind, start, end, query);
}

class _WorkspaceFileEntry {
  const _WorkspaceFileEntry({
    required this.absolutePath,
    required this.relativePath,
    required this.fileName,
    required this.workspaceLabel,
    required this.isDirectory,
  });

  final String absolutePath;
  final String relativePath;
  final String fileName;
  final String workspaceLabel;
  final bool isDirectory;
}

class _QuickCommandItem {
  const _QuickCommandItem({
    required this.id,
    required this.title,
    required this.icon,
    this.subtitle,
    this.isSelected = false,
    this.isFolder = false,
    this.dividerBefore = false,
  });

  final String id;
  final String title;
  final IconData icon;
  final String? subtitle;
  final bool isSelected;
  final bool isFolder;
  final bool dividerBefore;
}

class _QuickOverlayViewState {
  const _QuickOverlayViewState({
    required this.kind,
    required this.headerTitle,
    required this.emptyHint,
    required this.items,
    required this.selectedIndex,
    required this.keyboardNavTick,
    required this.showSearchBar,
    required this.searchQuery,
    this.browseLabel,
    required this.canNavigateUp,
    required this.onNavigateUp,
    required this.onSearchChanged,
    required this.onHoverIndex,
    required this.onSelect,
    required this.onDismiss,
  });

  final _ComposerTriggerKind kind;
  final String headerTitle;
  final String emptyHint;
  final List<_QuickCommandItem> items;
  final int selectedIndex;
  final int keyboardNavTick;
  final bool showSearchBar;
  final String searchQuery;
  final String? browseLabel;
  final bool canNavigateUp;
  final VoidCallback onNavigateUp;
  final ValueChanged<String> onSearchChanged;
  final ValueChanged<int> onHoverIndex;
  final ValueChanged<_QuickCommandItem> onSelect;
  final VoidCallback onDismiss;
}

/// 检测输入框光标前是否处于 `/`（技能/指令）或 `@`（选择上下文）触发词片段
_ComposerTriggerMatch? _detectComposerTrigger(
  String text,
  TextSelection selection,
) {
  if (text.isEmpty || !selection.isValid || !selection.isCollapsed) return null;
  final cursor = selection.baseOffset;
  if (cursor <= 0 || cursor > text.length) return null;

  var start = cursor - 1;
  while (start >= 0) {
    final ch = text[start];
    if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
      start++;
      break;
    }
    if (start == 0) break;
    start--;
  }
  if (start < 0 || start >= cursor) return null;

  final token = text.substring(start, cursor);
  if (token.startsWith('/')) {
    return _ComposerTriggerMatch(
      kind: _ComposerTriggerKind.slash,
      start: start,
      end: cursor,
      query: token.substring(1),
    );
  }
  if (token.startsWith('@')) {
    return _ComposerTriggerMatch(
      kind: _ComposerTriggerKind.at,
      start: start,
      end: cursor,
      query: token.substring(1),
    );
  }
  return null;
}

const Set<String> _ignoredQuickIndexDirs = {
  '.git',
  'node_modules',
  '.dart_tool',
  'build',
  '.idea',
  '.vscode',
  'Pods',
  '.gradle',
  'ephemeral',
  'DerivedData',
  '.symlinks',
  'xcuserdata',
  '__pycache__',
  '.venv',
  'target',
};

/// 列出指定文件夹的直接子项（文件夹排在前面、文件排在后面，供 `@` 层级钻取浏览；并显式区分 macOS 沙盒无权限状态）
Future<({List<_WorkspaceFileEntry> entries, bool accessDenied})>
_listDirectChildren(
  String dirPath,
  List<String> canonicalWorkspaceRoots,
) async {
  final dir = Directory(dirPath);
  try {
    if (!await dir.exists()) {
      return (entries: const <_WorkspaceFileEntry>[], accessDenied: false);
    }
  } on FileSystemException catch (err) {
    final code = err.osError?.errorCode;
    return (
      entries: const <_WorkspaceFileEntry>[],
      accessDenied: code == 1 || code == 13,
    );
  }

  final canonicalDir = p.canonicalize(dirPath);
  var matchedRoot = canonicalDir;
  for (final root in canonicalWorkspaceRoots) {
    if (canonicalDir == root || p.isWithin(root, canonicalDir)) {
      matchedRoot = root;
      break;
    }
  }
  final label = ChatWorkspace.folderDisplayName(matchedRoot);

  List<FileSystemEntity> children;
  try {
    children = await dir.list(followLinks: false).toList();
  } on FileSystemException catch (err) {
    final code = err.osError?.errorCode;
    return (
      entries: const <_WorkspaceFileEntry>[],
      accessDenied: code == 1 || code == 13,
    );
  } catch (_) {
    return (entries: const <_WorkspaceFileEntry>[], accessDenied: false);
  }

  final folders = <_WorkspaceFileEntry>[];
  final files = <_WorkspaceFileEntry>[];

  for (final entity in children) {
    final name = p.basename(entity.path);
    if (name.startsWith('.') && name != '.env' && name != '.gitignore') {
      continue;
    }
    if (entity is Directory) {
      if (_ignoredQuickIndexDirs.contains(name)) continue;
      final rel = p.relative(entity.path, from: matchedRoot);
      folders.add(
        _WorkspaceFileEntry(
          absolutePath: p.canonicalize(entity.path),
          relativePath: rel,
          fileName: name,
          workspaceLabel: label,
          isDirectory: true,
        ),
      );
    } else if (entity is File) {
      final rel = p.relative(entity.path, from: matchedRoot);
      files.add(
        _WorkspaceFileEntry(
          absolutePath: p.canonicalize(entity.path),
          relativePath: rel,
          fileName: name,
          workspaceLabel: label,
          isDirectory: false,
        ),
      );
    }
  }

  folders.sort(
    (a, b) => a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
  );
  files.sort(
    (a, b) => a.fileName.toLowerCase().compareTo(b.fileName.toLowerCase()),
  );
  return (entries: [...folders, ...files], accessDenied: false);
}

/// 广度优先（BFS）索引当前工作区所有关联文件夹中的文件与子文件夹，避免字母序前面的目录耗尽配额导致漏掉 `lib/` 等代码目录
Future<List<_WorkspaceFileEntry>> _indexWorkspaceFiles(
  List<String> directories,
) async {
  const maxEntries = 3000;
  const maxDepth = 8;
  final results = <_WorkspaceFileEntry>[];

  final queue =
      Queue<({Directory dir, String root, String label, int depth})>();
  for (final rawRoot in directories) {
    final dir = Directory(rawRoot);
    if (!await dir.exists()) continue;
    final canonicalRoot = p.canonicalize(rawRoot);
    queue.add((
      dir: dir,
      root: canonicalRoot,
      label: ChatWorkspace.folderDisplayName(canonicalRoot),
      depth: 1,
    ));
  }

  while (queue.isNotEmpty && results.length < maxEntries) {
    final current = queue.removeFirst();
    if (current.depth > maxDepth) continue;
    List<FileSystemEntity> children;
    try {
      children = await current.dir.list(followLinks: false).toList();
    } catch (_) {
      continue;
    }
    children.sort(
      (a, b) => p
          .basename(a.path)
          .toLowerCase()
          .compareTo(p.basename(b.path).toLowerCase()),
    );

    for (final entity in children) {
      if (results.length >= maxEntries) break;
      final name = p.basename(entity.path);
      if (name.startsWith('.') && name != '.env' && name != '.gitignore') {
        continue;
      }
      if (entity is Directory) {
        if (_ignoredQuickIndexDirs.contains(name)) continue;
        final canonicalPath = p.canonicalize(entity.path);
        final rel = p.relative(canonicalPath, from: current.root);
        results.add(
          _WorkspaceFileEntry(
            absolutePath: canonicalPath,
            relativePath: rel,
            fileName: name,
            workspaceLabel: current.label,
            isDirectory: true,
          ),
        );
        if (current.depth < maxDepth) {
          queue.add((
            dir: entity,
            root: current.root,
            label: current.label,
            depth: current.depth + 1,
          ));
        }
      } else if (entity is File) {
        final canonicalPath = p.canonicalize(entity.path);
        final rel = p.relative(canonicalPath, from: current.root);
        results.add(
          _WorkspaceFileEntry(
            absolutePath: canonicalPath,
            relativePath: rel,
            fileName: name,
            workspaceLabel: current.label,
            isDirectory: false,
          ),
        );
      }
    }
  }
  return results;
}

IconData _iconForFileExtension(String fileName) {
  final ext = p.extension(fileName).toLowerCase();
  return switch (ext) {
    '.png' ||
    '.jpg' ||
    '.jpeg' ||
    '.webp' ||
    '.gif' ||
    '.svg' => CupertinoIcons.photo,
    '.pdf' => CupertinoIcons.doc_richtext,
    '.md' || '.txt' => CupertinoIcons.doc_text,
    '.dart' ||
    '.ts' ||
    '.tsx' ||
    '.js' ||
    '.jsx' ||
    '.py' ||
    '.rs' ||
    '.go' ||
    '.swift' ||
    '.kt' ||
    '.java' ||
    '.json' ||
    '.yaml' ||
    '.yml' => CupertinoIcons.chevron_left_slash_chevron_right,
    _ => CupertinoIcons.doc,
  };
}

/// `/` 与 `@` 快捷指令浮层面板（持久滚动控制器 + 内置搜索框 + 文件夹钻取 + 键盘导航）
class _QuickCommandOverlaySurface extends StatefulWidget {
  const _QuickCommandOverlaySurface({required this.viewState});

  final _QuickOverlayViewState viewState;

  @override
  State<_QuickCommandOverlaySurface> createState() =>
      _QuickCommandOverlaySurfaceState();
}

class _QuickCommandOverlaySurfaceState
    extends State<_QuickCommandOverlaySurface> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  @override
  void didUpdateWidget(covariant _QuickCommandOverlaySurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    final next = widget.viewState;
    final prev = oldWidget.viewState;

    // 同步清空或重置搜索框（如点击进入下级文件夹后）
    if (_searchController.text != next.searchQuery) {
      _searchController.value = TextEditingValue(
        text: next.searchQuery,
        selection: TextSelection.collapsed(offset: next.searchQuery.length),
      );
    }

    // 切换目录时将列表平滑回到顶部
    if (prev.browseLabel != next.browseLabel && _scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }

    // 仅在键盘上下方向键触发时确保选中项滚入可视区，避免干扰鼠标/触控板自由滚动
    if (prev.keyboardNavTick != next.keyboardNavTick &&
        _scrollController.hasClients &&
        next.items.isNotEmpty) {
      const estRowHeight = 42.0;
      final targetTop = next.selectedIndex * estRowHeight;
      final targetBottom = targetTop + estRowHeight;
      final viewTop = _scrollController.offset;
      final viewBottom = viewTop + _scrollController.position.viewportDimension;
      final maxExtent = _scrollController.position.maxScrollExtent;
      if (targetTop < viewTop) {
        _scrollController.jumpTo(targetTop.clamp(0.0, maxExtent));
      } else if (targetBottom > viewBottom) {
        final nextOffset =
            targetBottom - _scrollController.position.viewportDimension;
        _scrollController.jumpTo(nextOffset.clamp(0.0, maxExtent));
      }
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final vs = widget.viewState;
    final media = MediaQuery.of(context);
    final overlayWidth = math.min(
      420.0,
      (media.size.width - 24.0).clamp(240.0, 420.0),
    );
    final availableHeight =
        media.size.height - media.viewInsets.bottom - media.padding.top - 180.0;
    final overlayMaxHeight = availableHeight.clamp(160.0, 340.0);

    return Container(
      width: overlayWidth,
      constraints: BoxConstraints(maxHeight: overlayMaxHeight),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: BorderRadius.circular(AppTokens.radiusMd),
        border: Border.all(color: tokens.border, width: 0.85),
        boxShadow: [
          BoxShadow(
            color: CupertinoColors.black.withValues(
              alpha: context.isDark ? 0.45 : 0.14,
            ),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 标题栏
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
            child: Row(
              children: [
                Text(
                  vs.headerTitle,
                  style: TextStyle(
                    color: tokens.textSecondary,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
                const Spacer(),
                Text(
                  l10n.quickKeyNavHint,
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w400,
                    decoration: TextDecoration.none,
                  ),
                ),
              ],
            ),
          ),

          // `@` 上下文面板内置搜索框（支持直接搜索工作区任意文件与子文件夹）
          if (vs.showSearchBar)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 7),
              child: CupertinoSearchTextField(
                controller: _searchController,
                placeholder: l10n.quickSearchFilesHint,
                backgroundColor: tokens.surfaceSecondary,
                style: TextStyle(color: tokens.textPrimary, fontSize: 12.5),
                placeholderStyle: TextStyle(
                  color: tokens.textTertiary,
                  fontSize: 12.5,
                ),
                itemColor: tokens.textTertiary,
                itemSize: 14,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                onChanged: vs.onSearchChanged,
                onSubmitted: (_) {
                  if (vs.items.isNotEmpty) {
                    vs.onSelect(
                      vs.items[vs.selectedIndex.clamp(0, vs.items.length - 1)],
                    );
                  }
                },
              ),
            ),

          // 文件夹层级面包屑与返回上一级栏（无搜索词时展示当前目录位置）
          if (vs.kind == _ComposerTriggerKind.at &&
              vs.browseLabel != null &&
              vs.searchQuery.isEmpty) ...[
            Container(height: 0.6, color: tokens.borderSubtle),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
              child: Row(
                children: [
                  if (vs.canNavigateUp)
                    MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: vs.onNavigateUp,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2.5,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.surfaceSecondary,
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                CupertinoIcons.chevron_back,
                                size: 11.5,
                                color: tokens.accent,
                              ),
                              const SizedBox(width: 2),
                              Text(
                                l10n.quickNavigateUp,
                                style: TextStyle(
                                  color: tokens.accent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  if (vs.canNavigateUp) const SizedBox(width: 7),
                  Icon(
                    CupertinoIcons.folder_open,
                    size: 12.5,
                    color: tokens.textTertiary,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      vs.browseLabel!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 11.5,
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          Container(height: 0.6, color: tokens.borderSubtle),
          if (vs.items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
              child: Text(
                vs.emptyHint,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: tokens.textTertiary,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                  decoration: TextDecoration.none,
                ),
              ),
            )
          else
            Flexible(
              child: CupertinoScrollbar(
                controller: _scrollController,
                thumbVisibility: true,
                child: ListView.builder(
                  controller: _scrollController,
                  shrinkWrap: true,
                  padding: const EdgeInsets.all(5),
                  itemCount: vs.items.length,
                  itemBuilder: (_, i) {
                    final item = vs.items[i];
                    final isHighlighted = i == vs.selectedIndex;
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (item.dividerBefore)
                          Container(
                            height: 0.6,
                            margin: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            color: tokens.borderSubtle,
                          ),
                        MouseRegion(
                          cursor: SystemMouseCursors.click,
                          onEnter: (_) => vs.onHoverIndex(i),
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => vs.onSelect(item),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: 6.5,
                              ),
                              decoration: BoxDecoration(
                                color: isHighlighted
                                    ? tokens.surfaceHover
                                    : CupertinoColors.transparent,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    item.icon,
                                    size: 14.5,
                                    color:
                                        item.isFolder ||
                                            item.isSelected ||
                                            isHighlighted
                                        ? tokens.accent
                                        : tokens.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          item.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            color: item.isSelected
                                                ? tokens.accent
                                                : tokens.textPrimary,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            decoration: TextDecoration.none,
                                          ),
                                        ),
                                        if (item.subtitle != null &&
                                            item.subtitle!.isNotEmpty) ...[
                                          const SizedBox(height: 1.5),
                                          Text(
                                            item.subtitle!,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              color: tokens.textTertiary,
                                              fontSize: 11,
                                              fontWeight: FontWeight.w400,
                                              decoration: TextDecoration.none,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  if (item.isFolder) ...[
                                    const SizedBox(width: 6),
                                    Icon(
                                      CupertinoIcons.chevron_right,
                                      size: 12,
                                      color: tokens.textTertiary,
                                    ),
                                  ] else if (item.isSelected) ...[
                                    const SizedBox(width: 6),
                                    Icon(
                                      CupertinoIcons.checkmark_alt,
                                      size: 13.5,
                                      color: tokens.accent,
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 移动端底部「+」工具与模式面板（相册 / 拍照 / 文件 + 工作模式 + 技能 + 工具权限模式，适配单手拇指操作）
class _MobileComposerToolsSheet extends StatelessWidget {
  const _MobileComposerToolsSheet({
    required this.responseMode,
    required this.permissionMode,
    required this.enabledSkills,
    required this.activeSkillIds,
    required this.onPickGallery,
    required this.onTakePhoto,
    required this.onPickFiles,
    required this.onSelectResponseMode,
    required this.onToggleSkill,
    required this.onSelectPermissionMode,
    this.onManageSkills,
  });

  final ChatResponseMode responseMode;
  final AgentPermissionMode permissionMode;
  final List<SkillConfig> enabledSkills;
  final List<String> activeSkillIds;
  final VoidCallback onPickGallery;
  final VoidCallback onTakePhoto;
  final VoidCallback onPickFiles;
  final ValueChanged<ChatResponseMode> onSelectResponseMode;
  final ValueChanged<String> onToggleSkill;
  final ValueChanged<AgentPermissionMode> onSelectPermissionMode;
  final VoidCallback? onManageSkills;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    final l10n = context.l10n;

    Widget buildAttachTile({
      required IconData icon,
      required String label,
      required VoidCallback onTap,
    }) {
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
            decoration: BoxDecoration(
              color: tokens.surfaceSecondary,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: tokens.borderSubtle, width: 0.7),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 22, color: tokens.accent),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: tokens.textPrimary,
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

    Widget buildPill({
      required String label,
      required bool selected,
      required VoidCallback onTap,
      IconData? icon,
    }) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? tokens.accentSoft : tokens.surfaceSecondary,
            borderRadius: BorderRadius.circular(AppTokens.radiusPill),
            border: Border.all(
              color: selected
                  ? tokens.accent.withValues(alpha: 0.5)
                  : tokens.borderSubtle,
              width: 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13.5,
                  color: selected ? tokens.accent : tokens.textSecondary,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                label,
                style: TextStyle(
                  color: selected ? tokens.accent : tokens.textPrimary,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: tokens.borderSubtle, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  buildAttachTile(
                    icon: CupertinoIcons.photo,
                    label: l10n.pickImageGallery,
                    onTap: onPickGallery,
                  ),
                  const SizedBox(width: 10),
                  buildAttachTile(
                    icon: CupertinoIcons.camera,
                    label: l10n.takePhoto,
                    onTap: onTakePhoto,
                  ),
                  const SizedBox(width: 10),
                  buildAttachTile(
                    icon: CupertinoIcons.doc_text,
                    label: l10n.chooseFiles,
                    onTap: onPickFiles,
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                l10n.modeMenuLabel,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  buildPill(
                    icon: CupertinoIcons.chat_bubble_2,
                    label: l10n.modeNormalTitle,
                    selected: responseMode == ChatResponseMode.normal,
                    onTap: () => onSelectResponseMode(ChatResponseMode.normal),
                  ),
                  buildPill(
                    icon: CupertinoIcons.bolt,
                    label: l10n.modeAnswerOnlyTitle,
                    selected: responseMode == ChatResponseMode.answerOnly,
                    onTap: () =>
                        onSelectResponseMode(ChatResponseMode.answerOnly),
                  ),
                  buildPill(
                    icon: CupertinoIcons.list_bullet_below_rectangle,
                    label: l10n.modePlanTitle,
                    selected: responseMode == ChatResponseMode.plan,
                    onTap: () => onSelectResponseMode(ChatResponseMode.plan),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(
                    l10n.skillsMenuLabel,
                    style: TextStyle(
                      color: tokens.textSecondary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const Spacer(),
                  if (onManageSkills != null)
                    GestureDetector(
                      onTap: onManageSkills,
                      child: Text(
                        l10n.manageSkills,
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (enabledSkills.isEmpty)
                Text(
                  l10n.noEnabledSkills,
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 12.5,
                    decoration: TextDecoration.none,
                  ),
                )
              else
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final skill in enabledSkills)
                      buildPill(
                        icon: CupertinoIcons.sparkles,
                        label: '/${skill.name}',
                        selected: activeSkillIds.contains(skill.id),
                        onTap: () => onToggleSkill(skill.id),
                      ),
                  ],
                ),
              const SizedBox(height: 16),
              Text(
                l10n.permissionModeLabel,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  buildPill(
                    icon: CupertinoIcons.checkmark_shield,
                    label: l10n.permissionAskTitle,
                    selected: permissionMode == AgentPermissionMode.askApproval,
                    onTap: () =>
                        onSelectPermissionMode(AgentPermissionMode.askApproval),
                  ),
                  buildPill(
                    icon: CupertinoIcons.wand_stars,
                    label: l10n.permissionSmartTitle,
                    selected: permissionMode == AgentPermissionMode.autoSafe,
                    onTap: () =>
                        onSelectPermissionMode(AgentPermissionMode.autoSafe),
                  ),
                  buildPill(
                    icon: CupertinoIcons.exclamationmark_shield,
                    label: l10n.permissionFullTitle,
                    selected: permissionMode == AgentPermissionMode.fullAccess,
                    onTap: () =>
                        onSelectPermissionMode(AgentPermissionMode.fullAccess),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 移动端底部 MCP 连接器开关面板（支持连续切换多个 MCP 状态）
class _MobileMcpBottomSheet extends ConsumerWidget {
  const _MobileMcpBottomSheet({required this.onToggle});

  final Future<void> Function(String id) onToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tokens = context.tokens;
    final l10n = context.l10n;
    final servers = ref.watch(mcpServersProvider);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border(top: BorderSide(color: tokens.borderSubtle, width: 0.7)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: tokens.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                l10n.connectorsMenuLabel,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 10),
              if (servers.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    l10n.noMcpServers,
                    style: TextStyle(
                      color: tokens.textTertiary,
                      fontSize: 13,
                      decoration: TextDecoration.none,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: EdgeInsets.zero,
                    itemCount: servers.length,
                    separatorBuilder: (_, _) =>
                        Container(height: 0.6, color: tokens.borderSubtle),
                    itemBuilder: (_, index) {
                      final s = servers[index];
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Row(
                          children: [
                            McpConnectorIcon(
                              size: 16,
                              color: s.enabled
                                  ? tokens.accent
                                  : tokens.textSecondary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: tokens.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w500,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                            CupertinoSwitch(
                              value: s.enabled,
                              activeTrackColor: tokens.accent,
                              onChanged: (_) => onToggle(s.id),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
