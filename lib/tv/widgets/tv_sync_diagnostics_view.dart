import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_sync.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/tv/widgets/tv_overlay_drawer.dart';
import 'package:venera/utils/translations.dart';

class TvSyncDiagnosticsView extends StatefulWidget {
  const TvSyncDiagnosticsView({super.key});

  @override
  State<TvSyncDiagnosticsView> createState() => _TvSyncDiagnosticsViewState();
}

class _TvSyncDiagnosticsViewState extends State<TvSyncDiagnosticsView> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final diagnostics = TvSyncDiagnostics.instance;
    return Column(
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            TvFocusButton(
              autofocus: true,
              label: 'Refresh'.tl,
              onPressed: _busy
                  ? null
                  : () => _run(() => diagnostics.capture('inspect')),
            ),
            TvFocusButton(
              label: 'Sync now'.tl,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      await tvSync();
                    }),
            ),
            TvFocusButton(
              label: 'Copy'.tl,
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: diagnostics.report)),
            ),
            TvFocusButton(
              label: 'Restore latest backup'.tl,
              onPressed: _busy
                  ? null
                  : () => _run(() async {
                      final accepted = await showTvConfirmDialog(
                        context: context,
                        title: 'Restore from WebDAV'.tl,
                        message:
                            'Restores favorites, history, sources, and settings. Downloaded comic images are not included in an app data backup.'
                                .tl,
                        confirmLabel: 'Restore data'.tl,
                        cancelLabel: 'Cancel'.tl,
                      );
                      if (accepted && mounted) {
                        await diagnostics.restoreLatest();
                      }
                    }),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Expanded(
          child: ListenableBuilder(
            listenable: diagnostics,
            builder: (context, _) {
              final entries = diagnostics.events.reversed.toList();
              return ListView.separated(
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  return TvFocusButton(
                    key: ValueKey(entry),
                    expand: true,
                    label: entry.name,
                    subtitle:
                        '${entry.time.toIso8601String().substring(11, 19)}  ${entry.details}',
                    onPressed: () => Clipboard.setData(
                      ClipboardData(text: entry.toString()),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
