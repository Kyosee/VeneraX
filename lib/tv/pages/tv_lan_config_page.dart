import 'dart:async';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/auto_page_turning.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/network/webdav_library.dart';
import 'package:venera/pages/reader/reader.dart' show ReaderMode;
import 'package:venera/tv/lan_server/tv_lan_network.dart';
import 'package:venera/tv/lan_server/tv_lan_protocol.dart';
import 'package:venera/tv/lan_server/tv_lan_server.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/theme/tv_theme.dart';
import 'package:venera/tv/tv_sync.dart';
import 'package:venera/tv/widgets/tv_key_hints.dart';
import 'package:venera/tv/widgets/tv_overlay_drawer.dart';
import 'package:venera/utils/data.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/sync_config_transfer.dart';
import 'package:venera/utils/translations.dart';

/// LAN setup page for Android TV.
///
/// Runs a small HTTP server on the TV's LAN address. A phone or PC on the same
/// network scans the QR code, or types the address and PIN, to set up WebDAV
/// sync, WebDAV comic libraries and reading preferences, or to upload a backup.
/// Every change waits for confirmation on the TV.
class TvLanConfigPage extends StatefulWidget {
  const TvLanConfigPage({super.key, this.onConfigured});

  final VoidCallback? onConfigured;

  @override
  State<TvLanConfigPage> createState() => _TvLanConfigPageState();
}

class _TvLanConfigPageState extends State<TvLanConfigPage>
    with WidgetsBindingObserver {
  TvLanServer? _server;
  List<TvNetworkInterface> _interfaces = const [];
  int _interfaceIndex = 0;
  bool _starting = true;
  String? _error;
  String _activity = 'Waiting for phone to scan or connect...'.tl;
  Timer? _countdownTimer;
  int _remainingSeconds = 0;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startServer();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      _stopServer();
      if (mounted) {
        setState(() => _activity = 'LAN session paused'.tl);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopServer();
    super.dispose();
  }

  void _stopServer() {
    _generation++;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    final current = _server;
    _server = null;
    if (current != null) {
      unawaited(current.close());
    }
  }

  Future<void> _startServer({int? selectIndex}) async {
    _stopServer();
    final gen = _generation;
    if (mounted) {
      setState(() {
        _starting = true;
        _error = null;
        _activity = 'Starting local LAN server...'.tl;
      });
    }
    try {
      final ifaces = await discoverLanInterfaces();
      if (!mounted || gen != _generation) return;
      if (ifaces.isEmpty) {
        setState(() {
          _interfaces = const [];
          _starting = false;
          _error = 'Connect TV and phone to the same Wi-Fi or LAN';
        });
        return;
      }
      final idx = (selectIndex ?? _interfaceIndex).clamp(0, ifaces.length - 1);
      final chosen = ifaces[idx];
      final srv = await TvLanServer.start(
        bindAddress: chosen.address,
        getState: _buildStateSnapshot,
        testWebdav: _testWebdav,
        onApplyRequest: _confirmAndApply,
        onTriggerSync: _triggerSyncNow,
        onUploadBackup: _confirmAndRestoreBackup,
        onActivity: (activity, detail) {
          if (mounted && gen == _generation) {
            setState(() => _activity = _activityText(activity, detail));
          }
        },
        onPinRotated: (_) {
          if (mounted && gen == _generation) {
            setState(
              () => _activity =
                  'Too many wrong PINs. A new PIN is shown on the TV.'.tl,
            );
          }
        },
        onExpired: () {
          if (mounted && gen == _generation) {
            setState(() {
              _server = null;
              _remainingSeconds = 0;
              _activity =
                  'Session expired. Press Refresh to generate a new code.'.tl;
            });
          }
        },
      );
      if (!mounted || gen != _generation) {
        unawaited(srv.close());
        return;
      }
      setState(() {
        _interfaces = ifaces;
        _interfaceIndex = idx;
        _server = srv;
        _starting = false;
        _error = null;
        _activity = 'Waiting for phone to scan or connect...'.tl;
        _remainingSeconds = srv.expiresAt
            .difference(DateTime.now())
            .inSeconds
            .clamp(0, 3600);
      });
      _countdownTimer?.cancel();
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted || _server == null) return;
        final left = _server!.expiresAt
            .difference(DateTime.now())
            .inSeconds
            .clamp(0, 3600);
        setState(() => _remainingSeconds = left);
      });
    } catch (_) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _starting = false;
        _error = 'Connect TV and phone to the same Wi-Fi or LAN';
      });
    }
  }

  TvLanStateSnapshot _buildStateSnapshot() {
    final raw = appdata.settings['webdav'];
    final hasWebdav =
        raw is List &&
        raw.length >= 3 &&
        raw[0] is String &&
        (raw[0] as String).isNotEmpty;
    final libs = WebdavLibraryStore.effective();
    final sync = DataSync();
    final layoutKey =
        appdata.settings['tvLayoutMode'] as String? ??
        (appdata.settings['tvFitWidth'] == true ? 'fitWidth' : 'fitPage');
    return TvLanStateSnapshot(
      appVersion: App.version,
      language: (appdata.settings['language'] as String?) ?? 'zh-CN',
      webdavConfigured: hasWebdav,
      webdavUrl: hasWebdav ? raw[0] as String : '',
      webdavUser: hasWebdav ? '${raw[1] ?? ''}' : '',
      webdavSyncMode: sync.syncMode.name,
      syncing: sync.isDownloading || sync.isUploading,
      lastSyncError: null,
      libraries: [
        for (final lib in libs)
          {
            'id': lib.id,
            'name': lib.displayName,
            'url': lib.url,
            'root': lib.rootPath,
            'enabled': lib.enabled,
            'inherited': lib.isInherited,
          },
      ],
      readerMode:
          (appdata.settings['readerMode'] as String?) ??
          ReaderMode.galleryLeftToRight.key,
      tvLayoutMode: layoutKey,
      autoPageTurningInterval: autoTurnIntervalOf(
        appdata.settings['autoPageTurningInterval'],
      ),
      tvPreloadCount: (appdata.settings['tvPreloadCount'] as int?) ?? 1,
      themeMode: (appdata.settings['tvThemeMode'] as String?) ?? 'dark',
    );
  }

  Future<TvLanTestResult> _testWebdav(
    String url,
    String user,
    String pass, {
    String? root,
  }) async {
    final res = root != null
        ? await WebdavLibrary.testConnection(
            url: url,
            user: user,
            pass: pass,
            root: root,
          )
        : await DataSync().testConnection(url: url, user: user, pass: pass);
    return TvLanTestResult(
      ok: !res.error,
      message: res.error ? res.errorMessage : null,
    );
  }

  Future<TvLanApplyResult> _confirmAndApply(TvLanApplyRequest req) async {
    if (!mounted) return const TvLanApplyResult(accepted: false);
    final lines = <String>[];
    if (req.webdav case final wd?) {
      lines.add(
        '${"WebDAV Sync".tl}\n  ${wd.url}\n  ${"Username".tl}: ${wd.user.isEmpty ? "-" : wd.user}',
      );
      if (wd.isCleartextHttp) {
        lines.add(
          'Note: HTTP connection (recommended for local LAN NAS only).'.tl,
        );
      }
      lines.add(
        'The TV will download the newest backup from this server, replacing the favorites and history on the TV.'
            .tl,
      );
    }
    if (req.library case final lib?) {
      lines.add(
        '${"WebDAV Comic Library".tl}\n  ${lib.displayName}\n  ${lib.url}  (${lib.root.isEmpty ? "/" : lib.root})',
      );
      if (lib.isCleartextHttp) {
        lines.add(
          'Note: HTTP connection (recommended for local LAN NAS only).'.tl,
        );
      }
    }
    if (req.deleteLibraryId case final delId?) {
      final found = WebdavLibraryStore.find(delId);
      lines.add(
        '${"Delete".tl} ${"WebDAV Comic Library".tl}: ${found?.displayName ?? delId}',
      );
    }
    if (req.reading case final rd?) {
      if (rd.readerMode != null) {
        lines.add('${"Reading mode".tl}: ${rd.readerMode!.label.tl}');
      }
      if (rd.layoutMode != null) {
        lines.add('${"TV screen layout".tl}: ${_layoutLabel(rd.layoutMode!)}');
      }
      if (rd.autoPageTurningInterval != null) {
        lines.add(
          '${"Auto page turning interval".tl}: ${rd.autoPageTurningInterval}s',
        );
      }
      if (rd.preloadCount != null) {
        lines.add('${"Number of images preloaded".tl}: ${rd.preloadCount}');
      }
      if (rd.themeMode != null) {
        final theme = switch (rd.themeMode) {
          'light' => 'Light',
          'system' => 'Follow system',
          _ => 'Dark',
        };
        lines.add('${"Theme".tl}: ${theme.tl}');
      }
    }

    final accepted = await showTvConfirmDialog(
      context: context,
      title: 'Apply settings from phone?'.tl,
      message: lines.join('\n\n'),
      confirmLabel: 'Accept'.tl,
      cancelLabel: 'Reject'.tl,
      autofocusConfirm: true,
    );
    if (!accepted || !mounted) {
      return const TvLanApplyResult(accepted: false);
    }

    var syncStarted = false;
    var rebuildApp = false;
    if (req.webdav case final wd?) {
      // Pull before anything from this TV can reach the server.
      await DataSync().switchToNewServer([wd.url, wd.user, wd.pass]);
      if (wd.disableSyncFields.isNotEmpty) {
        appdata.settings['disableSyncFields'] = wd.disableSyncFields;
      }
      final mode = syncModeFromName(wd.syncMode);
      await DataSync().setSyncMode(mode, settle: false);
      syncStarted = wd.autoSyncNow;
    }
    if (req.library case final lib?) {
      if (lib.id != null && WebdavLibraryStore.find(lib.id!) != null) {
        WebdavLibraryStore.update(
          lib.id!,
          name: lib.name,
          url: lib.url,
          user: lib.user,
          pass: lib.pass,
          root: lib.root,
          enabled: lib.enabled,
          detectLinkedFolders: lib.detectLinkedFolders,
        );
      } else {
        WebdavLibraryStore.add(
          name: lib.name,
          url: lib.url,
          user: lib.user,
          pass: lib.pass,
          root: lib.root,
          detectLinkedFolders: lib.detectLinkedFolders,
        );
      }
      ComicSourceManager().refreshWebdavLibrarySources();
    }
    if (req.deleteLibraryId case final delId?) {
      WebdavLibraryStore.remove(delId);
      ComicSourceManager().refreshWebdavLibrarySources();
    }
    if (req.reading case final rd?) {
      if (rd.readerMode != null) {
        appdata.settings['readerMode'] = rd.readerMode!.key;
        appdata.settings['adaptiveReading'] = false;
      }
      if (rd.layoutMode != null) {
        appdata.settings['tvLayoutMode'] = rd.layoutMode!.key;
        appdata.settings['tvFitWidth'] =
            rd.layoutMode == TvReaderLayoutMode.fitWidth;
      }
      if (rd.autoPageTurningInterval != null) {
        appdata.settings['autoPageTurningInterval'] =
            rd.autoPageTurningInterval;
      }
      if (rd.autoScrollSpeed != null) {
        appdata.settings['autoScrollSpeed'] = rd.autoScrollSpeed;
      }
      if (rd.autoPageTurningMode != null) {
        appdata.settings['autoPageTurningMode'] = rd.autoPageTurningMode;
      }
      if (rd.preloadCount != null) {
        appdata.settings['tvPreloadCount'] = rd.preloadCount;
      }
      if (rd.themeMode != null) {
        appdata.settings['tvThemeMode'] = rd.themeMode;
        rebuildApp = true;
      }
    }

    await appdata.saveData(false);
    if (syncStarted) {
      unawaited(tvSync());
    }
    if (rebuildApp) {
      App.forceRebuild();
    }
    widget.onConfigured?.call();
    if (mounted) {
      context.showMessage(message: 'Saved'.tl);
    }
    return TvLanApplyResult(accepted: true, syncStarted: syncStarted);
  }

  Future<TvLanSyncResult> _triggerSyncNow() async {
    final res = await tvSync();
    if (mounted && !res.error) {
      widget.onConfigured?.call();
    }
    return TvLanSyncResult(ok: !res.error, message: res.errorMessage);
  }

  Future<TvLanBackupResult> _confirmAndRestoreBackup(
    String fileName,
    Uint8List bytes,
  ) async {
    if (!mounted) return const TvLanBackupResult(accepted: false);
    final mb = (bytes.length / (1024 * 1024)).toStringAsFixed(2);
    final accepted = await showTvConfirmDialog(
      context: context,
      title: 'Restore this backup?'.tl,
      message:
          '$fileName ($mb MB)\n\n${"Restores favorites, history, sources, and settings. Downloaded comic images are not included in an app data backup.".tl}',
      confirmLabel: 'Restore data'.tl,
      cancelLabel: 'Cancel'.tl,
      autofocusConfirm: true,
    );
    if (!accepted || !mounted) {
      return const TvLanBackupResult(accepted: false);
    }
    final tempFile = File(
      FilePath.join(
        App.cachePath,
        'tv_lan_restore_${DateTime.now().millisecondsSinceEpoch}_$fileName',
      ),
    );
    try {
      await tempFile.parent.create(recursive: true);
      await tempFile.writeAsBytes(bytes, flush: true);
      // Same steps as a backup picked on the phone (ImportTasks).
      if (fileName.toLowerCase().endsWith('.picadata')) {
        await importPicaData(tempFile);
      } else {
        final outcome = await DataSync().applyBackup(
          () => importAppData(
            tempFile,
            userRestore: true,
            restoreDeviceSettings: true,
          ),
        );
        if (outcome.translationsOnly) {
          DataSync().onTranslationsChanged();
        } else {
          unawaited(DataSync().uploadData(force: true));
        }
      }
      widget.onConfigured?.call();
      App.forceRebuild();
      if (mounted) {
        setState(() => _activity = 'Import completed'.tl);
        context.showMessage(message: 'Import completed'.tl);
      }
      return const TvLanBackupResult(accepted: true);
    } catch (e, s) {
      Log.error('LAN backup restore', e, s);
      final message = e is ImportException
          ? e.messageKey.tl
          : (importErrorMessageKey(e)?.tl ?? e.toString());
      if (mounted) {
        setState(() => _activity = message);
        context.showMessage(message: message);
      }
      return TvLanBackupResult(accepted: false, message: message);
    } finally {
      tempFile.deleteIgnoreError();
    }
  }

  String _activityText(TvLanActivity activity, String? detail) =>
      switch (activity) {
        TvLanActivity.clientConnected => 'Device connected: @address'.tlParams({
          'address': detail ?? '',
        }),
        TvLanActivity.pinVerified => 'PIN verified: @address'.tlParams({
          'address': detail ?? '',
        }),
        TvLanActivity.testingWebdav => 'Testing WebDAV connection...'.tl,
        TvLanActivity.syncQrDecrypted => 'Sync QR code decrypted on TV'.tl,
        TvLanActivity.awaitingConfirmation =>
          'Waiting for confirmation on TV...'.tl,
        TvLanActivity.settingsSaved => 'Settings saved on TV'.tl,
        TvLanActivity.requestDeclined => 'Request declined on TV'.tl,
        TvLanActivity.syncing => 'Syncing...'.tl,
        TvLanActivity.backupReceived => 'Backup received: @name'.tlParams({
          'name': detail ?? '',
        }),
      };

  String _layoutLabel(TvReaderLayoutMode mode) => switch (mode) {
    TvReaderLayoutMode.fitPage => 'Fit page'.tl,
    TvReaderLayoutMode.fitWidth => 'Fit width'.tl,
    TvReaderLayoutMode.doublePage => 'Double page'.tl,
  };

  String _formatCountdown(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _spacedPin(String pin) => pin.split('').join(' ');

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final padding = TvTokens.overscanPadding(context);
    final srv = _server;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: padding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  TvFocusButton(
                    icon: Icons.arrow_back_rounded,
                    label: 'Back'.tl,
                    variant: TvButtonVariant.subtle,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      'LAN Phone Setup'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                  ),
                  if (srv != null)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.wifi_tethering_rounded,
                            size: 16,
                            color: colors.onPrimaryContainer,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'LAN · ${_formatCountdown(_remainingSeconds)}',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final qrSize = (constraints.maxHeight * 0.56).clamp(
                      130.0,
                      250.0,
                    );
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // Left: QR code + LAN address + PIN
                        Expanded(
                          flex: 5,
                          child: Container(
                            padding: const EdgeInsets.all(22),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: colors.outlineVariant),
                            ),
                            child: Center(
                              child: SingleChildScrollView(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (_starting)
                                      const Padding(
                                        padding: EdgeInsets.all(36),
                                        child: CircularProgressIndicator(),
                                      )
                                    else if (srv != null) ...[
                                      Container(
                                        padding: const EdgeInsets.all(14),
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            16,
                                          ),
                                        ),
                                        child: QrImageView(
                                          data: srv.qrUri.toString(),
                                          size: qrSize,
                                          backgroundColor: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 16),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 16,
                                          vertical: 10,
                                        ),
                                        decoration: BoxDecoration(
                                          color: colors.surfaceContainer,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                          border: Border.all(
                                            color: colors.outlineVariant,
                                          ),
                                        ),
                                        child: Text(
                                          srv.displayUrl,
                                          style: TextStyle(
                                            fontSize: 18,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 0.4,
                                            color: colors.primary,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 10),
                                      Text(
                                        '${"Pairing PIN".tl}: ${_spacedPin(srv.pin)}',
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                          color: colors.onSurfaceVariant,
                                        ),
                                      ),
                                    ] else
                                      Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.wifi_off_rounded,
                                            size: 48,
                                            color: colors.error,
                                          ),
                                          const SizedBox(height: 12),
                                          Text(
                                            (_error ?? 'LAN unavailable').tl,
                                            textAlign: TextAlign.center,
                                            style: Theme.of(
                                              context,
                                            ).textTheme.titleMedium,
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 22),
                        // Right: instructions, live status, controls
                        Expanded(
                          flex: 6,
                          child: Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: colors.outlineVariant),
                            ),
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Scan with phone or open LAN URL'.tl,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 10),
                                  Text(
                                    'The phone talks to the TV directly over your home network. Any phone browser works, and so does VeneraX on your phone.'
                                        .tl,
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                  const SizedBox(height: 18),
                                  _stepTile(
                                    context,
                                    '1',
                                    'Connect both devices to the same Wi-Fi or router'
                                        .tl,
                                  ),
                                  const SizedBox(height: 10),
                                  _stepTile(
                                    context,
                                    '2',
                                    'Scan the QR code, or type the LAN address and 6-digit PIN in your browser'
                                        .tl,
                                  ),
                                  const SizedBox(height: 10),
                                  _stepTile(
                                    context,
                                    '3',
                                    'Configure WebDAV sync (HTTP/HTTPS), comic libraries, or upload backups, then confirm on TV'
                                        .tl,
                                  ),
                                  const SizedBox(height: 18),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(14),
                                    decoration: BoxDecoration(
                                      color: colors.surfaceContainer,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          Icons.sensors_rounded,
                                          size: 20,
                                          color: colors.primary,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            _activity,
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodyMedium,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  Wrap(
                                    spacing: 12,
                                    runSpacing: 12,
                                    children: [
                                      TvFocusButton(
                                        autofocus: true,
                                        icon: Icons.refresh_rounded,
                                        label: srv == null
                                            ? 'Start LAN setup'.tl
                                            : 'Refresh QR'.tl,
                                        variant: TvButtonVariant.primary,
                                        onPressed: _starting
                                            ? null
                                            : () => _startServer(),
                                      ),
                                      if (srv != null)
                                        TvFocusButton(
                                          icon: Icons.more_time_rounded,
                                          label: 'Extend time'.tl,
                                          onPressed: () {
                                            srv.extend();
                                            setState(() {
                                              _remainingSeconds = srv.expiresAt
                                                  .difference(DateTime.now())
                                                  .inSeconds;
                                            });
                                          },
                                        ),
                                      if (_interfaces.length > 1)
                                        TvFocusButton(
                                          icon: Icons.swap_horiz_rounded,
                                          label:
                                              '${"Switch IP".tl} (${_interfaces[_interfaceIndex].name})',
                                          onPressed: _starting
                                              ? null
                                              : () => _startServer(
                                                  selectIndex:
                                                      (_interfaceIndex + 1) %
                                                      _interfaces.length,
                                                ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              TvKeyHintsBar(
                hints: [
                  TvKeyHint('← →', 'Switch button'.tl),
                  TvKeyHint('OK', 'Select'.tl),
                  TvKeyHint('BACK'.tl, 'Close & stop server'.tl),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _stepTile(BuildContext context, String number, String text) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Text(
            number,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.onPrimaryContainer,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(text, style: Theme.of(context).textTheme.bodyMedium),
          ),
        ),
      ],
    );
  }
}

/// Mobile-side helper invoked by the VeneraX mobile scanner when scanning a
/// TV LAN setup QR code (`http://<lan-ip>:<port>/?app=venera&t=...`).
Future<void> sendSettingsToTvLan(
  BuildContext context,
  TvLanEndpoint endpoint,
) async {
  final account = appdata.settings['webdav'];
  final available =
      account is List &&
      account.length == 3 &&
      account.every((v) => v is String) &&
      account.first != '';
  var sync = available;
  var reader = true;
  var mode = ReaderMode.fromKey(
    appdata.settings['readerMode'] as String? ?? '',
  );
  var seconds = autoTurnIntervalOf(appdata.settings['autoPageTurningInterval']);
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (context, refresh) => AlertDialog(
        title: Text('Send settings to TV'.tl),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              endpoint.displayAddress,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: sync,
              title: Text('WebDAV Sync'.tl),
              onChanged: available ? (v) => refresh(() => sync = v!) : null,
            ),
            CheckboxListTile(
              value: reader,
              title: Text('Reading mode'.tl),
              onChanged: (v) => refresh(() => reader = v!),
            ),
            if (reader) ...[
              DropdownButton<ReaderMode>(
                value: mode,
                isExpanded: true,
                items: [
                  for (final item in ReaderMode.values)
                    DropdownMenuItem(value: item, child: Text(item.label.tl)),
                ],
                onChanged: (value) {
                  if (value != null) refresh(() => mode = value);
                },
              ),
              Text('${"Auto page turning interval".tl} · ${seconds}s'),
              Slider(
                value: seconds.toDouble(),
                min: autoTurnIntervalMin.toDouble(),
                max: autoTurnIntervalMax.toDouble(),
                divisions: autoTurnIntervalMax - autoTurnIntervalMin,
                label: '${seconds}s',
                onChanged: (value) => refresh(() => seconds = value.round()),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel'.tl),
          ),
          FilledButton(
            onPressed: reader || sync ? () => Navigator.pop(ctx, true) : null,
            child: Text('Confirm'.tl),
          ),
        ],
      ),
    ),
  );
  if (confirmed != true || !context.mounted) return;
  final payload = <String, dynamic>{
    if (reader)
      'reading': {'readerMode': mode.key, 'autoPageTurningInterval': seconds},
    if (sync)
      'webdav': {
        ...SyncConfigPayload(
          url: account[0],
          user: account[1],
          pass: account[2],
          autoSync: false,
          disableSyncFields: appdata.settings['disableSyncFields'] ?? '',
        ).toJson(),
        'syncMode': DataSync().syncMode.name,
        'autoSyncNow': true,
      },
  };
  context.showMessage(message: 'Waiting for confirmation'.tl);
  try {
    final ok = await endpoint.send(payload);
    if (context.mounted) {
      context.showMessage(message: (ok ? 'Saved' : 'Canceled').tl);
    }
  } catch (_) {
    if (context.mounted) {
      context.showMessage(
        message: 'Pairing failed. Scan a new code on the TV.'.tl,
      );
    }
  }
}
