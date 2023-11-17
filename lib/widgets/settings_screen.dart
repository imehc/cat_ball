import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../intl.dart';
import '../states/settings_state.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(AppIntl.of(context)!.settingsTitle)),
      body: const SettingsWindow(),
    );
  }
}

class SettingsWindow extends HookConsumerWidget {
  const SettingsWindow({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListView(
      children: const [
        SettingItemApiKey(),
        Divider(),
        SettingItemHttpProxy(),
        Divider(),
        SettingItemOpenAiBase(),
        Divider(),
        SettingItemAppTheme(),
        Divider(),
        SettingItemLanguage(),
      ],
    );
  }
}

class SettingItemApiKey extends HookConsumerWidget {
  const SettingItemApiKey({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = AppIntl.of(context)!.settingsApiKeyTitle;
    final hint = AppIntl.of(context)!.settingsApiKeyHint;
    final settings = ref.watch(settingStateProvider).valueOrNull;
    final controller = useTextEditingController();

    return ListTile(
      title: Text(title),
      subtitle: Text(settings?.apiKey ?? ""), // sk-xxx
      onTap: () async {
        final text = await showEditor(
          controller,
          ref,
          title,
          text: settings?.apiKey,
          hint: hint,
        );
        if (text == null) return;
        ref.read(settingStateProvider.notifier).setApiKey(text);
      },
    );
  }
}

class SettingItemHttpProxy extends HookConsumerWidget {
  const SettingItemHttpProxy({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final title = AppIntl.of(context)!.settingsHttpProxyTitle;
    final hint = AppIntl.of(context)!.settingsHttpProxyHint;
    final settings = ref.watch(settingStateProvider).valueOrNull;
    final controller = useTextEditingController();

    return ListTile(
      title: Text(title),
      subtitle: Text(settings?.httpProxy ?? ""), // http://localhost:7890
      onTap: () async {
        final text = await showEditor(
          controller,
          ref,
          title,
          text: settings?.httpProxy,
          hint: hint,
        );
        if (text == null) return;
        ref.read(settingStateProvider.notifier).setHttpProxy(text);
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

    return ListTile(
      title: Text(title),
      subtitle:
          Text(settings?.baseUrl ?? ""), // https://openai.mignsin.workers.dev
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
        ThemeMode.system;

    return ListTile(
      title: Text(AppIntl.of(context)!.settingThemeLabel),
      subtitle: Row(
        children: [
          (ThemeMode.system, AppIntl.of(context)!.themeSystem),
          (ThemeMode.light, AppIntl.of(context)!.themeLight),
          (ThemeMode.dark, AppIntl.of(context)!.themeDark),
        ]
            .map(
              (e) => RadioMenuButton(
                value: e.$1,
                groupValue: appTheme,
                onChanged: (v) {
                  ref.read(settingStateProvider.notifier).setAppTheme(e.$1);
                },
                child: Text(e.$2),
              ),
            )
            .toList(),
      ),
    );
  }
}

class SettingItemLanguage extends HookConsumerWidget {
  const SettingItemLanguage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = ref.watch(settingStateProvider).valueOrNull?.locale;

    return ListTile(
      title: Text(AppIntl.of(context)!.settingThemeLabel),
      subtitle: Row(
        children: [
          // 或者第三方元祖包 tuple
          (null, AppIntl.of(context)!.lanSystem),
          (const Locale('en'), AppIntl.of(context)!.lanEn),
          (const Locale('zh'), AppIntl.of(context)!.lanZh),
        ]
            .map(
              (e) => RadioMenuButton(
                value: e.$1,
                groupValue: locale,
                onChanged: (v) {
                  ref.read(settingStateProvider.notifier).setLocale(v);
                },
                child: Text(e.$2),
              ),
            )
            .toList(),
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
}) async {
  controller.text = text ?? '';
  return await showDialog(
    context: ref.context,
    builder: (context) => AlertDialog(
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppIntl.of(context)!.cancel),
        ),
        TextButton(
          onPressed: () {
            // 注意不要直接传回 controller.text，可能会导致空值
            final text = controller.text;
            controller.clear();
            Navigator.of(context).pop(text);
          },
          child: Text(AppIntl.of(context)!.ok),
        ),
      ],
      title: Text(title),
      content: TextField(
        controller: controller,
        decoration: InputDecoration(hintText: hint),
      ),
    ),
  );
}
