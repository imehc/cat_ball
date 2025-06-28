import 'package:flutter/material.dart';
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
    return Scaffold(
      body: DesktopWindow(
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
                  const Divider(),
                  ListTile(
                    leading: const Icon(Icons.settings),
                    title: Text(AppIntl.of(context)!.settingsTitle),
                    onTap: () {
                      showDialog(
                        context: context,
                        builder: (context) {
                          return AlertDialog(
                            title: Text(
                              AppIntl.of(context)!.settingsTitle,
                            ),
                            content: const SizedBox(
                              height: 400,
                              width: 400,
                              child: SettingsWindow(),
                            ),
                          );
                        },
                      );
                    },
                  )
                ],
              ),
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
    return Scaffold(
      appBar: AppBar(
        title: Text(AppIntl.of(context)!.chatScreenTitle),
        actions: [
          IconButton(
            onPressed: () {
              ref
                  .read(sessionStateNotifierProvider.notifier)
                  .setActiveSession(null);
            },
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      body: conditionalSafeArea(
        child: const ChatScreen(),
      ),
      drawer: Drawer(
        child: conditionalSafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DrawerHeader(
                decoration: BoxDecoration(color: Theme.of(context).primaryColor),
                child: Text(
                  AppIntl.of(context)!.chatHistoryTitle,
                  style: const TextStyle(color: Colors.white, fontSize: 22),
                ),
              ),
              const Expanded(child: ChatHistoryWindow()),
              ListTile(
                leading: const Icon(Icons.settings),
                title: Text(AppIntl.of(context)!.settingsTitle),
                onTap: () {
                  Navigator.of(context).pop();
                  GoRouter.of(context).push('/settings');
                },
              )
            ],
          ),
        ),
      ),
    );
  }
}

class NewChatButton extends HookConsumerWidget {
  const NewChatButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ListTile(
      title: SizedBox(
        height: 40,
        child: OutlinedButton.icon(
          onPressed: () {
            ref
                .read(sessionStateNotifierProvider.notifier)
                .setActiveSession(null);
          },
          icon: const Icon(Icons.add),
          label: Text(AppIntl.of(context)!.newChatTitle),
          style: ButtonStyle(
            textStyle: WidgetStateProperty.all(
              Theme.of(context).textTheme.titleMedium,
            ),
            iconSize: WidgetStateProperty.all(Theme.of(context).iconTheme.size),
            iconColor: WidgetStateProperty.all(
                Theme.of(context).textTheme.titleMedium?.color),
            foregroundColor: WidgetStateProperty.all(
                Theme.of(context).textTheme.titleMedium?.color),
            alignment: Alignment.centerLeft,
            shape: WidgetStateProperty.all(
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
      ),
    );
  }
}
