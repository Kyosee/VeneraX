import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/diagnostics.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/session_guard.dart';
import 'package:venera/pages/settings/settings_page.dart'
    show kUpdateRepoName, kUpdateRepoOwner;
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

/// Tells the user, once, that the previous run ended abnormally and where its
/// report is. A toast rather than a dialog: the verdict is an inference, and a
/// wrong one must cost no more than a glance.
void showAbnormalExitNotice() {
  Future.delayed(const Duration(seconds: 2), () async {
    await SessionGuard.archivePreviousRun();
    final context = App.rootNavigatorKey.currentContext;
    if (context == null) return;
    final id = SessionGuard.takePendingReport();
    if (id == null ||
        !SessionGuard.reports().any((r) => '${r.record.id}' == id)) {
      return;
    }
    showToast(
      context: context,
      message: 'The last run did not end normally'.tl,
      seconds: 10,
      actionLabel: 'View'.tl,
      onAction: () => App.rootContext.to(() => DiagnosticsPage(reportId: id)),
    );
  });
}

/// Says why this run is quieter than usual, so that a sync that does not
/// happen is not taken for a new fault.
void showSafeModeNotice() {
  Future.delayed(const Duration(seconds: 2), () {
    final context = App.rootNavigatorKey.currentContext;
    if (context == null) return;
    showToast(
      context: context,
      message:
          'Safe mode: automatic sync, update checks and unfinished tasks '
                  'are off for this run'
              .tl,
      seconds: 8,
    );
  });
}

/// The redacted report for an abnormal exit or for the current run, shown in
/// full before the user copies, saves or posts it.
///
/// Also opened from the recovery page, before the app's stores exist: it must
/// not read settings or data.
class DiagnosticsPage extends StatefulWidget {
  const DiagnosticsPage({super.key, this.reportId});

  /// The abnormal exit to open on. Defaults to the newest one, or to the
  /// current run when none is on record.
  final String? reportId;

  @override
  State<DiagnosticsPage> createState() => _DiagnosticsPageState();
}

class _DiagnosticsPageState extends State<DiagnosticsPage> {
  List<SessionReport> _reports = const [];
  final _requestedRun = GlobalKey();

  /// Null for the current run.
  SessionReport? _selected;

  String? _text;
  bool _failed = false;

  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _open();
  }

  Future<void> _open() async {
    await SessionGuard.archivePreviousRun();
    if (!mounted) return;
    _reports = SessionGuard.reports();
    _selected =
        _reports
            .where((report) => '${report.record.id}' == widget.reportId)
            .firstOrNull ??
        (widget.reportId == null ? _reports.firstOrNull : null);
    if (widget.reportId != null && _selected == null) {
      setState(() => _failed = true);
      return;
    }
    await _load();
    if (mounted && widget.reportId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _requestedRun.currentContext;
        if (target != null) Scrollable.ensureVisible(target, alignment: 0.5);
      });
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final selected = _selected;
    String text;
    try {
      Log.flush();
      if (selected == null) {
        text = await DiagnosticsReport.forCurrentRun();
      } else {
        // Newest first: the one before is the next exit after this one.
        final index = _reports.indexOf(selected);
        text = await DiagnosticsReport.forArchived(
          selected,
          until: index > 0 ? _reports[index - 1].record.lastRecordedAt : null,
        );
      }
    } catch (e, s) {
      Log.error('Diagnostics', e, s);
      if (mounted && generation == _generation) setState(() => _failed = true);
      return;
    }
    if (!mounted || generation != _generation) return;
    setState(() => _text = text);
  }

  void _select(SessionReport? report) {
    if (report == _selected && !_failed) return;
    setState(() {
      _selected = report;
      _text = null;
      _failed = false;
    });
    _load();
  }

  String get _fileName {
    final now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    return 'diagnostics-${now.year}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}.txt';
  }

  Future<void> _copy(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (mounted) context.showMessage(message: 'Copied'.tl);
    } catch (_) {
      if (mounted) context.showMessage(message: 'Could not copy the report'.tl);
    }
  }

  Future<void> _export(String text, {Rect? shareOrigin}) async {
    Directory? temporary;
    try {
      temporary = await SessionGuard.createExportDirectory(
        _selected?.record.id,
      );
      final name = _fileName;
      final file = temporary.joinFile(name);
      await file.writeAsString(text);
      if (!mounted) return;
      if (shareOrigin != null) {
        await Share.sharePath(file, mime: 'text/plain', origin: shareOrigin);
        // On Windows the file is read only after the share target is chosen.
        temporary = null;
        return;
      }
      final saved = await saveFile(file: file, filename: name);
      if (saved && mounted) context.showMessage(message: 'Saved'.tl);
    } catch (_) {
      if (mounted) {
        context.showMessage(
          message: shareOrigin == null
              ? 'Could not save the report'.tl
              : 'Sharing is unavailable. Save the report instead.'.tl,
        );
      }
    } finally {
      await temporary?.deleteIgnoreError(recursive: true);
    }
  }

  void _share(BuildContext button, String text) {
    final box = button.findRenderObject() as RenderBox;
    _export(text, shareOrigin: box.localToGlobal(Offset.zero) & box.size);
  }

  /// Opens the bug form with what can be filled in for the user. The report
  /// itself is too long for an address, so it travels on the clipboard.
  Future<void> _report(String text) async {
    final version = _selected?.record.version ?? App.version;
    try {
      await Clipboard.setData(ClipboardData(text: text));
    } catch (_) {
      if (mounted) context.showMessage(message: 'Could not copy the report'.tl);
      return;
    }
    if (!mounted) return;
    context.showMessage(
      message: 'Report copied. Paste it into the logs field.'.tl,
    );
    final platform = App.isOhos
        ? 'HarmonyOS'
        : App.isAndroid
        ? 'Android'
        : App.isIOS
        ? 'iOS'
        : App.isWindows
        ? 'Windows'
        : App.isMacOS
        ? 'macOS'
        : 'linux';
    final uri = Uri.https(
      'github.com',
      '/$kUpdateRepoOwner/$kUpdateRepoName/issues/new',
      {
        'template': 'bug.yaml',
        'bugType': 'Crash',
        'version': version,
        'platform': platform,
      },
    );
    try {
      if (await launchUrlString(uri.toString())) return;
    } catch (_) {
      // Keep the report on the clipboard for manual submission.
    }
    if (mounted) {
      context.showMessage(message: 'Could not open the issue form'.tl);
    }
  }

  static String _time(int milliseconds) {
    final time = DateTime.fromMillisecondsSinceEpoch(milliseconds);
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(time.month)}-${two(time.day)} '
        '${two(time.hour)}:${two(time.minute)}';
  }

  Widget _buildRuns() {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.only(start: 16),
              child: Row(
                children: [
                  for (final report in _reports)
                    Padding(
                      key: widget.reportId == '${report.record.id}'
                          ? _requestedRun
                          : null,
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ChoiceChip(
                        showCheckmark: false,
                        avatar: const Icon(
                          Icons.warning_amber_rounded,
                          size: 18,
                        ),
                        label: Text(_time(report.displayTime)),
                        selected: report == _selected,
                        onSelected: (_) => _select(report),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, end: 16),
            child: ChoiceChip(
              label: Text('This run'.tl),
              selected: _selected == null && !_failed,
              onSelected: (_) => _select(null),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final text = _text;
    return Scaffold(
      appBar: Appbar(title: Text('Diagnostic report'.tl)),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_reports.isNotEmpty) _buildRuns(),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              decoration: BoxDecoration(
                color: context.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(8),
              ),
              child: _failed
                  ? Center(child: Text('Failed to build the report'.tl))
                  : text == null
                  ? const Center(child: CircularProgressIndicator())
                  : SingleChildScrollView(
                      key: ValueKey(_selected?.record.id),
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (_selected case final report?) ...[
                            Text(
                              report.finding.label.tl,
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            const SizedBox(height: 6),
                          ],
                          Text(
                            'Bug reports are public. Addresses, accounts and local paths '
                                    'are hidden automatically, but a title inside an error '
                                    'message cannot be recognized. Read the text below before '
                                    'you post it.'
                                .tl,
                            style: TextStyle(
                              fontSize: 13,
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Divider(height: 24),
                          SelectableText(
                            text,
                            style: const TextStyle(fontSize: 12, height: 1.4),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton(
                    onPressed: text == null ? null : () => _copy(text),
                    child: Text('Copy'.tl),
                  ),
                  OutlinedButton(
                    onPressed: text == null ? null : () => _export(text),
                    child: Text('Save'.tl),
                  ),
                  if (!App.isLinux)
                    Builder(
                      builder: (button) => OutlinedButton(
                        onPressed: text == null
                            ? null
                            : () => _share(button, text),
                        child: Text('Share'.tl),
                      ),
                    ),
                  FilledButton(
                    onPressed: text == null ? null : () => _report(text),
                    child: Text('Report a problem'.tl),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
