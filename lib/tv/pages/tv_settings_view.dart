import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/auto_page_turning.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/network/webdav_library.dart';
import 'package:venera/pages/disclaimer.dart';
import 'package:venera/pages/reader/reader.dart' show ReaderMode;
import 'package:venera/tv/lan_server/tv_lan_protocol.dart';
import 'package:venera/tv/pages/tv_lan_config_page.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_sync.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/tv/widgets/tv_overlay_drawer.dart';
import 'package:venera/tv/widgets/tv_sync_diagnostics_view.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';

enum _SettingsGroup {
  lanAndSync('LAN & WebDAV', Icons.cloud_sync_outlined),
  reading('Reading settings', Icons.menu_book_outlined),
  appearance('Appearance & Language', Icons.palette_outlined),
  storage('Cache & Storage', Icons.storage_outlined),
  sources('Sources & About', Icons.extension_outlined);

  const _SettingsGroup(this.label, this.icon);
  final String label;
  final IconData icon;
}

/// 100% TV-native two-column settings page. Replaces mobile DataSyncSettings
/// and removes remote-unfriendly TextFields/Sliders in favor of LAN QR setup
/// and large D-pad selectable presets.
class TvSettingsView extends StatefulWidget {
  const TvSettingsView({
    super.key,
    required this.contentFocusNode,
    required this.onMoveLeftEdge,
    required this.onSettingsChanged,
  });

  final FocusNode contentFocusNode;
  final VoidCallback onMoveLeftEdge;
  final VoidCallback onSettingsChanged;

  @override
  State<TvSettingsView> createState() => _TvSettingsViewState();
}

class _TvSettingsViewState extends State<TvSettingsView> {
  _SettingsGroup _group = _SettingsGroup.lanAndSync;
  bool _testingSync = false;
  bool _syncing = false;
  bool _clearingCache = false;

  void _refresh() {
    if (mounted) setState(() {});
    widget.onSettingsChanged();
  }

  Future<void> _saveSetting(
    String key,
    Object value, {
    bool rebuild = false,
  }) async {
    appdata.settings[key] = value;
    await appdata.saveData(false);
    if (rebuild) App.forceRebuild();
    _refresh();
  }

  Future<void> _testSyncConnection() async {
    final raw = appdata.settings['webdav'];
    if (raw is! List || raw.length < 3 || '${raw[0]}'.isEmpty) {
      context.showMessage(message: 'WebDAV is not configured yet'.tl);
      return;
    }
    setState(() => _testingSync = true);
    try {
      final res = await DataSync().testConnection(
        url: '${raw[0]}',
        user: '${raw[1] ?? ''}',
        pass: '${raw[2] ?? ''}',
      );
      if (!mounted) return;
      context.showMessage(
        message: res.error
            ? '${"Connection failed".tl}: ${res.errorMessage ?? ""}'
            : 'Connection successful'.tl,
      );
    } finally {
      if (mounted) setState(() => _testingSync = false);
    }
  }

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final res = await tvSync();
      if (!mounted) return;
      context.showMessage(message: tvSyncMessage(res));
      _refresh();
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _clearCache() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);
    try {
      await CacheManager().clear();
      if (!mounted) return;
      context.showMessage(message: 'Cache cleared'.tl);
      setState(() {});
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  void _showSyncLogs() {
    final logs = DataSync().syncLogs;
    showTvSideDrawer<void>(
      context: context,
      title: 'Sync Logs'.tl,
      maxWidth: 520,
      builder: (ctx) {
        if (logs.isEmpty) {
          return Center(child: Text('No logs'.tl));
        }
        return ListView.separated(
          itemCount: logs.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) {
            final log = logs[i];
            final time = DateTime.fromMillisecondsSinceEpoch(
              log['time'] as int? ?? 0,
            ).toString().substring(0, 19);
            final action = log['action']?.toString() ?? '';
            final ok = log['success'] == true;
            final detail = [
              time,
              if (log['fileName'] != null) '${log['fileName']}',
              if (log['error'] != null) '${log['error']}',
            ].join(' · ');
            return TvFocusButton(
              autofocus: i == 0,
              expand: true,
              icon: ok ? Icons.check_circle_outline : Icons.error_outline,
              label: action == 'upload'
                  ? 'Upload'.tl
                  : action == 'download'
                  ? 'Download'.tl
                  : action,
              subtitle: detail,
              onPressed: () {},
            );
          },
        );
      },
    );
  }

  void _showLibrariesDrawer() {
    showTvSideDrawer<void>(
      context: context,
      title: 'WebDAV Comic Library'.tl,
      subtitle: 'Use LAN Phone Setup to add or edit libraries.'.tl,
      maxWidth: 500,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (drawerCtx, refreshDrawer) {
            final libs = WebdavLibraryStore.effective();
            if (libs.isEmpty) {
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('No WebDAV comic libraries configured'.tl),
                  const SizedBox(height: 16),
                  TvFocusButton(
                    autofocus: true,
                    expand: true,
                    icon: Icons.qr_code_2_rounded,
                    label: 'LAN Phone Setup'.tl,
                    variant: TvButtonVariant.primary,
                    onPressed: () {
                      Navigator.of(drawerCtx).pop();
                      context.to(() => TvLanConfigPage(onConfigured: _refresh));
                    },
                  ),
                ],
              );
            }
            return ListView.separated(
              itemCount: libs.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (_, i) {
                final lib = libs[i];
                return TvFocusButton(
                  autofocus: i == 0,
                  expand: true,
                  icon: Icons.cloud_outlined,
                  label: lib.displayName,
                  subtitle: '${lib.url} · ${lib.rootPath}',
                  onPressed: () async {
                    final res = await WebdavLibraryClient(lib).testConnection();
                    if (!context.mounted) return;
                    context.showMessage(
                      message: res.error
                          ? '${"Connection failed".tl}: ${res.errorMessage ?? ""}'
                          : 'Connection successful'.tl,
                    );
                  },
                  trailing: lib.isInherited
                      ? null
                      : TvFocusChip(
                          label: 'Delete'.tl,
                          onPressed: () async {
                            final ok = await showTvConfirmDialog(
                              context: context,
                              title: 'Delete'.tl,
                              message:
                                  "Delete library '@n'? Comics on the server are kept."
                                      .tlParams({'n': lib.displayName}),
                              confirmLabel: 'Delete'.tl,
                              cancelLabel: 'Cancel'.tl,
                              destructive: true,
                            );
                            if (ok) {
                              WebdavLibraryStore.remove(lib.id);
                              ComicSourceManager()
                                  .refreshWebdavLibrarySources();
                              refreshDrawer(() {});
                              _refresh();
                            }
                          },
                        ),
                );
              },
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < 780;
    if (compact) {
      return Column(
        children: [
          SizedBox(
            height: 50,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              children: [
                for (var i = 0; i < _SettingsGroup.values.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  TvFocusChip(
                    focusNode: i == 0 ? widget.contentFocusNode : null,
                    label: _SettingsGroup.values[i].label.tl,
                    icon: _SettingsGroup.values[i].icon,
                    selected: _group == _SettingsGroup.values[i],
                    onPressed: () =>
                        setState(() => _group = _SettingsGroup.values[i]),
                    onKeyEvent: (_, event) {
                      if (i == 0 &&
                          (event is KeyDownEvent || event is KeyRepeatEvent) &&
                          event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        widget.onMoveLeftEdge();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 10),
          Expanded(child: _buildGroupContent()),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 240,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            itemCount: _SettingsGroup.values.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final g = _SettingsGroup.values[index];
              return TvFocusButton(
                focusNode: index == 0 ? widget.contentFocusNode : null,
                expand: true,
                icon: g.icon,
                label: g.label.tl,
                selected: _group == g,
                onPressed: () => setState(() => _group = g),
                onKeyEvent: (_, event) {
                  if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                      event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                    widget.onMoveLeftEdge();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
              );
            },
          ),
        ),
        const SizedBox(width: 20),
        Expanded(child: _buildGroupContent()),
      ],
    );
  }

  Widget _buildGroupContent() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(4, 4, 8, 24),
      children: switch (_group) {
        _SettingsGroup.lanAndSync => _buildLanAndSync(),
        _SettingsGroup.reading => _buildReading(),
        _SettingsGroup.appearance => _buildAppearance(),
        _SettingsGroup.storage => _buildStorage(),
        _SettingsGroup.sources => _buildSourcesAndAbout(),
      },
    );
  }

  List<Widget> _buildLanAndSync() {
    final raw = appdata.settings['webdav'];
    final configured =
        raw is List && raw.length >= 3 && '${raw[0]}'.trim().isNotEmpty;
    final sync = DataSync();
    final mode = sync.syncMode;
    final libCount = WebdavLibraryStore.effective().length;

    return [
      TvFocusButton(
        expand: true,
        variant: TvButtonVariant.primary,
        icon: Icons.qr_code_2_rounded,
        label: 'LAN Phone Setup'.tl,
        subtitle:
            'Scan on local Wi-Fi to configure WebDAV sync, comic libraries, reading settings, or upload backups.'
                .tl,
        onPressed: () =>
            context.to(() => TvLanConfigPage(onConfigured: _refresh)),
      ),
      const SizedBox(height: 14),
      TvFocusButton(
        expand: true,
        icon: Icons.cloud_done_outlined,
        label: 'WebDAV Sync'.tl,
        subtitle: configured
            ? '${raw[0]}  (${raw[1] ?? "-"})'
            : 'Not configured · Use LAN Phone Setup above'.tl,
        onPressed: configured
            ? _testSyncConnection
            : () {
                context.to(() => TvLanConfigPage(onConfigured: _refresh));
              },
        trailing: configured
            ? Text(
                _testingSync ? 'Testing...'.tl : 'Test Connection'.tl,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              )
            : null,
      ),
      if (configured) ...[
        const SizedBox(height: 10),
        TvFocusButton(
          expand: true,
          icon: Icons.sync_rounded,
          label: _syncing ? 'Syncing...'.tl : 'Sync now'.tl,
          subtitle: 'Pull latest reading progress, favorites and sources'.tl,
          onPressed: _syncing ? null : _syncNow,
        ),
        const SizedBox(height: 10),
        _sectionLabel('Sync Mode'.tl),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final option in const [
              (WebdavSyncMode.realtime, 'Realtime'),
              (WebdavSyncMode.dataSaver, 'Data Saver'),
              (WebdavSyncMode.manual, 'Manual Only'),
            ])
              TvFocusChip(
                label: option.$2.tl,
                selected: mode == option.$1,
                onPressed: () async {
                  // Settles pending changes like the phone setting does;
                  // dataSaver -> realtime has no timer left to do it.
                  await DataSync().setSyncMode(option.$1);
                  _refresh();
                },
              ),
          ],
        ),
        const SizedBox(height: 12),
        TvFocusButton(
          expand: true,
          icon: Icons.receipt_long_outlined,
          label: 'Sync Logs'.tl,
          subtitle: '${DataSync().syncLogs.length}',
          onPressed: _showSyncLogs,
        ),
      ],
      const SizedBox(height: 10),
      TvFocusButton(
        expand: true,
        icon: Icons.library_books_outlined,
        label: 'WebDAV Comic Library'.tl,
        subtitle: '$libCount',
        onPressed: _showLibrariesDrawer,
      ),
      if (tvSyncDiagnosticsEnabled) ...[
        const SizedBox(height: 10),
        TvFocusButton(
          expand: true,
          icon: Icons.bug_report_outlined,
          label: 'Diagnostics'.tl,
          onPressed: () {
            TvSyncDiagnostics.instance.capture('inspect');
            showTvSideDrawer<void>(
              context: context,
              title: 'Diagnostics'.tl,
              maxWidth: 820,
              builder: (_) => const TvSyncDiagnosticsView(),
            );
          },
        ),
      ],
    ];
  }

  List<Widget> _buildReading() {
    final currentMode = ReaderMode.fromKey(
      appdata.settings['readerMode'] as String? ?? '',
    );
    final layoutKey =
        appdata.settings['tvLayoutMode'] as String? ??
        (appdata.settings['tvFitWidth'] == true ? 'fitWidth' : 'fitPage');
    final interval = autoTurnIntervalOf(
      appdata.settings['autoPageTurningInterval'],
    );
    final preload = (appdata.settings['tvPreloadCount'] as int?) ?? 1;
    final showPageNum = appdata.settings['showPageNumberInReader'] == true;
    final nightMode = appdata.settings['readerNightMode'] == true;
    final autoNext = appdata.settings['tvAutoNextChapter'] == true;

    return [
      _sectionLabel('Reading mode'.tl),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final mode in const [
            ReaderMode.galleryLeftToRight,
            ReaderMode.galleryRightToLeft,
            ReaderMode.continuousTopToBottom,
            ReaderMode.continuousLeftToRight,
            ReaderMode.continuousRightToLeft,
          ])
            TvFocusChip(
              label: mode.label.tl,
              selected: currentMode == mode,
              onPressed: () async {
                appdata.settings['adaptiveReading'] = false;
                await _saveSetting('readerMode', mode.key);
              },
            ),
        ],
      ),
      const SizedBox(height: 16),
      _sectionLabel('TV screen layout'.tl),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final option in [
            (TvReaderLayoutMode.fitPage, 'Fit page'),
            (TvReaderLayoutMode.doublePage, 'Double page'),
            (TvReaderLayoutMode.fitWidth, 'Fit width'),
          ])
            TvFocusChip(
              label: option.$2.tl,
              selected: layoutKey == option.$1.key,
              onPressed: () async {
                appdata.settings['tvFitWidth'] =
                    option.$1 == TvReaderLayoutMode.fitWidth;
                await _saveSetting('tvLayoutMode', option.$1.key);
              },
            ),
        ],
      ),
      const SizedBox(height: 16),
      _sectionLabel('${"Auto page turning interval".tl}: ${interval}s'),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final sec in const [3, 5, 8, 10, 15, 20])
            TvFocusChip(
              label: '${sec}s',
              selected: interval == sec,
              onPressed: () => _saveSetting('autoPageTurningInterval', sec),
            ),
        ],
      ),
      const SizedBox(height: 16),
      _sectionLabel('Number of images preloaded'.tl),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final n in const [0, 1, 2])
            TvFocusChip(
              label: '$n',
              selected: preload == n,
              onPressed: () => _saveSetting('tvPreloadCount', n),
            ),
        ],
      ),
      const SizedBox(height: 16),
      TvFocusButton(
        expand: true,
        icon: Icons.numbers_rounded,
        label: 'Show Page Number'.tl,
        subtitle: showPageNum ? 'Enabled'.tl : 'Disabled'.tl,
        selected: showPageNum,
        onPressed: () => _saveSetting('showPageNumberInReader', !showPageNum),
      ),
      const SizedBox(height: 10),
      TvFocusButton(
        expand: true,
        icon: Icons.dark_mode_outlined,
        label: 'Night mode'.tl,
        subtitle: nightMode ? 'Enabled'.tl : 'Disabled'.tl,
        selected: nightMode,
        onPressed: () => _saveSetting('readerNightMode', !nightMode),
      ),
      const SizedBox(height: 10),
      TvFocusButton(
        expand: true,
        icon: Icons.skip_next_rounded,
        label: 'Seamless next chapter'.tl,
        subtitle: autoNext
            ? 'Switch to next chapter directly at chapter end'.tl
            : 'Press turn key twice at chapter end to continue'.tl,
        selected: autoNext,
        onPressed: () => _saveSetting('tvAutoNextChapter', !autoNext),
      ),
    ];
  }

  List<Widget> _buildAppearance() {
    final theme = (appdata.settings['tvThemeMode'] as String?) ?? 'dark';
    final lang = (appdata.settings['language'] as String?) ?? 'system';
    return [
      _sectionLabel('Theme'.tl),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final option in const [
            ('dark', 'Dark'),
            ('light', 'Light'),
            ('system', 'Follow system'),
          ])
            TvFocusChip(
              label: option.$2.tl,
              selected: theme == option.$1,
              onPressed: () =>
                  _saveSetting('tvThemeMode', option.$1, rebuild: true),
            ),
        ],
      ),
      const SizedBox(height: 18),
      _sectionLabel('Language'.tl),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final option in [
            ('system', 'Follow system'.tl),
            ('zh-CN', '简体中文'),
            ('zh-TW', '繁體中文'),
            ('en-US', 'English'),
          ])
            TvFocusChip(
              label: option.$2,
              selected: lang == option.$1,
              onPressed: () =>
                  _saveSetting('language', option.$1, rebuild: true),
            ),
        ],
      ),
    ];
  }

  List<Widget> _buildStorage() {
    final currentBytes = CacheManager().currentSize;
    final limitMb = (appdata.settings['cacheSize'] as int).clamp(1, 64);
    return [
      TvFocusButton(
        expand: true,
        icon: Icons.cleaning_services_outlined,
        label: 'Clear Cache'.tl,
        subtitle: '${"Cache Size".tl}: ${bytesToReadableString(currentBytes)}',
        onPressed: _clearingCache ? null : _clearCache,
      ),
      const SizedBox(height: 16),
      _sectionLabel('Cache Limit'.tl),
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          for (final mb in const [16, 32, 48, 64])
            TvFocusChip(
              label: '$mb MB',
              selected: limitMb == mb,
              onPressed: () async {
                appdata.settings['cacheSize'] = mb;
                await appdata.saveData(false);
                CacheManager().setLimitSize(mb);
                _refresh();
              },
            ),
        ],
      ),
    ];
  }

  List<Widget> _buildSourcesAndAbout() {
    final sources = ComicSource.all();
    return [
      TvFocusButton(
        expand: true,
        icon: Icons.extension_outlined,
        label: 'Comic Sources'.tl,
        subtitle:
            '${sources.length} · ${"Manage sources on your phone, then restore a WebDAV backup on TV.".tl}',
        onPressed: () {
          showTvSideDrawer<void>(
            context: context,
            title: 'Comic Sources'.tl,
            subtitle:
                'Manage sources on your phone, then restore a WebDAV backup on TV.'
                    .tl,
            builder: (ctx) => sources.isEmpty
                ? Center(child: Text('No comic sources'.tl))
                : ListView.separated(
                    itemCount: sources.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, i) => TvFocusButton(
                      autofocus: i == 0,
                      expand: true,
                      icon: Icons.extension_outlined,
                      label: sources[i].name,
                      subtitle: sources[i].version,
                      onPressed: () {},
                    ),
                  ),
          );
        },
      ),
      const SizedBox(height: 10),
      TvFocusButton(
        expand: true,
        icon: Icons.article_outlined,
        label: 'User Agreement & Disclaimer'.tl,
        onPressed: () => showDisclaimerDialog(context),
      ),
      const SizedBox(height: 10),
      TvFocusButton(
        expand: true,
        icon: Icons.info_outline_rounded,
        label: 'VeneraX TV',
        subtitle: 'v${App.version}',
        onPressed: () {},
      ),
    ];
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Text(
      text,
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}
