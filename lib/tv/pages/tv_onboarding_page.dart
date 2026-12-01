import 'package:flutter/material.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/onboarding.dart';
import 'package:venera/pages/disclaimer.dart';
import 'package:venera/pages/tv_agreement.dart';
import 'package:venera/tv/pages/tv_lan_config_page.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/theme/tv_theme.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

/// Streamlined 3-step Android TV onboarding:
/// 1. User Agreement & Disclaimer
/// 2. Language Selection
/// 3. LAN Phone Setup (WebDAV / Libraries / Backup) or Start Reading
///
/// Drops the mobile-only notification permission step.
class TvOnboardingPage extends StatefulWidget {
  const TvOnboardingPage({
    super.key,
    required this.ensureServices,
    required this.onFinished,
    required this.onDeclined,
  });

  final Future<void> Function() ensureServices;
  final VoidCallback onFinished;
  final VoidCallback onDeclined;

  @override
  State<TvOnboardingPage> createState() => _TvOnboardingPageState();
}

class _TvOnboardingPageState extends State<TvOnboardingPage> {
  int _step = 0;
  bool _busy = false;
  bool _syncing = false;
  String? _statusMessage;

  Future<void> _acceptAgreement() async {
    setState(() => _busy = true);
    try {
      await OnboardingStore.instance.accept(agreementReadingLanguage());
      if (!mounted) return;
      setState(() => _step = 1);
      await widget.ensureServices();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _finish() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.ensureServices();
      await OnboardingStore.instance.completeSetup();
      widget.onFinished();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() {
      _syncing = true;
      _statusMessage = 'Syncing...'.tl;
    });
    try {
      await widget.ensureServices();
      final res = await DataSync().syncData();
      if (!mounted) return;
      setState(() {
        _statusMessage = res.error
            ? (res.errorMessage ?? 'Sync failed'.tl)
            : 'Sync completed'.tl;
      });
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  void _back() {
    if (_busy) return;
    if (_step == 0) {
      widget.onDeclined();
    } else {
      setState(() => _step--);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_step == 0) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (popped, _) {
          if (!popped) _back();
        },
        child: TvAgreement(
          accept: _acceptAgreement,
          decline: widget.onDeclined,
        ),
      );
    }

    final colors = Theme.of(context).colorScheme;
    final padding = TvTokens.overscanPadding(context);
    final configured = DataSync().isConfigured;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: padding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      'VeneraX TV',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const Spacer(),
                    Text(
                      '${_step + 1} / 3',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        flex: 4,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                _step == 1
                                    ? Icons.translate_rounded
                                    : Icons.qr_code_2_rounded,
                                size: 48,
                                color: colors.primary,
                              ),
                              const SizedBox(height: 14),
                              Text(
                                (_step == 1 ? 'Language' : 'Restore data').tl,
                                style: Theme.of(
                                  context,
                                ).textTheme.headlineLarge,
                              ),
                              const SizedBox(height: 10),
                              Text(
                                (_step == 1
                                        ? 'Choose the display language for VeneraX TV.'
                                        : 'Scan with your phone on the same Wi-Fi to configure WebDAV sync, comic libraries, or upload a backup — no external internet needed.')
                                    .tl,
                                style: Theme.of(context).textTheme.bodyLarge
                                    ?.copyWith(color: colors.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        flex: 5,
                        child: Container(
                          padding: const EdgeInsets.all(22),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(color: colors.outlineVariant),
                          ),
                          child: ListView(
                            key: ValueKey(_step),
                            shrinkWrap: true,
                            children: [
                              if (_step == 1) ...[
                                for (final lang in [
                                  ('system', 'Follow system'.tl),
                                  ('zh-CN', '简体中文'),
                                  ('zh-TW', '繁體中文'),
                                  ('en-US', 'English'),
                                ]) ...[
                                  TvFocusButton(
                                    autofocus:
                                        appdata.settings['language'] == lang.$1,
                                    expand: true,
                                    label: lang.$2,
                                    selected:
                                        appdata.settings['language'] == lang.$1,
                                    trailing:
                                        appdata.settings['language'] == lang.$1
                                        ? Icon(
                                            Icons.check_rounded,
                                            color: colors.primary,
                                          )
                                        : null,
                                    onPressed: _busy
                                        ? null
                                        : () async {
                                            appdata.settings['language'] =
                                                lang.$1;
                                            await appdata.saveData(false);
                                            if (!mounted) return;
                                            setState(() => _step = 2);
                                            App.forceRebuild();
                                          },
                                  ),
                                  const SizedBox(height: 10),
                                ],
                              ],
                              if (_step == 2) ...[
                                TvFocusButton(
                                  autofocus: true,
                                  expand: true,
                                  variant: TvButtonVariant.primary,
                                  icon: Icons.qr_code_2_rounded,
                                  label: 'LAN Phone Setup'.tl,
                                  subtitle: configured
                                      ? 'WebDAV configured · Open to edit or upload backup'
                                            .tl
                                      : 'Scan local QR to set up WebDAV or restore backup'
                                            .tl,
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          await widget.ensureServices();
                                          if (!context.mounted) return;
                                          await context.to(
                                            () => TvLanConfigPage(
                                              onConfigured: () {
                                                if (mounted) setState(() {});
                                              },
                                            ),
                                          );
                                          if (mounted) setState(() {});
                                        },
                                ),
                                if (configured) ...[
                                  const SizedBox(height: 12),
                                  TvFocusButton(
                                    expand: true,
                                    icon: Icons.sync_rounded,
                                    label: _syncing
                                        ? 'Syncing...'.tl
                                        : 'Sync now'.tl,
                                    subtitle:
                                        'Pull your cloud comics and history right away'
                                            .tl,
                                    onPressed: _syncing ? null : _syncNow,
                                  ),
                                ],
                                const SizedBox(height: 12),
                                TvFocusButton(
                                  expand: true,
                                  icon: Icons.check_circle_outline_rounded,
                                  label:
                                      (configured
                                              ? 'Finish setup'
                                              : 'Skip and start reading')
                                          .tl,
                                  onPressed: _busy ? null : _finish,
                                ),
                                if (_statusMessage != null) ...[
                                  const SizedBox(height: 12),
                                  Text(
                                    _statusMessage!,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(color: colors.primary),
                                  ),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
