import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../core/utils/text_utils.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../../chat/presentation/markdown/gomao_markdown.dart';
import '../application/app_update_service.dart';
import '../domain/app_update_info.dart';

/// 桌面端与安卓端应用内更新弹窗（展示版本日志、下载进度、SHA-256 校验与一键安装）
Future<void> showAppUpdateDialog(BuildContext context) {
  return showCupertinoDialog<void>(
    context: context,
    barrierDismissible: true,
    builder: (_) => const _AppUpdateDialog(),
  );
}

class _AppUpdateDialog extends ConsumerWidget {
  const _AppUpdateDialog();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final updateState = ref.watch(appUpdateControllerProvider);
    final controller = ref.read(appUpdateControllerProvider.notifier);
    final tokens = context.tokens;
    final l10n = context.l10n;
    final info = updateState.updateInfo;

    if (info == null) {
      return const SizedBox.shrink();
    }

    final asset = info.matchedAsset;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.radiusLg),
              border: Border.all(color: tokens.border, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: CupertinoColors.black.withValues(alpha: 0.24),
                  blurRadius: 28,
                  offset: const Offset(0, 12),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: tokens.accentSoft,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        CupertinoIcons.arrow_down_circle_fill,
                        size: 20,
                        color: tokens.accent,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.updateAvailableTitle(info.tagName),
                            style: TextStyle(
                              color: tokens.textPrimary,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.none,
                            ),
                          ),
                          Text(
                            '${info.currentVersion} → ${info.latestVersion}'
                            '${asset != null ? ' · ${TextUtils.formatFileSize(asset.sizeBytes)}' : ''}',
                            style: TextStyle(
                              color: tokens.textSecondary,
                              fontSize: 12.5,
                              decoration: TextDecoration.none,
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: tokens.surfaceSecondary,
                      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    ),
                    child: SingleChildScrollView(
                      child: GomaoMarkdownBody(
                        data: info.releaseNotes.isEmpty
                            ? l10n.updateDefaultNotes
                            : info.releaseNotes,
                        compact: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 14),

                // 下载进度与校验状态条
                if (updateState.status == UpdateStatus.downloading ||
                    updateState.status == UpdateStatus.verifying) ...[
                  Row(
                    children: [
                      Text(
                        updateState.status == UpdateStatus.verifying
                            ? l10n.updateVerifying
                            : '${(updateState.progress * 100).toStringAsFixed(0)}%',
                        style: TextStyle(
                          color: tokens.accent,
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.none,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '${TextUtils.formatFileSize(updateState.downloadedBytes)} / '
                        '${TextUtils.formatFileSize(updateState.totalBytes)}',
                        style: TextStyle(
                          color: tokens.textTertiary,
                          fontSize: 12,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: SizedBox(
                      height: 6,
                      child: Stack(
                        children: [
                          Container(color: tokens.surfaceSecondary),
                          FractionallySizedBox(
                            widthFactor: updateState.progress,
                            child: Container(color: tokens.accent),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                if (updateState.status == UpdateStatus.error &&
                    updateState.errorMessage != null) ...[
                  Text(
                    updateState.errorMessage!,
                    style: TextStyle(
                      color: tokens.danger,
                      fontSize: 12.5,
                      decoration: TextDecoration.none,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],

                Row(
                  children: [
                    if (updateState.status == UpdateStatus.available)
                      CupertinoButton(
                        padding: EdgeInsets.zero,
                        onPressed: () {
                          controller.ignoreCurrentVersion();
                          Navigator.of(context).pop();
                        },
                        child: Text(
                          l10n.updateIgnoreVersion,
                          style: TextStyle(
                            color: tokens.textTertiary,
                            fontSize: 13,
                          ),
                        ),
                      ),
                    const Spacer(),
                    CupertinoButton(
                      onPressed: () {
                        if (updateState.status == UpdateStatus.downloading) {
                          controller.cancelDownload();
                        } else {
                          Navigator.of(context).pop();
                        }
                      },
                      child: Text(l10n.cancel),
                    ),
                    const SizedBox(width: 8),
                    if (updateState.status == UpdateStatus.readyToInstall)
                      CupertinoButton(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        onPressed: () async {
                          try {
                            await controller.installNow();
                          } catch (err) {
                            if (context.mounted) {
                              GomaoToast.show(context, '$err', isError: true);
                            }
                          }
                        },
                        child: Text(
                          l10n.updateInstallNow,
                          style: TextStyle(
                            color: tokens.onAccent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else if (asset != null &&
                        updateState.status != UpdateStatus.downloading &&
                        updateState.status != UpdateStatus.verifying)
                      CupertinoButton(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        onPressed: controller.startDownload,
                        child: Text(
                          l10n.updateDownloadNow,
                          style: TextStyle(
                            color: tokens.onAccent,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      )
                    else if (asset == null)
                      CupertinoButton(
                        color: tokens.accent,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 9,
                        ),
                        onPressed: () async {
                          final uri = Uri.tryParse(info.htmlUrl);
                          if (uri != null) {
                            await launchUrl(
                              uri,
                              mode: LaunchMode.externalApplication,
                            );
                          }
                        },
                        child: Text(
                          l10n.updateOpenReleasePage,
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
    );
  }
}
