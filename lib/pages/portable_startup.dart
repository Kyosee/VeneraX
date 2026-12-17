import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/portable_storage.dart';
import 'package:venera/pages/auth_page.dart';
import 'package:venera/utils/translations.dart';
import 'package:window_manager/window_manager.dart';

/// Resolve storage before session recovery, logging, databases or sync can run.
Future<void> prepareWindowsStorage({bool interactive = true}) async {
  final storage = PortableStorage(File(Platform.resolvedExecutable).parent);
  var systemOnly = false;
  while (true) {
    try {
      final mode = systemOnly ? PortableMode.system : storage.mode;
      if (mode == PortableMode.enabled) {
        storage.usePortable();
      } else {
        final system = (
          data: (await getApplicationSupportDirectory()).path,
          cache: (await getApplicationCacheDirectory()).path,
        );
        if (mode == PortableMode.copy) {
          if (!interactive) throw PortableFailure.busy;
          final copy = await _showStartup(storage: storage, source: system);
          if (copy) continue;
          systemOnly = true;
        }
        storage.useSystem(
          system,
          recovering: systemOnly || mode == PortableMode.disabled,
        );
        if (mode == PortableMode.copy) {
          // A read-only drive may keep the pending request for a later launch.
          try {
            await storage.cancelCopy();
          } on FileSystemException {
            // System storage is already locked and usable.
          } on PortableFailure {
            // Never alter a conflicting or unrecognized portable profile.
          }
        }
        App.dataPath = system.data;
        App.cachePath = system.cache;
      }
      if (storage.active) {
        App.dataPath = storage.paths.data;
        App.cachePath = storage.paths.cache;
      }
      App.portableStorage = storage;
      return;
    } catch (error) {
      if (!interactive) rethrow;
      final retry = await _showStartup(
        storage: storage,
        error: error,
        allowSystem: !systemOnly && error != PortableFailure.busy,
      );
      if (!retry) systemOnly = true;
    }
  }
}

Future<bool> _showStartup({
  required PortableStorage storage,
  StoragePaths? source,
  Object? error,
  bool allowSystem = true,
}) async {
  await AppTranslation.init();
  final choice = Completer<bool>();
  runApp(
    MaterialApp(
      key: UniqueKey(),
      debugShowCheckedModeBanner: false,
      theme: ThemeData.light(),
      darkTheme: ThemeData.dark(),
      home: PortableStartupPage(
        storage: storage,
        source: source,
        error: error,
        allowSystem: allowSystem,
        onChoice: (value) {
          if (!choice.isCompleted) choice.complete(value);
        },
      ),
    ),
  );
  await windowManager.ensureInitialized();
  await windowManager.show();
  return choice.future;
}

class PortableStartupPage extends StatefulWidget {
  const PortableStartupPage({
    super.key,
    required this.storage,
    required this.onChoice,
    this.source,
    this.error,
    this.allowSystem = true,
  });

  final PortableStorage storage;
  final StoragePaths? source;
  final Object? error;
  final bool allowSystem;
  final ValueChanged<bool> onChoice;

  @override
  State<PortableStartupPage> createState() => _PortableStartupPageState();
}

class _PortableStartupPageState extends State<PortableStartupPage> {
  late Object? error = widget.error;
  CopyProgress? progress;
  bool finished = false;

  Future<void> _unlock(Map<String, dynamic> settings) async {
    final oldType = appdata.settings['appLockType'];
    final oldCredential = appdata.settings['appLockCredential'];
    try {
      appdata.settings['appLockType'] = settings['appLockType'] ?? 'biometric';
      appdata.settings['appLockCredential'] = settings['appLockCredential'];
      final unlocked = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (context) => Scaffold(
            body: AuthPage(
              onSuccessfulAuth: () {
                if (ModalRoute.of(context)?.isCurrent == true) {
                  Navigator.pop(context, true);
                }
              },
            ),
            bottomNavigationBar: SafeArea(
              child: TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text('Cancel'.tl),
              ),
            ),
          ),
        ),
      );
      if (unlocked != true) throw PortableFailure.cancelled;
    } finally {
      appdata.settings['appLockType'] = oldType;
      appdata.settings['appLockCredential'] = oldCredential;
    }
  }

  void _finish(bool proceed) {
    if (finished) return;
    setState(() => finished = true);
    widget.onChoice(proceed);
  }

  Future<void> _start() async {
    if (progress != null || finished) return;
    final source = widget.source;
    if (source == null) return _finish(true);
    setState(() {
      error = null;
      progress = (done: 0, total: 0, verifying: false);
    });
    try {
      await widget.storage.copyFrom(source, (status) {
        if (mounted) setState(() => progress = status);
      }, unlock: _unlock);
      if (mounted) _finish(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        progress = null;
        error = e == PortableFailure.cancelled ? null : e;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = progress;
    final fraction = current == null || current.total == 0
        ? null
        : (current.done / current.total).clamp(0.0, 1.0);
    final message = switch (error) {
      null =>
        'Copy data from this computer to the app folder? This includes sign-ins and API keys. Only continue if you trust this location. The original data will be kept.',
      PortableFailure.busy =>
        'Data is in use. Quit other copies of VeneraX, including the system tray, and retry.',
      PortableFailure.unsafeDirectory =>
        'The portable folder is incomplete, linked or overlaps another data folder. Check UserData before retrying.',
      PortableFailure.invalidSettings =>
        'Settings are missing or unreadable. Check appdata.json and implicitData.json before retrying. Your files have been kept.',
      _ when widget.source != null =>
        'Copy or verification failed. Your original data is intact. Check free space, folder permissions and the original files, then retry.',
      _ =>
        'Cannot open the data folder. Check write access and available space. Using system data opens a separate profile for this session.',
    };
    return PopScope(
      canPop: false,
      child: Scaffold(
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Portable mode'.tl,
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 16),
                  if (current != null || finished) ...[
                    Text(
                      (finished
                              ? 'Opening VeneraX…'
                              : current!.verifying
                              ? 'Verifying copied data…'
                              : 'Copying data…')
                          .tl,
                    ),
                    const SizedBox(height: 12),
                    LinearProgressIndicator(value: finished ? null : fraction),
                    if (!finished && fraction != null)
                      Text(
                        '${(fraction * 100).floor()}%',
                        textAlign: TextAlign.end,
                      ),
                    if (!finished)
                      Text(
                        'Keep this window open. If interrupted, restart to retry. Your original data will be kept.'
                            .tl,
                      ),
                  ] else ...[
                    Text(message.tl),
                    if (widget.source != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        '${widget.source!.data}\n→ ${widget.storage.root.path}',
                      ),
                    ],
                    const SizedBox(height: 20),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        TextButton(
                          onPressed: () => exit(0),
                          child: Text('Exit'.tl),
                        ),
                        if (widget.allowSystem)
                          OutlinedButton(
                            onPressed: () => _finish(false),
                            child: Text('Use system data'.tl),
                          ),
                        FilledButton(
                          onPressed: _start,
                          child: Text(
                            (error == null ? 'Copy existing data' : 'Retry').tl,
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
