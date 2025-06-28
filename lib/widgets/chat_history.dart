import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../intl.dart';
import '../models/session.dart';
import '../states/session_state.dart';
import '../utils.dart';

class ChatHistoryScreen extends StatelessWidget {
  const ChatHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(AppIntl.of(context)!.chatHistoryTitle),
      ),
      body: conditionalSafeArea(
        child: const ChatHistoryWindow(),
      ),
    );
  }
}

class ChatHistoryWindow extends HookConsumerWidget {
  const ChatHistoryWindow({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionStateNotifierProvider);

    return Center(
      child: state.when(
        data: (state) {
          return ListView(
            children: [
              for (var i in state.sessionList)
                ChatHistoryItem(
                  i: i,
                )
            ],
          );
        },
        error: (err, stack) => Text('$err'),
        loading: () => const CircularProgressIndicator(),
      ),
    );
  }
}

class ChatHistoryItem extends HookConsumerWidget {
  final Session i;
  const ChatHistoryItem({super.key, required this.i});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(sessionStateNotifierProvider).valueOrNull;
    final editMode = useState(false);
    final controller = useTextEditingController();
    controller.text = i.title;

    return ListTile(
      title: editMode.value
          ? Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                  ),
                ),
                IconButton(
                  onPressed: () {
                    final text = controller.text;
                    if (text.trim().isNotEmpty) {
                      ref
                          .read(sessionStateNotifierProvider.notifier)
                          .upsertSession(i.copyWith(title: text.trim()));
                      editMode.value = false;
                    }
                  },
                  icon: const Icon(Icons.save),
                ),
                IconButton(
                  onPressed: () {
                    editMode.value = false;
                  },
                  icon: const Icon(Icons.cancel),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(child: Text(i.title)),
                IconButton(
                  onPressed: () {
                    editMode.value = true;
                  },
                  icon: const Icon(Icons.edit),
                ),
                IconButton(
                  onPressed: () {
                    _deleteConfirm(context, ref, i);
                  },
                  icon: const Icon(Icons.delete, color: Colors.redAccent),
                ),
              ],
            ),
      onTap: () {
        ref.read(sessionStateNotifierProvider.notifier).setActiveSession(i);
        if (!isDesktop()) GoRouter.of(context).pop();
      },
      selected: state?.activeSession?.id == i.id,
    );
  }
}

Future _deleteConfirm(
    BuildContext context, WidgetRef ref, Session session) async {
  return showDialog(
    context: context,
    builder: (context) {
      return AlertDialog(
        title: Text(AppIntl.of(context)!.delete),
        content: Text(AppIntl.of(context)!.deleteConfirm),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: Text(AppIntl.of(context)!.cancel),
          ),
          TextButton(
            onPressed: () {
              ref
                  .read(sessionStateNotifierProvider.notifier)
                  .deleteSession(session);
              Navigator.of(context).pop();
            },
            child: Text(
              AppIntl.of(context)!.delete,
              style: const TextStyle(color: Colors.redAccent),
            ),
          ),
        ],
      );
    },
  );
}
