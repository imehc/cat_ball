import 'package:cat_ball/app/theme/app_tokens.dart';
import 'package:cat_ball/core/utils/platform_utils.dart';
import 'package:cat_ball/core/utils/text_utils.dart';
import 'package:cat_ball/features/settings/application/backup_sync_service.dart';
import 'package:cat_ball/features/settings/application/cache_service.dart';
import 'package:cat_ball/shared/extensions/context_extensions.dart';
import 'package:cat_ball/shared/widgets/desktop_popup_menu.dart';
import 'package:cat_ball/shared/widgets/gomao_toast.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

/// 存储缓存查看、本地备份与 WebDAV 同步配置视图（嵌入设置中心「数据与缓存」分区）
class DataSyncSettingsView extends HookConsumerWidget {
  const DataSyncSettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.read(backupSyncServiceProvider);
    final cacheService = ref.read(cacheServiceProvider);
    final initialWebDav = useMemoized(service.loadWebDavConfig);
    final includeKeys = useState(false);
    final busy = useState(false);
    final cacheInfo = useState<CacheInspectResult?>(null);
    final loadingCache = useState(true);

    final urlCtrl = useTextEditingController(text: initialWebDav.url);
    final userCtrl = useTextEditingController(text: initialWebDav.username);
    final passCtrl = useTextEditingController();

    Future<void> refreshCache() async {
      loadingCache.value = true;
      try {
        cacheInfo.value = await cacheService.inspect();
      } catch (_) {
        // 静默忽略单次扫描异常
      } finally {
        if (context.mounted) {
          loadingCache.value = false;
        }
      }
    }

    useEffect(() {
      refreshCache();
      service.readWebDavPassword().then((value) {
        if (value != null && passCtrl.text.isEmpty) {
          passCtrl.text = value;
        }
      });
      return null;
    }, const []);

    final tokens = context.tokens;
    final l10n = context.l10n;

    Future<void> runBusy(Future<void> Function() task) async {
      if (busy.value) return;
      busy.value = true;
      try {
        await task();
      } catch (err) {
        if (context.mounted) {
          GomaoToast.show(context, '$err', isError: true);
        }
      } finally {
        if (context.mounted) {
          busy.value = false;
        }
      }
    }

    Future<void> saveWebDav() async {
      await service.saveWebDavConfig(
        WebDavConfig(url: urlCtrl.text.trim(), username: userCtrl.text.trim()),
        password: passCtrl.text,
      );
    }

    final stats = cacheInfo.value;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 存储与缓存查看与清理卡片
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
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.storageCacheTitle,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                  if (stats != null)
                    Text(
                      '${l10n.cacheTotalLabel} ${TextUtils.formatFileSize(stats.totalBytes)}',
                      style: TextStyle(
                        color: tokens.textSecondary,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w500,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  const SizedBox(width: 6),
                  DesktopIconButton(
                    icon: CupertinoIcons.refresh,
                    size: 28,
                    iconSize: 14,
                    semanticLabel: l10n.refresh,
                    onTap: loadingCache.value ? null : refreshCache,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (loadingCache.value && stats == null)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CupertinoActivityIndicator()),
                )
              else if (stats != null) ...[
                _CacheStatRow(
                  icon: CupertinoIcons.tray,
                  label: l10n.cacheDatabaseLabel,
                  sizeBytes: stats.databaseBytes,
                  trailingPath: PlatformUtils.isDesktop
                      ? stats.databaseDirPath
                      : null,
                  onOpenFolder: PlatformUtils.isDesktop
                      ? () => cacheService.openDirectory(stats.databaseDirPath)
                      : null,
                ),
                Container(
                  height: 0.6,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  color: tokens.borderSubtle,
                ),
                _CacheStatRow(
                  icon: CupertinoIcons.paperclip,
                  label: l10n.cacheAttachmentsLabel,
                  subtitle: [
                    l10n.cacheFilesCount(stats.attachmentsFileCount),
                    if (stats.orphanAttachmentsCount > 0)
                      l10n.cacheOrphanCount(stats.orphanAttachmentsCount),
                  ].join(' · '),
                  sizeBytes: stats.attachmentsBytes,
                  trailingPath: PlatformUtils.isDesktop
                      ? stats.attachmentsDirPath
                      : null,
                  onOpenFolder: PlatformUtils.isDesktop
                      ? () =>
                            cacheService.openDirectory(stats.attachmentsDirPath)
                      : null,
                ),
                Container(
                  height: 0.6,
                  margin: const EdgeInsets.symmetric(vertical: 8),
                  color: tokens.borderSubtle,
                ),
                _CacheStatRow(
                  icon: CupertinoIcons.clock,
                  label: l10n.cacheTempLabel,
                  subtitle: l10n.cacheFilesCount(
                    stats.tempFileCount + stats.exportsFileCount,
                  ),
                  sizeBytes: stats.tempCacheBytes + stats.exportsBytes,
                  trailingPath: PlatformUtils.isDesktop
                      ? stats.tempDirPath
                      : null,
                  onOpenFolder: PlatformUtils.isDesktop
                      ? () => cacheService.openDirectory(stats.tempDirPath)
                      : null,
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    CupertinoButton.tinted(
                      borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      onPressed: busy.value
                          ? null
                          : () => runBusy(() async {
                              final freed = await cacheService.clearCache();
                              await refreshCache();
                              if (context.mounted) {
                                GomaoToast.show(
                                  context,
                                  freed > 0
                                      ? l10n.cacheCleared(
                                          TextUtils.formatFileSize(freed),
                                        )
                                      : l10n.cacheAlreadyClean,
                                  icon: CupertinoIcons.checkmark_alt,
                                );
                              }
                            }),
                      child: Text(
                        stats.clearableBytes > 0
                            ? '${l10n.clearCache} (${TextUtils.formatFileSize(stats.clearableBytes)})'
                            : l10n.clearCache,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    if (PlatformUtils.isDesktop)
                      CupertinoButton(
                        color: tokens.surfaceSecondary,
                        borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        onPressed: () =>
                            cacheService.openDirectory(stats.databaseDirPath),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              CupertinoIcons.folder,
                              size: 14,
                              color: tokens.textPrimary,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              l10n.openFolder,
                              style: TextStyle(
                                color: tokens.textPrimary,
                                fontSize: 13,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 2. 本地 JSON 备份导入导出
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
                l10n.localBackupTitle,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.localBackupSubtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12.5,
                  height: 1.4,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.backupIncludeApiKeys,
                      style: TextStyle(
                        color: tokens.textPrimary,
                        fontSize: 13.5,
                        decoration: TextDecoration.none,
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                  ),
                  CupertinoSwitch(
                    value: includeKeys.value,
                    activeTrackColor: tokens.accent,
                    onChanged: (v) => includeKeys.value = v,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  CupertinoButton(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    onPressed: busy.value
                        ? null
                        : () => runBusy(() async {
                            final ok = await service.exportBackupFile(
                              includeApiKeys: includeKeys.value,
                            );
                            if (ok && context.mounted) {
                              GomaoToast.show(
                                context,
                                l10n.exportSuccess,
                                icon: CupertinoIcons.checkmark_alt,
                              );
                            }
                          }),
                    child: Text(
                      l10n.exportBackup,
                      style: TextStyle(
                        color: tokens.onAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  CupertinoButton.tinted(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    onPressed: busy.value
                        ? null
                        : () => runBusy(() async {
                            final summary = await service.importBackupFile();
                            if (summary != null && context.mounted) {
                              await refreshCache();
                              if (context.mounted) {
                                GomaoToast.show(
                                  context,
                                  l10n.importBackupSuccess(
                                    summary.conversations,
                                    summary.messages,
                                  ),
                                  icon: CupertinoIcons.checkmark_circle_fill,
                                );
                              }
                            }
                          }),
                    child: Text(
                      l10n.importBackup,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3. WebDAV 跨端同步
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
                l10n.webDavTitle,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  decoration: TextDecoration.none,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                l10n.webDavSubtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 12.5,
                  height: 1.4,
                  decoration: TextDecoration.none,
                  fontWeight: FontWeight.w400,
                ),
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                controller: urlCtrl,
                placeholder: 'https://dav.example.com/dav/',
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: userCtrl,
                placeholder: l10n.webDavUsernameHint,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              const SizedBox(height: 10),
              CupertinoTextField(
                controller: passCtrl,
                obscureText: true,
                placeholder: l10n.webDavPasswordHint,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: [
                  CupertinoButton(
                    color: tokens.accent,
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    onPressed: busy.value
                        ? null
                        : () => runBusy(() async {
                            await saveWebDav();
                            await service.uploadToWebDav(
                              includeApiKeys: includeKeys.value,
                            );
                            if (context.mounted) {
                              GomaoToast.show(
                                context,
                                l10n.webDavUploadSuccess,
                                icon: CupertinoIcons.cloud_upload_fill,
                              );
                            }
                          }),
                    child: Text(
                      l10n.webDavUpload,
                      style: TextStyle(
                        color: tokens.onAccent,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  CupertinoButton.tinted(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    onPressed: busy.value
                        ? null
                        : () => runBusy(() async {
                            await saveWebDav();
                            final summary = await service.restoreFromWebDav();
                            if (context.mounted) {
                              await refreshCache();
                              if (context.mounted) {
                                GomaoToast.show(
                                  context,
                                  l10n.importBackupSuccess(
                                    summary.conversations,
                                    summary.messages,
                                  ),
                                  icon: CupertinoIcons.cloud_download_fill,
                                );
                              }
                            }
                          }),
                    child: Text(
                      l10n.webDavRestore,
                      style: const TextStyle(fontSize: 13),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CacheStatRow extends StatelessWidget {
  const _CacheStatRow({
    required this.icon,
    required this.label,
    required this.sizeBytes,
    this.subtitle,
    this.trailingPath,
    this.onOpenFolder,
  });

  final IconData icon;
  final String label;
  final int sizeBytes;
  final String? subtitle;
  final String? trailingPath;
  final VoidCallback? onOpenFolder;

  @override
  Widget build(BuildContext context) {
    final tokens = context.tokens;
    return Row(
      children: [
        Icon(icon, size: 15.5, color: tokens.textSecondary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: tokens.textPrimary,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  decoration: TextDecoration.none,
                ),
              ),
              if (subtitle != null)
                Text(
                  subtitle!,
                  style: TextStyle(
                    color: tokens.textTertiary,
                    fontSize: 11.5,
                    decoration: TextDecoration.none,
                    fontWeight: FontWeight.w400,
                  ),
                ),
            ],
          ),
        ),
        Text(
          TextUtils.formatFileSize(sizeBytes),
          style: TextStyle(
            color: tokens.textSecondary,
            fontSize: 13,
            fontWeight: FontWeight.w500,
            decoration: TextDecoration.none,
          ),
        ),
        if (onOpenFolder != null) ...[
          const SizedBox(width: 6),
          DesktopIconButton(
            icon: CupertinoIcons.arrow_up_right_square,
            size: 26,
            iconSize: 13.5,
            onTap: onOpenFolder,
          ),
        ],
      ],
    );
  }
}
