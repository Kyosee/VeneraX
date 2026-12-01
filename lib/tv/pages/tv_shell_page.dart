import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/tv/pages/tv_favorites_view.dart';
import 'package:venera/tv/pages/tv_history_view.dart';
import 'package:venera/tv/pages/tv_home_view.dart';
import 'package:venera/tv/pages/tv_lan_config_page.dart';
import 'package:venera/tv/pages/tv_local_view.dart';
import 'package:venera/tv/pages/tv_settings_view.dart';
import 'package:venera/tv/pages/tv_webdav_library_view.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/theme/tv_theme.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_key_hints.dart';
import 'package:venera/tv/widgets/tv_nav_rail.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/import_comic.dart';
import 'package:venera/utils/translations.dart';

/// Top-level Android TV shell uniting the expandable left [TvNavRail], live
/// sync status topbar, content views, return-focus memory, and double-back
/// exit protection.
class TvShellPage extends StatefulWidget {
  const TvShellPage({super.key});

  @override
  State<TvShellPage> createState() => _TvShellPageState();
}

class _TvShellPageState extends State<TvShellPage> with RouteAware {
  TvDestination _destination = TvDestination.home;
  String? _activeWebdavLibraryId;
  bool _railFocused = true;
  bool _importing = false;
  int _refreshSignal = 0;

  final List<FocusNode> _railNodes = List.generate(
    TvDestination.values.length,
    (i) => FocusNode(debugLabel: 'TvRail_${TvDestination.values[i].name}'),
  );
  final FocusNode _contentFocus = FocusNode(debugLabel: 'TvContentFirst');
  final FocusNode _returnCardFocus = FocusNode(debugLabel: 'TvReturnCard');

  (ComicType, String)? _returnIdentity;
  bool _openedCard = false;
  bool _restoreCard = false;
  DateTime? _lastBackAt;

  // The reader writes history about once per page; reloading every shelf
  // underneath it costs frames, so changes are applied once on return.
  bool _covered = false;
  bool _staleWhileCovered = false;

  Timer? _clockTimer;
  String _clockText = '';

  late final Listenable _stores = Listenable.merge([
    HistoryManager(),
    LocalFavoritesManager(),
    ReadLaterManager(),
    App.local,
    appdata.settings,
    ComicSourceManager(),
    DataSync(),
  ]);

  @override
  void initState() {
    super.initState();
    App.mainNavigatorKey = App.rootNavigatorKey;
    _stores.addListener(_onStoreChanged);
    _updateClock();
    _clockTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _updateClock(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) {
      App.rootRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    _covered = true;
  }

  @override
  void didPopNext() {
    _covered = false;
    final stale = _staleWhileCovered;
    _staleWhileCovered = false;
    if (!_openedCard && !stale) return;
    setState(() {
      if (stale) _refreshSignal++;
      if (_openedCard) {
        _openedCard = false;
        _restoreCard = true;
      }
    });
  }

  @override
  void dispose() {
    App.rootRouteObserver.unsubscribe(this);
    _stores.removeListener(_onStoreChanged);
    _clockTimer?.cancel();
    for (final node in _railNodes) {
      node.dispose();
    }
    _contentFocus.dispose();
    _returnCardFocus.dispose();
    if (App.mainNavigatorKey == App.rootNavigatorKey) {
      App.mainNavigatorKey = null;
    }
    super.dispose();
  }

  void _updateClock() {
    final now = DateTime.now();
    final text =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    if (text != _clockText && mounted) {
      setState(() => _clockText = text);
    }
  }

  void _onStoreChanged() {
    if (!mounted) return;
    if (_covered) {
      _staleWhileCovered = true;
      return;
    }
    setState(() => _refreshSignal++);
  }

  void _selectDestination(TvDestination next) {
    if (_destination == next) return;
    setState(() {
      _destination = next;
      _returnIdentity = null;
      _openedCard = false;
      _restoreCard = false;
    });
  }

  void _focusRailCurrent() {
    _railNodes[_destination.index].requestFocus();
  }

  void _focusContent() {
    if (_contentFocus.canRequestFocus && _contentFocus.context != null) {
      _contentFocus.requestFocus();
    } else {
      FocusScope.of(context).focusInDirection(TraversalDirection.right);
    }
  }

  void _rememberCard(TvComicEntry item) {
    setState(() {
      _returnIdentity = item.identity;
      _openedCard = true;
      _restoreCard = false;
    });
  }

  void _restoreReturnedCard() {
    if (!_restoreCard) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !_restoreCard ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final ctx = _returnCardFocus.context;
      if (ctx == null || !_returnCardFocus.canRequestFocus) return;
      _restoreCard = false;
      _returnCardFocus.requestFocus();
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.42,
        alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
      );
    });
  }

  Future<void> _importComic() async {
    if (_importing) return;
    setState(() => _importing = true);
    try {
      await const ImportComic().files();
    } catch (error) {
      if (mounted) context.showMessage(message: error.toString());
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  void _handleBack() {
    // 1. Inside content area -> return focus to the left navigation rail.
    if (!_railFocused) {
      _focusRailCurrent();
      return;
    }
    // 2. On left rail but not Home -> jump back to Home.
    if (_destination != TvDestination.home) {
      _selectDestination(TvDestination.home);
      _railNodes[TvDestination.home.index].requestFocus();
      return;
    }
    // 3. On Home rail -> require double-back within 2 seconds to avoid accidental exit.
    final now = DateTime.now();
    if (_lastBackAt != null &&
        now.difference(_lastBackAt!) < const Duration(seconds: 2)) {
      SystemNavigator.pop();
      return;
    }
    _lastBackAt = now;
    context.showMessage(message: 'Press Back again to exit'.tl);
  }

  @override
  Widget build(BuildContext context) {
    final padding = TvTokens.overscanPadding(context);
    final colors = Theme.of(context).colorScheme;
    final sync = DataSync();
    final isSyncing = sync.isDownloading || sync.isUploading;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _handleBack();
      },
      child: Scaffold(
        body: SafeArea(
          child: Row(
            children: [
              TvNavRail(
                selected: _destination,
                focused: _railFocused,
                focusNodes: _railNodes,
                onSelect: _selectDestination,
                onEnterContent: _focusContent,
                onRailFocusChanged: (hasFocus) {
                  if (_railFocused != hasFocus) {
                    setState(() => _railFocused = hasFocus);
                  }
                },
              ),
              Expanded(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    padding.left * 0.7,
                    padding.top * 0.85,
                    padding.right,
                    padding.bottom * 0.7,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Top status bar
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _destination.label.tl,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.headlineMedium,
                            ),
                          ),
                          TvFocusChip(
                            icon: isSyncing
                                ? Icons.sync_rounded
                                : sync.isConfigured
                                ? Icons.cloud_done_outlined
                                : Icons.qr_code_2_rounded,
                            label: isSyncing
                                ? 'Syncing...'.tl
                                : sync.isConfigured
                                ? 'Sync'.tl
                                : 'LAN Phone Setup'.tl,
                            onPressed: () async {
                              if (!sync.isConfigured) {
                                await context.to(
                                  () => TvLanConfigPage(
                                    onConfigured: _onStoreChanged,
                                  ),
                                );
                              } else if (!isSyncing) {
                                final res = await sync.syncData();
                                if (context.mounted) {
                                  context.showMessage(
                                    message: res.error
                                        ? (res.errorMessage ?? 'Sync failed'.tl)
                                        : 'Sync completed'.tl,
                                  );
                                }
                              }
                            },
                          ),
                          if (_clockText.isNotEmpty) ...[
                            const SizedBox(width: 14),
                            Text(
                              _clockText,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: colors.onSurfaceVariant,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: FocusTraversalGroup(child: _buildActiveView()),
                      ),
                      const SizedBox(height: 8),
                      TvKeyHintsBar(
                        hints: [
                          TvKeyHint('D-PAD'.tl, 'Browse'.tl),
                          TvKeyHint('OK', 'Open'.tl),
                          TvKeyHint('HOLD OK / MENU'.tl, 'More'.tl),
                          TvKeyHint(
                            'BACK'.tl,
                            _railFocused ? 'Exit'.tl : 'Navigation'.tl,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveView() {
    return switch (_destination) {
      TvDestination.home => TvHomeView(
        contentFocusNode: _contentFocus,
        onMoveLeftEdge: _focusRailCurrent,
        onNavigateTo: _selectDestination,
        onOpenWebdavLibrary: (libId) {
          setState(() {
            _activeWebdavLibraryId = libId;
            _destination = TvDestination.webdav;
          });
        },
        onImportComic: _importComic,
        importing: _importing,
        refreshSignal: _refreshSignal,
        returnIdentity: _returnIdentity,
        returnFocusNode: _returnCardFocus,
        onRememberCard: _rememberCard,
        onReturnCardBuilt: _restoreReturnedCard,
      ),
      TvDestination.favorites => TvFavoritesView(
        contentFocusNode: _contentFocus,
        onMoveLeftEdge: _focusRailCurrent,
        refreshSignal: _refreshSignal,
        returnIdentity: _returnIdentity,
        returnFocusNode: _returnCardFocus,
        onRememberCard: _rememberCard,
        onReturnCardBuilt: _restoreReturnedCard,
      ),
      TvDestination.webdav => TvWebdavLibraryView(
        contentFocusNode: _contentFocus,
        onMoveLeftEdge: _focusRailCurrent,
        refreshSignal: _refreshSignal,
        initialLibraryId: _activeWebdavLibraryId,
        returnIdentity: _returnIdentity,
        returnFocusNode: _returnCardFocus,
        onRememberCard: _rememberCard,
        onReturnCardBuilt: _restoreReturnedCard,
      ),
      TvDestination.local => TvLocalView(
        contentFocusNode: _contentFocus,
        onMoveLeftEdge: _focusRailCurrent,
        onImportComic: _importComic,
        importing: _importing,
        refreshSignal: _refreshSignal,
        returnIdentity: _returnIdentity,
        returnFocusNode: _returnCardFocus,
        onRememberCard: _rememberCard,
        onReturnCardBuilt: _restoreReturnedCard,
      ),
      TvDestination.history => TvHistoryView(
        contentFocusNode: _contentFocus,
        onMoveLeftEdge: _focusRailCurrent,
        refreshSignal: _refreshSignal,
        returnIdentity: _returnIdentity,
        returnFocusNode: _returnCardFocus,
        onRememberCard: _rememberCard,
        onReturnCardBuilt: _restoreReturnedCard,
      ),
      TvDestination.settings => TvSettingsView(
        contentFocusNode: _contentFocus,
        onMoveLeftEdge: _focusRailCurrent,
        onSettingsChanged: _onStoreChanged,
      ),
    };
  }
}
