import 'dart:async';

import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/holiday_card.dart';
import 'package:venera/components/holiday_decorations.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/background_keepalive.dart';
import 'package:venera/foundation/battery_optimization.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/consts.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/holiday.dart';
import 'package:venera/foundation/home_layout.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/pages/comic_collections_page.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/webdav_library_page.dart';
import 'package:venera/pages/comic_source_page.dart';
import 'package:venera/pages/downloading_page.dart';
import 'package:venera/pages/follow_updates_page.dart';
import 'package:venera/pages/guide_page.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/read_later_page.dart';
import 'package:venera/pages/image_favorites_page/image_favorites_page.dart';
import 'package:venera/pages/reading_statistics_page.dart';
import 'package:venera/pages/search_page.dart';
import 'package:venera/pages/translated_comics_page.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/import_comic.dart';
import 'package:venera/utils/tags_translation.dart';
import 'package:venera/utils/translations.dart';

import 'local_comics_page.dart';

Size _homeComicTileSize(BuildContext context) {
  final width = context.width;
  final tileWidth = width >= 1400
      ? 112.0
      : width >= 900
      ? 106.0
      : 98.0;
  return Size(tileWidth, tileWidth * 136 / 98);
}

TextStyle _homeSectionTitleStyle(BuildContext context) {
  return Theme.of(
    context,
  ).textTheme.titleMedium!.copyWith(fontWeight: FontWeight.w600);
}

Widget _homeSectionIcon(BuildContext context, IconData icon) {
  return Icon(icon, size: 20, color: context.colorScheme.onSurfaceVariant);
}

Widget _homeChevron(BuildContext context) {
  return SizedBox(
    width: 32,
    height: 56,
    child: Center(
      child: Icon(
        Icons.chevron_right_rounded,
        color: context.colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

Comic _collectionAsComic(ComicCollection collection) => Comic(
  collection.displayName,
  collection.displayCover,
  collection.id,
  null,
  const ['Collection'],
  '@n comics'.tlParams({'n': collection.members.length}),
  collection.sourceKey,
  null,
  null,
);

class _HomeSectionSurface extends StatelessWidget {
  const _HomeSectionSurface({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(8);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Material(
        color: context.colorScheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: context.colorScheme.outlineVariant.toOpacity(0.35),
            width: 0.6,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: child,
      ),
    );
  }
}

class _HomeCountBadge extends StatelessWidget {
  const _HomeCountBadge(this.count);

  final int count;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 22),
      child: Container(
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 7),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: context.colorScheme.secondaryContainer,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Text(
          count.toString(),
          style: Theme.of(context).textTheme.labelSmall,
        ),
      ),
    );
  }
}

class _HomeSectionTitle extends StatelessWidget {
  const _HomeSectionTitle({required this.title, this.count});

  final String title;
  final int? count;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Row(
        children: [
          Flexible(
            child: Text(
              title,
              style: _homeSectionTitleStyle(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (count != null) ...[
            const SizedBox(width: 8),
            _HomeCountBadge(count!),
          ],
        ],
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.now = DateTime.now});

  final DateTime Function() now;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  bool editMode = false;

  late List<HomeSectionConfig> layout;
  HolidayOccurrence? _holiday;
  Timer? _holidayTimer;
  DialogRoute<void>? _holidayCard;
  final _snow = OverlayPortalController();
  bool _suspended = false;

  @override
  void initState() {
    super.initState();
    layout = normalizeHomeLayout();
    appdata.settings.addListener(_onSettingsChanged);
    WidgetsBinding.instance.addObserver(this);
    _refreshHoliday();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _holidayTimer?.cancel();
    final card = _holidayCard;
    if (card != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (card.isActive) card.navigator?.removeRoute(card);
      });
    }
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _suspended =
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (_suspended) {
      _holidayTimer?.cancel();
    } else {
      _refreshHoliday();
    }
  }

  void _refreshHoliday() {
    _holidayTimer?.cancel();
    HolidayOccurrence? next;
    if (appdata.settings['holidayEffects'] != false) {
      final now = widget.now();
      next = holidayAt(now);
      if (next?.dismissalKey == appdata.settings['dismissedHoliday']) {
        next = null;
      }
      if (!_suspended) {
        final midnight = DateTime(now.year, now.month, now.day + 1);
        final remaining = midnight.difference(now);
        // Also follow clock or time-zone changes while the desktop stays open.
        const recheck = Duration(minutes: 1);
        _holidayTimer = Timer(
          remaining < recheck ? remaining : recheck,
          _refreshHoliday,
        );
      }
    }
    if (next == _holiday) return;
    setState(() => _holiday = next);
    if (next?.holiday == Holiday.christmas) {
      _snow.show();
    } else if (_snow.isShowing) {
      _snow.hide();
    }
    final card = _holidayCard;
    if (card != null && card.isActive) card.navigator?.removeRoute(card);
  }

  Future<void> _openHolidayCard() async {
    _refreshHoliday();
    final occurrence = _holiday;
    if (occurrence == null || _holidayCard != null) return;
    final christmas = occurrence.holiday == Holiday.christmas;
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<void>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (dialogContext) => HolidayCard(
        christmas: christmas,
        year: occurrence.year,
        greeting: (christmas ? 'Merry Christmas' : 'Happy New Year').tl,
        backLabel: 'Back to home'.tl,
        dismissLabel: 'Turn off effects for this holiday'.tl,
        onBack: () => Navigator.of(dialogContext).pop(),
        onDismiss: () {
          appdata.settings['dismissedHoliday'] = occurrence.dismissalKey;
          unawaited(appdata.saveData(false));
        },
      ),
    );
    setState(() => _holidayCard = route);
    await navigator.push(route);
    await route.completed;
    if (mounted) setState(() => _holidayCard = null);
  }

  void _onSettingsChanged() {
    _refreshHoliday();
    // Re-read the layout when settings change (e.g. edited from the Appearance
    // settings page, or a new layout arrived via WebDAV sync download). Skip
    // while editing so an incoming sync doesn't yank the list out from under
    // the user mid-drag.
    if (editMode) return;
    var next = normalizeHomeLayout();
    if (!_sameLayout(next, layout) && mounted) {
      setState(() => layout = next);
    }
  }

  static bool _sameLayout(
    List<HomeSectionConfig> a,
    List<HomeSectionConfig> b,
  ) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].visible != b[i].visible ||
          a[i].showThumbnails != b[i].showThumbnails) {
        return false;
      }
    }
    return true;
  }

  /// Maps a section id to its real widget. Each gets a [ValueKey] so reordering
  /// preserves the per-section [State] (these widgets hold data and listeners).
  Widget _sectionWidget(HomeSectionConfig config) {
    final key = ValueKey(config.id);
    return switch (config.id) {
      'history' => _History(key: key, showThumbnails: config.showThumbnails),
      'readLater' => _ReadLater(
        key: key,
        showThumbnails: config.showThumbnails,
      ),
      'translatedComics' => _TranslatedComics(
        key: key,
        showThumbnails: config.showThumbnails,
      ),
      'local' => _Local(key: key, showThumbnails: config.showThumbnails),
      'followUpdates' => const FollowUpdatesWidget(
        key: ValueKey('followUpdates'),
      ),
      'comicSource' => const _ComicSourceWidget(key: ValueKey('comicSource')),
      'imageFavorites' => const ImageFavorites(key: ValueKey('imageFavorites')),
      'webdavLibrary' => const _WebdavLibrary(key: ValueKey('webdavLibrary')),
      'collections' => _Collections(
        key: key,
        showThumbnails: config.showThumbnails,
      ),
      _ => const SliverToBoxAdapter(child: SizedBox.shrink()),
    };
  }

  void _enterEditMode() {
    setState(() {
      layout = normalizeHomeLayout();
      editMode = true;
    });
  }

  void _exitEditMode() {
    saveHomeLayout(layout);
    setState(() => editMode = false);
  }

  void _resetLayout() {
    setState(() => layout = defaultHomeLayout());
  }

  void _onReorder(int oldIndex, int newIndex) {
    setState(() {
      var item = layout.removeAt(oldIndex);
      layout.insert(newIndex, item);
    });
  }

  @override
  Widget build(BuildContext context) {
    final animateHoliday =
        _holiday != null &&
        _holidayCard == null &&
        (ModalRoute.isCurrentOf(context) ?? true);
    var slivers = <Widget>[
      SliverPadding(padding: EdgeInsets.only(top: context.padding.top)),
      _SearchBar(
        editing: editMode,
        onEdit: editMode ? _exitEditMode : _enterEditMode,
        holiday: _holiday?.holiday,
        animateHoliday: animateHoliday,
        onOpenCard: _openHolidayCard,
      ),
    ];
    if (editMode) {
      slivers.add(
        _HomeEditBanner(onDone: _exitEditMode, onReset: _resetLayout),
      );
      slivers.add(
        SliverReorderableList(
          itemCount: layout.length,
          onReorderItem: _onReorder,
          itemBuilder: (context, index) {
            var config = layout[index];
            var meta = homeSectionMetaById(config.id)!;
            return _HomeEditTile(
              key: ValueKey('edit-${config.id}'),
              meta: meta,
              config: config,
              index: index,
              onChanged: (next) => setState(() => layout[index] = next),
            );
          },
        ),
      );
    } else {
      var visible = layout.where((e) => e.visible).toList();
      if (visible.isEmpty) {
        slivers.add(_AllHiddenHint(onEdit: _enterEditMode));
      } else {
        for (var config in visible) {
          slivers.add(_sectionWidget(config));
        }
      }
    }
    slivers.add(
      SliverPadding(padding: EdgeInsets.only(top: context.padding.bottom)),
    );

    Widget widget = GestureDetector(
      onLongPress: editMode ? null : _enterEditMode,
      child: SmoothCustomScrollView(
        scrollbarTopPadding: context.padding.top,
        slivers: slivers,
      ),
    );
    return PopScope(
      canPop: !editMode,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && editMode) {
          _exitEditMode();
        }
      },
      child: OverlayPortal(
        controller: _snow,
        overlayChildBuilder: (_) => Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: TickerMode(
            enabled: animateHoliday,
            child: const HolidaySnowbank(),
          ),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: context.width > changePoint ? 16 : 0,
          ),
          // The main pane already supplies the correct width beside the sidebar.
          // Keep the feed fluid so wide desktop windows do not leave a centered
          // column and a large unused area on the right.
          child: SizedBox(width: double.infinity, child: widget),
        ),
      ),
    );
  }
}

class _HomeEditBanner extends StatelessWidget {
  const _HomeEditBanner({required this.onDone, required this.onReset});

  final VoidCallback onDone;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: context.colorScheme.primaryContainer.toOpacity(0.4),
          borderRadius: BorderRadius.circular(8),
        ),
        child: OverflowBar(
          alignment: MainAxisAlignment.spaceBetween,
          overflowAlignment: OverflowBarAlignment.start,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.edit_outlined, size: 20),
                const SizedBox(width: 12),
                Flexible(child: Text('Edit Home'.tl, style: ts.s16)),
              ],
            ),
            TextButton(onPressed: onReset, child: Text('Reset to Default'.tl)),
            FilledButton(onPressed: onDone, child: Text('Done'.tl)),
          ],
        ),
      ),
    );
  }
}

class _HomeEditTile extends StatelessWidget {
  const _HomeEditTile({
    super.key,
    required this.meta,
    required this.config,
    required this.index,
    required this.onChanged,
  });

  final HomeSectionMeta meta;
  final HomeSectionConfig config;
  final int index;
  final ValueChanged<HomeSectionConfig> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Material(
        color: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(
            color: context.colorScheme.outlineVariant,
            width: 0.6,
          ),
          borderRadius: BorderRadius.circular(8),
        ),
        child: LayoutBuilder(builder: _buildControls),
      ),
    );
  }

  Widget _buildControls(BuildContext context, BoxConstraints constraints) {
    final inline = constraints.maxWidth >= changePoint;
    final title = meta.titleKey.tl;
    final label = 'Show thumbnails'.tl;
    final thumbnails = meta.supportsThumbnails
        ? SwitchListTile(
            dense: true,
            contentPadding: EdgeInsetsDirectional.only(
              start: inline ? 12 : 50,
              end: 12,
            ),
            title: Text(label, semanticsLabel: '$title · $label'),
            value: config.showThumbnails,
            onChanged: (value) =>
                onChanged(config.copyWith(showThumbnails: value)),
          )
        : null;
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Opacity(
                opacity: config.visible ? 1 : 0.45,
                child: Row(
                  children: [
                    const SizedBox(width: 12),
                    Icon(meta.icon, size: 22),
                    const SizedBox(width: 16),
                    Expanded(child: Text(title, style: ts.s16)),
                  ],
                ),
              ),
            ),
            if (inline && thumbnails != null)
              SizedBox(width: 220, child: thumbnails),
            IconButton(
              tooltip: config.visible ? 'Hide'.tl : 'Show'.tl,
              icon: Icon(
                config.visible
                    ? Icons.visibility
                    : Icons.visibility_off_outlined,
              ),
              onPressed: () =>
                  onChanged(config.copyWith(visible: !config.visible)),
            ),
            ReorderableDragStartListener(
              index: index,
              child: const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12, vertical: 16),
                child: Icon(Icons.drag_handle),
              ),
            ),
          ],
        ),
        if (!inline && thumbnails != null) thumbnails,
      ],
    );
  }
}

class _AllHiddenHint extends StatelessWidget {
  const _AllHiddenHint({required this.onEdit});

  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 24),
        child: Center(
          child: TextButton.icon(
            onPressed: onEdit,
            icon: const Icon(Icons.dashboard_customize_outlined),
            label: Text('All sections hidden'.tl),
          ),
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  const _SearchBar({
    required this.editing,
    required this.onEdit,
    required this.holiday,
    required this.animateHoliday,
    required this.onOpenCard,
  });

  final bool editing;
  final VoidCallback onEdit;
  final Holiday? holiday;
  final bool animateHoliday;
  final VoidCallback onOpenCard;

  static const double _entryWidth = 48;

  @override
  Widget build(BuildContext context) {
    final double height = AppSearchField.defaultHeight;
    final christmas = holiday == Holiday.christmas;
    final controls = Container(
      height: height,
      margin: const EdgeInsets.all(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: AppSearchField(
              height: height,
              trailing: holiday == null
                  ? null
                  : SizedBox(
                      width: _entryWidth,
                      height: height,
                      child: IconButton(
                        padding: EdgeInsets.zero,
                        tooltip: 'Open holiday card'.tl,
                        icon: HolidayEntryIcon(christmas: christmas),
                        onPressed: onOpenCard,
                      ),
                    ),
              onTap: () {
                context.to(() => const SearchPage());
              },
            ),
          ),
          _SyncButton(height: height),
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: SizedBox.square(
              dimension: height,
              child: Material(
                color: context.colorScheme.surfaceContainerHigh,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: IconButton(
                  onPressed: onEdit,
                  tooltip: editing ? 'Done'.tl : 'Edit Home'.tl,
                  style: IconButton.styleFrom(
                    fixedSize: Size.square(height),
                    foregroundColor: context.colorScheme.onSurfaceVariant,
                  ),
                  icon: Icon(
                    editing ? Icons.check_rounded : Icons.tune_rounded,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return SliverToBoxAdapter(
      child: Stack(
        children: [
          controls,
          if (holiday != null)
            Positioned.fill(
              child: TickerMode(
                enabled: animateHoliday,
                child: ListenableBuilder(
                  listenable: DataSync(),
                  builder: (context, _) => LayoutBuilder(
                    builder: (context, constraints) {
                      final edit = Rect.fromLTWH(
                        constraints.maxWidth - 8 - height,
                        8,
                        height,
                        height,
                      );
                      final syncWidth = DataSync().isConfigured
                          ? height + 8
                          : 0.0;
                      final search = Rect.fromLTRB(
                        8,
                        8,
                        edit.left - 8 - syncWidth,
                        edit.bottom,
                      );
                      final label = TextPainter(
                        text: TextSpan(
                          text: 'Search'.tl,
                          style: DefaultTextStyle.of(
                            context,
                          ).style.merge(ts.s16),
                        ),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                        maxLines: 1,
                      )..layout();
                      final labelWidth = (48 + label.width + 2).clamp(
                        0.0,
                        (search.width - _entryWidth).clamp(
                          0.0,
                          double.infinity,
                        ),
                      );
                      final labelHeight = label.height < 24
                          ? 24.0
                          : label.height;
                      label.dispose();
                      return HolidayToolbarTrim(
                        christmas: christmas,
                        searchBounds: search,
                        settingsBounds: edit,
                        protectedAreas: [
                          Rect.fromLTWH(
                            search.left + 12,
                            search.center.dy - labelHeight / 2,
                            (labelWidth - 12).clamp(0.0, double.infinity),
                            labelHeight,
                          ),
                          Rect.fromCenter(
                            center: Offset(
                              search.right - _entryWidth / 2,
                              search.center.dy,
                            ),
                            width: 35,
                            height: 37,
                          ),
                          Rect.fromCenter(
                            center: edit.center,
                            width: 26,
                            height: 26,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SyncButton extends StatefulWidget {
  const _SyncButton({required this.height});

  final double height;

  @override
  State<_SyncButton> createState() => _SyncButtonState();
}

class _SyncButtonState extends State<_SyncButton> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    DataSync().addListener(update);
    WidgetsBinding.instance.addObserver(this);
    lastCheck = DateTime.now();
  }

  void update() {
    if (mounted) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    super.dispose();
    DataSync().removeListener(update);
    WidgetsBinding.instance.removeObserver(this);
  }

  late DateTime lastCheck;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      // Download-side freshness check. Runs in every sync tier — the probe is
      // a cheap readDir and only pulls when the server holds newer data; the
      // per-device tier governs uploads only (those settle points live inside
      // DataSync's own lifecycle observer).
      if (!DataSync().isConfigured || DataSync().initialRestoreDeferred) return;
      if (DateTime.now().difference(lastCheck) > const Duration(minutes: 10)) {
        lastCheck = DateTime.now();
        DataSync().downloadData();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!DataSync().isConfigured) {
      return const SizedBox.shrink();
    }

    var syncing = DataSync().isUploading || DataSync().isDownloading;
    var hasError = DataSync().lastError != null;
    // Deferred-tier account still open — surface it so "did my changes reach
    // the cloud yet" is answerable at a glance (#114).
    var pending = DataSync().hasPendingChanges;

    Widget icon;
    if (syncing) {
      icon = const SizedBox(
        width: 22,
        height: 22,
        child: CircularProgressIndicator(strokeWidth: 2),
      );
    } else if (hasError) {
      icon = Icon(Icons.sync_problem, color: context.colorScheme.error);
    } else {
      icon = const Icon(Icons.sync);
    }
    if (!syncing && pending) {
      icon = Badge(
        smallSize: 8,
        backgroundColor: context.colorScheme.primary,
        child: icon,
      );
    }

    var tooltip = syncing
        ? 'Syncing Data'.tl
        : hasError
        ? 'Error'.tl
        : pending
        ? 'Changes pending upload'.tl
        : 'Sync Data'.tl;

    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Material(
        color: context.colorScheme.surfaceContainerHigh,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: syncing
              ? null
              : () {
                  if (hasError) {
                    showDialog(
                      context: App.rootContext,
                      builder: (context) => ContentDialog(
                        title: "Error".tl,
                        tone: DialogTone.error,
                        // A background op may clear lastError between the tap
                        // and this dialog building — don't null-assert.
                        content: Text(
                          DataSync().lastError ?? "Error".tl,
                        ).paddingHorizontal(16),
                        actions: [
                          Button.text(
                            onPressed: context.pop,
                            child: Text("OK".tl),
                          ),
                          Button.filled(
                            onPressed: () {
                              context.pop();
                              DataSync().syncData();
                            },
                            child: Text("Retry".tl),
                          ),
                        ],
                      ),
                    );
                  } else {
                    maybePromptBatteryOptimization();
                    DataSync().syncData();
                  }
                },
          child: Tooltip(
            message: tooltip,
            child: SizedBox(
              width: widget.height,
              height: widget.height,
              child: Center(child: icon),
            ),
          ),
        ),
      ),
    );
  }
}

class _History extends StatefulWidget {
  const _History({super.key, required this.showThumbnails});

  final bool showThumbnails;

  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  late List<History> history;
  late int count;

  void onHistoryChange() {
    if (!HistoryManager().isInitialized) return;
    if (mounted) {
      setState(() {
        history = HistoryManager().getRecent();
        count = HistoryManager().count();
      });
    }
  }

  @override
  void initState() {
    history = HistoryManager().getRecent();
    count = HistoryManager().count();
    HistoryManager().addListener(onHistoryChange);
    DataSync().addListener(onHistoryChange);
    super.initState();
  }

  @override
  void dispose() {
    HistoryManager().removeListener(onHistoryChange);
    DataSync().removeListener(onHistoryChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tileSize = _homeComicTileSize(context);
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(8),
              ),
              onTap: () => context.to(() => const HistoryPage()),
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    _homeSectionIcon(context, Icons.history_rounded),
                    const SizedBox(width: 12),
                    _HomeSectionTitle(title: 'History'.tl, count: count),
                    _homeChevron(context),
                  ],
                ).paddingHorizontal(16),
              ),
            ),
            if (widget.showThumbnails && history.isNotEmpty)
              SizedBox(
                height: tileSize.height + 4,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: history.length,
                  itemBuilder: (context, index) {
                    final heroID =
                        'home:history:${history[index].type.value}:${history[index].id}';
                    return SimpleComicTile(
                      comic: history[index],
                      heroID: heroID,
                      width: tileSize.width,
                      height: tileSize.height,
                      onTap: () {
                        context.to(
                          () => ComicPage(
                            id: history[index].id,
                            sourceKey: history[index].type.sourceKey,
                            cover: history[index].cover,
                            title: history[index].title,
                            heroID: heroID,
                          ),
                        );
                      },
                    ).paddingHorizontal(8).paddingVertical(2);
                  },
                ),
              ).paddingHorizontal(8).paddingBottom(16),
            Divider(
              height: 1,
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
            InkWell(
              key: const Key('home-reading-statistics-entry'),
              borderRadius: const BorderRadius.vertical(
                bottom: Radius.circular(8),
              ),
              onTap: () => context.to(() => const ReadingStatisticsPage()),
              child: SizedBox(
                height: 48,
                child: Row(
                  children: [
                    Icon(
                      Icons.bar_chart,
                      size: 20,
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Reading Statistics'.tl, style: ts.s14),
                    ),
                    _homeChevron(context),
                  ],
                ).paddingHorizontal(16),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReadLater extends StatefulWidget {
  const _ReadLater({super.key, required this.showThumbnails});

  final bool showThumbnails;

  @override
  State<_ReadLater> createState() => _ReadLaterState();
}

class _ReadLaterState extends State<_ReadLater> {
  late List<ReadLaterItem> items;
  late int count;

  void onReadLaterChange() {
    if (!ReadLaterManager().isInitialized) return;
    if (mounted) {
      setState(() {
        items = ReadLaterManager().getRecent();
        count = ReadLaterManager().count;
      });
    }
  }

  @override
  void initState() {
    items = ReadLaterManager().getRecent();
    count = ReadLaterManager().count;
    ReadLaterManager().addListener(onReadLaterChange);
    DataSync().addListener(onReadLaterChange);
    super.initState();
  }

  @override
  void dispose() {
    ReadLaterManager().removeListener(onReadLaterChange);
    DataSync().removeListener(onReadLaterChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return _readLaterBody(context);
  }

  Widget _readLaterBody(BuildContext context) {
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(child: _readLaterInk(context)),
    );
  }

  Widget _readLaterInk(BuildContext context) {
    final tileSize = _homeComicTileSize(context);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        context.to(() => const ReadLaterPage());
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 56,
            child: Row(
              children: [
                _homeSectionIcon(context, Icons.bookmark_added_outlined),
                const SizedBox(width: 12),
                _HomeSectionTitle(title: 'Read Later'.tl, count: count),
                _homeChevron(context),
              ],
            ),
          ).paddingHorizontal(16),
          if (widget.showThumbnails)
            SizedBox(
              height: tileSize.height + 4,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final heroID =
                      'home:readLater:${items[index].type.value}:${items[index].id}';
                  return SimpleComicTile(
                    comic: items[index],
                    heroID: heroID,
                    width: tileSize.width,
                    height: tileSize.height,
                  ).paddingHorizontal(8).paddingVertical(2);
                },
              ),
            ).paddingHorizontal(8).paddingBottom(16),
        ],
      ),
    );
  }
}

class _TranslatedComics extends StatefulWidget {
  const _TranslatedComics({super.key, required this.showThumbnails});

  final bool showThumbnails;

  @override
  State<_TranslatedComics> createState() => _TranslatedComicsState();
}

class _TranslatedComicsState extends State<_TranslatedComics> {
  List<StoredTranslationComic> items = const [];
  var count = 0;

  void _reload() {
    if (!TranslationStore().isInitialized) return;
    var all = ImageTranslationService.translatedComics;
    var translatedKeys = {
      for (var item in all) '${item.sourceKey}\u0000${item.comicId}',
    };
    var enabledOnly = ImageTranslationService.enabledComicKeys.where((key) {
      var separator = key.lastIndexOf('@');
      if (separator <= 0 || separator == key.length - 1) return false;
      var comicId = key.substring(0, separator);
      var sourceKey = key.substring(separator + 1);
      return !translatedKeys.contains('$sourceKey\u0000$comicId');
    }).length;
    if (mounted) {
      setState(() {
        items = all.take(20).toList();
        count = all.length + enabledOnly;
      });
    }
  }

  @override
  void initState() {
    var all = ImageTranslationService.translatedComics;
    items = all.take(20).toList();
    var translatedKeys = {
      for (var item in all) '${item.sourceKey}\u0000${item.comicId}',
    };
    var enabledOnly = ImageTranslationService.enabledComicKeys.where((key) {
      var separator = key.lastIndexOf('@');
      if (separator <= 0 || separator == key.length - 1) return false;
      var comicId = key.substring(0, separator);
      var sourceKey = key.substring(separator + 1);
      return !translatedKeys.contains('$sourceKey\u0000$comicId');
    }).length;
    count = all.length + enabledOnly;
    TranslationStore().addListener(_reload);
    ImageTranslationService.instance.addListener(_reload);
    unawaited(hydrateTranslatedComicMetadata());
    super.initState();
  }

  @override
  void dispose() {
    TranslationStore().removeListener(_reload);
    ImageTranslationService.instance.removeListener(_reload);
    super.dispose();
  }

  Comic _asComic(StoredTranslationComic item) {
    return Comic(
      item.title.isEmpty ? item.comicId : item.title,
      item.cover,
      item.comicId,
      null,
      const [],
      '',
      item.sourceKey,
      null,
      null,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty && count == 0) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final tileSize = _homeComicTileSize(context);
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () => context.to(() => const TranslatedComicsPage()),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 56,
                child: Row(
                  children: [
                    _homeSectionIcon(context, Icons.translate_rounded),
                    const SizedBox(width: 12),
                    _HomeSectionTitle(
                      title: 'Translation Library'.tl,
                      count: count,
                    ),
                    _homeChevron(context),
                  ],
                ),
              ).paddingHorizontal(16),
              if (widget.showThumbnails && items.isNotEmpty)
                SizedBox(
                  height: tileSize.height + 4,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: items.length,
                    itemBuilder: (context, index) {
                      var item = items[index];
                      return SimpleComicTile(
                        comic: _asComic(item),
                        heroID: Object.hash(
                          item.sourceKey,
                          item.comicId,
                          item.sourceLang,
                          item.targetLang,
                        ),
                        width: tileSize.width,
                        height: tileSize.height,
                        onTap: () => openTranslatedChaptersPage(context, item),
                      ).paddingHorizontal(8).paddingVertical(2);
                    },
                  ),
                ).paddingHorizontal(8).paddingBottom(16),
            ],
          ),
        ),
      ),
    );
  }
}

class _Local extends StatefulWidget {
  const _Local({super.key, required this.showThumbnails});

  final bool showThumbnails;

  @override
  State<_Local> createState() => _LocalState();
}

class _LocalState extends State<_Local> {
  static const _previewCount = 20;

  List<LocalComic> local = const [];
  late int count;

  /// Local reading records when a "last read" preview was built.
  String? _readOrder;

  bool _sizing = false;
  bool _sizeAgain = false;
  bool _hasImages = false;
  bool _checkingImages = false;
  bool _checkImagesAgain = false;

  /// Follows the order picked on the local comics page (#351).
  void _load() {
    final sort = LocalManager().sortType;
    count = LocalManager().count;
    if (sort.isSize) {
      if (local.isEmpty) local = LocalManager().getRecent();
      unawaited(_sortBySize());
      return;
    }
    if (sort == LocalSortType.lastRead) {
      _readOrder = HistoryManager().localReadOrderKey();
    }
    local = sort == LocalSortType.defaultSort
        ? LocalManager().getRecent()
        : LocalManager().getComics(sort).take(_previewCount).toList();
  }

  void onLocalComicsChange() {
    setState(_load);
    unawaited(_checkImages());
  }

  Future<void> _checkImages() async {
    if (_checkingImages) {
      _checkImagesAgain = true;
      return;
    }
    _checkingImages = true;
    try {
      do {
        _checkImagesAgain = false;
        final hasImages = await LocalManager().hasComicsWithImages();
        if (!mounted) return;
        if (!_checkImagesAgain && _hasImages != hasImages) {
          setState(() => _hasImages = hasImages);
        }
      } while (_checkImagesAgain);
    } finally {
      _checkingImages = false;
    }
  }

  /// Page turns in the comic already in front leave the order alone.
  void _onHistoryChange() {
    if (LocalManager().sortType != LocalSortType.lastRead) return;
    if (HistoryManager().localReadOrderKey() == _readOrder) return;
    setState(_load);
  }

  /// Sizes come from the folders, so the previous order stays until a scan
  /// finishes; changes during a scan rerun it once.
  Future<void> _sortBySize() async {
    if (_sizing) {
      _sizeAgain = true;
      return;
    }
    _sizing = true;
    try {
      do {
        _sizeAgain = false;
        final sort = LocalManager().sortType;
        if (!sort.isSize) return;
        final sorted = await sortLocalComicsBySize(
          LocalManager().getComics(LocalSortType.defaultSort),
          descending: sort == LocalSortType.sizeDesc,
        );
        if (!mounted) return;
        if (!_sizeAgain && LocalManager().sortType == sort) {
          setState(() => local = sorted.take(_previewCount).toList());
        }
      } while (_sizeAgain);
    } finally {
      _sizing = false;
    }
  }

  @override
  void initState() {
    _load();
    unawaited(_checkImages());
    LocalManager().addListener(onLocalComicsChange);
    HistoryManager().addListener(_onHistoryChange);
    super.initState();
  }

  @override
  void dispose() {
    LocalManager().removeListener(onLocalComicsChange);
    HistoryManager().removeListener(_onHistoryChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tileSize = _homeComicTileSize(context);
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            context.to(() => const LocalComicsPage());
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 56,
                child: Row(
                  children: [
                    _homeSectionIcon(context, Icons.folder_copy_outlined),
                    const SizedBox(width: 12),
                    _HomeSectionTitle(title: 'Local'.tl, count: count),
                    _LocalImportButton(onPressed: import),
                    if (_hasImages)
                      _LocalExportButton(
                        onPressed: () {
                          context.to(() => const LocalComicsPage());
                        },
                      ),
                    _homeChevron(context),
                  ],
                ),
              ).paddingHorizontal(16),
              if (widget.showThumbnails && local.isNotEmpty)
                SizedBox(
                  height: tileSize.height + 4,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: local.length,
                    itemBuilder: (context, index) {
                      final heroID =
                          'home:local:${local[index].comicType.value}:${local[index].id}';
                      return SimpleComicTile(
                        comic: local[index],
                        heroID: heroID,
                        width: tileSize.width,
                        height: tileSize.height,
                        onTap: () {
                          context.to(
                            () => ComicPage(
                              id: local[index].id,
                              sourceKey: local[index].sourceKey,
                              cover: local[index].cover,
                              title: local[index].title,
                              heroID: heroID,
                            ),
                          );
                        },
                      ).paddingHorizontal(8).paddingVertical(2);
                    },
                  ),
                ).paddingHorizontal(8).paddingBottom(16),
              if (LocalManager().downloadingTasks.isNotEmpty)
                Row(
                  children: [
                    Button.outlined(
                      child: Row(
                        children: [
                          if (LocalManager().downloadingTasks.first.isPaused)
                            const Icon(Icons.pause_circle_outline, size: 18)
                          else
                            const _AnimatedDownloadingIcon(),
                          const SizedBox(width: 8),
                          Text(
                            "@a Tasks".tlParams({
                              'a': LocalManager().downloadingTasks.length,
                            }),
                          ),
                        ],
                      ),
                      onPressed: () {
                        showPopUpWidget(context, const DownloadingPage());
                      },
                    ),
                  ],
                ).paddingHorizontal(16).paddingVertical(8),
            ],
          ),
        ),
      ),
    );
  }

  void import() {
    showDialog(
      barrierDismissible: false,
      context: App.rootContext,
      builder: (context) {
        return const ImportComicsWidget();
      },
    );
  }
}

class _LocalImportButton extends StatelessWidget {
  const _LocalImportButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: "Import".tl,
      iconSize: 22,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(48),
        padding: EdgeInsets.zero,
        foregroundColor: context.colorScheme.onSurfaceVariant,
      ),
      icon: const Icon(Icons.create_new_folder_outlined),
    );
  }
}

class _LocalExportButton extends StatelessWidget {
  const _LocalExportButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: "Export".tl,
      iconSize: 22,
      style: IconButton.styleFrom(
        fixedSize: const Size.square(48),
        padding: EdgeInsets.zero,
        foregroundColor: context.colorScheme.onSurfaceVariant,
      ),
      icon: const Icon(Icons.drive_folder_upload_outlined),
    );
  }
}

class ImportComicsWidget extends StatefulWidget {
  const ImportComicsWidget({super.key});

  @override
  State<ImportComicsWidget> createState() => _ImportComicsWidgetState();
}

class _ImportComicsWidgetState extends State<ImportComicsWidget> {
  int type = 0;

  bool loading = false;

  var key = GlobalKey();

  var height = 200.0;

  var folders = LocalFavoritesManager().folderNames;

  String? selectedFolder;

  bool copyToLocalFolder = true;

  bool cancelled = false;

  ImportComicProgress? progress;

  @override
  void dispose() {
    loading = false;
    super.dispose();
  }

  void _onProgress(ImportComicProgress value) {
    BackgroundKeepAlive.instance.update(
      BackgroundKeepAlive.tagComicImport,
      formatTaskStatus(title: value.message, detail: value.current),
    );
    if (mounted) setState(() => progress = value);
  }

  Widget _buildProgress() {
    final current = progress;
    if (current == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(current.message, style: ts.s16),
        const SizedBox(height: 12),
        LinearProgressIndicator(
          value: current.value,
          backgroundColor: context.colorScheme.surfaceContainer,
        ),
        if (current.current != null) ...[
          const SizedBox(height: 8),
          Text(
            current.current!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: ts.s14.withColor(context.colorScheme.outline),
          ),
        ],
      ],
    ).paddingHorizontal(16);
  }

  @override
  Widget build(BuildContext context) {
    String info = [
      "Select comic files (cbz, zip, 7z, cb7, pdf, or .venera_comics).".tl,
      "Select a folder; single/multiple will be detected.".tl,
      "Select an EhViewer database and a download folder.".tl,
      "Scan the current local path and restore the local database.".tl,
    ][type];
    List<String> importMethods = [
      "Import files".tl,
      "Import folder".tl,
      "EhViewer downloads".tl,
      "Restore local downloads".tl,
    ];

    return ContentDialog(
      dismissible: !loading,
      title: "Import Comics".tl,
      content: loading
          ? SizedBox(width: 600, height: height, child: _buildProgress())
          : RadioGroup<int>(
              groupValue: type,
              onChanged: (value) {
                setState(() {
                  type = value ?? type;
                  if (type >= 2) {
                    selectedFolder = null;
                  }
                });
              },
              child: Column(
                key: key,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(width: 600),
                  ...List.generate(importMethods.length, (index) {
                    return RadioListTile<int>(
                      title: Text(importMethods[index]),
                      value: index,
                    );
                  }),
                  if (type == 0 || type == 1)
                    ListTile(
                      title: Text("Add to favorites".tl),
                      trailing: Select(
                        current: selectedFolder,
                        values: folders,
                        minWidth: 112,
                        onTap: (v) {
                          setState(() {
                            selectedFolder = folders[v];
                          });
                        },
                      ),
                    ).paddingHorizontal(8),
                  if (!App.isIOS && !App.isMacOS && (type == 0 || type == 1))
                    CheckboxListTile(
                      enabled: true,
                      title: Text("Copy to app local path".tl),
                      value: copyToLocalFolder,
                      onChanged: (v) {
                        setState(() {
                          copyToLocalFolder = !copyToLocalFolder;
                        });
                      },
                    ).paddingHorizontal(8),
                  const SizedBox(height: 8),
                  Text(info).paddingHorizontal(24),
                  if (type == 0)
                    Text(
                      'PDF pages are converted to images in the app local path.'
                          .tl,
                    ).paddingHorizontal(24),
                ],
              ),
            ),
      actions: [
        Button.text(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.help_outline,
                size: 18,
                color: context.colorScheme.primary,
              ),
              const SizedBox(width: 8),
              Text("help".tl),
            ],
          ),
          onPressed: () {
            GuidePage.openDocument(
              context,
              assetPath: 'doc/import_comic.md',
              title: "Import Comics".tl,
            );
          },
        ).paddingRight(8),
        Button.filled(
          isLoading: loading,
          onPressed: selectAndImport,
          child: Text("Select".tl),
        ),
      ],
    );
  }

  void selectAndImport() async {
    height = key.currentContext!.size!.height;

    setState(() {
      loading = true;
      progress = null;
    });
    // Keep the process alive across backgrounding while a comic import runs
    // (Android only; no-op elsewhere). Started here, on the foreground tap, so
    // the foreground service isn't subject to background-start restrictions.
    // Empty status => the native service shows its localized default body under
    // the localized "Importing comics" title until the import reports progress.
    BackgroundKeepAlive.instance.update(BackgroundKeepAlive.tagComicImport, '');
    var importer = ImportComic(
      selectedFolder: selectedFolder,
      copyToLocal: copyToLocalFolder,
      onProgress: _onProgress,
    );
    bool result;
    try {
      result = switch (type) {
        0 => await importer.files(),
        1 => await importer.importFolder(_chooseMultiple),
        2 => await importer.ehViewer(),
        3 => await importer.localDownloads(),
        int() => true,
      };
    } finally {
      BackgroundKeepAlive.instance.remove(BackgroundKeepAlive.tagComicImport);
    }
    if (!mounted) return;
    if (result) {
      context.pop();
    } else {
      setState(() {
        loading = false;
      });
    }
  }

  Future<bool?> _chooseMultiple(bool asMulti) async {
    if (!mounted) return null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => ContentDialog(
          title: "Import Folder".tl,
          content: RadioGroup<bool>(
            groupValue: asMulti,
            onChanged: (v) => setLocal(() => asMulti = v ?? asMulti),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "How should this folder be imported?".tl,
                ).paddingHorizontal(16),
                RadioListTile<bool>(
                  title: Text("As a single comic (subfolders are chapters)".tl),
                  value: false,
                ),
                RadioListTile<bool>(
                  title: Text("As multiple comics (each subfolder is one)".tl),
                  value: true,
                ),
              ],
            ),
          ),
          actions: [
            Button.text(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text("Cancel".tl),
            ),
            Button.filled(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text("Import".tl),
            ),
          ],
        ),
      ),
    );
    return confirmed == true ? asMulti : null;
  }
}

/// Home card for the WebDAV comic libraries. Hidden entirely until at least one
/// is configured, so users who don't use the feature never see it. With several
/// configured (#171) each gets its own row so switching servers is one tap.
class _WebdavLibrary extends StatefulWidget {
  const _WebdavLibrary({super.key});

  @override
  State<_WebdavLibrary> createState() => _WebdavLibraryState();
}

class _WebdavLibraryState extends State<_WebdavLibrary> {
  @override
  void initState() {
    appdata.settings.addListener(_onSettingsChanged);
    super.initState();
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSettingsChanged);
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final libraries = WebdavLibraryStore.visible();
    if (libraries.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: Column(
          children: [
            for (var i = 0; i < libraries.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 0.6,
                  thickness: 0.6,
                  color: context.colorScheme.outlineVariant.toOpacity(0.5),
                ),
              _buildRow(
                // A single library keeps the old, generic label; with several the
                // row has to name the server it opens.
                libraries.length == 1
                    ? 'WebDAV Library'.tl
                    : libraries[i].displayName,
                libraries[i].id,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildRow(String title, String libraryId) {
    return InkWell(
      onTap: () {
        context.to(() => WebdavLibraryPage(libraryId: libraryId));
      },
      child: SizedBox(
        height: 56,
        child: Row(
          children: [
            _homeSectionIcon(context, Icons.cloud_outlined),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                title,
                style: _homeSectionTitleStyle(context),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 8),
            _homeChevron(context),
          ],
        ),
      ).paddingHorizontal(16),
    );
  }
}

/// Home entry for comic collections: one row per collection that opens it as a
/// comic, plus a row into the manage screen.
///
/// Hidden entirely when the user has no collections, so the feature costs
/// nothing on the home page until it is used.
class _Collections extends StatefulWidget {
  const _Collections({super.key, required this.showThumbnails});

  final bool showThumbnails;

  @override
  State<_Collections> createState() => _CollectionsState();
}

class _CollectionsState extends State<_Collections> {
  void _onSettingsChanged() {
    if (mounted) setState(() {});
  }

  void _onCollectionsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    appdata.settings.addListener(_onSettingsChanged);
    ComicCollectionStore.changes.addListener(_onCollectionsChanged);
    super.initState();
  }

  @override
  void dispose() {
    appdata.settings.removeListener(_onSettingsChanged);
    ComicCollectionStore.changes.removeListener(_onCollectionsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final collections = ComicCollectionStore.all();
    if (collections.isEmpty) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    // Long lists stay on the manage page; the home card shows the first few and
    // offers a way through to the rest.
    const maxRows = 4;
    final shown = collections.take(maxRows).toList();
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: Column(
          children: [
            InkWell(
              onTap: () => context.to(() => const ComicCollectionsPage()),
              child: SizedBox(
                height: 56,
                child: Row(
                  children: [
                    _homeSectionIcon(
                      context,
                      Icons.collections_bookmark_outlined,
                    ),
                    const SizedBox(width: 12),
                    _HomeSectionTitle(
                      title: 'Collections'.tl,
                      count: collections.length,
                    ),
                    _homeChevron(context),
                  ],
                ),
              ).paddingHorizontal(16),
            ),
            if (widget.showThumbnails && shown.isNotEmpty)
              SizedBox(
                height: _homeComicTileSize(context).height + 4,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final collection = shown[index];
                    final heroID = Object.hash('collection', collection.id);
                    return SimpleComicTile(
                      comic: _collectionAsComic(collection),
                      heroID: heroID,
                      width: _homeComicTileSize(context).width,
                      height: _homeComicTileSize(context).height,
                      onTap: () => App.mainNavigatorKey?.currentContext?.to(
                        () => ComicPage(
                          id: collection.id,
                          sourceKey: collection.sourceKey,
                          cover: collection.displayCover,
                          title: collection.displayName,
                          heroID: heroID,
                        ),
                      ),
                    ).paddingHorizontal(8).paddingVertical(2);
                  },
                ),
              ).paddingHorizontal(8).paddingBottom(16),
          ],
        ),
      ),
    );
  }
}

class _ComicSourceWidget extends StatefulWidget {
  const _ComicSourceWidget({super.key});

  @override
  State<_ComicSourceWidget> createState() => _ComicSourceWidgetState();
}

class _ComicSourceWidgetState extends State<_ComicSourceWidget> {
  late List<String> comicSources;

  void onComicSourceChange() {
    setState(() {
      comicSources = _scriptSourceNames();
    });
  }

  /// Script sources only — the built-in WebDAV libraries and collections are
  /// hidden from the Comic Source management surface, so they must not inflate
  /// the count either.
  static List<String> _scriptSourceNames() => ComicSource.all()
      .where(
        (e) =>
            !WebdavLibraryStore.isLibrarySourceKey(e.key) &&
            !ComicCollectionStore.isCollectionSourceKey(e.key),
      )
      .map((e) => e.name)
      .toList();

  @override
  void initState() {
    comicSources = _scriptSourceNames();
    ComicSourceManager().addListener(onComicSourceChange);
    super.initState();
  }

  @override
  void dispose() {
    ComicSourceManager().removeListener(onComicSourceChange);
    super.dispose();
  }

  int get _availableUpdates {
    int c = 0;
    ComicSourceManager().availableUpdates.forEach((key, version) {
      var source = ComicSource.find(key);
      if (source != null) {
        if (compareSemVer(version, source.version)) {
          c++;
        }
      }
    });
    return c;
  }

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            context.to(() => const ComicSourcePage());
          },
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                _homeSectionIcon(context, Icons.extension_outlined),
                const SizedBox(width: 12),
                _HomeSectionTitle(
                  title: 'Comic Source'.tl,
                  count: comicSources.length,
                ),
                if (_availableUpdates > 0)
                  Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      color: Theme.of(context).colorScheme.primaryContainer,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.update,
                          color: context.colorScheme.primary,
                          size: 18,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          "@c updates".tlParams({'c': _availableUpdates}),
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(color: context.colorScheme.primary),
                        ),
                      ],
                    ),
                  ),
                if (_availableUpdates > 0) const SizedBox(width: 8),
                _homeChevron(context),
              ],
            ),
          ).paddingHorizontal(16),
        ),
      ),
    );
  }
}

class _AnimatedDownloadingIcon extends StatefulWidget {
  const _AnimatedDownloadingIcon();

  @override
  State<_AnimatedDownloadingIcon> createState() =>
      __AnimatedDownloadingIconState();
}

class __AnimatedDownloadingIconState extends State<_AnimatedDownloadingIcon>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      lowerBound: -1,
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
              ),
            ),
          ),
          clipBehavior: Clip.hardEdge,
          child: Transform.translate(
            offset: Offset(0, 18 * _controller.value),
            child: Icon(
              Icons.arrow_downward,
              size: 16,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        );
      },
    );
  }
}

class ImageFavorites extends StatefulWidget {
  const ImageFavorites({super.key});

  @override
  State<ImageFavorites> createState() => _ImageFavoritesState();
}

class _ImageFavoritesState extends State<ImageFavorites> {
  ImageFavoritesComputed? imageFavoritesCompute;

  /// Ordered, visible-filtered tab ids (subset of 'tags'/'authors'/'comics').
  late List<String> tabs = _visibleTabs();

  /// Currently selected tab id. Defaults to the first visible tab.
  late String currentTab = tabs.isNotEmpty ? tabs.first : 'tags';

  static List<String> _visibleTabs() => normalizeImageFavoritesTabs()
      .where((e) => e.visible)
      .map((e) => e.id)
      .toList();

  void _reloadTabs() {
    var next = _visibleTabs();
    if (!_sameIds(next, tabs) && mounted) {
      setState(() {
        tabs = next;
        if (!tabs.contains(currentTab)) {
          currentTab = tabs.isNotEmpty ? tabs.first : 'tags';
        }
      });
    }
  }

  static bool _sameIds(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void refreshImageFavorites() async {
    if (!HistoryManager().isInitialized) return;
    try {
      imageFavoritesCompute =
          await ImageFavoriteManager.computeImageFavorites();
      if (mounted) {
        setState(() {});
      }
    } catch (e, stackTrace) {
      Log.error("Unhandled Exception", e.toString(), stackTrace);
    }
  }

  @override
  void initState() {
    refreshImageFavorites();
    ImageFavoriteManager().addListener(refreshImageFavorites);
    DataSync().addListener(refreshImageFavorites);
    appdata.settings.addListener(_reloadTabs);
    super.initState();
  }

  @override
  void dispose() {
    ImageFavoriteManager().removeListener(refreshImageFavorites);
    DataSync().removeListener(refreshImageFavorites);
    appdata.settings.removeListener(_reloadTabs);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    bool hasData =
        imageFavoritesCompute != null && !imageFavoritesCompute!.isEmpty;
    return SliverToBoxAdapter(
      child: _HomeSectionSurface(
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: () {
            context.to(() => const ImageFavoritesPage());
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 56,
                child: Row(
                  children: [
                    _homeSectionIcon(context, Icons.photo_library_outlined),
                    const SizedBox(width: 12),
                    _HomeSectionTitle(
                      title: 'Image Favorites'.tl,
                      count: hasData ? imageFavoritesCompute!.count : null,
                    ),
                    _homeChevron(context),
                  ],
                ),
              ).paddingHorizontal(16),
              if (hasData)
                _ImageFavoritesTabBar(
                  tabs: tabs,
                  current: currentTab,
                  onTap: _selectTab,
                ).paddingHorizontal(16),
              if (hasData) const SizedBox(height: 8),
              if (hasData)
                buildChart(switch (currentTab) {
                  'tags' => imageFavoritesCompute!.tags,
                  'authors' => imageFavoritesCompute!.authors,
                  'comics' => imageFavoritesCompute!.comics,
                  _ => [],
                }).paddingHorizontal(16).paddingBottom(16),
            ],
          ),
        ),
      ),
    );
  }

  void _selectTab(String id) async {
    if (currentTab == id) return;
    setState(() {
      currentTab = id;
    });
    await Future.delayed(const Duration(milliseconds: 20));
    if (!mounted) return;
    var scrollController = ScrollState.of(context).controller;
    scrollController.animateTo(
      scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 200),
      curve: Curves.ease,
    );
  }

  Widget buildChart(List<TextWithCount> data) {
    if (data.isEmpty) {
      return const SizedBox();
    }
    var maxCount = data.map((e) => e.count).reduce((a, b) => a > b ? a : b);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: 164),
      child: SingleChildScrollView(
        child: Column(
          key: ValueKey(currentTab),
          children: data.map((e) {
            return _ChartLine(
              text: e.text,
              count: e.count,
              maxCount: maxCount,
              enableTranslation: currentTab != 'comics',
              onTap: (text) {
                context.to(() => ImageFavoritesPage(initialKeyword: text));
              },
            );
          }).toList(),
        ),
      ),
    );
  }
}

class _ImageFavoritesTabBar extends StatelessWidget {
  const _ImageFavoritesTabBar({
    required this.tabs,
    required this.current,
    required this.onTap,
  });

  final List<String> tabs;
  final String current;
  final void Function(String id) onTap;

  static String _label(String id) => switch (id) {
    'tags' => "Tags".tl,
    'authors' => "Authors".tl,
    'comics' => "Comics".tl,
    _ => id,
  };

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 44,
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
            color: context.colorScheme.outlineVariant,
            width: 0.6,
          ),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: tabs.map((id) {
          var selected = id == current;
          return Expanded(
            child: InkWell(
              onTap: () => onTap(id),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: const Duration(milliseconds: 200),
                        style: ts.s16.copyWith(
                          color: selected
                              ? context.colorScheme.primary
                              : context.colorScheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                        child: Text(_label(id), textAlign: TextAlign.center),
                      ),
                    ),
                  ),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 3,
                    decoration: BoxDecoration(
                      color: selected
                          ? context.colorScheme.primary
                          : Colors.transparent,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class _ChartLine extends StatefulWidget {
  const _ChartLine({
    required this.text,
    required this.count,
    required this.maxCount,
    required this.enableTranslation,
    this.onTap,
  });

  final String text;

  final int count;

  final int maxCount;

  final bool enableTranslation;

  final void Function(String text)? onTap;

  @override
  State<_ChartLine> createState() => __ChartLineState();
}

class __ChartLineState extends State<_ChartLine>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
      value: 0,
    )..forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var text = widget.text;
    var enableTranslation =
        App.locale.countryCode == 'CN' && widget.enableTranslation;
    if (enableTranslation) {
      text = text.translateTagsToCN;
    }
    if (widget.enableTranslation && text.contains(':')) {
      text = text.split(':').last;
    }
    return Row(
      children: [
        InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () {
            widget.onTap?.call(widget.text);
          },
          child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)
              .paddingHorizontal(4)
              .toAlign(Alignment.centerLeft)
              .fixWidth(context.width > 600 ? 120 : 80)
              .fixHeight(double.infinity),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constrains) {
              var width = constrains.maxWidth * widget.count / widget.maxCount;
              return AnimatedBuilder(
                animation: _controller,
                builder: (context, child) {
                  return Container(
                    width: width * _controller.value,
                    height: 18,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      gradient: LinearGradient(
                        colors: context.isDarkMode
                            ? [
                                context.colorScheme.primary.toOpacity(0.72),
                                context.colorScheme.primary,
                              ]
                            : [
                                context.colorScheme.primaryContainer,
                                context.colorScheme.primary,
                              ],
                      ),
                    ),
                  ).toAlign(Alignment.centerLeft);
                },
              );
            },
          ),
        ),
        const SizedBox(width: 8),
        Text(
          widget.count.toString(),
          style: ts.s12,
        ).fixWidth(context.width > 600 ? 60 : 30),
      ],
    ).fixHeight(28);
  }
}
