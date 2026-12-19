import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/session_guard.dart';
import 'package:venera/pages/diagnostics_page.dart';
import 'package:venera/utils/translations.dart';

class CrashHistoryPage extends StatefulWidget {
  const CrashHistoryPage({super.key});

  @override
  State<CrashHistoryPage> createState() => _CrashHistoryPageState();
}

class _CrashHistoryPageState extends State<CrashHistoryPage> {
  List<SessionReport>? _reports;
  bool _deleting = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await SessionGuard.archivePreviousRun();
    if (mounted) setState(() => _reports = SessionGuard.reports());
  }

  void _confirmDelete([SessionReport? report]) {
    showConfirmDialog(
      context: context,
      title: report == null
          ? 'Clear crash history'.tl
          : 'Delete this report'.tl,
      content: report == null
          ? 'Delete all saved crash reports and their attachments from this device?'
                .tl
          : 'Delete this report and its attachments from this device?'.tl,
      destructive: true,
      confirmText: report == null ? 'Clear' : 'Delete',
      onConfirm: () => _delete(report),
    );
  }

  Future<void> _delete(SessionReport? report) async {
    if (_deleting || !mounted) return;
    setState(() => _deleting = true);
    try {
      if (report == null) {
        await SessionGuard.clearReports();
      } else {
        await SessionGuard.deleteReport(report.record.id);
      }
    } catch (_) {
      if (mounted) {
        context.showMessage(message: 'Could not delete the report'.tl);
      }
    } finally {
      if (mounted) {
        setState(() {
          _reports = SessionGuard.reports();
          _deleting = false;
        });
      }
    }
  }

  Widget _entry(SessionReport report) {
    final sample = report.record.samples.lastOrNull?.values;
    final date = DateTime.fromMillisecondsSinceEpoch(
      report.displayTime,
    ).toString().split('.').first;
    final time = report.endedAt == null
        ? 'Last recorded @time'.tlParams({'time': date})
        : 'Exited @time'.tlParams({'time': date});
    final summary = [
      'v${report.record.version}',
      if (sample?['page'] case final int page)
        'Page @page'.tlParams({'page': page}),
      if (sample?['rssMiB'] case final int rss) 'RSS $rss MiB',
    ];
    return ListTile(
      enabled: !_deleting,
      contentPadding: const EdgeInsetsDirectional.only(start: 16, end: 4),
      title: Text(report.finding.label.tl),
      subtitle: Text('$time\n${summary.join(' · ')}'),
      isThreeLine: true,
      trailing: IconButton(
        tooltip: 'Delete this report'.tl,
        icon: const Icon(Icons.delete_outline),
        onPressed: _deleting ? null : () => _confirmDelete(report),
      ),
      onTap: () =>
          context.to(() => DiagnosticsPage(reportId: '${report.record.id}')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reports = _reports;
    final recorder = SessionGuard.snapshots;
    final colors = context.colorScheme;
    return Scaffold(
      appBar: Appbar(
        title: Text('Crashes & unexpected exits'.tl),
        actions: [
          if (reports != null)
            IconButton(
              tooltip: 'Clear crash history'.tl,
              onPressed: _deleting ? null : () => _confirmDelete(),
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: [
                if (recorder != null)
                  Material(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(16),
                    clipBehavior: Clip.antiAlias,
                    child: ValueListenableBuilder<bool>(
                      valueListenable: recorder.detailed,
                      builder: (context, detailed, _) => SwitchListTile(
                        title: Text('Detailed diagnostics'.tl),
                        subtitle: Text(
                          'Sample every second instead of every 5 seconds while in use. Turns off after 10 minutes.'
                              .tl,
                        ),
                        value: detailed,
                        onChanged: recorder.setDetailed,
                      ),
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
                  child: Text(
                    'The last 5 reports stay on this device. Nothing is uploaded automatically or synced with WebDAV.'
                        .tl,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                if (reports == null)
                  const Center(child: CircularProgressIndicator())
                else if (reports.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Column(
                      children: [
                        Icon(
                          Icons.history_outlined,
                          size: 36,
                          color: colors.outline,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'No crashes or unexpected exits recorded'.tl,
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  )
                else
                  for (final report in reports) _entry(report),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
