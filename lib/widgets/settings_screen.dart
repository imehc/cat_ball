import 'package:cat_ball/injection.dart';
import 'package:cat_ball/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../intl.dart';
import '../states/settings_state.dart';
import '../theme.dart';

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
    final state = useState(0);
    final failText = AppIntl.of(context)!.fail;
    final succcessText = AppIntl.of(context)!.success;

    return ListView(
      children: [
        const SettingItemApiKey(),
        const Divider(),
        const SettingItemHttpProxy(),
        const Divider(),
        const SettingItemOpenAiBase(),
        const Divider(),
        const SettingItemAppTheme(),
        const Divider(),
        const SettingItemLanguage(),
        Container(
          alignment: Alignment.center,
          margin: const EdgeInsets.only(top: 60),
          child: IconButton(
            onPressed: () async {
              if (state.value < 9) {
                state.value++;
                return;
              }
              state.value = 0;
              final result = await showAlertDialog(context);
              if (result != null && result.trim().isNotEmpty) {
                if (result == "catball") {
                  ref.read(settingStateProvider.notifier).setApiKey(
                      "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");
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
            icon: const Icon(Icons.card_giftcard_sharp),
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
      // toastLength: Toast.LENGTH_SHORT,
      // gravity: ToastGravity.CENTER,
      // timeInSecForIosWeb: 1,
    );
  }
}

Future<String?> showAlertDialog(BuildContext context) {
  final controller = TextEditingController();
  //设置按钮
  Widget cancelButton = TextButton(
    child: Text(AppIntl.of(context)!.cancel),
    onPressed: () {
      Navigator.of(context).pop();
      controller.clear();
    },
  );
  Widget continueButton = TextButton(
    child: Text(AppIntl.of(context)!.ok),
    onPressed: () {
      Navigator.of(context).pop(controller.text);
      controller.clear();
    },
  );
  //设置对话框
  AlertDialog alert = AlertDialog(
    title: Text(AppIntl.of(context)!.inputIdentifierLabel),
    content: TextField(
      controller: controller,
      decoration: InputDecoration(
        hintText: AppIntl.of(context)!.inputIdentifierLabel,
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(24),
          borderSide: BorderSide(
            color: isDarkMode(context)
                ? Theme.of(context).primaryColorDark
                : Theme.of(context).primaryColor,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      ),
    ),
    actions: [cancelButton, continueButton],
  );

  //显示对话框
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) {
      return alert;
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

    return ListTile(
      title: Text(title),
      subtitle: Text(
        text.isEmpty
            ? ""
            // TODO: 更好处理方式
            : text.replaceRange(0, text.length, "*********************"),
      ), // sk-xxx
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
  bool showPassword = false,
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
        obscureText: showPassword,
        controller: controller,
        decoration: InputDecoration(hintText: hint),
      ),
    ),
  );
}
