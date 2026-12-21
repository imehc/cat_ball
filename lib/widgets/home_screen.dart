import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../intl.dart';
import '../states/session_state.dart';
import '../utils.dart';
import 'chat_history.dart';
import 'chat_screen.dart';
import 'desktop.dart';
import 'settings_screen.dart';

class DesktopHomeScreen extends StatelessWidget {
  const DesktopHomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return CupertinoPageScaffold(
      child: DesktopWindow(
        child: Row(
          children: [
            SizedBox(
              width: 240,
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  const NewChatButton(),
                  const SizedBox(height: 8),
                  const Expanded(child: ChatHistoryWindow()),
                  Container(
                    height: 0.5,
                    color: CupertinoColors.separator.resolveFrom(context),
                  ),
                  CupertinoListTile(
                    leading: const Icon(CupertinoIcons.settings),
                    title: Text(AppIntl.of(context)!.settingsTitle),
                    onTap: () {
                      showCupertinoDialog<void>(
                        context: context,
                        builder: (dialogContext) {
                          return CupertinoAlertDialog(
                            title: Text(
                              AppIntl.of(context)!.settingsTitle,
                            ),
                            content: const SizedBox(
                              height: 400,
                              width: 400,
                              child: SettingsWindow(),
                            ),
                            actions: [
                              CupertinoDialogAction(
                                onPressed: () =>
                                    Navigator.of(dialogContext).pop(),
                                child: Text(AppIntl.of(context)!.ok),
                              ),
                            ],
                          );
                        },
                      );
                    },
                  )
                ],
              ),
            ),
            Container(
              width: 0.5,
              color: CupertinoColors.separator.resolveFrom(context),
            ),
            const Expanded(child: ChatScreen()),
          ],
        ),
      ),
    );
  }
}

class HomeScreen extends HookConsumerWidget {
  const HomeScreen({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        leading: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: Size.zero,
          onPressed: () {
            GoRouter.of(context).push('/history');
          },
          child: const Icon(CupertinoIcons.sidebar_left),
        ),
        middle: Text(AppIntl.of(context)!.chatScreenTitle),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              minimumSize: Size.zero,
              onPressed: () {
                ref
                    .read(sessionStateNotifierProvider.notifier)
                    .setActiveSession(null);
              },
              child: const Icon(CupertinoIcons.add),
            ),
            CupertinoButton(
              padding: const EdgeInsets.only(left: 6),
              minimumSize: Size.zero,
              onPressed: () {
                GoRouter.of(context).push('/settings');
              },
              child: const Icon(CupertinoIcons.settings),
            ),
          ],
        ),
      ),
      child: conditionalSafeArea(
        child: const ChatScreen(),
      ),
    );
  }
}

class NewChatButton extends HookConsumerWidget {
  const NewChatButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        width: double.infinity,
        height: 40,
        child: CupertinoButton.tinted(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          borderRadius: BorderRadius.circular(8),
          onPressed: () {
            ref
                .read(sessionStateNotifierProvider.notifier)
                .setActiveSession(null);
          },
          child: Row(
            children: [
              const Icon(CupertinoIcons.add, size: 18),
              const SizedBox(width: 8),
              Text(AppIntl.of(context)!.newChatTitle),
            ],
          ),
        ),
      ),
    );
  }
}
