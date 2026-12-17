part of 'settings_page.dart';

class PortableModeSetting extends StatefulWidget {
  const PortableModeSetting({super.key, required this.storage});

  final PortableStorage storage;

  @override
  State<PortableModeSetting> createState() => _PortableModeSettingState();
}

class _PortableModeSettingState extends State<PortableModeSetting> {
  PortableMode? _mode() {
    try {
      return widget.storage.mode;
    } catch (_) {
      return null;
    }
  }

  Future<void> _change(PortableMode current) async {
    final first = current == PortableMode.system;
    final message = switch (current) {
      PortableMode.system =>
        'Copy settings, accounts, comics, models and cache to UserData, or start fresh. Keep this folder private. Copies can share WebDAV and custom folders. Your original data stays in place.',
      PortableMode.copy =>
        'Cancel the pending copy and keep using system data?',
      PortableMode.enabled =>
        'After restart, VeneraX will use system data. Your portable data will stay in UserData. Changes are not merged.',
      PortableMode.disabled =>
        'After restart, VeneraX will use the existing portable data. Your system data will stay in place. Changes are not merged.',
    };
    final next = await showDialog<PortableMode>(
      context: context,
      builder: (context) => ContentDialog(
        title: 'Portable mode'.tl,
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(message.tl),
              const SizedBox(height: 12),
              Text(widget.storage.root.path),
              if (current != PortableMode.copy) ...[
                const SizedBox(height: 12),
                Text(
                  'Quit VeneraX completely, including the system tray, then reopen it.'
                      .tl,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text('Cancel'.tl),
          ),
          if (first)
            OutlinedButton(
              onPressed: () => Navigator.pop(context, PortableMode.enabled),
              child: Text('Start fresh'.tl),
            ),
          FilledButton(
            onPressed: () => Navigator.pop(context, switch (current) {
              PortableMode.system => PortableMode.copy,
              PortableMode.copy => PortableMode.system,
              PortableMode.enabled => PortableMode.disabled,
              PortableMode.disabled => PortableMode.enabled,
            }),
            child: Text(first ? 'Copy existing data'.tl : 'Confirm'.tl),
          ),
        ],
      ),
    );
    if (!mounted || next == null) return;
    try {
      if (_mode() != current) throw PortableFailure.busy;
      if (next == PortableMode.system) {
        await widget.storage.cancelCopy();
      } else {
        widget.storage.select(next);
      }
    } catch (_) {
      if (!mounted) return;
      context.showMessage(
        message:
            'Could not change portable mode. Check write access, existing files and other running copies.'
                .tl,
      );
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final mode = _mode();
    final on = mode == PortableMode.enabled || mode == PortableMode.copy;
    final label = switch (mode) {
      null =>
        'Cannot access the portable folder. Check UserData and its permissions.',
      PortableMode.copy => 'Restart to confirm copying data to UserData.',
      _ when on != widget.storage.active =>
        'Quit VeneraX completely, including the system tray, then reopen it.',
      _ when on => widget.storage.root.path,
      _ => 'Keep data, models and cache in UserData beside the app.',
    };
    return SwitchListTile(
      title: Text('Portable mode'.tl),
      subtitle: Text(label.tl),
      value: on,
      onChanged: mode == null ? null : (_) => _change(mode),
    );
  }
}
