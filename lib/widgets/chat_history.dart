import 'package:cupertino_ui/cupertino_ui.dart';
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
    return CupertinoPageScaffold(
      navigationBar: CupertinoNavigationBar(
        middle: Text(AppIntl.of(context)!.chatHistoryTitle),
        trailing: CupertinoButton(
          padding: EdgeInsets.zero,
          minimumSize: Size.zero,
          onPressed: () {
            GoRouter.of(context).push('/settings');
          },
          child: const Icon(CupertinoIcons.settings),
        ),
      ),
      child: conditionalSafeArea(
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
        loading: () => const CupertinoActivityIndicator(),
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
    final isSelected = state?.activeSession?.id == i.id;

    return CupertinoListTile(
      backgroundColor: isSelected
          ? CupertinoTheme.of(context).primaryColor.withValues(alpha: 0.15)
          : CupertinoColors.transparent,
      title: editMode.value
          ? Row(
              children: [
                Expanded(
                  child: CupertinoTextField(
                    controller: controller,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  onPressed: () {
                    final text = controller.text;
                    if (text.trim().isNotEmpty) {
                      ref
                          .read(sessionStateNotifierProvider.notifier)
                          .upsertSession(i.copyWith(title: text.trim()));
                      editMode.value = false;
                    }
                  },
                  child: const Icon(CupertinoIcons.checkmark_alt, size: 20),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  onPressed: () {
                    editMode.value = false;
                  },
                  child: const Icon(CupertinoIcons.xmark, size: 20),
                ),
              ],
            )
          : Row(
              children: [
                Expanded(
                  child: Text(
                    i.title,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  onPressed: () {
                    editMode.value = true;
                  },
                  child: const Icon(CupertinoIcons.pencil, size: 18),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  minimumSize: Size.zero,
                  onPressed: () {
                    _deleteConfirm(context, ref, i);
                  },
                  child: const Icon(
                    CupertinoIcons.delete,
                    size: 18,
                    color: CupertinoColors.destructiveRed,
                  ),
                ),
              ],
            ),
      onTap: () {
        ref.read(sessionStateNotifierProvider.notifier).setActiveSession(i);
        if (!isDesktop()) GoRouter.of(context).pop();
      },
    );
  }
}

Future _deleteConfirm(
    BuildContext context, WidgetRef ref, Session session) async {
  return showCupertinoDialog(
    context: context,
    builder: (context) {
      return CupertinoAlertDialog(
        title: Text(AppIntl.of(context)!.delete),
        content: Text(AppIntl.of(context)!.deleteConfirm),
        actions: [
          CupertinoDialogAction(
            onPressed: () {
              Navigator.of(context).pop();
            },
            child: Text(AppIntl.of(context)!.cancel),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              ref
                  .read(sessionStateNotifierProvider.notifier)
                  .deleteSession(session);
              Navigator.of(context).pop();
            },
            child: Text(AppIntl.of(context)!.delete),
          ),
        ],
      );
    },
  );
}
