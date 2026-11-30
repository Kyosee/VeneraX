part of "components.dart";

void showToast({
  required String message,
  required BuildContext context,
  Widget? icon,
  Widget? trailing,
  String? actionLabel,
  VoidCallback? onAction,
  int? seconds,
}) {
  assert((actionLabel == null) == (onAction == null));
  assert(trailing == null || onAction == null);
  final state = context.findAncestorStateOfType<OverlayWidgetState>();
  if (state == null) return;
  late final OverlayEntry entry;
  var dismissed = false;
  void dismiss() {
    dismissed = true;
    state.remove(entry);
  }

  entry = OverlayEntry(
    builder: (_) => _ToastOverlay(
      message: message,
      icon: icon,
      duration: Duration(
        seconds: seconds ?? (onAction != null || trailing != null ? 9 : 4),
      ),
      onDismiss: dismiss,
      trailing: onAction == null
          ? trailing
          : TextButton(
              onPressed: () {
                if (dismissed || !identical(state._toast, entry)) return;
                dismiss();
                onAction();
              },
              child: Text(actionLabel!),
            ),
    ),
  );
  state.replaceToast(entry);
}

class _ToastOverlay extends StatefulWidget {
  const _ToastOverlay({
    required this.message,
    this.icon,
    this.trailing,
    required this.duration,
    required this.onDismiss,
  });
  final String message;
  final Widget? icon;
  final Widget? trailing;
  final Duration duration;
  final VoidCallback onDismiss;

  @override
  State<_ToastOverlay> createState() => _ToastOverlayState();
}

class _ToastOverlayState extends State<_ToastOverlay> {
  Timer? timer;
  bool hovered = false, focused = false;
  bool accessibleNavigation = false;

  void scheduleDismissal() {
    timer?.cancel();
    if (hovered ||
        focused ||
        (widget.trailing != null && accessibleNavigation)) {
      return;
    }
    timer = Timer(widget.duration, widget.onDismiss);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    accessibleNavigation = MediaQuery.accessibleNavigationOf(context);
    scheduleDismissal();
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = _FeedbackColors(context.isDarkMode);
    return Positioned(
      bottom:
          20 +
          math.max(
            MediaQuery.viewPaddingOf(context).bottom,
            MediaQuery.viewInsetsOf(context).bottom,
          ),
      left: 12,
      right: 12,
      child: IgnorePointer(
        ignoring: widget.trailing == null,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Focus(
            canRequestFocus: false,
            onFocusChange: (value) {
              focused = value;
              scheduleDismissal();
            },
            child: MouseRegion(
              onEnter: (_) {
                hovered = true;
                scheduleDismissal();
              },
              onExit: (_) {
                hovered = false;
                scheduleDismissal();
              },
              child: Material(
                color: colors.toast,
                borderRadius: BorderRadius.circular(11),
                textStyle: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: colors.toastInk),
                child: Container(
                  constraints: const BoxConstraints(
                    maxWidth: 560,
                    minHeight: 42,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 13,
                    vertical: 6,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 9,
                    children: [
                      IconTheme(
                        data: IconThemeData(color: colors.toastInk, size: 18),
                        child:
                            widget.icon ??
                            const Icon(Icons.info_outline_rounded),
                      ),
                      Flexible(
                        child: Semantics(
                          liveRegion: true,
                          child: Text(
                            widget.message,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                      if (widget.trailing != null)
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.min(220.0, context.width * .4),
                          ),
                          child: TextButtonTheme(
                            data: TextButtonThemeData(
                              style: TextButton.styleFrom(
                                foregroundColor: colors.toastAction,
                                minimumSize: const Size(44, 44),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                              ),
                            ),
                            child: widget.trailing!,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class OverlayWidget extends StatefulWidget {
  const OverlayWidget(this.child, {super.key});

  final Widget child;

  @override
  State<OverlayWidget> createState() => OverlayWidgetState();
}

class OverlayWidgetState extends State<OverlayWidget> {
  final overlayKey = GlobalKey<OverlayState>();

  var entries = <OverlayEntry>[];
  OverlayEntry? _toast;

  void replaceToast(OverlayEntry entry) {
    final previous = _toast;
    if (previous != null) remove(previous);
    _toast = entry;
    addOverlay(entry);
  }

  void addOverlay(OverlayEntry entry) {
    if (overlayKey.currentState != null) {
      overlayKey.currentState!.insert(entry);
      entries.add(entry);
    }
  }

  void remove(OverlayEntry entry) {
    if (identical(entry, _toast)) _toast = null;
    if (entries.remove(entry)) {
      entry.remove();
    }
  }

  void removeAll() {
    _toast = null;
    for (var entry in entries) {
      entry.remove();
    }
    entries.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Overlay(
      key: overlayKey,
      initialEntries: [OverlayEntry(builder: (context) => widget.child)],
    );
  }
}

void showDialogMessage(BuildContext context, String title, String message) {
  showInfoDialog(context: context, title: title, content: message);
}

Widget _messageContent(String message, Widget? detail) => detail == null
    ? Text(message)
    : Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (message.isNotEmpty) ...[
            Text(message),
            const SizedBox(height: 14),
          ],
          detail,
        ],
      );

Future<void> showConfirmDialog({
  required BuildContext context,
  required String title,
  required String content,
  required void Function() onConfirm,
  String confirmText = "Confirm",
  Color? btnColor,
  bool destructive = false,
  IconData? icon,
  Widget? detail,
}) {
  final danger = destructive || btnColor == context.colorScheme.error;
  return showDialog<void>(
    context: context,
    builder: (context) => ContentDialog(
      title: title,
      compact: true,
      tone: danger ? DialogTone.danger : DialogTone.confirm,
      icon: icon,
      content: _messageContent(content, detail),
      actions: [
        OutlinedButton(onPressed: context.pop, child: Text('Cancel'.tl)),
        FilledButton(
          onPressed: () {
            if (ModalRoute.of(context)?.isCurrent != true) return;
            context.pop();
            onConfirm();
          },
          style: btnColor != null && !danger
              ? FilledButton.styleFrom(backgroundColor: btnColor)
              : null,
          child: Text(confirmText.tl),
        ),
      ],
    ),
  );
}

class LoadingDialogController extends ChangeNotifier {
  double? _progress;
  String? _message;
  bool _allowCancel = true;
  void Function()? _closeDialog;
  bool closed = false;

  void close() {
    if (closed) {
      return;
    }
    closed = true;
    _closeDialog?.call();
  }

  void setProgress(double? value) {
    final progress = value != null && value.isFinite
        ? value.clamp(0.0, 1.0)
        : null;
    if (closed || _progress == progress) return;
    _progress = progress;
    notifyListeners();
  }

  void setMessage(String message) {
    if (closed || _message == message) return;
    _message = message;
    notifyListeners();
  }

  void setAllowCancel(bool value) {
    if (closed || _allowCancel == value) return;
    _allowCancel = value;
    notifyListeners();
  }
}

LoadingDialogController showLoadingDialog(
  BuildContext context, {
  void Function()? onCancel,
  void Function()? onSecondary,
  bool barrierDismissible = true,
  bool allowCancel = true,
  String? title,
  String? description,
  String? message,
  String cancelButtonText = "Cancel",
  String? secondaryButtonText,
  bool withProgress = false,
  bool showPercentage = true,
}) {
  final controller = LoadingDialogController()
    .._message = message
    .._allowCancel = allowCancel
    .._progress = withProgress ? 0 : null;
  final hasSecondary = secondaryButtonText != null && onSecondary != null;
  final loadingDialogRoute = DialogRoute<void>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: ContentDialog.barrierColor(context.brightness),
    builder: (context) => PopScope(
      canPop: barrierDismissible,
      child: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final colors = _FeedbackColors(context.isDarkMode);
          final progress = controller._progress;
          final label = title == null ? null : controller._message;
          return ContentDialog(
            compact: true,
            tone: DialogTone.progress,
            title: title ?? controller._message ?? 'Loading'.tl,
            dismissible: barrierDismissible,
            content: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (description != null) ...[
                  Text(description),
                  const SizedBox(height: 14),
                ],
                if (label != null || progress != null && showPercentage) ...[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: label == null
                            ? const SizedBox.shrink()
                            : Text(label, style: const TextStyle(fontSize: 12)),
                      ),
                      if (progress != null && showPercentage)
                        Text(
                          '${(progress * 100).round()}%',
                          style: TextStyle(fontSize: 13, color: colors.ink),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                ],
                LinearProgressIndicator(
                  value: progress,
                  minHeight: 6,
                  color: colors.accent,
                  backgroundColor: colors.soft,
                  borderRadius: BorderRadius.circular(5),
                ),
              ],
            ),
            actions: [
              if (controller._allowCancel || hasSecondary)
                OutlinedButton(
                  onPressed: controller._allowCancel
                      ? () {
                          if (controller.closed || !controller._allowCancel) {
                            return;
                          }
                          controller.close();
                          onCancel?.call();
                        }
                      : null,
                  child: Text(cancelButtonText.tl),
                ),
              if (hasSecondary)
                FilledButton(
                  onPressed: () {
                    if (controller.closed) return;
                    controller.close();
                    onSecondary();
                  },
                  child: Text(secondaryButtonText.tl),
                ),
            ],
          );
        },
      ),
    ),
  );

  var navigator = Navigator.of(context, rootNavigator: true);

  navigator.push(loadingDialogRoute).then((_) {
    controller.closed = true;
    controller._closeDialog = null;
  });
  controller._closeDialog = () {
    if (loadingDialogRoute.isActive) navigator.removeRoute(loadingDialogRoute);
  };
  loadingDialogRoute.completed.then((_) => controller.dispose());

  return controller;
}

Future<void> showInputDialog({
  required BuildContext context,
  required String title,
  String? hintText,
  required FutureOr<Object?> Function(String) onConfirm,
  String? initialValue,
  String confirmText = "Confirm",
  String cancelText = "Cancel",
  RegExp? inputValidator,
  String? image,
  Uint8List? imageData,
}) {
  var controller = TextEditingController(text: initialValue);
  bool isLoading = false;
  String? error;

  return showDialog(
    context: context,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          return ContentDialog(
            title: title,
            compact: true,
            icon: Icons.edit_outlined,
            content: Column(
              children: [
                if (image != null)
                  SizedBox(
                    height: 108,
                    child: Image.network(image, fit: BoxFit.none),
                  ).paddingBottom(8),
                if (image == null && imageData != null)
                  SizedBox(
                    height: 108,
                    child: Image.memory(imageData, fit: BoxFit.none),
                  ).paddingBottom(8),
                TextField(
                  controller: controller,
                  decoration: InputDecoration(
                    hintText: hintText,
                    border: const OutlineInputBorder(),
                    errorText: error,
                  ),
                ),
              ],
            ),
            actions: [
              OutlinedButton(
                onPressed: isLoading ? null : context.pop,
                child: Text(cancelText.tl),
              ),
              Button.filled(
                isLoading: isLoading,
                onPressed: () async {
                  if (inputValidator != null &&
                      !inputValidator.hasMatch(controller.text)) {
                    setState(() => error = "Invalid input".tl);
                    return;
                  }
                  var futureOr = onConfirm(controller.text);
                  Object? result;
                  if (futureOr is Future) {
                    setState(() => isLoading = true);
                    result = await futureOr;
                    if (!context.mounted) return;
                    setState(() => isLoading = false);
                  } else {
                    result = futureOr;
                  }
                  if (result == null) {
                    ContentDialog.close(context);
                  } else {
                    setState(() => error = result.toString());
                  }
                },
                child: Text(confirmText.tl),
              ),
            ],
          );
        },
      );
    },
  );
}

Future<void> showInfoDialog({
  required BuildContext context,
  required String title,
  required String content,
  String confirmText = "OK",
  DialogTone tone = DialogTone.info,
  IconData? icon,
  Widget? detail,
}) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      return ContentDialog(
        title: title,
        compact: true,
        tone: tone,
        icon: icon,
        content: _messageContent(content, detail),
        actions: [
          FilledButton(onPressed: context.pop, child: Text(confirmText.tl)),
        ],
      );
    },
  );
}

Future<int?> showSelectDialog({
  required String title,
  required List<String> options,
  int? initialIndex,
}) async {
  int? current = initialIndex;

  return showDialog<int>(
    context: App.rootContext,
    builder: (context) {
      return StatefulBuilder(
        builder: (context, setState) {
          return ContentDialog(
            title: title,
            compact: true,
            content: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Select(
                    current: current == null ? "" : options[current!],
                    values: options,
                    minWidth: 156,
                    onTap: (i) {
                      setState(() {
                        current = i;
                      });
                    },
                  ),
                ],
              ),
            ),
            actions: [
              OutlinedButton(onPressed: context.pop, child: Text('Cancel'.tl)),
              FilledButton(
                onPressed: current == null ? null : () => context.pop(current),
                child: Text('Confirm'.tl),
              ),
            ],
          );
        },
      );
    },
  );
}
