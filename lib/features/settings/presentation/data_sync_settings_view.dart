import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../../../app/theme/app_tokens.dart';
import '../../../shared/extensions/context_extensions.dart';
import '../../../shared/widgets/gomao_toast.dart';
import '../application/backup_sync_service.dart';

/// 数据备份与 WebDAV 跨端同步配置视图（嵌入设置中心「数据与同步」分区）
class DataSyncSettingsView extends HookConsumerWidget {
  const DataSyncSettingsView({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final service = ref.read(backupSyncServiceProvider);
    final initialWebDav = useMemoized(service.loadWebDavConfig);
    final includeKeys = useState(false);
    final busy = useState(false);

    final urlCtrl = useTextEditingController(text: initialWebDav.url);
    final userCtrl = useTextEditingController(text: initialWebDav.username);
    final passCtrl = useTextEditingController();

    useEffect(() {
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
        busy.value = false;
      }
    }

    Future<void> saveWebDav() async {
      await service.saveWebDavConfig(
        WebDavConfig(url: urlCtrl.text.trim(), username: userCtrl.text.trim()),
        password: passCtrl.text,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. 本地 JSON 备份导入导出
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
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.localBackupSubtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 13,
                  height: 1.45,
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
                      horizontal: 16,
                      vertical: 9,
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
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  CupertinoButton.tinted(
                    borderRadius: BorderRadius.circular(AppTokens.radiusSm),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 9,
                    ),
                    onPressed: busy.value
                        ? null
                        : () => runBusy(() async {
                            final summary = await service.importBackupFile();
                            if (summary != null && context.mounted) {
                              GomaoToast.show(
                                context,
                                l10n.importBackupSuccess(
                                  summary.conversations,
                                  summary.messages,
                                ),
                                icon: CupertinoIcons.checkmark_circle_fill,
                              );
                            }
                          }),
                    child: Text(
                      l10n.importBackup,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. WebDAV 跨端云同步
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
                  fontSize: 15.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                l10n.webDavSubtitle,
                style: TextStyle(
                  color: tokens.textSecondary,
                  fontSize: 13,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 12),
              CupertinoTextField(
                controller: urlCtrl,
                placeholder: 'https://dav.jianguoyun.com/dav/gomao',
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
                        fontSize: 13.5,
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
                              GomaoToast.show(
                                context,
                                l10n.importBackupSuccess(
                                  summary.conversations,
                                  summary.messages,
                                ),
                                icon: CupertinoIcons.cloud_download_fill,
                              );
                            }
                          }),
                    child: Text(
                      l10n.webDavRestore,
                      style: const TextStyle(fontSize: 13.5),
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
