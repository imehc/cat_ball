import 'package:cat_ball/injection.dart';
import 'package:cat_ball/utils.dart';
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../env/env.dart';
import '../intl.dart';
import '../states/settings_state.dart';
import '../theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(AppIntl.of(context)!.settingsTitle),
      ),
      child: conditionalSafeArea(
        child: const SettingsWindow(),
      ),
    );
  }
}

class SettingsWindow extends HookConsumerWidget {
  const SettingsWindow({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = useState(0);
    final failText = AppIntl.of(context)!.fail;
    final succcessText = AppIntl.of(context)!.success;

    return ListView(
      children: [
        CupertinoListSection.insetGrouped(
          children: const [
            SettingItemApiKey(),
            SettingItemOpenAiBase(),
          ],
        ),
        CupertinoListSection.insetGrouped(
          children: const [
            SettingItemAppTheme(),
            SettingItemLanguage(),
          ],
        ),
        Container(
          alignment: Alignment.center,
          margin: const EdgeInsets.only(top: 40),
          child: CupertinoButton(
            onPressed: () async {
              if (state.value < 9) {
                state.value++;
                return;
              }
              state.value = 0;
              final result = await showAlertDialog(context);
              if (result != null && result.trim().isNotEmpty) {
                if (result == "catball") {
                  ref.read(settingStateProvider.notifier).setApiKey(Env.apiKey);
                  final s = ref.watch(settingStateProvider).valueOrNull;
                  showToast(succcessText);
                  logger.i(s);
                  return;
                }
                try {
                  if (int.parse(result) == 2023) {
                    ref
                        .read(settingStateProvider.notifier)
                        .setBaseUrl("https://api.openai-proxy.com");
                    final s = ref.watch(settingStateProvider).valueOrNull;
                    showToast(succcessText);
                    logger.i(s?.baseUrl);
                  }
                  return;
                } on FormatException {
                  logger.e("transform int fail");
                } catch (e) {
                  logger.e(e);
                }
                showToast(failText);
              }
            },
            child: const Icon(CupertinoIcons.gift),
          ),
        ),
      ],
    );
  }
}

void showToast(String msg) {
  if (!isDesktop()) {
    Fluttertoast.showToast(
      msg: msg,
    );
  }
}

Future<String?> showAlertDialog(BuildContext context) {
  final controller = TextEditingController();

  return showCupertinoDialog<String>(
    context: context,
    builder: (BuildContext dialogContext) {
      return CupertinoAlertDialog(
        title: Text(AppIntl.of(context)!.inputIdentifierLabel),
        content: Padding(
          padding: const EdgeInsets.only(top: 12),
          child: CupertinoTextField(
            controller: controller,
            placeholder: AppIntl.of(context)!.inputIdentifierLabel,
          ),
        ),
        actions: [
          CupertinoDialogAction(
            child: Text(AppIntl.of(context)!.cancel),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              controller.clear();
            },
          ),
          CupertinoDialogAction(
            isDefaultAction: true,
            child: Text(AppIntl.of(context)!.ok),
            onPressed: () {
              final text = controller.text;
              Navigator.of(dialogContext).pop(text);
              controller.clear();
            },
          ),
        ],
      );
    },
  );
}

class SettingItemApiKey extends HookConsumerWidget {
  const SettingItemApiKey({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = AppIntl.of(context)!.settingsApiKeyTitle;
    final hint = AppIntl.of(context)!.settingsApiKeyHint;
    final settings = ref.watch(settingStateProvider).valueOrNull;
    final controller = useTextEditingController();

    final text = settings?.apiKey ?? "";

    return CupertinoListTile.notched(
      title: Text(title),
      subtitle: Text(
        text.isEmpty
            ? ""
            : text.replaceRange(0, text.length, "*********************"),
      ),
      trailing: const CupertinoListTileChevron(),
      onTap: () async {
        final text = await showEditor(
          controller,
          ref,
          title,
          text: settings?.apiKey,
          hint: hint,
          showPassword: true,
        );
        if (text == null) return;
        ref.read(settingStateProvider.notifier).setApiKey(text);
      },
    );
  }
}

class SettingItemOpenAiBase extends HookConsumerWidget {
  const SettingItemOpenAiBase({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = AppIntl.of(context)!.settingsApiBaseTitle;
    final hint = AppIntl.of(context)!.settingsApiBaseHint;
    final settings = ref.watch(settingStateProvider).valueOrNull;
    final controller = useTextEditingController();

    return CupertinoListTile.notched(
      title: Text(title),
      subtitle: Text(settings?.baseUrl ?? ""),
      trailing: const CupertinoListTileChevron(),
      onTap: () async {
        final text = await showEditor(
          controller,
          ref,
          title,
          text: settings?.baseUrl,
          hint: hint,
        );
        if (text == null) return;
        ref.read(settingStateProvider.notifier).setBaseUrl(text);
      },
    );
  }
}

class SettingItemAppTheme extends HookConsumerWidget {
  const SettingItemAppTheme({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appTheme = ref.watch(settingStateProvider).valueOrNull?.appTheme ??
        AppThemeMode.system;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(AppIntl.of(context)!.settingThemeLabel),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<AppThemeMode>(
              groupValue: appTheme,
              onValueChanged: (v) {
                if (v != null) {
                  ref.read(settingStateProvider.notifier).setAppTheme(v);
                }
              },
              children: {
                AppThemeMode.system: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(AppIntl.of(context)!.themeSystem),
                ),
                AppThemeMode.light: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(AppIntl.of(context)!.themeLight),
                ),
                AppThemeMode.dark: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(AppIntl.of(context)!.themeDark),
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

class SettingItemLanguage extends HookConsumerWidget {
  const SettingItemLanguage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(settingStateProvider).valueOrNull?.locale;
    final selectedCode = locale?.languageCode ?? 'system';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(AppIntl.of(context)!.settingsLanguageLabel),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: CupertinoSlidingSegmentedControl<String>(
              groupValue: selectedCode,
              onValueChanged: (v) {
                if (v == null) return;
                ref
                    .read(settingStateProvider.notifier)
                    .setLocale(v == 'system' ? null : Locale(v));
              },
              children: {
                'system': Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(AppIntl.of(context)!.lanSystem),
                ),
                'en': Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(AppIntl.of(context)!.lanEn),
                ),
                'zh': Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(AppIntl.of(context)!.lanZh),
                ),
              },
            ),
          ),
        ],
      ),
    );
  }
}

Future<String?> showEditor(
  TextEditingController controller,
  WidgetRef ref,
  String title, {
  String? text,
  String? hint,
  bool showPassword = false,
}) async {
  controller.text = text ?? '';
  return await showCupertinoDialog<String>(
    context: ref.context,
    builder: (context) => CupertinoAlertDialog(
      title: Text(title),
      content: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: CupertinoTextField(
          obscureText: showPassword,
          controller: controller,
          placeholder: hint,
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppIntl.of(context)!.cancel),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: () {
            // 注意不要直接传回 controller.text，可能会导致空值
            final text = controller.text;
            controller.clear();
            Navigator.of(context).pop(text);
          },
          child: Text(AppIntl.of(context)!.ok),
        ),
      ],
    ),
  );
}
